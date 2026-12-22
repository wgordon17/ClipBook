import Foundation
import GRDB

nonisolated extension GRDBHistoryStore {
    // MARK: - Version 5 to 6 upgrade

    /// Brings a store of version 5 to the current layout in one transaction:
    /// the revision columns on `clips`, the revision tables, and the
    /// confidential-content key of every sensitive item. Running it again on a
    /// store it already upgraded changes nothing.
    func upgradeV5StoreToV6IfNeeded(in writer: any DatabaseWriter, keys: ClipBookDerivedKeys) throws {
        let storedVersion = try writer.unsafeReentrantRead { db in
            try Int.fetchOne(db, sql: "PRAGMA user_version")
        }
        guard storedVersion == Self.minimumStoreSchemaVersion else {
            return
        }

        do {
            try writer.unsafeReentrantWrite { db in
                try db.inTransaction(.immediate) {
                    try Self.addMissingRevisionClipColumns(in: db)
                    try Self.createRevisionSidecarTables(in: db)
                    try self.populateMissingConfidentialContentKeys(in: db, keys: keys)
                    try db.execute(sql: "PRAGMA user_version = \(Self.currentSchemaVersion)")
                    return .commit
                }
            }
        } catch {
            throw HistoryStoreError.migrationFailed(
                "Unable to upgrade the history database to version \(Self.currentSchemaVersion): \(error.localizedDescription)"
            )
        }
        try? writer.barrierWriteWithoutTransaction { db in
            _ = try db.checkpoint(.truncate)
        }
    }

    /// Gives every sensitive item its confidential-content key. An item whose
    /// body cannot be read keeps none: no other key stands in for it.
    private func populateMissingConfidentialContentKeys(in db: Database, keys: ClipBookDerivedKeys) throws {
        let idStrings = try String.fetchAll(db, sql: """
            SELECT id FROM clips
            WHERE sensitivity = ? AND confidentialContentKey IS NULL
            """, arguments: [ItemSensitivity.sensitive.rawValue])
        for idString in idStrings {
            guard let id = UUID(uuidString: idString),
                  let item = try? fetchFullItemByID(in: db, id: id, keys: keys),
                  let key = Self.confidentialContentKey(for: item, keys: keys) else {
                continue
            }
            try db.execute(
                sql: "UPDATE clips SET confidentialContentKey = ? WHERE id = ?",
                arguments: [key, idString]
            )
        }
    }

    // MARK: - Confidential content key

    /// The key of the item's confidential payload, or nil when the item does
    /// not hold the whole payload in memory.
    static func confidentialContentKey(for item: ClipboardItem, keys: ClipBookDerivedKeys) -> Data? {
        guard item.isContentLoaded, !item.hasFormatting || item.isFormattingLoaded else {
            return nil
        }
        let holdsBodyText = item.kind.keepsBodyInRevision
        return HistoryCrypto.confidentialContentKey(
            kind: item.kind,
            text: holdsBodyText ? item.text : nil,
            html: item.html,
            rtfData: item.rtfData,
            keys: keys
        )
    }

    /// The key of the payload a revision holds. An image or a file keeps no
    /// body in its revision.
    static func confidentialContentKey(of snapshot: ClipboardRevisionSnapshot, keys: ClipBookDerivedKeys) -> Data? {
        let holdsBody = snapshot.summary.kind.keepsBodyInRevision
        return HistoryCrypto.confidentialContentKey(
            kind: snapshot.summary.kind,
            text: holdsBody ? snapshot.text : nil,
            html: holdsBody ? snapshot.html : nil,
            rtfData: holdsBody ? snapshot.rtfData : nil,
            keys: keys
        )
    }

    /// The key a row of the item is inserted with: set only for a sensitive item.
    static func confidentialContentKeyForInsert(of item: ClipboardItem, keys: ClipBookDerivedKeys) -> Data? {
        guard item.sensitivity == .sensitive else {
            return nil
        }
        return confidentialContentKey(for: item, keys: keys)
    }

    /// Sets the key of a sensitive item whose row has none. A key the row
    /// holds already is kept, since it names the payload that was marked sensitive.
    static func ensureConfidentialContentKey(
        in db: Database,
        item: ClipboardItem,
        keys: ClipBookDerivedKeys
    ) throws {
        guard let key = confidentialContentKeyForInsert(of: item, keys: keys) else {
            return
        }
        try db.execute(
            sql: "UPDATE clips SET confidentialContentKey = ? WHERE id = ? AND confidentialContentKey IS NULL",
            arguments: [key, item.id.uuidString]
        )
    }

    /// The revision header values the row holds, which a write of the item
    /// leaves alone.
    static func storedRevisionMetadata(
        in db: Database,
        idString: String
    ) throws -> (modifiedAt: Date?, revisionCount: Int, hasSensitiveRevisions: Bool) {
        let stmt = try db.cachedStatement(
            sql: "SELECT modifiedAt, revisionCount, hasSensitiveRevisions FROM clips WHERE id = ? LIMIT 1"
        )
        guard let row = try Row.fetchOne(stmt, arguments: [idString]) else {
            return (nil, 0, false)
        }
        return (
            (row["modifiedAt"] as Double?).map(Date.init(timeIntervalSince1970:)),
            (row["revisionCount"] as Int?) ?? 0,
            ((row["hasSensitiveRevisions"] as Int?) ?? 0) != 0
        )
    }

    // MARK: - Revision blob garbage collection

    /// The identifiers of the blobs the revisions of the clips refer to. Read
    /// before the clips are deleted, since deleting them deletes the revisions.
    func collectRevisionBlobHashes(in db: Database, clipIDStrings: [String]) throws -> Set<String> {
        var hashes: Set<String> = []
        try Self.forEachInClauseBatch(clipIDStrings) { placeholders, arguments in
            hashes.formUnion(try self.collectRevisionBlobHashes(
                in: db,
                whereSQL: "clipId IN (\(placeholders))",
                arguments: arguments
            ))
        }
        return hashes
    }

    /// The identifiers of the blobs the revisions `whereSQL` selects refer to.
    func collectRevisionBlobHashes(
        in db: Database,
        whereSQL: String,
        arguments: StatementArguments = StatementArguments()
    ) throws -> Set<String> {
        var hashes: Set<String> = []
        let cursor = try Row.fetchCursor(db, sql: """
            SELECT textHash, htmlHash, rtfHash FROM clip_revisions WHERE \(whereSQL)
            """, arguments: arguments)
        while let row = try cursor.next() {
            hashes.formUnion(Self.blobHashes(in: row))
        }
        return hashes
    }

    /// The revision header values of a `clips` row, worked out from its
    /// revision rows. The columns are qualified with `r` so it is plain they
    /// are the revision's: `clips` has an `isEncrypted` column of its own.
    static let revisionCountSubquerySQL = "(SELECT COUNT(*) FROM clip_revisions r WHERE r.clipId = clips.id)"
    static let hasSensitiveRevisionsSubquerySQL = """
        EXISTS (SELECT 1 FROM clip_revisions r
                WHERE r.clipId = clips.id AND (r.isSensitive != 0 OR r.isEncrypted != 0))
        """

    /// Selects the revisions that hold sensitive content, for a query on
    /// `clip_revisions` alone.
    static let sensitiveRevisionPredicateSQL = "(isSensitive != 0 OR isEncrypted != 0)"

    private static let unreferencedBlobPredicate = """
        NOT EXISTS (SELECT 1 FROM clip_revisions r WHERE r.textHash = clip_revision_blobs.hash)
        AND NOT EXISTS (SELECT 1 FROM clip_revisions r WHERE r.htmlHash = clip_revision_blobs.hash)
        AND NOT EXISTS (SELECT 1 FROM clip_revisions r WHERE r.rtfHash = clip_revision_blobs.hash)
        """

    /// Deletes the blobs no revision refers to: those among `candidateHashes`,
    /// or every one when it is nil. Returns how many were deleted, and has the
    /// freed pages released once the outermost write commits.
    @discardableResult
    func garbageCollectRevisionBlobs(in db: Database, candidateHashes: Set<String>?) throws -> Int {
        var deleted = 0
        if let candidateHashes {
            try Self.forEachInClauseBatch(Array(candidateHashes)) { placeholders, arguments in
                try db.execute(sql: """
                    DELETE FROM clip_revision_blobs
                    WHERE hash IN (\(placeholders)) AND \(Self.unreferencedBlobPredicate)
                    """, arguments: arguments)
                deleted += db.changesCount
            }
        } else {
            try db.execute(sql: "DELETE FROM clip_revision_blobs WHERE \(Self.unreferencedBlobPredicate)")
            deleted = db.changesCount
        }
        if deleted > 0 {
            markNeedsFreePageRelease()
        }
        return deleted
    }

    /// Deletes every revision blob, for when no revision is left to refer to one.
    func deleteAllRevisionBlobs(in db: Database) throws {
        try db.execute(sql: "DELETE FROM clip_revision_blobs")
        if db.changesCount > 0 {
            markNeedsFreePageRelease()
        }
    }

    /// Deletes the blobs no revision refers to and brings the revision header
    /// values of every item in line with its revision rows, after an
    /// interrupted write or a store edited elsewhere. A build that does not
    /// know about revisions can mark an item sensitive without sealing its
    /// revisions or giving it a confidential-content key, so those are made
    /// good here too. Run each time the store is opened, once its key is known.
    func sweepOrphanedRevisionBlobsAndRecomputeRevisionHeaders(in writer: any DatabaseWriter, keys: ClipBookDerivedKeys) {
        let revisionCountSQL = Self.revisionCountSubquerySQL
        let hasSensitiveSQL = Self.hasSensitiveRevisionsSubquerySQL
        try? writer.unsafeReentrantWrite { db in
            try db.inTransaction(.immediate) {
                try self.garbageCollectRevisionBlobs(in: db, candidateHashes: nil)
                try db.execute(sql: """
                    UPDATE clips
                    SET revisionCount = \(revisionCountSQL),
                        hasSensitiveRevisions = \(hasSensitiveSQL)
                    WHERE revisionCount != \(revisionCountSQL)
                       OR hasSensitiveRevisions != \(hasSensitiveSQL)
                    """)
                return .commit
            }
        }
        sealRevisionsOfSensitiveClips(in: writer, keys: keys)
    }

    /// Seals the revisions held in the clear of every item marked sensitive,
    /// and marks as sensitive those that are sealed without saying so, one item
    /// at a time so an item that cannot be sealed does not hold up the rest.
    /// Each sensitive item that has none is given its confidential-content key.
    private func sealRevisionsOfSensitiveClips(in writer: any DatabaseWriter, keys: ClipBookDerivedKeys) {
        let idStrings = (try? writer.unsafeReentrantRead { db in
            try String.fetchAll(db, sql: """
                SELECT c.id FROM clips c
                WHERE c.sensitivity = ?
                  AND EXISTS (
                      SELECT 1 FROM clip_revisions r
                      WHERE r.clipId = c.id
                        AND (r.isEncrypted = 0 OR r.sensitivity IS NULL OR r.sensitivity != ?)
                  )
                """, arguments: [ItemSensitivity.sensitive.rawValue, ItemSensitivity.sensitive.rawValue])
        }) ?? []
        for idString in idStrings {
            guard let clipID = UUID(uuidString: idString) else {
                continue
            }
            try? writer.unsafeReentrantWrite { db in
                try db.inTransaction(.immediate) {
                    try self.markRevisionsSensitiveInTransaction(in: db, clipID: clipID, keys: keys)
                    return .commit
                }
            }
        }
        try? writer.unsafeReentrantWrite { db in
            try db.inTransaction(.immediate) {
                try self.populateMissingConfidentialContentKeys(in: db, keys: keys)
                return .commit
            }
        }
    }

    /// Deletes the revisions a clip held before it went to the Trash, once a
    /// new capture of its content brings it back, and clears the values the
    /// revisions left on the row so the clip starts as an unmodified capture.
    func resetRevisionStateOfRevivedClip(
        in db: Database,
        item: ClipboardItem,
        keys: ClipBookDerivedKeys
    ) throws -> ClipboardItem {
        let idString = item.id.uuidString
        let candidateHashes = try collectRevisionBlobHashes(in: db, clipIDStrings: [idString])
        try db.execute(sql: "DELETE FROM clip_revisions WHERE clipId = ?", arguments: [idString])
        let deletedRevisions = db.changesCount
        try garbageCollectRevisionBlobs(in: db, candidateHashes: candidateHashes)
        try db.execute(sql: """
            UPDATE clips
            SET modifiedAt = NULL, revisionCount = 0, hasSensitiveRevisions = 0,
                lastAction = NULL, lastTransformRawValue = NULL, confidentialContentKey = ?
            WHERE id = ?
            """, arguments: [Self.confidentialContentKeyForInsert(of: item, keys: keys), idString])
        if deletedRevisions > 0 {
            markNeedsFreePageRelease()
        }
        var reset = item
        reset.setRevisionMetadata(modifiedAt: nil, revisionCount: 0, hasSensitiveRevisions: false)
        return reset
    }

    // MARK: - Revision reads

    /// The revisions of the clip, the latest first, from the revision rows
    /// alone. A sensitive revision comes back without its title and preview,
    /// which are not opened here, and is marked sensitive whatever its row says.
    func fetchRevisions(for clipID: UUID) throws -> [ClipboardRevisionSummary] {
        try withRead { db, keys in
            let rows = try Row.fetchAll(db, sql: """
                SELECT sequence, action, transformRawValue, createdAt, kind, title, byteSize, preview,
                       isSensitive, sensitivity, isEncrypted, expiresAt, confidentialContentKey
                FROM clip_revisions
                WHERE clipId = ?
                ORDER BY sequence DESC
                """, arguments: [clipID.uuidString])
            return rows.map { row in
                let isSealed = ((row["isEncrypted"] as Int?) ?? 0) != 0
                let isSensitive = isSealed || ((row["isSensitive"] as Int?) ?? 0) != 0
                var title: String?
                var preview: String?
                if !isSensitive {
                    title = (try? Self.decodeStringColumn(
                        from: row,
                        column: .clipRevision(.title),
                        clipID: clipID,
                        isEncrypted: false,
                        keys: keys
                    )) ?? nil
                    preview = (try? Self.decodeStringColumn(
                        from: row,
                        column: .clipRevision(.preview),
                        clipID: clipID,
                        isEncrypted: false,
                        keys: keys
                    )) ?? nil
                }
                return ClipboardRevisionSummary(
                    sequence: (row["sequence"] as Int?) ?? 0,
                    action: (row["action"] as String?).flatMap(ClipboardModificationAction.init(rawValue:)),
                    transformRawValue: row["transformRawValue"],
                    createdAt: Date(timeIntervalSince1970: (row["createdAt"] as Double?) ?? 0),
                    kind: (row["kind"] as String?).flatMap(ClipboardKind.init(rawValue:)) ?? .text,
                    title: title,
                    byteSize: (row["byteSize"] as Int?) ?? 0,
                    preview: preview,
                    isSensitive: isSensitive,
                    sensitivity: (row["sensitivity"] as String?).flatMap(ItemSensitivity.init(rawValue:)),
                    expiresAt: (row["expiresAt"] as Double?).map(Date.init(timeIntervalSince1970:)),
                    confidentialContentKey: row["confidentialContentKey"]
                )
            }
        }
    }

    /// The header of the item in the history, read from its row. It is nil
    /// when there is no such item or it is in the Trash.
    func fetchActiveItemHeader(id clipID: UUID) throws -> ClipboardItem? {
        try withRead { db, keys in
            try self.fetchItemHeaders(in: db, ids: [clipID], keys: keys).first { $0.deletedAt == nil }
        }
    }

    // MARK: - Query plans

    /// The lines of SQLite's plan for the statement, for tests that check which
    /// tables and indexes a read touches.
    func explainQueryPlan(_ sql: String, arguments: StatementArguments = StatementArguments()) throws -> [String] {
        try withRead { db, _ in
            try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(sql)", arguments: arguments).map { row in
                (row["detail"] as String?) ?? ""
            }
        }
    }
}
