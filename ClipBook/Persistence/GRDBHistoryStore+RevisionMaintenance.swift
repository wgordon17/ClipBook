import Foundation
import GRDB

/// Keeps the revisions of items in line with what the user and the settings
/// allow: sealing them when an item is marked sensitive, deleting them when
/// they are cleared, pruned, purged or expire, and replacing them on import.
/// Every deletion runs the same steps, in `deleteRevisions`.
nonisolated extension GRDBHistoryStore {
    // MARK: - Shared helpers

    /// The headers of the items, in the history or in the Trash, most
    /// recently copied first.
    func fetchItemHeaders(in db: Database, ids: [UUID], keys: ClipBookDerivedKeys) throws -> [ClipboardItem] {
        var items: [ClipboardItem] = []
        let decoder = Self.makeJSONDecoder()
        try Self.forEachInClauseBatch(ids.map(\.uuidString)) { placeholders, arguments in
            let rows = try Row.fetchAll(db, sql: """
                SELECT c.* FROM clips c WHERE c.id IN (\(placeholders))
                """, arguments: arguments)
            let attachments = try self.fetchTagAttachments(
                in: db,
                forClipIDStrings: rows.compactMap { $0["id"] as String? }
            )
            for row in rows {
                let idString: String? = row["id"]
                let attachment = idString.flatMap { attachments[$0] } ?? TagAttachment()
                if let item = try self.decodeBatchRow(
                    row,
                    attachment: attachment,
                    hydratesBody: false,
                    keys: keys,
                    decoder: decoder
                ) {
                    items.append(item)
                }
            }
        }
        items.sort { $0.copiedAt > $1.copiedAt }
        return items
    }

    /// Brings the revision header values of the items in line with their
    /// revision rows. When no revision is left and `clearingModifiedAtWhenEmpty`
    /// is set, the items stop counting as modified.
    func refreshClipRevisionSummaryColumns(
        in db: Database,
        clipIDs: [UUID],
        clearingModifiedAtWhenEmpty: Bool
    ) throws {
        try Self.forEachInClauseBatch(clipIDs.map(\.uuidString)) { placeholders, arguments in
            try db.execute(sql: """
                UPDATE clips
                SET revisionCount = (SELECT COUNT(*) FROM clip_revisions r WHERE r.clipId = clips.id),
                    hasSensitiveRevisions = EXISTS (
                        SELECT 1 FROM clip_revisions r
                        WHERE r.clipId = clips.id AND (r.isSensitive != 0 OR r.isEncrypted != 0)
                    )
                WHERE id IN (\(placeholders))
                """, arguments: arguments)
            if clearingModifiedAtWhenEmpty {
                try db.execute(sql: """
                    UPDATE clips
                    SET modifiedAt = NULL, lastAction = NULL, lastTransformRawValue = NULL
                    WHERE id IN (\(placeholders)) AND revisionCount = 0
                    """, arguments: arguments)
            }
        }
    }

    /// Makes the earliest revision of each clip the original, for a clip that
    /// has none. Run after the deletion that removed the original, so no
    /// sequence is held twice.
    static func promoteEarliestRevisionToOriginal(in db: Database, clipIDStrings: [String]) throws {
        try forEachInClauseBatch(clipIDStrings) { placeholders, arguments in
            try db.execute(sql: """
                UPDATE clip_revisions
                SET sequence = 0, action = NULL, transformRawValue = NULL
                WHERE clipId IN (\(placeholders))
                  AND sequence = (
                      SELECT MIN(r.sequence) FROM clip_revisions r WHERE r.clipId = clip_revisions.clipId
                  )
                  AND NOT EXISTS (
                      SELECT 1 FROM clip_revisions r WHERE r.clipId = clip_revisions.clipId AND r.sequence = 0
                  )
                """, arguments: arguments)
        }
    }

    /// Deletes the revision rows `whereSQL` selects and everything that follows
    /// from that: the earliest revision left becomes the original when the
    /// original was deleted, the header values are brought in line, the blobs
    /// no revision refers to are deleted, and their pages are released once
    /// the write commits. The revisions go before the promotion, so a
    /// sequence is never held twice. Returns the items that lost a revision.
    @discardableResult
    func deleteRevisions(
        in db: Database,
        whereSQL: String,
        arguments: StatementArguments = StatementArguments(),
        promotesOriginal: Bool,
        clearingModifiedAtWhenEmpty: Bool,
        collectsBlobHashes: Bool = true
    ) throws -> [UUID] {
        let affectedIDStrings = try String.fetchAll(db, sql: """
            SELECT DISTINCT clipId FROM clip_revisions WHERE \(whereSQL)
            """, arguments: arguments)
        guard !affectedIDStrings.isEmpty else {
            return []
        }

        var candidateHashes: Set<String>?
        if collectsBlobHashes {
            var hashes: Set<String> = []
            let cursor = try Row.fetchCursor(db, sql: """
                SELECT textHash, htmlHash, rtfHash FROM clip_revisions WHERE \(whereSQL)
                """, arguments: arguments)
            while let row = try cursor.next() {
                hashes.formUnion(Self.blobHashes(in: row))
            }
            candidateHashes = hashes
        }

        try db.execute(sql: "DELETE FROM clip_revisions WHERE \(whereSQL)", arguments: arguments)

        if promotesOriginal {
            try Self.promoteEarliestRevisionToOriginal(in: db, clipIDStrings: affectedIDStrings)
        }

        let affectedIDs = affectedIDStrings.compactMap(UUID.init(uuidString:))
        try refreshClipRevisionSummaryColumns(
            in: db,
            clipIDs: affectedIDs,
            clearingModifiedAtWhenEmpty: clearingModifiedAtWhenEmpty
        )
        try garbageCollectRevisionBlobs(in: db, candidateHashes: candidateHashes)
        markNeedsFreePageRelease()
        return affectedIDs
    }

    // MARK: - Sealing revisions

    /// Marks every revision of the clip as sensitive, for when the item is
    /// marked sensitive. A revision held in the clear is sealed: its title,
    /// preview and integrity, and its blobs, which are re-homed under keyed
    /// names. A revision that is sealed already but does not say it is
    /// sensitive is written again, since the integrity seal covers what it
    /// says. A revision that cannot be read cannot be sealed and is deleted.
    /// The clip's own row is left to the caller.
    func markRevisionsSensitiveInTransaction(in db: Database, clipID: UUID, keys: ClipBookDerivedKeys) throws {
        let idString = clipID.uuidString
        let rows = try Row.fetchAll(db, sql: """
            SELECT \(Self.revisionRowColumns) FROM clip_revisions
            WHERE clipId = ?
              AND (isEncrypted = 0 OR sensitivity IS NULL OR sensitivity != ?)
            ORDER BY sequence ASC
            """, arguments: [idString, ItemSensitivity.sensitive.rawValue])
        guard !rows.isEmpty else {
            return
        }

        var candidateHashes: Set<String> = []
        for row in rows {
            let sequence: Int = row["sequence"]
            var snapshot: ClipboardRevisionSnapshot
            do {
                snapshot = try hydrateRevisionRow(row, clipID: clipID, in: db, keys: keys)
            } catch HistoryStoreError.authenticationFailed {
                candidateHashes.formUnion(try deleteRevisionRow(in: db, clipIDString: idString, sequence: sequence))
                continue
            }

            let holdsBody = snapshot.summary.kind != .image && snapshot.summary.kind != .file
            snapshot.summary.isSensitive = true
            snapshot.summary.sensitivity = .sensitive
            snapshot.summary.confidentialContentKey = snapshot.summary.confidentialContentKey
                ?? HistoryCrypto.confidentialContentKey(
                    kind: snapshot.summary.kind,
                    text: holdsBody ? snapshot.text : nil,
                    html: holdsBody ? snapshot.html : nil,
                    rtfData: holdsBody ? snapshot.rtfData : nil,
                    keys: keys
                )

            candidateHashes.formUnion(try deleteRevisionRow(in: db, clipIDString: idString, sequence: sequence))
            try insertRevisionRow(in: db, clipID: clipID, snapshot: snapshot, keys: keys)
        }

        try Self.promoteEarliestRevisionToOriginal(in: db, clipIDStrings: [idString])
        try garbageCollectRevisionBlobs(in: db, candidateHashes: candidateHashes)
        try refreshClipRevisionSummaryColumns(in: db, clipIDs: [clipID], clearingModifiedAtWhenEmpty: false)
        markNeedsFreePageRelease()
    }

    /// Whether the item, marked as not sensitive, no longer holds the
    /// confidential payload it was marked sensitive with, and none of its
    /// revisions does either, so that its expiry no longer protects anything.
    /// The payloads are compared by their keys, without opening any revision.
    func hasReplacedConfidentialPayload(
        in db: Database,
        item: ClipboardItem,
        storedKey: Data?,
        keys: ClipBookDerivedKeys
    ) throws -> Bool {
        guard let storedKey,
              item.kind != .image,
              item.kind != .file,
              !SensitiveContent.detectsAnySecretAtRest(in: item),
              let updatedKey = Self.confidentialContentKey(for: item, keys: keys),
              updatedKey != storedKey else {
            return false
        }
        let isHeldByRevision = try Bool.fetchOne(db, sql: """
            SELECT EXISTS (
                SELECT 1 FROM clip_revisions WHERE clipId = ? AND confidentialContentKey = ?
            )
            """, arguments: [item.id.uuidString, updatedKey]) ?? false
        return !isHeldByRevision
    }

    // MARK: - Clearing, expiry and queries

    func clearRevisions(for clipID: UUID, hydratingSnapshots: Bool) throws -> (
        previousItem: ClipboardItem,
        item: ClipboardItem,
        previousAction: ClipboardModificationAction?,
        previousTransformRawValue: String?,
        clearedRevisions: [EncodedRevisionSnapshot]
    )? {
        try withWrite { db, keys in
            let idString = clipID.uuidString
            guard let previous = try self.fetchFullItemByID(in: db, id: clipID, keys: keys) else {
                return nil
            }
            let stored = try Self.storedRevisionHeaderValues(in: db, idString: idString)

            var cleared: [EncodedRevisionSnapshot] = []
            if hydratingSnapshots {
                let holdsSensitiveRevision = try Bool.fetchOne(db, sql: """
                    SELECT EXISTS (
                        SELECT 1 FROM clip_revisions
                        WHERE clipId = ? AND (isSensitive != 0 OR isEncrypted != 0)
                    )
                    """, arguments: [idString]) ?? false
                guard !holdsSensitiveRevision else {
                    throw HistoryStoreError.requiresSensitiveConfirmation
                }
                let rows = try Row.fetchAll(db, sql: """
                    SELECT \(Self.revisionRowColumns) FROM clip_revisions
                    WHERE clipId = ? ORDER BY sequence ASC
                    """, arguments: [idString])
                for row in rows {
                    if let snapshot = try? self.hydrateRevisionRow(row, clipID: clipID, in: db, keys: keys),
                       let encoded = try? EncodedRevisionSnapshot.encode(snapshot) {
                        cleared.append(encoded)
                    }
                }
            }

            try self.deleteRevisions(
                in: db,
                whereSQL: "clipId = ?",
                arguments: [idString],
                promotesOriginal: false,
                clearingModifiedAtWhenEmpty: true
            )
            // An item modified while nothing was recorded has no revision to
            // delete, and stops counting as modified all the same.
            try self.refreshClipRevisionSummaryColumns(
                in: db,
                clipIDs: [clipID],
                clearingModifiedAtWhenEmpty: true
            )

            let updated = try self.fetchItemHeaders(in: db, ids: [clipID], keys: keys).first
                ?? previous.unloadingContent()
            return (
                previous.unloadingContent(),
                updated,
                stored.lastAction,
                stored.lastTransformRawValue,
                cleared
            )
        }
    }

    func clearRevisionExpiries(for clipIDs: [UUID]) throws -> [ClipboardItem] {
        guard !clipIDs.isEmpty else {
            return []
        }
        return try withWrite { db, keys in
            var affected: [UUID] = []
            try Self.forEachInClauseBatch(clipIDs.map(\.uuidString)) { placeholders, arguments in
                let idStrings = try String.fetchAll(db, sql: """
                    SELECT DISTINCT clipId FROM clip_revisions
                    WHERE clipId IN (\(placeholders)) AND expiresAt IS NOT NULL
                    """, arguments: arguments)
                try db.execute(sql: """
                    UPDATE clip_revisions SET expiresAt = NULL
                    WHERE clipId IN (\(placeholders)) AND expiresAt IS NOT NULL
                    """, arguments: arguments)
                affected.append(contentsOf: idStrings.compactMap(UUID.init(uuidString:)))
            }
            return try self.fetchItemHeaders(in: db, ids: affected, keys: keys)
        }
    }

    func hasAnySensitiveRevisions() throws -> Bool {
        try withRead { db, _ in
            try Int.fetchOne(db, sql: "SELECT 1 FROM clip_revisions WHERE isSensitive = 1 LIMIT 1") != nil
        }
    }

    func clipIDsHoldingSensitiveRevisions(among clipIDs: Set<UUID>) throws -> Set<UUID> {
        guard !clipIDs.isEmpty else {
            return []
        }
        return try withRead { db, _ in
            var holding: Set<UUID> = []
            try Self.forEachInClauseBatch(clipIDs.map(\.uuidString)) { placeholders, arguments in
                let idStrings = try String.fetchAll(db, sql: """
                    SELECT DISTINCT clipId FROM clip_revisions
                    WHERE clipId IN (\(placeholders)) AND (isSensitive != 0 OR isEncrypted != 0)
                    """, arguments: arguments)
                holding.formUnion(idStrings.compactMap(UUID.init(uuidString:)))
            }
            return holding
        }
    }

    func maxStoredIntermediateRevisions() throws -> Int {
        try withRead { db, _ in
            try Int.fetchOne(db, sql: """
                SELECT COALESCE(MAX(cnt - 1), 0)
                FROM (SELECT COUNT(*) AS cnt FROM clip_revisions GROUP BY clipId)
                """) ?? 0
        }
    }

    func hasRevisionsExceeding(limit: RevisionHistoryLimit) throws -> Bool {
        switch limit {
        case .unlimited:
            return false
        case .off:
            return try withRead { db, _ in
                try Int.fetchOne(db, sql: "SELECT 1 FROM clip_revisions LIMIT 1") != nil
            }
        case .originalOnly:
            return try maxStoredIntermediateRevisions() > 0
        case .revisions(let count):
            return try maxStoredIntermediateRevisions() > max(count, 0)
        }
    }

    // MARK: - Pruning and purging

    func pruneRevisions(to limit: RevisionHistoryLimit) throws -> [ClipboardItem] {
        let keptIntermediateCount: Int
        switch limit {
        case .unlimited:
            return []
        case .off:
            return try withWrite { db, keys in
                let affected = try self.deleteRevisions(
                    in: db,
                    whereSQL: "1 = 1",
                    promotesOriginal: false,
                    clearingModifiedAtWhenEmpty: false,
                    collectsBlobHashes: false
                )
                return try self.fetchItemHeaders(in: db, ids: affected, keys: keys)
            }
        case .originalOnly:
            keptIntermediateCount = 0
        case .revisions(let count):
            keptIntermediateCount = max(count, 0)
        }

        // A revision after the original goes when more than the limit of
        // later ones follow it. The original is never among them.
        return try withWrite { db, keys in
            let affected = try self.deleteRevisions(
                in: db,
                whereSQL: """
                    sequence > 0 AND (
                        SELECT COUNT(*) FROM clip_revisions r
                        WHERE r.clipId = clip_revisions.clipId AND r.sequence > clip_revisions.sequence
                    ) >= ?
                    """,
                arguments: [keptIntermediateCount],
                promotesOriginal: false,
                clearingModifiedAtWhenEmpty: false
            )
            return try self.fetchItemHeaders(in: db, ids: affected, keys: keys)
        }
    }

    func purgeSensitiveRevisions(for clipIDs: Set<UUID>?) throws -> [ClipboardItem] {
        let predicate = "(isSensitive != 0 OR isEncrypted != 0)"
        if let clipIDs, clipIDs.isEmpty {
            return []
        }
        return try withWrite { db, keys in
            var affected: [UUID] = []
            if let clipIDs {
                try Self.forEachInClauseBatch(clipIDs.map(\.uuidString)) { placeholders, arguments in
                    affected.append(contentsOf: try self.deleteRevisions(
                        in: db,
                        whereSQL: "\(predicate) AND clipId IN (\(placeholders))",
                        arguments: arguments,
                        promotesOriginal: true,
                        clearingModifiedAtWhenEmpty: true
                    ))
                }
            } else {
                affected = try self.deleteRevisions(
                    in: db,
                    whereSQL: predicate,
                    promotesOriginal: true,
                    clearingModifiedAtWhenEmpty: true,
                    collectsBlobHashes: false
                )
            }
            return try self.fetchItemHeaders(in: db, ids: affected, keys: keys)
        }
    }

    func purgeExpiredRevisions(by date: Date) throws -> [ClipboardItem] {
        try withWrite { db, keys in
            let affected = try self.deleteRevisions(
                in: db,
                whereSQL: "expiresAt IS NOT NULL AND expiresAt <= ?",
                arguments: [date.timeIntervalSince1970],
                promotesOriginal: true,
                clearingModifiedAtWhenEmpty: true
            )
            return try self.fetchItemHeaders(in: db, ids: affected, keys: keys)
        }
    }

    // MARK: - Replacing revisions

    func replaceRevisions(
        _ revisions: [ClipboardRevisionSnapshot],
        for clipID: UUID,
        modifiedAt: Date?,
        lastAction: ClipboardModificationAction?,
        lastTransformRawValue: String?
    ) throws -> ClipboardItem? {
        try withWrite { db, keys in
            let idString = clipID.uuidString
            guard let current = try self.fetchFullItemByID(in: db, id: clipID, keys: keys) else {
                return nil
            }

            let existingHashes = try self.collectRevisionBlobHashes(in: db, clipIDStrings: [idString])
            try db.execute(sql: "DELETE FROM clip_revisions WHERE clipId = ?", arguments: [idString])
            let deletedExisting = db.changesCount > 0

            for (index, original) in revisions.enumerated() {
                var snapshot = original
                snapshot.summary.sequence = index
                snapshot.summary.action = index == 0 ? nil : (original.summary.action ?? .edit)
                if index == 0 {
                    snapshot.summary.transformRawValue = nil
                }
                // A revision that says it is sensitive is sealed whatever else
                // it says.
                if snapshot.summary.sensitivity == .sensitive {
                    snapshot.summary.isSensitive = true
                }
                if snapshot.summary.confidentialContentKey == nil, snapshot.summary.sensitivity == .sensitive {
                    let holdsBody = snapshot.summary.kind != .image && snapshot.summary.kind != .file
                    snapshot.summary.confidentialContentKey = HistoryCrypto.confidentialContentKey(
                        kind: snapshot.summary.kind,
                        text: holdsBody ? snapshot.text : nil,
                        html: holdsBody ? snapshot.html : nil,
                        rtfData: holdsBody ? snapshot.rtfData : nil,
                        keys: keys
                    )
                }
                try self.insertRevisionRow(in: db, clipID: clipID, snapshot: snapshot, keys: keys)
            }

            let summary = try Self.recomputedRevisionSummary(in: db, idString: idString)
            let flooredModifiedAt = modifiedAt.map {
                Date(timeIntervalSince1970: $0.timeIntervalSince1970.rounded(.down))
            }
            try Self.writeRevisionHeaderColumns(
                in: db,
                idString: idString,
                modifiedAt: flooredModifiedAt,
                revisionCount: summary.count,
                hasSensitiveRevisions: summary.hasSensitiveRevisions,
                lastAction: lastAction,
                lastTransformRawValue: lastTransformRawValue,
                confidentialContentKey: current.sensitivity == .sensitive
                    ? Self.confidentialContentKey(for: current, keys: keys)
                    : nil
            )

            try self.garbageCollectRevisionBlobs(in: db, candidateHashes: existingHashes)
            if deletedExisting {
                self.markNeedsFreePageRelease()
            }
            return try self.fetchItemHeaders(in: db, ids: [clipID], keys: keys).first
        }
    }
}
