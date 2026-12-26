import Foundation
import GRDB

/// Records, reads and restores the revisions of an item. Every method that
/// changes an item and its revisions does so in one transaction, and works from
/// the item's rows rather than from what the caller holds.
nonisolated extension GRDBHistoryStore {
    nonisolated struct StoredRevisionHeaderValues {
        var lastAction: ClipboardModificationAction?
        var lastTransformRawValue: String?
        var confidentialContentKey: Data?
    }

    private nonisolated struct RevisionRestorePlan {
        var restoresBodyAndFormatting: Bool
        var target: ClipboardRevisionSnapshot?
        var linkPreviewDetails: LinkPreviewDetails?
        var targetCopyMetadata: ClipboardRevisionCopyMetadata?
        var modifiedAt: Date?
        var lastAction: ClipboardModificationAction?
        var lastTransformRawValue: String?
        var insertingRevisions: [(snapshot: ClipboardRevisionSnapshot, payload: EncodedRevisionPayload)]
        var deletingSequences: [Int]
    }

    static let revisionPreviewScalarLimit = 120

    static let revisionRowColumns = """
        sequence, action, transformRawValue, createdAt, kind, title, byteSize, preview, \
        isSensitive, sensitivity, isEncrypted, integrity, expiresAt, confidentialContentKey, \
        textHash, htmlHash, rtfHash
        """

    // MARK: - Snapshots of an item

    /// The first characters of the text, at most `revisionPreviewScalarLimit`
    /// scalars, cut between characters so a character is never split.
    static func revisionPreview(of text: String?) -> String? {
        guard let text else {
            return nil
        }
        var preview = ""
        var scalarCount = 0
        for character in text {
            let characterScalarCount = character.unicodeScalars.count
            if scalarCount + characterScalarCount > revisionPreviewScalarLimit {
                break
            }
            preview.append(character)
            scalarCount += characterScalarCount
        }
        return preview.isEmpty ? nil : preview
    }

    /// Whether a revision of the item holds sensitive content, and so is kept
    /// sealed: the user said so, or the item looks like it holds a secret and
    /// the user did not say it does not.
    static func revisionHoldsSensitiveContent(_ item: ClipboardItem) -> Bool {
        switch item.sensitivity {
        case .sensitive:
            return true
        case .notSensitive:
            return false
        case .none:
            return SensitiveContent.detectsBodySecretAtRest(
                kind: item.kind,
                text: item.text,
                qrCodeText: nil,
                html: item.html,
                rtfData: item.rtfData
            ) || SensitiveContent.detectsAnySecretAtRest(in: item)
        }
    }

    /// The state the item is in, as a revision. An image or a file keeps no
    /// text or formatting, since what it holds is text read from the picture,
    /// which is read in again whenever it is wanted.
    static func makeRevisionSnapshot(
        of item: ClipboardItem,
        sequence: Int,
        action: ClipboardModificationAction?,
        transformRawValue: String?,
        createdAt: Date,
        confidentialContentKey: Data?
    ) -> ClipboardRevisionSnapshot {
        let holdsBody = item.kind.keepsBodyInRevision
        return ClipboardRevisionSnapshot(
            summary: ClipboardRevisionSummary(
                sequence: sequence,
                action: action,
                transformRawValue: transformRawValue,
                createdAt: createdAt,
                kind: item.kind,
                title: item.title,
                byteSize: item.byteSize,
                preview: holdsBody ? revisionPreview(of: item.text) : nil,
                isSensitive: revisionHoldsSensitiveContent(item),
                sensitivity: item.sensitivity,
                expiresAt: item.isKeptByUser ? nil : item.expiresAt,
                confidentialContentKey: confidentialContentKey
            ),
            text: holdsBody ? item.text : nil,
            html: holdsBody ? item.html : nil,
            rtfData: holdsBody ? item.rtfData : nil
        )
    }

    // MARK: - Column reads

    private static func integerColumn(_ row: Row, _ name: String) throws -> Int {
        guard let value = Int.fromDatabaseValue(row[name] as DatabaseValue) else {
            throw HistoryStoreError.authenticationFailed
        }
        return value
    }

    private static func requiredDoubleColumn(_ row: Row, _ name: String) throws -> Double {
        guard let value = Double.fromDatabaseValue(row[name] as DatabaseValue) else {
            throw HistoryStoreError.authenticationFailed
        }
        return value
    }

    private static func optionalDoubleColumn(_ row: Row, _ name: String) throws -> Double? {
        let value: DatabaseValue = row[name]
        if value.isNull {
            return nil
        }
        guard let double = Double.fromDatabaseValue(value) else {
            throw HistoryStoreError.authenticationFailed
        }
        return double
    }

    private static func optionalTextColumn(_ row: Row, _ name: String) throws -> String? {
        let value: DatabaseValue = row[name]
        if value.isNull {
            return nil
        }
        guard case .string(let string) = value.storage else {
            throw HistoryStoreError.authenticationFailed
        }
        return string
    }

    private static func optionalBlobColumn(_ row: Row, _ name: String) throws -> Data? {
        let value: DatabaseValue = row[name]
        switch value.storage {
        case .null:
            return nil
        case .blob(let data):
            return data
        default:
            throw HistoryStoreError.authenticationFailed
        }
    }

    static func blobHashes(in row: Row) -> Set<String> {
        var hashes: Set<String> = []
        for column in ["textHash", "htmlHash", "rtfHash"] {
            if case .string(let hash) = (row[column] as DatabaseValue).storage {
                hashes.insert(hash)
            }
        }
        return hashes
    }

    // MARK: - Header values

    static func storedRevisionHeaderValues(in db: Database, idString: String) throws -> StoredRevisionHeaderValues {
        let stmt = try db.cachedStatement(sql: """
            SELECT lastAction, lastTransformRawValue, confidentialContentKey
            FROM clips WHERE id = ? LIMIT 1
            """)
        guard let row = try Row.fetchOne(stmt, arguments: [idString]) else {
            return StoredRevisionHeaderValues()
        }
        return StoredRevisionHeaderValues(
            lastAction: try optionalTextColumn(row, "lastAction").flatMap(ClipboardModificationAction.init(rawValue:)),
            lastTransformRawValue: try optionalTextColumn(row, "lastTransformRawValue"),
            confidentialContentKey: try optionalBlobColumn(row, "confidentialContentKey")
        )
    }

    /// How many revisions the item has and the highest sequence among them, or
    /// -1 when it has none.
    static func revisionSequenceBounds(
        in db: Database,
        idString: String
    ) throws -> (count: Int, maxSequence: Int) {
        let row = try Row.fetchOne(db, sql: """
            SELECT COUNT(*) AS count, COALESCE(MAX(sequence), -1) AS maxSequence
            FROM clip_revisions WHERE clipId = ?
            """, arguments: [idString])
        return ((row?["count"] as Int?) ?? 0, (row?["maxSequence"] as Int?) ?? -1)
    }

    /// The values the item's header keeps for its revisions, worked out from
    /// the revision rows.
    static func recomputedRevisionSummary(
        in db: Database,
        idString: String
    ) throws -> (count: Int, hasSensitiveRevisions: Bool) {
        let row = try Row.fetchOne(db, sql: """
            SELECT COUNT(*) AS count,
                   COALESCE(MAX(CASE WHEN isSensitive != 0 OR isEncrypted != 0 THEN 1 ELSE 0 END), 0) AS sensitive
            FROM clip_revisions WHERE clipId = ?
            """, arguments: [idString])
        return ((row?["count"] as Int?) ?? 0, ((row?["sensitive"] as Int?) ?? 0) != 0)
    }

    /// Writes the values a write of the item itself leaves alone. Run after the
    /// item is written, since writing it reads these back from the row.
    static func writeRevisionHeaderColumns(
        in db: Database,
        idString: String,
        modifiedAt: Date?,
        revisionCount: Int,
        hasSensitiveRevisions: Bool,
        lastAction: ClipboardModificationAction?,
        lastTransformRawValue: String?,
        confidentialContentKey: Data?
    ) throws {
        let stmt = try db.cachedStatement(sql: """
            UPDATE clips
            SET modifiedAt = ?, revisionCount = ?, hasSensitiveRevisions = ?,
                lastAction = ?, lastTransformRawValue = ?, confidentialContentKey = ?
            WHERE id = ?
            """)
        try stmt.execute(arguments: [
            modifiedAt?.timeIntervalSince1970,
            revisionCount,
            hasSensitiveRevisions ? 1 : 0,
            lastAction?.rawValue,
            lastTransformRawValue,
            confidentialContentKey,
            idString,
        ])
    }

    /// Writes the item, then brings its revision header values in line with
    /// the revision rows as they are now. Returns the item as saved.
    private func persistWithRevisionHeader(
        in db: Database,
        keys: ClipBookDerivedKeys,
        item: ClipboardItem,
        idString: String,
        convertingExternalAssets: Bool,
        modifiedAt: Date?,
        lastAction: ClipboardModificationAction?,
        lastTransformRawValue: String?,
        confidentialContentKey: Data?
    ) throws -> ClipboardItem {
        var saved = try persistUpsert(
            in: db,
            item: item,
            keys: keys,
            assetMode: convertingExternalAssets ? .reconcileManagedAssets : .nonDestructiveEncryptedStaging
        )
        let summary = try Self.recomputedRevisionSummary(in: db, idString: idString)
        saved.setRevisionMetadata(
            modifiedAt: modifiedAt,
            revisionCount: summary.count,
            hasSensitiveRevisions: summary.hasSensitiveRevisions
        )
        try Self.writeRevisionHeaderColumns(
            in: db,
            idString: idString,
            modifiedAt: saved.modifiedAt,
            revisionCount: summary.count,
            hasSensitiveRevisions: summary.hasSensitiveRevisions,
            lastAction: lastAction,
            lastTransformRawValue: lastTransformRawValue,
            confidentialContentKey: confidentialContentKey
        )
        return saved
    }

    // MARK: - Revision blobs

    /// The row of a blob as it is stored: its bytes, how they are compressed and
    /// how long they are once they are not. A blob that is missing, or that
    /// disagrees with the identifier about being sealed, is an authentication
    /// failure.
    private func storedRevisionBlob(
        in db: Database,
        hash: String,
        sealed: Bool
    ) throws -> (storedBytes: Data, compression: RevisionBlobCompression, rawByteLength: Int) {
        guard HistoryCrypto.isValidRevisionBlobHash(hash, encrypted: sealed) else {
            throw HistoryStoreError.authenticationFailed
        }
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT compression, isEncrypted, rawByteLength, bytes FROM clip_revision_blobs WHERE hash = ?",
            arguments: [hash]
        ) else {
            throw HistoryStoreError.authenticationFailed
        }
        guard let storedBytes = try Self.optionalBlobColumn(row, "bytes"),
              let compression = RevisionBlobCompression(rawValue: try Self.integerColumn(row, "compression")),
              try Self.integerColumn(row, "isEncrypted") == (sealed ? 1 : 0) else {
            throw HistoryStoreError.authenticationFailed
        }
        return (storedBytes, compression, try Self.integerColumn(row, "rawByteLength"))
    }

    /// The bytes a blob holds, opened, decompressed and checked against its
    /// identifier. Every way the blob can disagree with its row or its
    /// identifier is an authentication failure.
    func loadRevisionBlobPlaintext(
        in db: Database,
        hash: String,
        sealed: Bool,
        keys: ClipBookDerivedKeys
    ) throws -> Data {
        let (storedBytes, compression, rawByteLength) = try storedRevisionBlob(in: db, hash: hash, sealed: sealed)

        let compressed: Data
        if sealed {
            compressed = try HistoryCrypto.openRevisionBlob(storedBytes, hash: hash, keys: keys)
        } else {
            compressed = storedBytes
        }
        let plaintext: Data
        do {
            plaintext = try RevisionBlobCodec.decode(
                bytes: compressed,
                compression: compression,
                expectedRawByteLength: rawByteLength,
                expectedSHA256Hex: sealed ? nil : String(hash.dropFirst(2))
            )
        } catch is RevisionBlobCodecError {
            throw HistoryStoreError.authenticationFailed
        }
        if sealed {
            guard try HistoryCrypto.revisionBlobHash(forPlaintext: plaintext, encrypted: true, keys: keys) == hash else {
                throw HistoryStoreError.authenticationFailed
            }
        }
        return plaintext
    }

    /// Stores the bytes as a blob named by their digest and returns the name.
    /// A blob of that name that is there already is kept only if it holds the
    /// same bytes; one that does not, which a damaged or altered store can
    /// hold, is replaced. A sealed blob of a merged item is stored without
    /// compression, so its size does not tell how well the merged content
    /// compresses.
    private func storeRevisionBlob(
        in db: Database,
        plaintext: Data,
        precompressed: EncodedRevisionPayload.Slot?,
        sealed: Bool,
        keepsUncompressed: Bool,
        keys: ClipBookDerivedKeys
    ) throws -> String {
        let hash = try HistoryCrypto.revisionBlobHash(forPlaintext: plaintext, encrypted: sealed, keys: keys)
        if let existing = try? loadRevisionBlobPlaintext(in: db, hash: hash, sealed: sealed, keys: keys),
           existing == plaintext {
            return hash
        }

        let compression: RevisionBlobCompression
        let bytes: Data
        if sealed && keepsUncompressed {
            guard plaintext.count <= RevisionBlobCodec.defaultMaxOutputBytes else {
                throw RevisionBlobCodecError.outputLimitExceeded
            }
            compression = .raw
            bytes = plaintext
        } else if let precompressed, precompressed.rawByteLength == plaintext.count {
            compression = precompressed.compression
            bytes = precompressed.bytes
        } else {
            let encoded = try RevisionBlobCodec.encodeBody(plaintext)
            compression = encoded.compression
            bytes = encoded.bytes
        }

        let storedBytes: Data
        if sealed {
            storedBytes = try HistoryCrypto.sealRevisionBlob(bytes, hash: hash, keys: keys)
        } else {
            storedBytes = bytes
        }
        try db.execute(sql: """
            INSERT INTO clip_revision_blobs (hash, compression, isEncrypted, rawByteLength, bytes)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(hash) DO UPDATE SET
                compression = excluded.compression,
                isEncrypted = excluded.isEncrypted,
                rawByteLength = excluded.rawByteLength,
                bytes = excluded.bytes
            """, arguments: [
            hash,
            compression.rawValue,
            sealed ? 1 : 0,
            plaintext.count,
            storedBytes,
        ])
        return hash
    }

    // MARK: - Revision rows

    /// Writes one revision row and the blobs it refers to. A sensitive revision
    /// has its title, preview and integrity sealed, and its blobs sealed under
    /// keyed names; any other revision is stored in the clear. `payload`, when
    /// given, holds the same bytes already compressed.
    func insertRevisionRow(
        in db: Database,
        clipID: UUID,
        snapshot: ClipboardRevisionSnapshot,
        payload: EncodedRevisionPayload? = nil,
        keys: ClipBookDerivedKeys
    ) throws {
        let summary = snapshot.summary
        let sealed = summary.isSensitive
        let holdsBody = summary.kind.keepsBodyInRevision
        let keepsUncompressed = summary.action == .copyAndMerge

        func store(_ plaintext: Data?, _ slot: EncodedRevisionPayload.Slot?) throws -> String? {
            guard holdsBody, let plaintext else {
                return nil
            }
            return try storeRevisionBlob(
                in: db,
                plaintext: plaintext,
                precompressed: slot,
                sealed: sealed,
                keepsUncompressed: keepsUncompressed,
                keys: keys
            )
        }
        let textHash = try store(snapshot.text.map { Data($0.utf8) }, payload?.text)
        let htmlHash = try store(snapshot.html.map { Data($0.utf8) }, payload?.html)
        let rtfHash = try store(snapshot.rtfData, payload?.rtfData)

        let integrity: Data?
        if sealed {
            let integrityColumn = SealedColumn.clipRevision(.integrity)
            integrity = try HistoryCrypto.sealColumn(
                HistoryCrypto.revisionRowIntegrityPlaintext(
                    kind: summary.kind.rawValue,
                    sensitivity: summary.sensitivity?.rawValue,
                    textHash: textHash,
                    htmlHash: htmlHash,
                    rtfHash: rtfHash
                ),
                table: integrityColumn.aadTable,
                column: integrityColumn.aadColumn,
                clipID: clipID,
                keys: keys
            )
        } else {
            integrity = nil
        }

        try db.execute(sql: """
            INSERT INTO clip_revisions (
                clipId, sequence, action, transformRawValue, createdAt, kind, title, byteSize, preview,
                isSensitive, sensitivity, isEncrypted, integrity, expiresAt, confidentialContentKey,
                textHash, htmlHash, rtfHash
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [
            clipID.uuidString,
            summary.sequence,
            summary.action?.rawValue,
            summary.transformRawValue,
            summary.createdAt.timeIntervalSince1970,
            summary.kind.rawValue,
            try Self.encodeStringColumn(
                summary.title,
                column: .clipRevision(.title),
                clipID: clipID,
                isEncrypted: sealed,
                keys: keys
            ),
            summary.byteSize,
            try Self.encodeStringColumn(
                summary.preview,
                column: .clipRevision(.preview),
                clipID: clipID,
                isEncrypted: sealed,
                keys: keys
            ),
            sealed ? 1 : 0,
            summary.sensitivity?.rawValue,
            sealed ? 1 : 0,
            integrity,
            summary.expiresAt?.timeIntervalSince1970,
            summary.confidentialContentKey,
            textHash,
            htmlHash,
            rtfHash,
        ])
    }

    /// A revision row read without its body: the summary, whether the row is
    /// sealed, and the names of the blobs that hold the body.
    private nonisolated struct DecodedRevisionRow {
        var summary: ClipboardRevisionSummary
        var sealed: Bool
        var textHash: String?
        var htmlHash: String?
        var rtfHash: String?
    }

    /// Reads a revision row with its body. A row is either not sensitive, not
    /// sealed and without integrity, or sensitive, sealed and with it; any
    /// other combination, a sealed row whose integrity does not match its
    /// columns, and a blob that is missing or does not match its name are
    /// authentication failures.
    func hydrateRevisionRow(
        _ row: Row,
        clipID: UUID,
        in db: Database,
        keys: ClipBookDerivedKeys
    ) throws -> ClipboardRevisionSnapshot {
        try hydrateBody(of: try decodeRevisionRow(row, clipID: clipID, keys: keys), in: db, keys: keys)
    }

    private func hydrateBody(
        of decoded: DecodedRevisionRow,
        in db: Database,
        keys: ClipBookDerivedKeys
    ) throws -> ClipboardRevisionSnapshot {
        func body(_ hash: String?) throws -> Data? {
            guard let hash else {
                return nil
            }
            return try loadRevisionBlobPlaintext(in: db, hash: hash, sealed: decoded.sealed, keys: keys)
        }
        func bodyString(_ hash: String?) throws -> String? {
            guard let data = try body(hash) else {
                return nil
            }
            return try Self.decodeUTF8String(data)
        }

        return ClipboardRevisionSnapshot(
            summary: decoded.summary,
            text: try bodyString(decoded.textHash),
            html: try bodyString(decoded.htmlHash),
            rtfData: try body(decoded.rtfHash)
        )
    }

    private func decodeRevisionRow(
        _ row: Row,
        clipID: UUID,
        keys: ClipBookDerivedKeys
    ) throws -> DecodedRevisionRow {
        let sensitiveFlag = try Self.integerColumn(row, "isSensitive")
        let sealedFlag = try Self.integerColumn(row, "isEncrypted")
        let integrity = try Self.optionalBlobColumn(row, "integrity")
        let sealed: Bool
        if sensitiveFlag == 0 && sealedFlag == 0 && integrity == nil {
            sealed = false
        } else if sensitiveFlag == 1 && sealedFlag == 1 && integrity != nil {
            sealed = true
        } else {
            throw HistoryStoreError.authenticationFailed
        }

        guard let kindRawValue = try Self.optionalTextColumn(row, "kind"),
              let kind = ClipboardKind(rawValue: kindRawValue) else {
            throw HistoryStoreError.authenticationFailed
        }
        let sensitivityRawValue = try Self.optionalTextColumn(row, "sensitivity")
        let sensitivity: ItemSensitivity?
        if let sensitivityRawValue {
            guard let parsed = ItemSensitivity(rawValue: sensitivityRawValue) else {
                throw HistoryStoreError.authenticationFailed
            }
            sensitivity = parsed
        } else {
            sensitivity = nil
        }
        let textHash = try Self.optionalTextColumn(row, "textHash")
        let htmlHash = try Self.optionalTextColumn(row, "htmlHash")
        let rtfHash = try Self.optionalTextColumn(row, "rtfHash")

        if sealed, let integrity {
            let integrityColumn = SealedColumn.clipRevision(.integrity)
            let opened = try HistoryCrypto.openColumn(
                integrity,
                table: integrityColumn.aadTable,
                column: integrityColumn.aadColumn,
                clipID: clipID,
                keys: keys
            )
            let expected = HistoryCrypto.revisionRowIntegrityPlaintext(
                kind: kindRawValue,
                sensitivity: sensitivityRawValue,
                textHash: textHash,
                htmlHash: htmlHash,
                rtfHash: rtfHash
            )
            guard opened == expected else {
                throw HistoryStoreError.authenticationFailed
            }
        }

        let title = try Self.decodeStringColumn(
            from: row,
            column: .clipRevision(.title),
            clipID: clipID,
            isEncrypted: sealed,
            keys: keys
        )
        let preview = try Self.decodeStringColumn(
            from: row,
            column: .clipRevision(.preview),
            clipID: clipID,
            isEncrypted: sealed,
            keys: keys
        )

        return DecodedRevisionRow(
            summary: ClipboardRevisionSummary(
                sequence: try Self.integerColumn(row, "sequence"),
                action: try Self.optionalTextColumn(row, "action").flatMap(ClipboardModificationAction.init(rawValue:)),
                transformRawValue: try Self.optionalTextColumn(row, "transformRawValue"),
                createdAt: Date(timeIntervalSince1970: try Self.requiredDoubleColumn(row, "createdAt")),
                kind: kind,
                title: title,
                byteSize: try Self.integerColumn(row, "byteSize"),
                preview: preview,
                isSensitive: sealed,
                sensitivity: sensitivity,
                expiresAt: try Self.optionalDoubleColumn(row, "expiresAt").map(Date.init(timeIntervalSince1970:)),
                confidentialContentKey: try Self.optionalBlobColumn(row, "confidentialContentKey")
            ),
            sealed: sealed,
            textHash: textHash,
            htmlHash: htmlHash,
            rtfHash: rtfHash
        )
    }

    /// A blob of a revision held in the clear, as it is stored, so it can be
    /// held in memory without being compressed again. The blob is decoded
    /// to check its length and its digest against its name, so a damaged one
    /// is an authentication failure and is not kept.
    private func storedRevisionSlot(in db: Database, hash: String) throws -> EncodedRevisionPayload.Slot {
        let blob = try storedRevisionBlob(in: db, hash: hash, sealed: false)
        do {
            _ = try RevisionBlobCodec.decode(
                bytes: blob.storedBytes,
                compression: blob.compression,
                expectedRawByteLength: blob.rawByteLength,
                expectedSHA256Hex: String(hash.dropFirst(2))
            )
        } catch is RevisionBlobCodecError {
            throw HistoryStoreError.authenticationFailed
        }
        return EncodedRevisionPayload.Slot(
            compression: blob.compression,
            bytes: blob.storedBytes,
            rawByteLength: blob.rawByteLength
        )
    }

    /// The revision of the row with its body held compressed. A revision held
    /// in the clear keeps the compression its blobs are stored with; a sealed
    /// one is opened first.
    private func encodedRevisionSnapshot(
        of row: Row,
        clipID: UUID,
        in db: Database,
        keys: ClipBookDerivedKeys
    ) throws -> EncodedRevisionSnapshot {
        let decoded = try decodeRevisionRow(row, clipID: clipID, keys: keys)
        guard !decoded.sealed else {
            return try EncodedRevisionSnapshot.encode(try hydrateBody(of: decoded, in: db, keys: keys))
        }
        return EncodedRevisionSnapshot(
            summary: decoded.summary,
            payload: EncodedRevisionPayload(
                text: try decoded.textHash.map { try storedRevisionSlot(in: db, hash: $0) },
                html: try decoded.htmlHash.map { try storedRevisionSlot(in: db, hash: $0) },
                rtfData: try decoded.rtfHash.map { try storedRevisionSlot(in: db, hash: $0) }
            )
        )
    }

    /// Every revision of the clip that can be read, with its body, the original
    /// first. A revision that fails authentication is left out, so one damaged
    /// revision does not stand in the way of exporting the rest; its body is
    /// never returned. Any other error is thrown.
    func hydrateRevisionSnapshots(
        in db: Database,
        clipID: UUID,
        keys: ClipBookDerivedKeys
    ) throws -> [ClipboardRevisionSnapshot] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT \(Self.revisionRowColumns) FROM clip_revisions
            WHERE clipId = ? ORDER BY sequence ASC
            """, arguments: [clipID.uuidString])
        var snapshots: [ClipboardRevisionSnapshot] = []
        for row in rows {
            do {
                snapshots.append(try hydrateRevisionRow(row, clipID: clipID, in: db, keys: keys))
            } catch HistoryStoreError.authenticationFailed {
                continue
            }
        }
        return snapshots
    }

    /// Deletes the revision at the sequence and returns the names of the blobs
    /// it referred to, which are then up for collection.
    func deleteRevisionRow(in db: Database, clipIDString: String, sequence: Int) throws -> Set<String> {
        let row = try Row.fetchOne(db, sql: """
            SELECT textHash, htmlHash, rtfHash FROM clip_revisions WHERE clipId = ? AND sequence = ?
            """, arguments: [clipIDString, sequence])
        guard let row else {
            return []
        }
        try db.execute(
            sql: "DELETE FROM clip_revisions WHERE clipId = ? AND sequence = ?",
            arguments: [clipIDString, sequence]
        )
        return Self.blobHashes(in: row)
    }

    /// The revisions an eviction deleted: the ones that could be read, the
    /// blobs they referred to, and how many revisions were deleted in all.
    private struct RevisionEviction {
        var snapshots: [EncodedRevisionSnapshot] = []
        var blobHashes: Set<String> = []
        var deletedCount = 0
    }

    /// Deletes the oldest revisions after the original that the limit does not
    /// keep. A revision that cannot be read is deleted all the same and left
    /// out of what is returned, since a damaged revision must not stand in the
    /// way of changing the item.
    private func evictRevisionsBeyondLimit(
        in db: Database,
        clipID: UUID,
        limit: RevisionHistoryLimit,
        keys: ClipBookDerivedKeys
    ) throws -> RevisionEviction {
        let idString = clipID.uuidString
        let sequences = try Int.fetchAll(db, sql: """
            SELECT sequence FROM clip_revisions WHERE clipId = ? AND sequence > 0 ORDER BY sequence ASC
            """, arguments: [idString])
        let excess = sequences.count - limit.retainedIntermediateCount(from: sequences.count)
        guard excess > 0 else {
            return RevisionEviction()
        }

        var eviction = RevisionEviction()
        for sequence in sequences.prefix(excess) {
            if let row = try Row.fetchOne(db, sql: """
                SELECT \(Self.revisionRowColumns) FROM clip_revisions WHERE clipId = ? AND sequence = ?
                """, arguments: [idString, sequence]) {
                if let encoded = try? encodedRevisionSnapshot(of: row, clipID: clipID, in: db, keys: keys) {
                    eviction.snapshots.append(encoded)
                }
            }
            eviction.blobHashes.formUnion(try deleteRevisionRow(in: db, clipIDString: idString, sequence: sequence))
        }
        eviction.deletedCount = excess
        return eviction
    }

    // MARK: - Tracked mutation

    private static func hasSameTrackedContent(_ lhs: ClipboardItem, _ rhs: ClipboardItem) -> Bool {
        lhs.title == rhs.title
            && lhs.kind == rhs.kind
            && lhs.text == rhs.text
            && lhs.hasFormatting == rhs.hasFormatting
            && lhs.htmlDigest == rhs.htmlDigest
            && lhs.html == rhs.html
            && lhs.rtfData == rhs.rtfData
    }

    private static func hasSameBody(_ lhs: ClipboardItem, _ rhs: ClipboardItem) -> Bool {
        lhs.kind == rhs.kind
            && lhs.text == rhs.text
            && lhs.html == rhs.html
            && lhs.rtfData == rhs.rtfData
    }

    /// Changes the item with `mutate`, records the state it had under the
    /// limit, and writes both in one transaction. `mutate` runs inside it.
    ///
    /// A change whose body before it is too large to keep as a revision is
    /// still made. It is recorded nowhere, and the outcome says so. One whose
    /// body after it is too large is recorded, and cannot be redone.
    func applyTrackedMutation(
        to clipID: UUID,
        action: ClipboardModificationAction,
        transformRawValue: String?,
        limit: RevisionHistoryLimit,
        modifiedAt: Date,
        convertingExternalAssets: Bool,
        marksConfidentialContent: Bool,
        mutating mutate: (inout ClipboardItem) throws -> Void
    ) throws -> ClipMutationOutcome? {
        try withWrite { db, keys in
            let idString = clipID.uuidString
            guard let loaded = try self.fetchFullItemByID(in: db, id: clipID, keys: keys),
                  loaded.deletedAt == nil else {
                return nil
            }
            let stored = try Self.storedRevisionHeaderValues(in: db, idString: idString)

            var updated = loaded
            try mutate(&updated)
            guard !Self.hasSameTrackedContent(loaded, updated) else {
                return .unchanged(loaded.unloadingContent())
            }

            let bounds = try Self.revisionSequenceBounds(in: db, idString: idString)
            let sequence = bounds.count == 0 ? 0 : bounds.maxSequence + 1
            let previous = Self.makeRevisionSnapshot(
                of: loaded,
                sequence: sequence,
                action: sequence == 0 ? nil : (stored.lastAction ?? .edit),
                transformRawValue: sequence == 0 ? nil : stored.lastTransformRawValue,
                createdAt: sequence == 0
                    ? (loaded.modifiedAt ?? loaded.firstCopiedAt)
                    : (loaded.modifiedAt ?? loaded.copiedAt),
                confidentialContentKey: stored.confidentialContentKey
            )

            let postConfidentialContentKey = Self.postMutationConfidentialContentKey(
                loaded: loaded,
                updated: updated,
                storedKey: stored.confidentialContentKey,
                action: action,
                marksConfidentialContent: marksConfidentialContent,
                keys: keys
            )

            let holdsBody = updated.kind.keepsBodyInRevision
            // The state before is what a revision holds, so it alone decides
            // whether the change is recorded. A state after that is too large
            // to hold leaves the change recorded and not redoable.
            let encoded: (previous: EncodedRevisionSnapshot, post: EncodedRevisionPayload?)?
            do {
                let encodedPrevious = try EncodedRevisionSnapshot.encode(previous)
                // A change that leaves the body as it was, a rename, has the
                // same payload after it as before it.
                let keepsBody = holdsBody && Self.hasSameBody(loaded, updated)
                let encodedPost: EncodedRevisionPayload?
                if keepsBody {
                    encodedPost = encodedPrevious.payload
                } else {
                    do {
                        encodedPost = try EncodedRevisionPayload.encode(
                            text: holdsBody ? updated.text : nil,
                            html: updated.html,
                            rtfData: updated.rtfData
                        )
                    } catch is RevisionBlobCodecError {
                        encodedPost = nil
                    }
                }
                encoded = (previous: encodedPrevious, post: encodedPost)
            } catch is RevisionBlobCodecError {
                encoded = nil
            }

            var recordedSequence: Int?
            var evicted = RevisionEviction()
            if let encoded, limit.isTrackingEnabled {
                if bounds.count == 0 || limit != .originalOnly {
                    try self.insertRevisionRow(
                        in: db,
                        clipID: clipID,
                        snapshot: previous,
                        payload: encoded.previous.payload,
                        keys: keys
                    )
                    recordedSequence = sequence
                }
                evicted = try self.evictRevisionsBeyondLimit(in: db, clipID: clipID, limit: limit, keys: keys)
            }

            let saved = try self.persistWithRevisionHeader(
                in: db,
                keys: keys,
                item: updated,
                idString: idString,
                convertingExternalAssets: convertingExternalAssets,
                modifiedAt: modifiedAt,
                lastAction: action,
                lastTransformRawValue: transformRawValue,
                confidentialContentKey: postConfidentialContentKey
            )

            if evicted.deletedCount > 0 {
                try self.garbageCollectRevisionBlobs(in: db, candidateHashes: evicted.blobHashes)
                self.markNeedsFreePageRelease()
            }
            if previous.summary.isSensitive && !SensitiveContent.shouldEncryptAtRest(updated) {
                self.markNeedsFreePageRelease()
            }

            guard let encoded else {
                return .updatedWithoutRecord(
                    previousItem: loaded.unloadingContent(),
                    item: saved.unloadingContent()
                )
            }
            return .updated(TrackedMutationUpdate(
                previousItem: loaded.unloadingContent(),
                item: saved.unloadingContent(),
                previousAction: stored.lastAction,
                previousTransformRawValue: stored.lastTransformRawValue,
                previousSnapshot: encoded.previous,
                postPayload: encoded.post,
                postConfidentialContentKey: postConfidentialContentKey,
                recordedSequence: recordedSequence,
                evictedRevisions: evicted.snapshots
            ))
        }
    }

    /// The confidential-content key the item has after a change. A key is kept
    /// through a change that replaces the confidential payload, so the item
    /// can tell later whether it still holds that payload, unless the change
    /// brings in a new one: the item is marked as holding it, it was not
    /// sensitive before, it has no key, or a merge left the payload as it was.
    private static func postMutationConfidentialContentKey(
        loaded: ClipboardItem,
        updated: ClipboardItem,
        storedKey: Data?,
        action: ClipboardModificationAction,
        marksConfidentialContent: Bool,
        keys: ClipBookDerivedKeys
    ) -> Data? {
        guard updated.sensitivity == .sensitive else {
            return nil
        }
        guard !marksConfidentialContent,
              loaded.sensitivity == .sensitive,
              let storedKey else {
            return confidentialContentKey(for: updated, keys: keys)
        }
        if action == .copyAndMerge, confidentialContentKey(for: loaded, keys: keys) == storedKey {
            return confidentialContentKey(for: updated, keys: keys)
        }
        return storedKey
    }

    /// A body is stored as a blob of its UTF-8 bytes, or sealed, which makes it
    /// 29 bytes longer. The stored size is compared as it is, so a sealed body
    /// that is within the cap by less than that counts as too large.
    func holdsBodyTooLargeToRecord(for clipID: UUID) throws -> Bool {
        try withRead { db, _ in
            let cap = RevisionBlobCodec.defaultMaxOutputBytes
            return try Bool.fetchOne(db, sql: """
                SELECT EXISTS (
                    SELECT 1 FROM clip_contents
                    WHERE clipId = ? AND (length(text) > ? OR length(html) > ? OR length(rtf) > ?)
                )
                """, arguments: [clipID.uuidString, cap, cap, cap]) ?? false
        }
    }

    // MARK: - Revert and restore

    /// Puts the item back in the state of the revision at `targetSequence` and
    /// deletes that revision and every one after it. The item keeps its place
    /// in the history, its tags and its copy count.
    ///
    /// The revision it goes back to has to be readable. A later one that is not
    /// is deleted all the same and is left out of the revisions returned. When
    /// the body the item has now is too large to keep as a revision, the item
    /// is still reverted, and there is no state to bring it back with, so the
    /// snapshot and the revisions returned are empty.
    func revert(
        clipID: UUID,
        toSequence targetSequence: Int,
        convertingExternalAssets: Bool
    ) throws -> RevisionRevertResult? {
        try withWrite { db, keys in
            let idString = clipID.uuidString
            guard let loaded = try self.fetchFullItemByID(in: db, id: clipID, keys: keys),
                  loaded.deletedAt == nil else {
                return nil
            }
            let rows = try Row.fetchAll(db, sql: """
                SELECT \(Self.revisionRowColumns) FROM clip_revisions
                WHERE clipId = ? AND sequence >= ? ORDER BY sequence ASC
                """, arguments: [idString, targetSequence])
            guard let firstRow = rows.first,
                  try Self.integerColumn(firstRow, "sequence") == targetSequence else {
                return nil
            }
            let target = try self.hydrateRevisionRow(firstRow, clipID: clipID, in: db, keys: keys)
            var popped = [target]
            for row in rows.dropFirst() {
                do {
                    popped.append(try self.hydrateRevisionRow(row, clipID: clipID, in: db, keys: keys))
                } catch HistoryStoreError.authenticationFailed {
                    continue
                }
            }

            let stored = try Self.storedRevisionHeaderValues(in: db, idString: idString)
            let bounds = try Self.revisionSequenceBounds(in: db, idString: idString)
            var preRevertSnapshot: EncodedRevisionSnapshot?
            var poppedSnapshots: [EncodedRevisionSnapshot] = []
            do {
                preRevertSnapshot = try EncodedRevisionSnapshot.encode(
                    Self.makeRevisionSnapshot(
                        of: loaded,
                        sequence: bounds.maxSequence + 1,
                        action: stored.lastAction ?? .edit,
                        transformRawValue: stored.lastTransformRawValue,
                        createdAt: loaded.modifiedAt ?? loaded.copiedAt,
                        confidentialContentKey: stored.confidentialContentKey
                    )
                )
                poppedSnapshots = try popped.map { try EncodedRevisionSnapshot.encode($0) }
            } catch is RevisionBlobCodecError {
                preRevertSnapshot = nil
                poppedSnapshots = []
            }

            let remainingCount = bounds.count - rows.count
            let keepsModification = targetSequence > 0 && remainingCount > 0
            let plan = RevisionRestorePlan(
                restoresBodyAndFormatting: true,
                target: target,
                linkPreviewDetails: nil,
                targetCopyMetadata: nil,
                modifiedAt: keepsModification ? target.summary.createdAt : nil,
                lastAction: keepsModification ? target.summary.action : nil,
                lastTransformRawValue: keepsModification ? target.summary.transformRawValue : nil,
                insertingRevisions: [],
                deletingSequences: try rows.map { try Self.integerColumn($0, "sequence") }
            )
            let restored = try self.restoreRevisionState(
                in: db,
                keys: keys,
                current: loaded,
                currentConfidentialContentKey: stored.confidentialContentKey,
                plan: plan,
                convertingExternalAssets: convertingExternalAssets
            )
            return RevisionRevertResult(
                previousItem: loaded.unloadingContent(),
                item: restored.unloadingContent(),
                preRevertSnapshot: preRevertSnapshot,
                poppedRevisions: poppedSnapshots
            )
        }
    }

    /// Puts the item in the state of an undo or a redo, and replaces the
    /// revisions the request names. Returns nil when the item is not in the
    /// history or is not in the state the request expects. A request that restores the body without saying what to
    /// restore it to is refused.
    func restoreMutationState(
        _ request: ClipboardRevisionRestoreRequest,
        convertingExternalAssets: Bool
    ) throws -> ClipboardItem? {
        try withWrite { db, keys in
            guard let current = try self.fetchFullItemByID(in: db, id: request.clipID, keys: keys),
                  current.deletedAt == nil,
                  request.expectedState.matches(current) else {
                return nil
            }
            let target: ClipboardRevisionSnapshot?
            if request.restoresBodyAndFormatting {
                guard let encodedTarget = request.target else {
                    throw RevisionBlobCodecError.corruptedData
                }
                target = try encodedTarget.decodedSnapshot()
            } else {
                target = nil
            }
            let stored = try Self.storedRevisionHeaderValues(in: db, idString: request.clipID.uuidString)
            let plan = RevisionRestorePlan(
                restoresBodyAndFormatting: request.restoresBodyAndFormatting,
                target: target,
                linkPreviewDetails: request.linkPreviewDetails,
                targetCopyMetadata: request.targetCopyMetadata,
                modifiedAt: request.modifiedAt,
                lastAction: request.lastAction,
                lastTransformRawValue: request.lastTransformRawValue,
                insertingRevisions: try request.insertingRevisions.map {
                    (snapshot: try $0.decodedSnapshot(), payload: $0.payload)
                },
                deletingSequences: request.deletingSequences
            )
            let restored = try self.restoreRevisionState(
                in: db,
                keys: keys,
                current: current,
                currentConfidentialContentKey: stored.confidentialContentKey,
                plan: plan,
                convertingExternalAssets: convertingExternalAssets
            )
            return restored.unloadingContent()
        }
    }

    private static func linkPreviewDetailsWithLiveFiles(_ details: LinkPreviewDetails?) -> LinkPreviewDetails? {
        guard let details else {
            return nil
        }
        for path in [details.imagePath, details.faviconPath].compactMap({ $0 }) {
            if !FileManager.default.fileExists(atPath: path) {
                return nil
            }
        }
        return details
    }

    /// The part revert, undo and redo share: apply the state to the live item,
    /// delete and insert revision rows, write the item, and write the header
    /// values last. What the item has that is not in a revision, its place in
    /// the history, tags, favorite, sources and files, is left as it is, and
    /// so is the text an image or a file holds.
    private func restoreRevisionState(
        in db: Database,
        keys: ClipBookDerivedKeys,
        current: ClipboardItem,
        currentConfidentialContentKey: Data?,
        plan: RevisionRestorePlan,
        convertingExternalAssets: Bool
    ) throws -> ClipboardItem {
        let idString = current.id.uuidString
        var restored = current
        var confidentialContentKey = currentConfidentialContentKey

        if plan.restoresBodyAndFormatting {
            guard let target = plan.target else {
                throw RevisionBlobCodecError.corruptedData
            }
            restored.title = target.summary.title
            if current.kind.keepsBodyInRevision {
                guard target.summary.kind.keepsBodyInRevision else {
                    throw HistoryStoreError.authenticationFailed
                }
                if restored.kind != target.summary.kind {
                    restored.kind = target.summary.kind
                }
                restored.text = target.text
                restored.byteSize = target.summary.byteSize
                restored.setFormatting(html: target.html, rtfData: target.rtfData)
            }
            restored.sensitivity = target.summary.sensitivity
            restored.expiresAt = restored.isKeptByUser ? nil : target.summary.expiresAt
            // A state that holds the body the item holds now does not take back
            // protection the item gained after that state was recorded.
            if Self.hasSameBody(current, restored) {
                if current.sensitivity == .sensitive {
                    restored.sensitivity = .sensitive
                }
                restored.expiresAt = restored.isKeptByUser
                    ? nil
                    : [current.expiresAt, restored.expiresAt].compactMap { $0 }.min()
            }
            if restored.kind != .link || restored.contentKey != current.contentKey {
                restored.linkPreviewDetails = Self.linkPreviewDetailsWithLiveFiles(plan.linkPreviewDetails)
            }
            confidentialContentKey = restored.sensitivity == .sensitive
                ? (target.summary.confidentialContentKey ?? Self.confidentialContentKey(for: restored, keys: keys))
                : nil
        }
        if let copyMetadata = plan.targetCopyMetadata {
            restored.copiedAt = copyMetadata.copiedAt
            restored.copyCount = copyMetadata.copyCount
        }
        restored = restored.rebuildingSearchText(
            tagNames: try fetchOrderedTagNames(in: db, clipIDString: idString)
        )

        var candidateHashes: Set<String> = []
        for sequence in plan.deletingSequences {
            candidateHashes.formUnion(try deleteRevisionRow(in: db, clipIDString: idString, sequence: sequence))
        }
        for entry in plan.insertingRevisions {
            try insertRevisionRow(
                in: db,
                clipID: current.id,
                snapshot: entry.snapshot,
                payload: entry.payload,
                keys: keys
            )
        }

        let saved = try persistWithRevisionHeader(
            in: db,
            keys: keys,
            item: restored,
            idString: idString,
            convertingExternalAssets: convertingExternalAssets,
            modifiedAt: plan.modifiedAt,
            lastAction: plan.lastAction,
            lastTransformRawValue: plan.lastTransformRawValue,
            confidentialContentKey: confidentialContentKey
        )

        if !candidateHashes.isEmpty {
            try garbageCollectRevisionBlobs(in: db, candidateHashes: candidateHashes)
        }
        if !plan.deletingSequences.isEmpty || current.isStoredEncrypted != saved.isStoredEncrypted {
            markNeedsFreePageRelease()
        }
        return saved
    }

    // MARK: - Reads for export

    func fetchExportableItemBundle(
        id clipID: UUID,
        includesRevisions: Bool
    ) throws -> ExportableItemBundle? {
        try withRead { db, keys in
            guard let item = try self.fetchFullItemByID(in: db, id: clipID, keys: keys),
                  item.deletedAt == nil,
                  item.expiresAt == nil else {
                return nil
            }
            guard includesRevisions else {
                return ExportableItemBundle(item: item, revisions: [], lastAction: nil, lastTransformRawValue: nil)
            }
            let revisions = try self.hydrateRevisionSnapshots(in: db, clipID: clipID, keys: keys)
            let stored = try Self.storedRevisionHeaderValues(in: db, idString: clipID.uuidString)
            return ExportableItemBundle(
                item: item,
                revisions: revisions,
                lastAction: stored.lastAction,
                lastTransformRawValue: stored.lastTransformRawValue
            )
        }
    }
}
