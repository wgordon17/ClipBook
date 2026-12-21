import Foundation
import GRDB

nonisolated extension GRDBHistoryStore {
    nonisolated enum AEADTable {
        static let clips = "clips"
        static let clipContents = "clip_contents"
        static let clipRevisions = "clip_revisions"
    }

    /// The columns of `clip_revisions` that are sealed for a sensitive revision.
    /// `clip_revision_blobs` is sealed on its own, by `HistoryCrypto.sealRevisionBlob`.
    nonisolated enum ClipRevisionAEADColumn: String, Sendable {
        case title
        case preview
        case integrity
    }

    nonisolated enum ClipAEADColumn: String, Sendable {
        case title
        case textPreview
        case htmlDigest
        case imageDigest
        case assetPath
        case filePathsData
        case linkPreviewData
    }

    nonisolated enum ClipContentAEADColumn: String, Sendable {
        case text
        case qrCodeText
        case rtf
        case html
    }

    nonisolated enum SealedColumn: Sendable {
        case clip(ClipAEADColumn)
        case clipContent(ClipContentAEADColumn)
        case clipRevision(ClipRevisionAEADColumn)

        var aadTable: String {
            switch self {
            case .clip:
                return AEADTable.clips
            case .clipContent:
                return AEADTable.clipContents
            case .clipRevision:
                return AEADTable.clipRevisions
            }
        }

        var aadColumn: String {
            switch self {
            case .clip(let column):
                return column.rawValue
            case .clipContent(let column):
                return column.rawValue
            case .clipRevision(let column):
                return column.rawValue
            }
        }
    }

    /// The columns the revision sidecar adds to `clips`, with the definition
    /// each takes when added to an existing table.
    static let revisionClipColumnDefinitions: [(name: String, definition: String)] = [
        ("modifiedAt", "REAL"),
        ("revisionCount", "INTEGER NOT NULL DEFAULT 0"),
        ("hasSensitiveRevisions", "INTEGER NOT NULL DEFAULT 0"),
        ("lastAction", "TEXT"),
        ("lastTransformRawValue", "TEXT"),
        ("confidentialContentKey", "BLOB"),
    ]

    // MARK: - Normalized DDL

    /// Creates the current schema: the v5 tables, the revision columns on
    /// `clips`, and the revision sidecar tables.
    static func createV5Schema(in db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS tags (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                color TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS clips (
                id TEXT PRIMARY KEY NOT NULL,
                kind TEXT NOT NULL,
                copiedAt REAL NOT NULL,
                firstCopiedAt REAL NOT NULL,
                deletedAt REAL,
                expiresAt REAL,
                copySequenceID REAL,
                copySequenceOrder INTEGER,
                byteSize INTEGER NOT NULL,
                copyCount INTEGER NOT NULL,
                isFavorite INTEGER NOT NULL,
                favoriteOrder INTEGER,
                sourceAppName TEXT,
                sourceBundleIdentifier TEXT,
                sensitivity TEXT,
                isEncrypted INTEGER NOT NULL DEFAULT 0,
                title BLOB,
                textPreview BLOB,
                characterCount INTEGER NOT NULL DEFAULT 0,
                containsPreviewSecret INTEGER NOT NULL DEFAULT 0,
                containsRestSecret INTEGER NOT NULL DEFAULT 0,
                hasRecognizedText INTEGER NOT NULL DEFAULT 0,
                hasQRCodeText INTEGER NOT NULL DEFAULT 0,
                isSVGText INTEGER NOT NULL DEFAULT 0,
                hasFormatting INTEGER NOT NULL DEFAULT 0,
                htmlDigest BLOB,
                imageDigest BLOB,
                imageWidth INTEGER,
                imageHeight INTEGER,
                assetPath BLOB,
                filePathsData BLOB NOT NULL,
                linkPreviewData BLOB,
                contentKey BLOB NOT NULL,
                modifiedAt REAL,
                revisionCount INTEGER NOT NULL DEFAULT 0,
                hasSensitiveRevisions INTEGER NOT NULL DEFAULT 0,
                lastAction TEXT,
                lastTransformRawValue TEXT,
                confidentialContentKey BLOB
            );

            CREATE INDEX IF NOT EXISTS idx_clips_active_copiedAt
                ON clips(copiedAt DESC) WHERE deletedAt IS NULL;
            CREATE INDEX IF NOT EXISTS idx_clips_trashed_deletedAt
                ON clips(deletedAt DESC) WHERE deletedAt IS NOT NULL;
            CREATE INDEX IF NOT EXISTS idx_clips_active_kind_copiedAt
                ON clips(kind, copiedAt DESC) WHERE deletedAt IS NULL;
            CREATE INDEX IF NOT EXISTS idx_clips_kind_contentKey
                ON clips(kind, contentKey);
            CREATE INDEX IF NOT EXISTS idx_clips_expiresAt
                ON clips(expiresAt) WHERE expiresAt IS NOT NULL;
            CREATE INDEX IF NOT EXISTS idx_clips_stored_files
                ON clips(id) WHERE assetPath IS NOT NULL OR linkPreviewData IS NOT NULL;
            CREATE INDEX IF NOT EXISTS idx_clips_svg
                ON clips(id) WHERE isSVGText != 0;

            CREATE TABLE IF NOT EXISTS clip_contents (
                clipId TEXT PRIMARY KEY NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
                text BLOB,
                qrCodeText BLOB,
                rtf BLOB,
                html BLOB
            );

            CREATE TABLE IF NOT EXISTS clip_tags (
                clipId TEXT NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
                tagId INTEGER NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
                sortOrder INTEGER,
                PRIMARY KEY (clipId, tagId)
            ) WITHOUT ROWID;

            CREATE INDEX IF NOT EXISTS idx_clip_tags_tagId ON clip_tags(tagId);

            CREATE TABLE IF NOT EXISTS store_metadata (
                key TEXT PRIMARY KEY NOT NULL,
                value BLOB NOT NULL
            );
            """)
        try createRevisionSidecarTables(in: db)
    }

    /// Creates the revision tables and their indexes. Safe to run on a store
    /// that has them already.
    static func createRevisionSidecarTables(in db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS clip_revisions (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                clipId TEXT NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
                sequence INTEGER NOT NULL,
                action TEXT,
                transformRawValue TEXT,
                createdAt REAL NOT NULL,
                kind TEXT NOT NULL,
                title BLOB,
                byteSize INTEGER NOT NULL,
                preview BLOB,
                isSensitive INTEGER NOT NULL DEFAULT 0,
                sensitivity TEXT,
                isEncrypted INTEGER NOT NULL DEFAULT 0,
                integrity BLOB,
                expiresAt REAL,
                confidentialContentKey BLOB,
                textHash TEXT,
                htmlHash TEXT,
                rtfHash TEXT,
                UNIQUE(clipId, sequence)
            );

            CREATE TABLE IF NOT EXISTS clip_revision_blobs (
                hash TEXT PRIMARY KEY NOT NULL,
                compression INTEGER NOT NULL,
                isEncrypted INTEGER NOT NULL DEFAULT 0,
                rawByteLength INTEGER NOT NULL,
                bytes BLOB NOT NULL
            );

            CREATE INDEX IF NOT EXISTS idx_clip_revisions_clipId_seq
                ON clip_revisions(clipId, sequence DESC);
            CREATE INDEX IF NOT EXISTS idx_clip_revisions_expiresAt
                ON clip_revisions(expiresAt) WHERE expiresAt IS NOT NULL;
            CREATE INDEX IF NOT EXISTS idx_clip_revisions_sensitive
                ON clip_revisions(isSensitive) WHERE isSensitive = 1;
            CREATE INDEX IF NOT EXISTS idx_clip_revisions_textHash
                ON clip_revisions(textHash) WHERE textHash IS NOT NULL;
            CREATE INDEX IF NOT EXISTS idx_clip_revisions_htmlHash
                ON clip_revisions(htmlHash) WHERE htmlHash IS NOT NULL;
            CREATE INDEX IF NOT EXISTS idx_clip_revisions_rtfHash
                ON clip_revisions(rtfHash) WHERE rtfHash IS NOT NULL;
            """)
    }

    /// Adds the revision columns that a `clips` table of an earlier version lacks.
    static func addMissingRevisionClipColumns(in db: Database) throws {
        let existing = Set(try db.columns(in: AEADTable.clips).map(\.name))
        for column in revisionClipColumnDefinitions where !existing.contains(column.name) {
            try db.execute(sql: "ALTER TABLE clips ADD COLUMN \(column.name) \(column.definition)")
        }
    }
}
