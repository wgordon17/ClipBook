import AppleArchive
import CryptoKit
import Darwin
import Foundation
import Security
import System

nonisolated struct ClipBookArchiveImportResult: Equatable, Sendable {
    var itemIDs: Set<ClipboardItem.ID>
    var tagCount: Int

    var itemCount: Int {
        itemIDs.count
    }
}

nonisolated struct ClipBookArchiveExportResult: Equatable, Sendable {
    var url: URL
    var itemCount: Int
    var tagCount: Int
    /// The modification history was asked for but left out, because the
    /// archive would be too large to import with it.
    var leftOutRevisionHistory = false
}

/// How an archive is laid out on disk: one compressed file, or the folder of
/// files an older ClipBook wrote.
nonisolated enum ClipBookArchiveContainerFormat: Sendable {
    case compressedSingleFile
    case directoryBundle
}

nonisolated struct ClipBookArchiveProgress: Equatable, Sendable {
    var completedItemCount: Int
    var totalItemCount: Int
}

nonisolated struct ClipBookArchiveInspection: Equatable, Sendable {
    var formatVersion: Int
    var isEncrypted: Bool
}

nonisolated enum ClipBookArchiveError: LocalizedError, Equatable, Sendable {
    case unsupportedVersion(Int)
    case missingFile(String)
    case invalidAssetPath(String)
    case passphraseRequired
    case emptyPassphrase
    case incorrectPassphrase
    case corruptedEncryptedArchive(String)
    case invalidKeyParameters
    case corruptedArchive
    case archiveLimitExceeded

    var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version):
            "ClipBook archive version \(version) is not supported."
        case .missingFile(let fileName):
            "The archive is missing \(fileName)."
        case .invalidAssetPath(let path):
            "The archive contains an invalid asset path: \(path)."
        case .passphraseRequired:
            "A passphrase is required to unlock this encrypted ClipBook archive."
        case .emptyPassphrase:
            "The archive passphrase cannot be empty."
        case .incorrectPassphrase:
            "The archive passphrase is incorrect."
        case .corruptedEncryptedArchive(let detail):
            "The encrypted ClipBook archive is damaged or was modified (\(detail))."
        case .invalidKeyParameters:
            "The archive encryption parameters are invalid or unsupported."
        case .corruptedArchive:
            "The archive is damaged or cannot be read."
        case .archiveLimitExceeded:
            "The archive exceeds the maximum supported size."
        }
    }
}

nonisolated struct ClipBookArchiveEncryptionMetadata: Codable, Equatable, Sendable {
    var archiveID: UUID
    var kdf: String = "PBKDF2-HMAC-SHA256"
    var algorithm: String = "AES-256-GCM"
    var iterations: Int
    var saltBase64: String
    var keyVerifierBase64: String
}

nonisolated struct ClipBookArchiveManifest: Codable, Equatable, Sendable {
    var formatVersion: Int
    var appName: String
    var appVersion: String?
    var exportedAt: Date
    var encryption: ClipBookArchiveEncryptionMetadata? = nil
}

nonisolated struct ClipBookArchiveTag: Codable, Equatable, Sendable {
    var id: String
    var name: String
    var color: String
}

nonisolated struct ClipBookArchiveItem: Codable, Equatable, Sendable {
    var id: UUID
    var kind: String
    var title: String?
    var text: String?
    // Absent from archives written before QR codes were read, so the item is
    // imported without one rather than failing to decode.
    var qrCodeText: String?
    var rtfBase64: String?
    var html: String?
    var assetPath: String?
    var assetExtension: String? = nil
    var filePaths: [String]
    var sourceAppName: String?
    var sourceBundleIdentifier: String?
    var copiedAt: Date
    var firstCopiedAt: Date
    var byteSize: Int
    var isFavorite: Bool
    var tagIDs: [String]
    var tagNames: [String]
    var copyCount: Int
    var linkPreviewDetails: ClipBookArchiveLinkPreviewDetails?
    var copySequenceID: Date?
    var copySequenceOrder: Int?
    // Absent from archives written before favorites could be arranged.
    var favoriteOrder: Int?
    // The item's place in each of its tags, by the tag's ID in the archive.
    // Absent from archives written before the items of a tag could be arranged.
    var tagOrders: [String: Int]?
    // Absent from archives written before items could be marked as sensitive.
    var sensitivity: String?
    // The four fields below are absent from every archive that does not carry
    // modification history, so such an archive stays readable by an older
    // ClipBook.
    var modifiedAt: Date?
    var lastAction: String?
    var lastTransformRawValue: String?
    var revisions: [ClipBookArchiveRevision]?
}

/// A revision of an item as an archive holds it. The store's own revision
/// types are not written to a file, so nothing they carry beyond this reaches
/// one.
nonisolated struct ClipBookArchiveRevision: Codable, Equatable, Sendable {
    var sequence: Int
    var action: String?
    var transformRawValue: String?
    var createdAt: Date
    var kind: String
    var title: String?
    var text: String?
    var rtfBase64: String?
    var html: String?
    var sensitivity: String?
    // Present, and true, only for a revision that holds sensitive content.
    var isSensitive: Bool? = nil
}

nonisolated struct ClipBookArchiveLinkPreviewDetails: Codable, Equatable, Sendable {
    var url: String
    var title: String?
    var description: String?
    var imagePath: String?
    var faviconPath: String?
    var fetchedAt: Date
    var imageExtension: String? = nil
    var faviconExtension: String? = nil
}

nonisolated struct ClipBookEncryptedHistoryPayload: Codable, Equatable, Sendable {
    var items: [ClipBookArchiveItem]
    var expectedAssets: [String: String]
}

nonisolated final class ClipBookArchiveService: Sendable {
    static let plainFormatVersion = 1
    /// The version of the encrypted archives an export writes. Version 2 is the
    /// one earlier builds wrote, with entries sealed as they are; it is still read.
    static let encryptedFormatVersion = 3
    static let legacyEncryptedFormatVersion = 2

    static func isEncryptedFormatVersion(_ version: Int) -> Bool {
        version == legacyEncryptedFormatVersion || version == encryptedFormatVersion
    }

    // The most an archive may ask of memory and disk when it is read.
    static let maxArchiveEntryBytes = UInt64(HistoryCrypto.maxArchiveEntryPlaintextBytes)
    static let maxTotalExtractedBytes: UInt64 = 1024 * 1024 * 1024
    static let maxArchiveHeaderCount = 100_000
    static let maxManifestBytes: UInt64 = 1024 * 1024
    static let maxRevisionsPerItem = 500
    static let maxTotalRevisions = 50_000
    /// The most one revision carries, counting its title, text, formatting
    /// and RTF together (`revisionPayloadByteCount`). The store holds each
    /// body of a revision to `RevisionBlobCodec.defaultMaxOutputBytes`, which
    /// is the same size, so a revision within this cap fits the store.
    static let maxRevisionPayloadBytes = 16 * 1024 * 1024
    static let maxTotalRevisionBytes = 512 * 1024 * 1024
    /// What an export carries of revision content in all, counted before it is
    /// encoded. history.json is held to `maxArchiveEntryBytes` as encoded by
    /// `historyItemsByteBudget`.
    static let maxExportedTotalRevisionBytes = 128 * 1024 * 1024
    /// What an encrypted history holds besides its items: its wrapper and its
    /// `expectedAssets`. Kept out of what the items may take, so the whole
    /// entry stays under `maxArchiveEntryBytes`.
    static let historyJSONReserveBytes: UInt64 = 16 * 1024 * 1024

    let supportDirectory: URL
    let kdfIterations: Int
    let allowTestIterations: Bool
    /// The most the encoded items of an export may take in history.json, or
    /// nil for what the per-entry cap leaves them: all of it but the brackets
    /// of a plain history, and all but `historyJSONReserveBytes` of an
    /// encrypted one.
    let historyItemsByteBudget: UInt64?

    nonisolated enum MissingFileBehavior: Sendable {
        case returnNil
        case throwMissingFile
        case throwCorruptedArchive
    }

    nonisolated struct ArchiveEncryptionContext: Sendable {
        let archiveID: UUID
        let keys: ClipBookArchiveDerivedKeys
        let manifestDigest: Data
    }

    nonisolated struct ImportedAssetPayload: Sendable {
        let bytes: Data
        let preferredExtension: String?
    }

    /// Counts the bytes an import reads from an archive, so that the files read
    /// together stay under the cap on what one archive may ask of memory.
    nonisolated final class ArchiveReadBudget {
        private var consumedBytes: UInt64 = 0

        func consume(_ byteCount: UInt64) throws {
            let (total, overflow) = consumedBytes.addingReportingOverflow(byteCount)
            guard !overflow, total <= ClipBookArchiveService.maxTotalExtractedBytes else {
                throw ClipBookArchiveError.archiveLimitExceeded
            }
            consumedBytes = total
        }
    }

    private nonisolated struct ValidatedRevisions {
        var snapshots: [ClipboardRevisionSnapshot] = []
        var modifiedAt: Date?
        var lastAction: ClipboardModificationAction?
        var lastTransformRawValue: String?
    }

    private nonisolated struct ExportedAssetReference: Sendable {
        let relativePath: String
        let plainExtension: String?
    }

    private nonisolated struct BackedUpFile: Sendable {
        let originalURL: URL
        let backupURL: URL
    }

    private nonisolated struct PendingExportEncryption: Sendable {
        let archiveID: UUID
        let salt: Data
        let keys: ClipBookArchiveDerivedKeys
    }

    init(
        supportDirectory: URL,
        kdfIterations: Int = HistoryCrypto.productionKDFIterations,
        allowTestIterations: Bool = false,
        historyItemsByteBudget: UInt64? = nil
    ) {
        self.supportDirectory = supportDirectory
        self.kdfIterations = kdfIterations
        self.allowTestIterations = allowTestIterations
        self.historyItemsByteBudget = historyItemsByteBudget
    }

    func inspect(at archiveURL: URL) throws -> ClipBookArchiveInspection {
        let (manifest, _) = try readValidatedManifest(at: archiveURL)
        return ClipBookArchiveInspection(
            formatVersion: manifest.formatVersion,
            isEncrypted: Self.isEncryptedFormatVersion(manifest.formatVersion)
        )
    }

    func verifyPassphrase(_ passphrase: String, at archiveURL: URL) throws {
        let (manifest, _) = try readValidatedManifest(at: archiveURL)
        guard Self.isEncryptedFormatVersion(manifest.formatVersion),
              let encryption = manifest.encryption else {
            throw ClipBookArchiveError.corruptedEncryptedArchive("manifest.json")
        }

        _ = try validateAndDeriveArchiveKeys(encryption: encryption, passphrase: passphrase)
    }

    /// Exports the items, read one at a time so a large history is never held in
    /// memory whole. `loadBundle` returns an item with its revisions, or nil for
    /// an item that is no longer there. With `skipsSensitiveItems`, an item that
    /// holds sensitive content is left out. The result counts what was written.
    ///
    /// When the history file would grow past what an import accepts with the
    /// modification history included, the export is made again without it, so
    /// it fails only when the items alone are too large.
    @discardableResult
    func export(
        itemIDs: [UUID],
        tags: [Tag],
        to archiveURL: URL,
        passphrase: String? = nil,
        includesRevisionHistory: Bool = false,
        skipsSensitiveItems: Bool = false,
        containerFormat: ClipBookArchiveContainerFormat = .compressedSingleFile,
        loadBundle: (UUID) throws -> ExportableItemBundle?,
        progress: ((ClipBookArchiveProgress) -> Void)? = nil
    ) throws -> ClipBookArchiveExportResult {
        func attempt(includingRevisions: Bool) throws -> ClipBookArchiveExportResult {
            try exportOnce(
                itemIDs: itemIDs,
                tags: tags,
                to: archiveURL,
                passphrase: passphrase,
                includesRevisionHistory: includingRevisions,
                skipsSensitiveItems: skipsSensitiveItems,
                containerFormat: containerFormat,
                loadBundle: loadBundle,
                progress: progress
            )
        }
        guard includesRevisionHistory else {
            return try attempt(includingRevisions: false)
        }
        do {
            return try attempt(includingRevisions: true)
        } catch is HistoryBudgetTakenByRevisions {
            var result = try attempt(includingRevisions: false)
            result.leftOutRevisionHistory = true
            return result
        }
    }

    /// An item did not fit what was left of history.json after earlier items
    /// took part of it with their revisions.
    private nonisolated struct HistoryBudgetTakenByRevisions: Error {}

    private func exportOnce(
        itemIDs: [UUID],
        tags: [Tag],
        to archiveURL: URL,
        passphrase: String?,
        includesRevisionHistory: Bool,
        skipsSensitiveItems: Bool,
        containerFormat: ClipBookArchiveContainerFormat,
        loadBundle: (UUID) throws -> ExportableItemBundle?,
        progress: ((ClipBookArchiveProgress) -> Void)?
    ) throws -> ClipBookArchiveExportResult {
        let encoder = Self.makeEncoder()
        let pendingEncryption = try deriveExportEncryptionKeys(for: passphrase)

        let destinationParent = archiveURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: destinationParent, withIntermediateDirectories: true)

        // A packed archive is staged inside the support directory, so what it
        // holds is never written to the volume the user chose. A folder is
        // renamed into place, which needs it on that volume.
        let stagingRoot: URL
        switch containerFormat {
        case .compressedSingleFile:
            stagingRoot = try makePrivateScratchDirectory(prefix: Self.exportStagingPrefix)
        case .directoryBundle:
            stagingRoot = try Self.makeStagingRoot(
                appropriateFor: destinationParent,
                archiveName: archiveURL.lastPathComponent
            )
        }
        defer {
            Self.secureRemoveDirectoryTree(at: stagingRoot)
        }

        let stagedArchiveURL = stagingRoot.appendingPathComponent(archiveURL.lastPathComponent, isDirectory: true)
        let assetsDirectory = stagedArchiveURL.appendingPathComponent("assets", isDirectory: true)
        let imagesDirectory = assetsDirectory.appendingPathComponent("images", isDirectory: true)
        let linkPreviewsDirectory = assetsDirectory.appendingPathComponent("link-previews", isDirectory: true)
        try Self.createPrivateDirectory(at: stagedArchiveURL)
        try Self.createPrivateDirectory(at: assetsDirectory)
        try Self.createPrivateDirectory(at: imagesDirectory)
        try Self.createPrivateDirectory(at: linkPreviewsDirectory)

        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let exportedAt = Date()
        let encryptionContext = try writeEncryptedManifestIfNeeded(
            pendingEncryption: pendingEncryption,
            appVersion: appVersion,
            exportedAt: exportedAt,
            to: stagedArchiveURL,
            encoder: encoder
        )

        let archiveTags = tags.map { tag in
            ClipBookArchiveTag(id: String(tag.id), name: tag.name, color: tag.color)
        }
        var exportSession = ArchiveExportSession(
            service: self,
            tagNamesByID: Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0.name) }),
            imagesDirectory: imagesDirectory,
            linkPreviewsDirectory: linkPreviewsDirectory,
            encryptionContext: encryptionContext,
            includesRevisionHistory: includesRevisionHistory,
            skipsSensitiveItems: skipsSensitiveItems
        )

        progress?(ClipBookArchiveProgress(completedItemCount: 0, totalItemCount: itemIDs.count))

        let exportedItemCount: Int
        if let encryptionContext {
            var historyPlaintext = Data("{\"items\":[".utf8)
            defer {
                if !historyPlaintext.isEmpty {
                    historyPlaintext.resetBytes(in: 0..<historyPlaintext.count)
                }
            }
            exportedItemCount = try Self.streamEncodedHistoryItems(
                itemIDs: itemIDs,
                encoder: encoder,
                itemsByteBudget: historyItemsByteBudget ?? Self.maxArchiveEntryBytes - Self.historyJSONReserveBytes,
                loadBundle: loadBundle,
                exportSession: &exportSession,
                progress: progress
            ) { chunk in
                historyPlaintext.append(chunk)
                guard UInt64(historyPlaintext.count) <= Self.maxArchiveEntryBytes else {
                    throw ClipBookArchiveError.archiveLimitExceeded
                }
            }
            historyPlaintext.append(contentsOf: "],\"expectedAssets\":".utf8)
            historyPlaintext.append(try encoder.encode(exportSession.expectedAssets))
            historyPlaintext.append(0x7D) // '}'

            try Self.writeEncryptedArchiveMetadataFiles(
                tags: archiveTags,
                historyPlaintext: &historyPlaintext,
                encryptionContext: encryptionContext,
                to: stagedArchiveURL,
                encoder: encoder
            )
        } else {
            let historyFileURL = stagedArchiveURL.appendingPathComponent("history.json", isDirectory: false)
            exportedItemCount = try Self.streamPlainHistoryJSON(
                itemIDs: itemIDs,
                to: historyFileURL,
                encoder: encoder,
                // The brackets of the array are all a plain history holds besides its items.
                itemsByteBudget: historyItemsByteBudget ?? Self.maxArchiveEntryBytes - 2,
                loadBundle: loadBundle,
                exportSession: &exportSession,
                progress: progress
            )
            try Self.writePlainArchiveMetadataFiles(
                tags: archiveTags,
                appVersion: appVersion,
                exportedAt: exportedAt,
                to: stagedArchiveURL,
                encoder: encoder
            )
        }

        switch containerFormat {
        case .compressedSingleFile:
            try Self.packArchive(from: stagedArchiveURL, to: archiveURL)
        case .directoryBundle:
            try Self.replaceArchiveTarget(at: archiveURL, with: stagedArchiveURL)
        }

        return ClipBookArchiveExportResult(url: archiveURL, itemCount: exportedItemCount, tagCount: tags.count)
    }

    /// Exports items the caller already holds. `loadItem` reads the content of
    /// an item that is not loaded. The items carry no modification history.
    @discardableResult
    func export(
        items: [ClipboardItem],
        tags: [Tag],
        to archiveURL: URL,
        passphrase: String? = nil,
        containerFormat: ClipBookArchiveContainerFormat = .compressedSingleFile,
        loadItem: (ClipboardItem) throws -> ClipboardItem = { $0 },
        progress: ((ClipBookArchiveProgress) -> Void)? = nil
    ) throws -> ClipBookArchiveExportResult {
        let itemsByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return try export(
            itemIDs: items.map(\.id),
            tags: tags,
            to: archiveURL,
            passphrase: passphrase,
            containerFormat: containerFormat,
            loadBundle: { id in
                guard let rawItem = itemsByID[id] else {
                    return nil
                }
                let hydrated = (!rawItem.isContentLoaded || (rawItem.hasFormatting && !rawItem.isFormattingLoaded))
                    ? try loadItem(rawItem)
                    : rawItem
                return ExportableItemBundle(item: hydrated, revisions: [], lastAction: nil, lastTransformRawValue: nil)
            },
            progress: progress
        )
    }

    /// Imports the archive, a single file or a folder, in one transaction.
    /// `dropsSensitiveRevisions` leaves the sensitive revisions out, so they
    /// never reach the database. An item the archive carries no revisions for
    /// keeps the revisions it has, and when the import replaces its content,
    /// the content it had is saved as a revision under `revisionLimit`.
    func `import`(
        from archiveURL: URL,
        into historyStore: any HistoryStore,
        passphrase: String? = nil,
        dropsSensitiveRevisions: Bool = false,
        revisionLimit: RevisionHistoryLimit = .off,
        progress: ((ClipBookArchiveProgress) -> Void)? = nil
    ) throws -> ClipBookArchiveImportResult {
        let container = try Self.containerKind(of: archiveURL)
        let (manifest, rawManifestBytes) = try readValidatedManifest(at: archiveURL, container: container)
        let encryptionContext = try makeEncryptionContext(
            manifest: manifest,
            rawManifestBytes: rawManifestBytes,
            passphrase: passphrase
        )

        switch container {
        case .directory:
            return try importArchiveContents(
                at: archiveURL,
                encryptionContext: encryptionContext,
                into: historyStore,
                dropsSensitiveRevisions: dropsSensitiveRevisions,
                revisionLimit: revisionLimit,
                progress: progress
            )
        case .singleFile:
            let extractionRoot = try makePrivateScratchDirectory(prefix: Self.importExtractPrefix)
            defer {
                Self.secureRemoveDirectoryTree(at: extractionRoot)
            }
            try Self.extractSingleFileArchive(at: archiveURL, into: extractionRoot)
            return try importArchiveContents(
                at: extractionRoot,
                encryptionContext: encryptionContext,
                into: historyStore,
                dropsSensitiveRevisions: dropsSensitiveRevisions,
                revisionLimit: revisionLimit,
                progress: progress
            )
        }
    }

    private func importArchiveContents(
        at archiveURL: URL,
        encryptionContext: ArchiveEncryptionContext?,
        into historyStore: any HistoryStore,
        dropsSensitiveRevisions: Bool,
        revisionLimit: RevisionHistoryLimit,
        progress: ((ClipBookArchiveProgress) -> Void)?
    ) throws -> ClipBookArchiveImportResult {
        let fileManager = FileManager.default
        let readBudget = ArchiveReadBudget()
        let (archiveTags, loadedItems) = try loadArchiveContents(
            from: archiveURL,
            encryptionContext: encryptionContext,
            readBudget: readBudget
        )

        // Checked before anything is written, so a malformed archive leaves
        // nothing behind. Sensitive revisions are dropped here when asked, and
        // the archive's copy of each revision is released as it is converted.
        var archiveItems = loadedItems
        var validatedRevisionsByItemID: [UUID: ValidatedRevisions] = [:]
        var totalRevisionCount = 0
        var totalRevisionBytes = 0
        for index in archiveItems.indices {
            let archiveItem = archiveItems[index]
            let validated = try Self.validatedRevisions(
                for: archiveItem,
                dropsSensitiveRevisions: dropsSensitiveRevisions,
                totalRevisionCount: &totalRevisionCount,
                totalRevisionBytes: &totalRevisionBytes
            )
            validatedRevisionsByItemID[archiveItem.id] = validated
            archiveItems[index].revisions = nil
        }

        progress?(ClipBookArchiveProgress(completedItemCount: 0, totalItemCount: archiveItems.count))

        let rollbackDirectory = try makePrivateScratchDirectory(prefix: Self.importRollbackPrefix)
        defer {
            Self.secureRemoveDirectoryTree(at: rollbackDirectory)
        }

        var importSession = ArchiveImportSession(
            service: self,
            archiveURL: archiveURL,
            historyStore: historyStore,
            encryptionContext: encryptionContext,
            readBudget: readBudget,
            rollbackDirectory: rollbackDirectory,
            existingImagesByStem: Self.indexExistingFilesByLowercaseStem(
                in: supportDirectory.appendingPathComponent("Images", isDirectory: true)
            ),
            existingPreviewsByStem: Self.indexExistingFilesByLowercaseStem(
                in: supportDirectory.appendingPathComponent("LinkPreviews", isDirectory: true)
            )
        )

        var importedItemIDs: Set<ClipboardItem.ID> = []
        var importedItemCount = 0

        do {
            try historyStore.performInTransaction {
                for archiveTag in archiveTags {
                    let tag = try historyStore.createTag(name: archiveTag.name, color: archiveTag.color)
                    importSession.tagIDsByArchiveID[archiveTag.id] = tag.id
                    importSession.tagNamesByID[tag.id] = tag.name
                }

                for archiveItem in archiveItems {
                    let item = try autoreleasepool { () throws -> ClipboardItem in
                        try importSession.makeClipboardItem(from: archiveItem)
                    }
                    // An archive item that carries revisions replaces the stored
                    // item's. One that carries none leaves the stored item's
                    // revisions as they are, and gets the content it replaces
                    // saved as one.
                    let validated = validatedRevisionsByItemID[item.id]
                    let carriesRevisions = validated.map { !$0.snapshots.isEmpty } ?? false
                    if !carriesRevisions {
                        try Self.saveContentReplaced(by: item, in: historyStore, limit: revisionLimit)
                    }
                    try historyStore.upsert(item)
                    if let validated, carriesRevisions {
                        _ = try historyStore.replaceRevisions(
                            validated.snapshots,
                            for: item.id,
                            modifiedAt: validated.modifiedAt,
                            lastAction: validated.lastAction,
                            lastTransformRawValue: validated.lastTransformRawValue
                        )
                    }
                    importedItemIDs.insert(item.id)
                    importedItemCount += 1
                    progress?(ClipBookArchiveProgress(completedItemCount: importedItemCount, totalItemCount: archiveItems.count))
                }

                try historyStore.restoreFromTrash(ids: Array(importedItemIDs))
                if !importSession.writtenFilesByRoleKey.isEmpty {
                    ImageAssetStore.fullFsyncBatch(importSession.writtenFilesByRoleKey.values)
                }
            }
        } catch {
            importSession.rollbackStagedFiles(using: fileManager)
            throw error
        }

        return ClipBookArchiveImportResult(itemIDs: importedItemIDs, tagCount: archiveTags.count)
    }

    /// Saves the body the stored item has as a revision, when importing `item`
    /// replaces it with a different one, as an edit made at the time of the
    /// import. Nothing is saved when the history is off, when the bodies are
    /// the same, when either holds no body, or when there is no stored item.
    private static func saveContentReplaced(
        by item: ClipboardItem,
        in historyStore: any HistoryStore,
        limit: RevisionHistoryLimit
    ) throws {
        guard limit.isTrackingEnabled, item.kind.keepsBodyInRevision else {
            return
        }

        // An item in the Trash comes back with the import, so it is tracked as
        // one in the history.
        try historyStore.restoreFromTrash(ids: [item.id])
        _ = try historyStore.applyTrackedMutation(
            to: item.id,
            action: .edit,
            transformRawValue: nil,
            limit: limit,
            modifiedAt: Date(),
            convertingExternalAssets: false,
            marksConfidentialContent: false
        ) { stored in
            guard stored.kind.keepsBodyInRevision else {
                return
            }
            stored.kind = item.kind
            stored.text = item.text
            stored.setFormatting(html: item.html, rtfData: item.rtfData)
        }
    }

    // MARK: - Export Coordination Helpers

    private func deriveExportEncryptionKeys(for passphrase: String?) throws -> PendingExportEncryption? {
        guard let passphrase else {
            return nil
        }
        let nfcPassphrase = passphrase.precomposedStringWithCanonicalMapping
        guard !nfcPassphrase.isEmpty else {
            throw ClipBookArchiveError.emptyPassphrase
        }
        var saltBytes = [UInt8](repeating: 0, count: HistoryCrypto.archiveSaltByteCount)
        guard SecRandomCopyBytes(kSecRandomDefault, saltBytes.count, &saltBytes) == errSecSuccess else {
            throw ClipBookArchiveError.invalidKeyParameters
        }
        let salt = Data(saltBytes)
        let archiveID = UUID()
        do {
            let archiveKeys = try HistoryCrypto.deriveArchiveKeys(
                passphrase: nfcPassphrase,
                salt: salt,
                iterations: kdfIterations,
                archiveID: archiveID,
                allowTestIterations: allowTestIterations
            )
            return PendingExportEncryption(archiveID: archiveID, salt: salt, keys: archiveKeys)
        } catch HistoryStoreError.invalidArchiveKeyParameters {
            throw ClipBookArchiveError.invalidKeyParameters
        }
    }

    private func writeEncryptedManifestIfNeeded(
        pendingEncryption: PendingExportEncryption?,
        appVersion: String?,
        exportedAt: Date,
        to stagedArchiveURL: URL,
        encoder: JSONEncoder
    ) throws -> ArchiveEncryptionContext? {
        guard let pendingEncryption else {
            return nil
        }
        let verifier = HistoryCrypto.makeArchiveKeyVerifier(
            verifierKey: pendingEncryption.keys.verifierHMACKey,
            archiveID: pendingEncryption.archiveID
        )
        let metadata = ClipBookArchiveEncryptionMetadata(
            archiveID: pendingEncryption.archiveID,
            iterations: kdfIterations,
            saltBase64: pendingEncryption.salt.base64EncodedString(),
            keyVerifierBase64: verifier.base64EncodedString()
        )
        let manifest = ClipBookArchiveManifest(
            formatVersion: Self.encryptedFormatVersion,
            appName: "ClipBook",
            appVersion: appVersion,
            exportedAt: exportedAt,
            encryption: metadata
        )
        let rawManifestBytes = try encoder.encode(manifest)
        try Self.writePrivateFile(
            rawManifestBytes,
            to: stagedArchiveURL.appendingPathComponent("manifest.json", isDirectory: false)
        )
        return ArchiveEncryptionContext(
            archiveID: pendingEncryption.archiveID,
            keys: pendingEncryption.keys,
            manifestDigest: Data(SHA256.hash(data: rawManifestBytes))
        )
    }

    /// Encodes the items one at a time and returns how many were written. An
    /// item that is gone or left out still counts as handled for the progress.
    /// The items together take at most `itemsByteBudget` bytes; an item that
    /// would pass it is written with its revisions trimmed (`fitEncodedItem`).
    private static func streamEncodedHistoryItems(
        itemIDs: [UUID],
        encoder: JSONEncoder,
        itemsByteBudget: UInt64,
        loadBundle: (UUID) throws -> ExportableItemBundle?,
        exportSession: inout ArchiveExportSession,
        progress: ((ClipBookArchiveProgress) -> Void)?,
        emit: (Data) throws -> Void
    ) throws -> Int {
        let comma = Data([0x2C]) // ','
        var handledCount = 0
        var exportedCount = 0
        var emittedBytes: UInt64 = 0
        var earlierItemsCarriedRevisions = false
        for itemID in itemIDs {
            let encodedItem = try autoreleasepool { () throws -> Data? in
                guard let bundle = try loadBundle(itemID),
                      let exportedItem = try exportSession.makeArchiveItem(from: bundle) else {
                    return nil
                }
                let used = emittedBytes + (exportedCount > 0 ? 1 : 0)
                do {
                    let fitted = try fitEncodedItem(
                        exportedItem,
                        encoded: try encoder.encode(exportedItem),
                        encoder: encoder,
                        remainingBytes: itemsByteBudget > used ? itemsByteBudget - used : 0
                    )
                    if fitted.carriesRevisions {
                        earlierItemsCarriedRevisions = true
                    }
                    return fitted.data
                } catch ClipBookArchiveError.archiveLimitExceeded where earlierItemsCarriedRevisions {
                    throw HistoryBudgetTakenByRevisions()
                }
            }
            if let encodedItem {
                if exportedCount > 0 {
                    try emit(comma)
                    emittedBytes += 1
                }
                try emit(encodedItem)
                emittedBytes += UInt64(encodedItem.count)
                exportedCount += 1
            }
            handledCount += 1
            progress?(ClipBookArchiveProgress(completedItemCount: handledCount, totalItemCount: itemIDs.count))
        }
        return exportedCount
    }

    private static func streamPlainHistoryJSON(
        itemIDs: [UUID],
        to destinationURL: URL,
        encoder: JSONEncoder,
        itemsByteBudget: UInt64,
        loadBundle: (UUID) throws -> ExportableItemBundle?,
        exportSession: inout ArchiveExportSession,
        progress: ((ClipBookArchiveProgress) -> Void)?
    ) throws -> Int {
        let fd = Darwin.open(destinationURL.path, O_CREAT | O_WRONLY | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        _ = Darwin.fchmod(fd, mode_t(0o600))

        var succeeded = false
        defer {
            _ = Darwin.close(fd)
            if !succeeded {
                ImageAssetStore.secureUnlink(at: destinationURL)
            }
        }

        try writeAllBytes(Data([0x5B]), to: fd) // '['
        // An import refuses a history file over the per-entry cap, so one that
        // grows past it is not written.
        var writtenBytes = UInt64(2)
        let exportedCount = try streamEncodedHistoryItems(
            itemIDs: itemIDs,
            encoder: encoder,
            itemsByteBudget: itemsByteBudget,
            loadBundle: loadBundle,
            exportSession: &exportSession,
            progress: progress
        ) { chunk in
            writtenBytes += UInt64(chunk.count)
            guard writtenBytes <= maxArchiveEntryBytes else {
                throw ClipBookArchiveError.archiveLimitExceeded
            }
            try writeAllBytes(chunk, to: fd)
        }
        try writeAllBytes(Data([0x5D]), to: fd) // ']'

        if Darwin.fcntl(fd, F_FULLFSYNC) != 0 {
            _ = Darwin.fsync(fd)
        }
        succeeded = true
        return exportedCount
    }

    private static func writeAllBytes(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            var offset = 0
            while offset < rawBuffer.count {
                let written = Darwin.write(fd, baseAddress.advanced(by: offset), rawBuffer.count - offset)
                if written > 0 {
                    offset += written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
        }
    }

    /// Seals an entry of an encrypted archive. An entry over the per-entry cap
    /// is reported as the archive being too large.
    private static func sealEntry(
        _ plaintext: Data,
        context: ArchiveEncryptionContext,
        relativePath: String
    ) throws -> Data {
        do {
            return try HistoryCrypto.sealArchiveEntry(
                plaintext,
                key: context.keys.aeadKey,
                archiveID: context.archiveID,
                manifestDigest: context.manifestDigest,
                relativePath: relativePath
            )
        } catch RevisionBlobCodecError.outputLimitExceeded {
            throw ClipBookArchiveError.archiveLimitExceeded
        }
    }

    private static func writeEncryptedArchiveMetadataFiles(
        tags: [ClipBookArchiveTag],
        historyPlaintext: inout Data,
        encryptionContext: ArchiveEncryptionContext,
        to stagedArchiveURL: URL,
        encoder: JSONEncoder
    ) throws {
        let sealedTags = try sealEntry(
            try encoder.encode(tags),
            context: encryptionContext,
            relativePath: "tags.json.enc"
        )
        try writePrivateFile(
            sealedTags,
            to: stagedArchiveURL.appendingPathComponent("tags.json.enc", isDirectory: false)
        )

        let sealedHistory = try sealEntry(
            historyPlaintext,
            context: encryptionContext,
            relativePath: "history.json.enc"
        )
        if !historyPlaintext.isEmpty {
            historyPlaintext.resetBytes(in: 0..<historyPlaintext.count)
        }
        historyPlaintext = Data()
        try writePrivateFile(
            sealedHistory,
            to: stagedArchiveURL.appendingPathComponent("history.json.enc", isDirectory: false),
            sync: true
        )
    }

    private static func writePlainArchiveMetadataFiles(
        tags: [ClipBookArchiveTag],
        appVersion: String?,
        exportedAt: Date,
        to stagedArchiveURL: URL,
        encoder: JSONEncoder
    ) throws {
        let manifest = ClipBookArchiveManifest(
            formatVersion: plainFormatVersion,
            appName: "ClipBook",
            appVersion: appVersion,
            exportedAt: exportedAt,
            encryption: nil
        )
        try writePrivateFile(
            try encoder.encode(manifest),
            to: stagedArchiveURL.appendingPathComponent("manifest.json", isDirectory: false)
        )
        try writePrivateFile(
            try encoder.encode(tags),
            to: stagedArchiveURL.appendingPathComponent("tags.json", isDirectory: false),
            sync: true
        )
    }

    /// The keys of an encrypted archive, derived from its manifest and the
    /// passphrase, or nil for a plain archive.
    private func makeEncryptionContext(
        manifest: ClipBookArchiveManifest,
        rawManifestBytes: Data,
        passphrase: String?
    ) throws -> ArchiveEncryptionContext? {
        guard Self.isEncryptedFormatVersion(manifest.formatVersion) else {
            return nil
        }
        guard let encryption = manifest.encryption else {
            throw ClipBookArchiveError.corruptedEncryptedArchive("manifest.json")
        }
        let archiveKeys = try validateAndDeriveArchiveKeys(encryption: encryption, passphrase: passphrase)
        return ArchiveEncryptionContext(
            archiveID: encryption.archiveID,
            keys: archiveKeys,
            manifestDigest: Data(SHA256.hash(data: rawManifestBytes))
        )
    }

    private func loadArchiveContents(
        from archiveURL: URL,
        encryptionContext: ArchiveEncryptionContext?,
        readBudget: ArchiveReadBudget
    ) throws -> (tags: [ClipBookArchiveTag], items: [ClipBookArchiveItem]) {
        let decoder = Self.makeDecoder()

        if let context = encryptionContext {
            let archiveTags = try readAndOpenEncryptedJSON(
                [ClipBookArchiveTag].self,
                in: archiveURL,
                relativePath: "tags.json.enc",
                context: context,
                decoder: decoder,
                readBudget: readBudget
            )
            let encryptedHistory = try readAndOpenEncryptedJSON(
                ClipBookEncryptedHistoryPayload.self,
                in: archiveURL,
                relativePath: "history.json.enc",
                context: context,
                decoder: decoder,
                readBudget: readBudget
            )
            try verifyExpectedAssetsInventory(
                expectedAssets: encryptedHistory.expectedAssets,
                items: encryptedHistory.items,
                in: archiveURL
            )
            return (archiveTags, encryptedHistory.items)
        }

        guard let tagsURL = try validateContainedRegularFile(
            in: archiveURL,
            relativePath: "tags.json",
            missingBehavior: .throwMissingFile
        ) else {
            throw ClipBookArchiveError.missingFile("tags.json")
        }
        guard let historyURL = try validateContainedRegularFile(
            in: archiveURL,
            relativePath: "history.json",
            missingBehavior: .throwMissingFile
        ) else {
            throw ClipBookArchiveError.missingFile("history.json")
        }

        let archiveTags = try decoder.decode(
            [ClipBookArchiveTag].self,
            from: Self.readRegularFileNoFollow(at: tagsURL, relativePath: "tags.json", readBudget: readBudget)
        )
        let archiveItems = try decoder.decode(
            [ClipBookArchiveItem].self,
            from: Self.readRegularFileNoFollow(at: historyURL, relativePath: "history.json", readBudget: readBudget)
        )
        return (archiveTags, archiveItems)
    }

    // MARK: - Export Session

    private nonisolated struct ArchiveExportSession {
        let service: ClipBookArchiveService
        let tagNamesByID: [Tag.ID: String]
        let imagesDirectory: URL
        let linkPreviewsDirectory: URL
        let encryptionContext: ArchiveEncryptionContext?
        let includesRevisionHistory: Bool
        let skipsSensitiveItems: Bool
        var revisionBudget = RevisionExportBudget()
        var expectedAssets: [String: String] = [:]
        var usedPlainFileNames: Set<String> = []
        var plainAssetsByDirectoryAndDigest: [String: [String: ExportedAssetReference]] = [:]

        /// The item as the archive holds it, or nil when it is left out.
        mutating func makeArchiveItem(from bundle: ExportableItemBundle) throws -> ClipBookArchiveItem? {
            let item = bundle.item
            if skipsSensitiveItems,
               SensitiveContent.shouldEncryptAtRest(item) || item.hasUnverifiedEncryptedImageAsset {
                return nil
            }

            let exportedRevisions = includesRevisionHistory
                ? ClipBookArchiveService.exportedRevisions(
                    of: bundle,
                    isEncrypted: encryptionContext != nil,
                    budget: &revisionBudget
                )
                : nil

            let exportedImage = try exportSourceAsset(
                at: item.assetPath,
                role: .image,
                ownerClipID: item.id,
                requiresEncryption: SensitiveContent.requiresEncryptedAsset(for: item, role: .image),
                defaultStem: item.id.uuidString
            )

            let archivePreviewDetails: ClipBookArchiveLinkPreviewDetails?
            if let linkPreviewDetails = item.linkPreviewDetails {
                let exportedPreviewImage = try exportSourceAsset(
                    at: linkPreviewDetails.imagePath,
                    role: .linkPreview,
                    ownerClipID: item.id,
                    requiresEncryption: SensitiveContent.requiresEncryptedAsset(for: item, role: .linkPreview),
                    defaultStem: "\(item.id.uuidString)-preview"
                )
                let exportedFavicon = try exportSourceAsset(
                    at: linkPreviewDetails.faviconPath,
                    role: .linkFavicon,
                    ownerClipID: item.id,
                    requiresEncryption: SensitiveContent.requiresEncryptedAsset(for: item, role: .linkFavicon),
                    defaultStem: "\(item.id.uuidString)-favicon"
                )
                archivePreviewDetails = ClipBookArchiveLinkPreviewDetails(
                    url: linkPreviewDetails.url,
                    title: linkPreviewDetails.title,
                    description: linkPreviewDetails.description,
                    imagePath: exportedPreviewImage?.relativePath,
                    faviconPath: exportedFavicon?.relativePath,
                    fetchedAt: linkPreviewDetails.fetchedAt,
                    imageExtension: encryptionContext != nil ? exportedPreviewImage?.plainExtension : nil,
                    faviconExtension: encryptionContext != nil ? exportedFavicon?.plainExtension : nil
                )
            } else {
                archivePreviewDetails = nil
            }

            return ClipBookArchiveItem(
                id: item.id,
                kind: item.kind.rawValue,
                title: item.title,
                text: item.text,
                qrCodeText: item.qrCodeText,
                rtfBase64: item.rtfData?.base64EncodedString(),
                html: item.html,
                assetPath: exportedImage?.relativePath,
                assetExtension: encryptionContext != nil ? exportedImage?.plainExtension : nil,
                filePaths: item.filePaths,
                sourceAppName: item.sourceAppName,
                sourceBundleIdentifier: item.sourceBundleIdentifier,
                copiedAt: item.copiedAt,
                firstCopiedAt: item.firstCopiedAt,
                byteSize: item.byteSize,
                isFavorite: item.isFavorite,
                tagIDs: item.tags.map(String.init),
                tagNames: item.tags.compactMap { tagNamesByID[$0] },
                copyCount: item.copyCount,
                linkPreviewDetails: archivePreviewDetails,
                copySequenceID: item.copySequenceID,
                copySequenceOrder: item.copySequenceOrder,
                favoriteOrder: item.favoriteOrder,
                tagOrders: item.tagOrders.isEmpty
                    ? nil
                    : Dictionary(uniqueKeysWithValues: item.tagOrders.map { (String($0.key), $0.value) }),
                sensitivity: item.sensitivity?.rawValue,
                modifiedAt: exportedRevisions == nil ? nil : item.modifiedAt,
                lastAction: exportedRevisions == nil ? nil : bundle.lastAction?.rawValue,
                lastTransformRawValue: exportedRevisions == nil ? nil : bundle.lastTransformRawValue,
                revisions: exportedRevisions
            )
        }

        mutating func exportSourceAsset(
            at path: String?,
            role: AssetRole,
            ownerClipID: UUID,
            requiresEncryption: Bool,
            defaultStem: String
        ) throws -> ExportedAssetReference? {
            guard let sourceURL = try service.validateManagedExportSourceURL(at: path, role: role) else {
                return nil
            }

            let rawBytes = try ImageAssetStore.readAssetData(
                at: sourceURL,
                role: role,
                ownerClipID: ownerClipID,
                requiresEncryption: requiresEncryption
            )
            let sanitizedExtension = ImageAssetStore.plainAssetExtension(
                preferred: sourceURL.pathExtension,
                magicBytes: rawBytes
            )
            let destination = destinationLocation(for: role)

            if let encryptionContext {
                return try writeEncryptedAsset(
                    rawBytes,
                    defaultStem: defaultStem,
                    sanitizedExtension: sanitizedExtension,
                    destinationDirectory: destination.directory,
                    archiveSubdirectory: destination.subdirectory,
                    context: encryptionContext
                )
            }

            return try writePlainAsset(
                rawBytes,
                sourceURL: sourceURL,
                defaultStem: defaultStem,
                sanitizedExtension: sanitizedExtension,
                destinationDirectory: destination.directory,
                archiveSubdirectory: destination.subdirectory
            )
        }

        private func destinationLocation(for role: AssetRole) -> (directory: URL, subdirectory: String) {
            switch role {
            case .image:
                (imagesDirectory, "images")
            case .linkPreview, .linkFavicon:
                (linkPreviewsDirectory, "link-previews")
            }
        }

        private mutating func writeEncryptedAsset(
            _ rawBytes: Data,
            defaultStem: String,
            sanitizedExtension: String,
            destinationDirectory: URL,
            archiveSubdirectory: String,
            context: ArchiveEncryptionContext
        ) throws -> ExportedAssetReference {
            let fileName = "\(defaultStem).enc"
            let relativePath = "assets/\(archiveSubdirectory)/\(fileName)"
            let sealedBytes = try ClipBookArchiveService.sealEntry(
                rawBytes,
                context: context,
                relativePath: relativePath
            )
            let destinationURL = destinationDirectory.appendingPathComponent(fileName, isDirectory: false)
            try ClipBookArchiveService.writePrivateFile(sealedBytes, to: destinationURL)
            expectedAssets[relativePath] = ContentDigest.sha256(sealedBytes)
            return ExportedAssetReference(relativePath: relativePath, plainExtension: sanitizedExtension)
        }

        private mutating func writePlainAsset(
            _ rawBytes: Data,
            sourceURL: URL,
            defaultStem: String,
            sanitizedExtension: String,
            destinationDirectory: URL,
            archiveSubdirectory: String
        ) throws -> ExportedAssetReference {
            // A picture shared by several items is written once.
            let digest = ContentDigest.sha256(rawBytes)
            if let existing = plainAssetsByDirectoryAndDigest[archiveSubdirectory]?[digest] {
                return existing
            }
            let baseStem = sourceURL.deletingPathExtension().lastPathComponent.nilIfEmpty ?? defaultStem
            var fileName = "\(baseStem).\(sanitizedExtension)"
            var disambiguator = 1
            while usedPlainFileNames.contains("\(archiveSubdirectory)/\(fileName)".lowercased()) {
                fileName = "\(baseStem)-\(disambiguator).\(sanitizedExtension)"
                disambiguator += 1
            }
            usedPlainFileNames.insert("\(archiveSubdirectory)/\(fileName)".lowercased())
            let relativePath = "assets/\(archiveSubdirectory)/\(fileName)"
            let destinationURL = destinationDirectory.appendingPathComponent(fileName, isDirectory: false)
            try ClipBookArchiveService.writePrivateFile(rawBytes, to: destinationURL)
            let reference = ExportedAssetReference(relativePath: relativePath, plainExtension: nil)
            plainAssetsByDirectoryAndDigest[archiveSubdirectory, default: [:]][digest] = reference
            return reference
        }
    }

    // MARK: - Import Session

    private nonisolated struct ArchiveImportSession {
        let service: ClipBookArchiveService
        let archiveURL: URL
        let historyStore: any HistoryStore
        let encryptionContext: ArchiveEncryptionContext?
        let readBudget: ArchiveReadBudget
        var tagIDsByArchiveID: [String: Tag.ID] = [:]
        var tagNamesByID: [Tag.ID: String] = [:]
        let rollbackDirectory: URL
        let existingImagesByStem: [String: [URL]]
        let existingPreviewsByStem: [String: [URL]]
        var backedUpRoles: Set<String> = []
        var backedUpFiles: [BackedUpFile] = []
        var writtenFilesByRoleKey: [String: URL] = [:]

        mutating func makeClipboardItem(from archiveItem: ClipBookArchiveItem) throws -> ClipboardItem {
            let payloads = try readPayloads(for: archiveItem)
            var provisionalCandidate = buildProvisionalItem(from: archiveItem, imagePayload: payloads.image)
            let shouldEncrypt = SensitiveContent.shouldEncryptAtRest(provisionalCandidate)

            provisionalCandidate.assetPath = try stageAsset(
                payload: payloads.image,
                role: .image,
                itemID: archiveItem.id,
                stem: archiveItem.id.uuidString,
                shouldEncrypt: shouldEncrypt
            )

            let stagedPreviewPath = try stageAsset(
                payload: payloads.previewImage,
                role: .linkPreview,
                itemID: archiveItem.id,
                stem: "\(archiveItem.id.uuidString)-preview",
                shouldEncrypt: shouldEncrypt
            )
            let stagedFaviconPath = try stageAsset(
                payload: payloads.favicon,
                role: .linkFavicon,
                itemID: archiveItem.id,
                stem: "\(archiveItem.id.uuidString)-favicon",
                shouldEncrypt: shouldEncrypt
            )
            if let details = archiveItem.linkPreviewDetails {
                provisionalCandidate.linkPreviewDetails = LinkPreviewDetails(
                    url: details.url,
                    title: details.title,
                    description: details.description,
                    imagePath: stagedPreviewPath,
                    faviconPath: stagedFaviconPath,
                    fetchedAt: details.fetchedAt
                )
            }

            return provisionalCandidate
        }

        mutating func stageAsset(
            payload: ImportedAssetPayload?,
            role: AssetRole,
            itemID: UUID,
            stem: String,
            shouldEncrypt: Bool
        ) throws -> String? {
            let fileManager = FileManager.default
            let roleKey = "\(role.rawValue):\(itemID.uuidString.lowercased())"
            let existingFilesByStem = (role == .image) ? existingImagesByStem : existingPreviewsByStem

            if backedUpRoles.insert(roleKey).inserted {
                if let existingURLs = existingFilesByStem[stem.lowercased()] {
                    for existingURL in existingURLs where fileManager.fileExists(atPath: existingURL.path) {
                        let backupURL = rollbackDirectory.appendingPathComponent(
                            "\(UUID().uuidString)-\(existingURL.lastPathComponent)",
                            isDirectory: false
                        )
                        try fileManager.moveItem(at: existingURL, to: backupURL)
                        backedUpFiles.append(BackedUpFile(originalURL: existingURL, backupURL: backupURL))
                    }
                }
            } else if let previouslyWrittenURL = writtenFilesByRoleKey.removeValue(forKey: roleKey) {
                ImageAssetStore.secureUnlink(at: previouslyWrittenURL)
            }

            guard let payload else {
                return nil
            }

            let writtenURL: URL
            if shouldEncrypt {
                writtenURL = try historyStore.writeManagedAsset(
                    pngData: payload.bytes,
                    role: role,
                    clipID: itemID,
                    encrypted: true,
                    preferredPlainExtension: nil,
                    sync: false
                )
            } else {
                let ext = ImageAssetStore.plainAssetExtension(
                    preferred: payload.preferredExtension,
                    magicBytes: payload.bytes
                )
                writtenURL = try historyStore.writeManagedAsset(
                    pngData: payload.bytes,
                    role: role,
                    clipID: itemID,
                    encrypted: false,
                    preferredPlainExtension: ext,
                    sync: false
                )
            }
            writtenFilesByRoleKey[roleKey] = writtenURL
            return writtenURL.path
        }

        func rollbackStagedFiles(using fileManager: FileManager) {
            for writtenURL in writtenFilesByRoleKey.values {
                ImageAssetStore.secureUnlink(at: writtenURL)
            }
            for backedUp in backedUpFiles.reversed() {
                if fileManager.fileExists(atPath: backedUp.originalURL.path) {
                    ImageAssetStore.secureUnlink(at: backedUp.originalURL)
                }
                try? fileManager.moveItem(at: backedUp.backupURL, to: backedUp.originalURL)
            }
        }

        private func readPayloads(
            for archiveItem: ClipBookArchiveItem
        ) throws -> (image: ImportedAssetPayload?, previewImage: ImportedAssetPayload?, favicon: ImportedAssetPayload?) {
            let imagePayload = try service.readArchiveAssetPayload(
                relativePath: archiveItem.assetPath,
                preferredExtension: archiveItem.assetExtension,
                in: archiveURL,
                encryptionContext: encryptionContext,
                readBudget: readBudget
            )
            guard let details = archiveItem.linkPreviewDetails else {
                return (imagePayload, nil, nil)
            }
            let previewImagePayload = try service.readArchiveAssetPayload(
                relativePath: details.imagePath,
                preferredExtension: details.imageExtension,
                in: archiveURL,
                encryptionContext: encryptionContext,
                readBudget: readBudget
            )
            let faviconPayload = try service.readArchiveAssetPayload(
                relativePath: details.faviconPath,
                preferredExtension: details.faviconExtension,
                in: archiveURL,
                encryptionContext: encryptionContext,
                readBudget: readBudget
            )
            return (imagePayload, previewImagePayload, faviconPayload)
        }

        private func buildProvisionalItem(
            from archiveItem: ClipBookArchiveItem,
            imagePayload: ImportedAssetPayload?
        ) -> ClipboardItem {
            let tagIDs = archiveItem.tagIDs.compactMap { tagIDsByArchiveID[$0] }
            var tagOrders: [Tag.ID: Int] = [:]
            for (archiveTagID, order) in archiveItem.tagOrders ?? [:] {
                if let tagID = tagIDsByArchiveID[archiveTagID] {
                    tagOrders[tagID] = order
                }
            }
            let tagNames = tagIDs.compactMap { tagNamesByID[$0] }
            let kind = ClipboardKind(rawValue: archiveItem.kind) ?? .text
            let rtfData = archiveItem.rtfBase64.flatMap { Data(base64Encoded: $0) }
            let sensitivity = archiveItem.sensitivity.flatMap(ItemSensitivity.init(rawValue:))

            let provisionalPreviewDetails = archiveItem.linkPreviewDetails.map { details in
                LinkPreviewDetails(
                    url: details.url,
                    title: details.title,
                    description: details.description,
                    imagePath: nil,
                    faviconPath: nil,
                    fetchedAt: details.fetchedAt
                )
            }

            let imageDimensions = (kind == .image) ? imagePayload.flatMap { ClipboardItem.pixelDimensions(of: $0.bytes) } : nil
            let imageDigest = (kind == .image) ? imagePayload.map { historyStore.computeImageDigest(forPNGData: $0.bytes) } : nil
            let searchText = ClipboardItem.makeSearchText(
                title: archiveItem.title,
                text: archiveItem.text,
                filePaths: archiveItem.filePaths,
                tagNames: tagNames,
                sourceAppName: archiveItem.sourceAppName,
                linkPreviewDetails: provisionalPreviewDetails,
                qrCodeText: archiveItem.qrCodeText
            )

            return ClipboardItem(
                id: archiveItem.id,
                kind: kind,
                title: archiveItem.title,
                text: archiveItem.text,
                qrCodeText: archiveItem.qrCodeText,
                rtfData: rtfData,
                html: archiveItem.html,
                assetPath: nil,
                imageDigest: imageDigest,
                imageWidth: imageDimensions?.width,
                imageHeight: imageDimensions?.height,
                filePaths: archiveItem.filePaths,
                sourceAppName: archiveItem.sourceAppName,
                sourceBundleIdentifier: archiveItem.sourceBundleIdentifier,
                copiedAt: archiveItem.copiedAt,
                firstCopiedAt: archiveItem.firstCopiedAt,
                byteSize: archiveItem.byteSize,
                isFavorite: archiveItem.isFavorite,
                tags: tagIDs,
                searchText: searchText,
                copyCount: archiveItem.copyCount,
                linkPreviewDetails: provisionalPreviewDetails,
                copySequenceID: archiveItem.copySequenceID,
                copySequenceOrder: archiveItem.copySequenceOrder,
                favoriteOrder: archiveItem.favoriteOrder,
                tagOrders: tagOrders,
                sensitivity: sensitivity
            )
        }
    }

    // MARK: - Manifest & Encryption Validation

    func readValidatedManifest(
        at archiveURL: URL
    ) throws -> (manifest: ClipBookArchiveManifest, rawBytes: Data) {
        try readValidatedManifest(at: archiveURL, container: try Self.containerKind(of: archiveURL))
    }

    func readValidatedManifest(
        at archiveURL: URL,
        container: ArchiveContainerKind
    ) throws -> (manifest: ClipBookArchiveManifest, rawBytes: Data) {
        let rawBytes: Data
        switch container {
        case .directory:
            guard let manifestURL = try validateContainedRegularFile(
                in: archiveURL,
                relativePath: "manifest.json",
                missingBehavior: .throwMissingFile
            ) else {
                throw ClipBookArchiveError.missingFile("manifest.json")
            }
            rawBytes = try Self.readRegularFileNoFollow(
                at: manifestURL,
                relativePath: "manifest.json",
                maxBytes: Self.maxManifestBytes
            )
        case .singleFile:
            rawBytes = try Self.readManifestFromSingleFile(at: archiveURL)
        }

        let manifest = try Self.makeDecoder().decode(ClipBookArchiveManifest.self, from: rawBytes)
        guard (Self.plainFormatVersion...Self.encryptedFormatVersion).contains(manifest.formatVersion) else {
            throw ClipBookArchiveError.unsupportedVersion(manifest.formatVersion)
        }

        let expectsEncryption = Self.isEncryptedFormatVersion(manifest.formatVersion)
        guard (manifest.encryption != nil) == expectsEncryption else {
            throw ClipBookArchiveError.corruptedEncryptedArchive("manifest.json")
        }

        return (manifest, rawBytes)
    }

    func validateEncryptionParameters(
        _ encryption: ClipBookArchiveEncryptionMetadata
    ) throws -> Data {
        let minIterations = allowTestIterations
            ? HistoryCrypto.minimumTestKDFIterations
            : HistoryCrypto.minimumProductionKDFIterations
        guard encryption.kdf == "PBKDF2-HMAC-SHA256",
              encryption.algorithm == "AES-256-GCM",
              let salt = Data(base64Encoded: encryption.saltBase64),
              salt.count == HistoryCrypto.archiveSaltByteCount,
              (minIterations...HistoryCrypto.maximumKDFIterations).contains(encryption.iterations) else {
            throw ClipBookArchiveError.invalidKeyParameters
        }
        return salt
    }

    func validateAndDeriveArchiveKeys(
        encryption: ClipBookArchiveEncryptionMetadata,
        passphrase: String?
    ) throws -> ClipBookArchiveDerivedKeys {
        let salt = try validateEncryptionParameters(encryption)
        guard let verifier = Data(base64Encoded: encryption.keyVerifierBase64),
              verifier.count == SHA256.byteCount else {
            throw ClipBookArchiveError.corruptedEncryptedArchive("manifest.json")
        }

        guard let passphrase else {
            throw ClipBookArchiveError.passphraseRequired
        }
        let nfcPassphrase = passphrase.precomposedStringWithCanonicalMapping
        guard !nfcPassphrase.isEmpty else {
            throw ClipBookArchiveError.emptyPassphrase
        }

        let archiveKeys: ClipBookArchiveDerivedKeys
        do {
            archiveKeys = try HistoryCrypto.deriveArchiveKeys(
                passphrase: nfcPassphrase,
                salt: salt,
                iterations: encryption.iterations,
                archiveID: encryption.archiveID,
                allowTestIterations: allowTestIterations
            )
        } catch HistoryStoreError.invalidArchiveKeyParameters {
            throw ClipBookArchiveError.invalidKeyParameters
        }

        guard HistoryCrypto.verifyArchiveKeyVerifier(
            verifier,
            verifierKey: archiveKeys.verifierHMACKey,
            archiveID: encryption.archiveID
        ) else {
            throw ClipBookArchiveError.incorrectPassphrase
        }
        return archiveKeys
    }

    /// Opens a sealed entry within the per-entry cap. The bytes a compressed
    /// entry grows to beyond its sealed size are charged to the cumulative
    /// budget before each chunk is kept, since the sealed size has been
    /// charged already.
    private func openSealedEntry(
        _ sealedBytes: Data,
        relativePath: String,
        context: ArchiveEncryptionContext,
        readBudget: ArchiveReadBudget
    ) throws -> Data {
        var chargedBytes = sealedBytes.count
        do {
            return try HistoryCrypto.openArchiveEntry(
                sealedBytes,
                key: context.keys.aeadKey,
                archiveID: context.archiveID,
                manifestDigest: context.manifestDigest,
                relativePath: relativePath,
                maxOutputBytes: Int(Self.maxArchiveEntryBytes),
                willProduceOutput: { outputBytes in
                    if outputBytes > chargedBytes {
                        try readBudget.consume(UInt64(outputBytes - chargedBytes))
                        chargedBytes = outputBytes
                    }
                }
            )
        } catch let error as ClipBookArchiveError {
            throw error
        } catch RevisionBlobCodecError.outputLimitExceeded {
            throw ClipBookArchiveError.archiveLimitExceeded
        } catch {
            throw ClipBookArchiveError.corruptedEncryptedArchive(relativePath)
        }
    }

    func readAndOpenEncryptedJSON<T: Decodable>(
        _ type: T.Type,
        in archiveURL: URL,
        relativePath: String,
        context: ArchiveEncryptionContext,
        decoder: JSONDecoder,
        readBudget: ArchiveReadBudget
    ) throws -> T {
        guard let fileURL = try validateContainedRegularFile(
            in: archiveURL,
            relativePath: relativePath,
            missingBehavior: .throwMissingFile
        ) else {
            throw ClipBookArchiveError.missingFile(relativePath)
        }
        let decryptedBytes: Data = try {
            let sealedBytes = try Self.readRegularFileNoFollow(
                at: fileURL,
                relativePath: relativePath,
                readBudget: readBudget
            )
            return try openSealedEntry(
                sealedBytes,
                relativePath: relativePath,
                context: context,
                readBudget: readBudget
            )
        }()
        do {
            return try decoder.decode(type, from: decryptedBytes)
        } catch {
            throw ClipBookArchiveError.corruptedEncryptedArchive(relativePath)
        }
    }

    func readArchiveAssetPayload(
        relativePath: String?,
        preferredExtension: String?,
        in archiveURL: URL,
        encryptionContext: ArchiveEncryptionContext?,
        readBudget: ArchiveReadBudget
    ) throws -> ImportedAssetPayload? {
        guard let relativePath, !relativePath.isEmpty else {
            return nil
        }

        if let encryptionContext {
            guard let sourceURL = try validateContainedRegularFile(
                in: archiveURL,
                relativePath: relativePath,
                missingBehavior: .throwCorruptedArchive
            ) else {
                throw ClipBookArchiveError.corruptedEncryptedArchive(relativePath)
            }
            let sealedBytes = try Self.readRegularFileNoFollow(
                at: sourceURL,
                relativePath: relativePath,
                readBudget: readBudget
            )
            let decryptedBytes = try openSealedEntry(
                sealedBytes,
                relativePath: relativePath,
                context: encryptionContext,
                readBudget: readBudget
            )
            return ImportedAssetPayload(bytes: decryptedBytes, preferredExtension: preferredExtension)
        } else {
            guard let sourceURL = try validateContainedRegularFile(
                in: archiveURL,
                relativePath: relativePath,
                missingBehavior: .returnNil
            ) else {
                return nil
            }
            let rawBytes = try Self.readRegularFileNoFollow(
                at: sourceURL,
                relativePath: relativePath,
                readBudget: readBudget
            )
            let ext = URL(fileURLWithPath: relativePath).pathExtension
            return ImportedAssetPayload(bytes: rawBytes, preferredExtension: ext)
        }
    }

    func verifyExpectedAssetsInventory(
        expectedAssets: [String: String],
        items: [ClipBookArchiveItem],
        in archiveURL: URL
    ) throws {
        var referencedPaths = Set<String>()
        for item in items {
            if let assetPath = item.assetPath, !assetPath.isEmpty {
                referencedPaths.insert(assetPath)
            }
            if let details = item.linkPreviewDetails {
                if let imagePath = details.imagePath, !imagePath.isEmpty {
                    referencedPaths.insert(imagePath)
                }
                if let faviconPath = details.faviconPath, !faviconPath.isEmpty {
                    referencedPaths.insert(faviconPath)
                }
            }
        }

        guard Set(expectedAssets.keys) == referencedPaths else {
            throw ClipBookArchiveError.corruptedEncryptedArchive("expectedAssets")
        }

        for (relativePath, expectedHex) in expectedAssets {
            guard Self.isValidLowercaseSHA256Hex(expectedHex) else {
                throw ClipBookArchiveError.corruptedEncryptedArchive(relativePath)
            }
            guard let fileURL = try validateContainedRegularFile(
                in: archiveURL,
                relativePath: relativePath,
                missingBehavior: .throwCorruptedArchive
            ) else {
                throw ClipBookArchiveError.corruptedEncryptedArchive(relativePath)
            }
            let actualHex = try Self.sha256HexNoFollow(at: fileURL, relativePath: relativePath)
            guard actualHex == expectedHex else {
                throw ClipBookArchiveError.corruptedEncryptedArchive(relativePath)
            }
        }
    }

    // MARK: - Containment & Symlink Validation

    func validateManagedExportSourceURL(
        at path: String?,
        role: AssetRole
    ) throws -> URL? {
        guard let path, !path.isEmpty else {
            return nil
        }

        guard !path.hasSuffix("/") else {
            throw ClipBookArchiveError.invalidAssetPath(path)
        }
        let rawSegments = path.split(separator: "/", omittingEmptySubsequences: true)
        if rawSegments.contains(where: { $0 == "." || $0 == ".." }) {
            throw ClipBookArchiveError.invalidAssetPath(path)
        }

        let expectedSubdirName = (role == .image) ? "Images" : "LinkPreviews"
        let expectedParentDir = supportDirectory.appendingPathComponent(expectedSubdirName, isDirectory: true)

        var expectedDirStat = stat()
        if Darwin.lstat(expectedParentDir.path, &expectedDirStat) == 0,
           (expectedDirStat.st_mode & S_IFMT) != S_IFDIR {
            throw ClipBookArchiveError.invalidAssetPath(path)
        }

        let sourceURL = URL(fileURLWithPath: path, isDirectory: false)
        let sourceParentURL = sourceURL.deletingLastPathComponent()

        var parentStat = stat()
        if Darwin.lstat(sourceParentURL.path, &parentStat) == 0,
           (parentStat.st_mode & S_IFMT) != S_IFDIR {
            throw ClipBookArchiveError.invalidAssetPath(path)
        }

        var sourceStat = stat()
        let sourceLstatResult = Darwin.lstat(sourceURL.path, &sourceStat)
        let sourceLstatErrno = errno
        if sourceLstatResult == 0, (sourceStat.st_mode & S_IFMT) == S_IFLNK {
            throw ClipBookArchiveError.invalidAssetPath(path)
        }

        let canonicalSupportDir = ImageAssetStore.canonicalDirectoryURL(supportDirectory)
        let canonicalExpectedParent = canonicalSupportDir
            .appendingPathComponent(expectedSubdirName, isDirectory: true)
            .standardizedFileURL
        let canonicalActualParent = ImageAssetStore.canonicalDirectoryURL(sourceParentURL)
        guard canonicalActualParent == canonicalExpectedParent else {
            throw ClipBookArchiveError.invalidAssetPath(path)
        }

        if sourceLstatResult != 0 {
            if sourceLstatErrno == ENOENT, !FileManager.default.fileExists(atPath: sourceURL.path) {
                return nil
            }
            throw ClipBookArchiveError.invalidAssetPath(path)
        }

        guard (sourceStat.st_mode & S_IFMT) == S_IFREG else {
            throw ClipBookArchiveError.invalidAssetPath(path)
        }

        return sourceURL
    }

    func validateContainedRegularFile(
        in archiveURL: URL,
        relativePath: String,
        missingBehavior: MissingFileBehavior
    ) throws -> URL? {
        let rawComponents = try Self.splitValidatedRelativeComponents(relativePath)

        var archiveRootStat = stat()
        if Darwin.lstat(archiveURL.path, &archiveRootStat) == 0,
           (archiveRootStat.st_mode & S_IFMT) == S_IFLNK {
            throw ClipBookArchiveError.invalidAssetPath(relativePath)
        }

        var currentDirectoryURL = URL(fileURLWithPath: archiveURL.path, isDirectory: true)
        var targetURL = URL(fileURLWithPath: archiveURL.path, isDirectory: false)

        for (index, rawComponent) in rawComponents.enumerated() {
            let component = String(rawComponent)
            let isLeaf = (index == rawComponents.count - 1)
            let candidateURL = currentDirectoryURL.appendingPathComponent(component, isDirectory: false)

            var componentStat = stat()
            if Darwin.lstat(candidateURL.path, &componentStat) == 0 {
                let mode = componentStat.st_mode & S_IFMT
                if isLeaf ? mode != S_IFREG : mode != S_IFDIR {
                    throw ClipBookArchiveError.invalidAssetPath(relativePath)
                }
            } else if errno != ENOENT && errno != ENOTDIR {
                throw ClipBookArchiveError.invalidAssetPath(relativePath)
            }

            if isLeaf {
                targetURL = candidateURL
            } else {
                currentDirectoryURL = currentDirectoryURL.appendingPathComponent(component, isDirectory: true)
            }
        }

        guard FileManager.default.fileExists(atPath: targetURL.path) else {
            switch missingBehavior {
            case .returnNil:
                return nil
            case .throwMissingFile:
                throw ClipBookArchiveError.missingFile(relativePath)
            case .throwCorruptedArchive:
                throw ClipBookArchiveError.corruptedEncryptedArchive(relativePath)
            }
        }

        let canonicalArchiveRoot = archiveURL.resolvingSymlinksInPath().standardizedFileURL.path
        let canonicalArchivePrefix = canonicalArchiveRoot.hasSuffix("/")
            ? canonicalArchiveRoot
            : (canonicalArchiveRoot + "/")
        let resolvedTargetURL = targetURL.resolvingSymlinksInPath().standardizedFileURL
        guard resolvedTargetURL.path.hasPrefix(canonicalArchivePrefix) else {
            throw ClipBookArchiveError.invalidAssetPath(relativePath)
        }

        return resolvedTargetURL
    }

    static func splitValidatedRelativeComponents(_ relativePath: String) throws -> [Substring] {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/") else {
            throw ClipBookArchiveError.invalidAssetPath(relativePath)
        }

        let rawComponents = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard !rawComponents.isEmpty else {
            throw ClipBookArchiveError.invalidAssetPath(relativePath)
        }
        for component in rawComponents {
            if component.isEmpty || component == "." || component == ".." {
                throw ClipBookArchiveError.invalidAssetPath(relativePath)
            }
        }
        return rawComponents
    }

    // MARK: - Archive Containers

    nonisolated enum ArchiveContainerKind: Sendable {
        case directory
        case singleFile
    }

    /// Whether the archive is a folder or a single file. A symbolic link, or
    /// anything but a file or a folder, is refused.
    static func containerKind(of archiveURL: URL) throws -> ArchiveContainerKind {
        var archiveStat = stat()
        guard Darwin.lstat(archiveURL.path, &archiveStat) == 0 else {
            let lstatErrno = errno
            if lstatErrno == ENOENT || lstatErrno == ENOTDIR {
                throw ClipBookArchiveError.missingFile(archiveURL.lastPathComponent)
            }
            throw POSIXError(POSIXErrorCode(rawValue: lstatErrno) ?? .EIO)
        }
        switch archiveStat.st_mode & S_IFMT {
        case S_IFDIR:
            return .directory
        case S_IFREG:
            return .singleFile
        default:
            throw ClipBookArchiveError.invalidAssetPath(archiveURL.lastPathComponent)
        }
    }

    // MARK: - Single-File Archives

    // The first bytes of an LZFSE stream written by AppleArchive: "pbze".
    private static let compressedStreamMagic: [UInt8] = [0x70, 0x62, 0x7A, 0x65]

    /// Whether the file begins with the magic of a compressed stream.
    private static func startsWithCompressedStreamMagic(_ fileDescriptor: FileDescriptor) throws -> Bool {
        var magic = [UInt8](repeating: 0, count: compressedStreamMagic.count)
        let magicCount = try magic.withUnsafeMutableBytes { rawBuffer in
            try fileDescriptor.read(fromAbsoluteOffset: 0, into: rawBuffer)
        }
        return magicCount == compressedStreamMagic.count && magic == compressedStreamMagic
    }

    private static var pathKey: ArchiveHeader.FieldKey { ArchiveHeader.FieldKey("PAT") }
    private static var typeKey: ArchiveHeader.FieldKey { ArchiveHeader.FieldKey("TYP") }
    private static var modeKey: ArchiveHeader.FieldKey { ArchiveHeader.FieldKey("MOD") }
    private static var dataKey: ArchiveHeader.FieldKey { ArchiveHeader.FieldKey("DAT") }

    /// Counts the entries of an archive being read and adds up the data they
    /// declare, before any of it is read, so that an archive cannot ask for
    /// more than the caps allow.
    private nonisolated struct ArchiveHeaderLimits {
        private(set) var headerCount = 0
        private var totalBytes: UInt64 = 0

        mutating func admit(_ header: ArchiveHeader) throws {
            headerCount += 1
            guard headerCount <= ClipBookArchiveService.maxArchiveHeaderCount else {
                throw ClipBookArchiveError.archiveLimitExceeded
            }

            // Every blob counts, whether it is read or skipped.
            var headerBytes: UInt64 = 0
            for field in header {
                guard case .blob(_, let size, _) = field else {
                    continue
                }
                let (sum, overflow) = headerBytes.addingReportingOverflow(size)
                guard !overflow, sum <= ClipBookArchiveService.maxArchiveEntryBytes else {
                    throw ClipBookArchiveError.archiveLimitExceeded
                }
                headerBytes = sum
            }
            let (total, overflow) = totalBytes.addingReportingOverflow(headerBytes)
            guard !overflow, total <= ClipBookArchiveService.maxTotalExtractedBytes else {
                throw ClipBookArchiveError.archiveLimitExceeded
            }
            totalBytes = total
        }
    }

    private nonisolated struct SingleFileEntry {
        enum Kind {
            case file
            case directory
            case metadata
        }

        let kind: Kind
        let path: String
        let blobs: [(key: ArchiveHeader.FieldKey, size: UInt64)]
    }

    private static func posixError(_ error: Errno) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: error.rawValue) ?? .EIO)
    }

    /// Opens the archive without following a link, checks that it starts with
    /// the compressed stream's magic, and runs `body` over its entries. The
    /// decoding runs on one thread, so a damaged stream cannot start a pool of
    /// workers. Only headers and blobs are read: nothing is extracted by the
    /// framework, which would follow the archive's own idea of where files go.
    private static func withDecodedArchiveStream<T>(
        at archiveURL: URL,
        _ body: (ArchiveStream) throws -> T
    ) throws -> T {
        let archiveName = archiveURL.lastPathComponent
        let fileDescriptor: FileDescriptor
        do {
            fileDescriptor = try FileDescriptor.open(
                FilePath(archiveURL.path),
                .readOnly,
                options: [.noFollow]
            )
        } catch let error as Errno {
            switch error.rawValue {
            case ELOOP:
                throw ClipBookArchiveError.invalidAssetPath(archiveName)
            case ENOENT:
                throw ClipBookArchiveError.missingFile(archiveName)
            default:
                throw posixError(error)
            }
        }
        defer {
            try? fileDescriptor.close()
        }

        var archiveStat = stat()
        guard Darwin.fstat(fileDescriptor.rawValue, &archiveStat) == 0,
              (archiveStat.st_mode & S_IFMT) == S_IFREG else {
            throw ClipBookArchiveError.invalidAssetPath(archiveName)
        }

        let hasMagic: Bool
        do {
            hasMagic = try startsWithCompressedStreamMagic(fileDescriptor)
        } catch let error as Errno {
            throw posixError(error)
        }
        guard hasMagic else {
            throw ClipBookArchiveError.corruptedArchive
        }

        do {
            return try ArchiveByteStream.withFileStream(fd: fileDescriptor, automaticClose: false) { fileStream in
                try ArchiveByteStream.withDecompressionStream(readingFrom: fileStream, threadCount: 1) { decompressed in
                    try ArchiveStream.withDecodeStream(readingFrom: decompressed, threadCount: 1) { decoded in
                        try body(decoded)
                    }
                }
            }
        } catch is ArchiveError {
            throw ClipBookArchiveError.corruptedArchive
        }
    }

    /// What an entry is, as far as a single-file archive may hold. A folder, a
    /// file and the metadata an archiver adds are accepted; a link of any kind,
    /// a device, a pipe or a socket is not. A header with no fields is ignored.
    private static func parseEntry(_ header: ArchiveHeader) throws -> SingleFileEntry? {
        if header.isEmpty {
            return nil
        }

        var path: String?
        var blobs: [(key: ArchiveHeader.FieldKey, size: UInt64)] = []
        var hasSharedDataCluster = false
        for field in header {
            let key = field.key
            switch field {
            case .string(_, let value) where key == pathKey:
                path = value
            case .blob(_, let size, _):
                blobs.append((key, size))
            default:
                break
            }
            switch key.description {
            case "LNK":
                throw ClipBookArchiveError.invalidAssetPath(path ?? "")
            case "HLC", "CLC", "SLC":
                hasSharedDataCluster = true
            default:
                break
            }
        }

        guard let type = header.entryType else {
            throw ClipBookArchiveError.invalidAssetPath(path ?? "")
        }
        if type == .metadata {
            return SingleFileEntry(kind: .metadata, path: path ?? "", blobs: blobs)
        }
        guard type == .regularFile || type == .directory,
              let path,
              !path.utf8.contains(0) else {
            throw ClipBookArchiveError.invalidAssetPath(path ?? "")
        }
        if type == .directory {
            return SingleFileEntry(kind: .directory, path: path, blobs: blobs)
        }
        // A hard link or a clone is a file that holds no data of its own, and
        // the data it names is not part of what this reads.
        if hasSharedDataCluster, !blobs.contains(where: { $0.key == dataKey }) {
            throw ClipBookArchiveError.invalidAssetPath(path)
        }
        return SingleFileEntry(kind: .file, path: path, blobs: blobs)
    }

    /// Reads one blob a chunk at a time, so no more is held than a chunk, and
    /// hands each chunk to `consume`.
    private static func readBlob(
        key: ArchiveHeader.FieldKey,
        size: UInt64,
        from stream: ArchiveStream,
        consume: (UnsafeRawBufferPointer) throws -> Void
    ) throws {
        let chunkSize = 1024 * 1024
        var buffer = [UInt8](repeating: 0, count: Int(min(size, UInt64(chunkSize))))
        var remaining = size
        while remaining > 0 {
            let count = Int(min(remaining, UInt64(buffer.count)))
            try buffer.withUnsafeMutableBytes { rawBuffer in
                try stream.readBlob(key: key, into: UnsafeMutableRawBufferPointer(rebasing: rawBuffer[..<count]))
            }
            try buffer.withUnsafeBytes { rawBuffer in
                try consume(UnsafeRawBufferPointer(rebasing: rawBuffer[..<count]))
            }
            remaining -= UInt64(count)
        }
    }

    /// Reads the blobs of an entry up to and including its data, handing the
    /// data to `consume`. Blobs after the data are left for the next header to
    /// skip, and an entry with no data hands nothing over.
    private static func readEntryData(
        of entry: SingleFileEntry,
        from stream: ArchiveStream,
        consume: (UnsafeRawBufferPointer) throws -> Void
    ) throws {
        guard entry.blobs.contains(where: { $0.key == dataKey }) else {
            return
        }
        for blob in entry.blobs {
            if blob.key == dataKey {
                try readBlob(key: blob.key, size: blob.size, from: stream, consume: consume)
                return
            }
            // A blob ahead of the data, such as extended attributes, has to be
            // read past before the data can be.
            try readBlob(key: blob.key, size: blob.size, from: stream) { _ in }
        }
    }

    /// The bytes of manifest.json, read from the start of a single-file
    /// archive without extracting anything.
    private static func readManifestFromSingleFile(at archiveURL: URL) throws -> Data {
        try withDecodedArchiveStream(at: archiveURL) { stream in
            var limits = ArchiveHeaderLimits()
            while let header = try stream.readHeader() {
                try limits.admit(header)
                guard let entry = try parseEntry(header),
                      entry.kind == .file,
                      entry.path == "manifest.json" else {
                    continue
                }
                guard let dataBlob = entry.blobs.first(where: { $0.key == dataKey }) else {
                    throw ClipBookArchiveError.corruptedArchive
                }
                guard dataBlob.size <= maxManifestBytes else {
                    throw ClipBookArchiveError.archiveLimitExceeded
                }
                var manifestBytes = Data()
                try readEntryData(of: entry, from: stream) { chunk in
                    manifestBytes.append(contentsOf: chunk)
                }
                return manifestBytes
            }
            throw ClipBookArchiveError.missingFile("manifest.json")
        }
    }

    /// Writes the files of a single-file archive into the empty folder
    /// `rootURL`. Each file is created new, without following a link, so an
    /// entry cannot land on one another entry made, or outside the folder.
    private static func extractSingleFileArchive(at archiveURL: URL, into rootURL: URL) throws {
        try withDecodedArchiveStream(at: archiveURL) { stream in
            var limits = ArchiveHeaderLimits()
            while let header = try stream.readHeader() {
                try limits.admit(header)
                guard let entry = try parseEntry(header) else {
                    continue
                }
                switch entry.kind {
                case .metadata:
                    continue
                case .directory:
                    // The folder the archive was made from is not part of it.
                    if entry.path.isEmpty || entry.path == "." {
                        continue
                    }
                    for directoryPath in try extractedDirectoryPaths(
                        forRelativePath: entry.path,
                        under: rootURL.path,
                        includingLeaf: true
                    ) {
                        try ensureExtractedDirectory(atPath: directoryPath, relativePath: entry.path)
                    }
                case .file:
                    try extractFileEntry(entry, from: stream, under: rootURL.path)
                }
            }
            guard limits.headerCount > 0 else {
                throw ClipBookArchiveError.corruptedArchive
            }
        }
    }

    private static func extractedDirectoryPaths(
        forRelativePath relativePath: String,
        under rootPath: String,
        includingLeaf: Bool
    ) throws -> [String] {
        let components = try splitValidatedRelativeComponents(relativePath)
        var paths: [String] = []
        var currentPath = rootPath
        for component in includingLeaf ? components[...] : components.dropLast() {
            currentPath += "/\(component)"
            paths.append(currentPath)
        }
        return paths
    }

    private static func ensureExtractedDirectory(atPath path: String, relativePath: String) throws {
        if Darwin.mkdir(path, mode_t(0o700)) == 0 {
            return
        }
        let mkdirErrno = errno
        guard mkdirErrno == EEXIST else {
            throw POSIXError(POSIXErrorCode(rawValue: mkdirErrno) ?? .EIO)
        }
        var existingStat = stat()
        guard Darwin.lstat(path, &existingStat) == 0,
              (existingStat.st_mode & S_IFMT) == S_IFDIR else {
            throw ClipBookArchiveError.invalidAssetPath(relativePath)
        }
    }

    private static func extractFileEntry(
        _ entry: SingleFileEntry,
        from stream: ArchiveStream,
        under rootPath: String
    ) throws {
        for directoryPath in try extractedDirectoryPaths(
            forRelativePath: entry.path,
            under: rootPath,
            includingLeaf: false
        ) {
            try ensureExtractedDirectory(atPath: directoryPath, relativePath: entry.path)
        }

        let filePath = rootPath + "/" + entry.path
        let fileDescriptor: FileDescriptor
        do {
            fileDescriptor = try FileDescriptor.open(
                FilePath(filePath),
                .writeOnly,
                options: [.create, .exclusiveCreate, .noFollow],
                permissions: FilePermissions(rawValue: 0o600)
            )
        } catch let error as Errno {
            // A second entry for a path, including one that differs only in case
            // or in how an accent is written, finds the first one there.
            switch error.rawValue {
            case EEXIST, ELOOP, EISDIR, ENOTDIR:
                throw ClipBookArchiveError.invalidAssetPath(entry.path)
            default:
                throw posixError(error)
            }
        }

        var isClosed = false
        defer {
            if !isClosed {
                try? fileDescriptor.close()
            }
        }
        _ = Darwin.fchmod(fileDescriptor.rawValue, mode_t(0o600))
        do {
            try readEntryData(of: entry, from: stream) { chunk in
                _ = try fileDescriptor.writeAll(chunk)
            }
            isClosed = true
            try fileDescriptor.close()
        } catch let error as Errno {
            throw posixError(error)
        }
    }

    /// Packs the staged archive folder into one compressed file next to
    /// `archiveURL` and puts it in place. manifest.json comes first, so the
    /// kind of archive is known from the start of the file.
    static func packArchive(from stagedArchiveURL: URL, to archiveURL: URL) throws {
        let siblingURL = archiveURL.deletingLastPathComponent().appendingPathComponent(
            ".\(archiveURL.lastPathComponent).tmp-\(UUID().uuidString)",
            isDirectory: false
        )
        // Left in place of the old archive when it is swapped out, so this
        // removes that too.
        defer {
            secureRemoveDirectoryTree(at: siblingURL)
        }

        do {
            let fileDescriptor = try FileDescriptor.open(
                FilePath(siblingURL.path),
                .readWrite,
                options: [.create, .exclusiveCreate, .noFollow],
                permissions: FilePermissions(rawValue: 0o600)
            )
            var isClosed = false
            defer {
                if !isClosed {
                    try? fileDescriptor.close()
                }
            }
            guard Darwin.fchmod(fileDescriptor.rawValue, mode_t(0o600)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }

            try ArchiveByteStream.withFileStream(fd: fileDescriptor, automaticClose: false) { fileStream in
                try ArchiveByteStream.withCompressionStream(
                    using: .lzfse,
                    writingTo: fileStream,
                    blockSize: 65_536,
                    threadCount: 1
                ) { compressed in
                    try ArchiveStream.withEncodeStream(writingTo: compressed, threadCount: 1) { encoded in
                        try writeStagedEntries(of: stagedArchiveURL, to: encoded)
                    }
                }
            }

            guard try startsWithCompressedStreamMagic(fileDescriptor) else {
                throw ClipBookArchiveError.corruptedArchive
            }

            if Darwin.fcntl(fileDescriptor.rawValue, F_FULLFSYNC) != 0 {
                _ = Darwin.fsync(fileDescriptor.rawValue)
            }
            isClosed = true
            try fileDescriptor.close()
        } catch let error as Errno {
            throw posixError(error)
        } catch is ArchiveError {
            throw POSIXError(.EIO)
        }

        try replaceArchiveTarget(at: archiveURL, with: siblingURL)
    }

    /// Writes the staged files in a fixed order: manifest.json, the tags, the
    /// history, the folders for assets, then the assets sorted by path.
    private static func writeStagedEntries(of stagedArchiveURL: URL, to stream: ArchiveStream) throws {
        let fileManager = FileManager.default
        for name in [
            "manifest.json",
            "tags.json", "tags.json.enc",
            "history.json", "history.json.enc",
        ] where fileManager.fileExists(atPath: stagedArchiveURL.appendingPathComponent(name).path) {
            try writeFileEntry(
                path: name,
                from: stagedArchiveURL.appendingPathComponent(name, isDirectory: false),
                to: stream
            )
        }

        for directoryPath in ["assets", "assets/images", "assets/link-previews"] {
            let header = ArchiveHeader()
            header.append(.string(key: pathKey, value: directoryPath))
            header.append(.uint(key: typeKey, value: UInt64(ArchiveHeader.EntryType.directory.rawValue)))
            header.append(.uint(key: modeKey, value: 0o700))
            try stream.writeHeader(header)
        }

        var assetPaths: [String] = []
        for subdirectory in ["images", "link-previews"] {
            let directoryURL = stagedArchiveURL.appendingPathComponent("assets/\(subdirectory)", isDirectory: true)
            for name in try fileManager.contentsOfDirectory(atPath: directoryURL.path) {
                assetPaths.append("assets/\(subdirectory)/\(name)")
            }
        }
        for assetPath in assetPaths.sorted() {
            try writeFileEntry(
                path: assetPath,
                from: stagedArchiveURL.appendingPathComponent(assetPath, isDirectory: false),
                to: stream
            )
        }
    }

    private static func writeFileEntry(path: String, from fileURL: URL, to stream: ArchiveStream) throws {
        let fileDescriptor = Darwin.open(fileURL.path, O_RDONLY | O_NOFOLLOW)
        guard fileDescriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer {
            _ = Darwin.close(fileDescriptor)
        }

        var fileStat = stat()
        guard Darwin.fstat(fileDescriptor, &fileStat) == 0,
              (fileStat.st_mode & S_IFMT) == S_IFREG else {
            throw ClipBookArchiveError.invalidAssetPath(path)
        }
        let size = UInt64(max(0, fileStat.st_size))
        guard size <= maxArchiveEntryBytes else {
            throw ClipBookArchiveError.archiveLimitExceeded
        }

        let header = ArchiveHeader()
        header.append(.string(key: pathKey, value: path))
        header.append(.uint(key: typeKey, value: UInt64(ArchiveHeader.EntryType.regularFile.rawValue)))
        header.append(.uint(key: modeKey, value: 0o600))
        header.append(.blob(key: dataKey, size: size))
        try stream.writeHeader(header)

        // The blob has to be exactly as long as the header says, so a file
        // that changed size while it was read cannot be written.
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var remaining = size
        while remaining > 0 {
            let wanted = Int(min(remaining, UInt64(buffer.count)))
            let bytesRead = buffer.withUnsafeMutableBytes { Darwin.read(fileDescriptor, $0.baseAddress, wanted) }
            if bytesRead < 0, errno == EINTR {
                continue
            }
            guard bytesRead > 0 else {
                throw bytesRead < 0
                    ? POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    : ClipBookArchiveError.corruptedArchive
            }
            try buffer.withUnsafeBytes { rawBuffer in
                try stream.writeBlob(key: dataKey, from: UnsafeRawBufferPointer(rebasing: rawBuffer[..<bytesRead]))
            }
            remaining -= UInt64(bytesRead)
        }
    }

    // MARK: - Revision History

    /// What a revision of an item is, for deciding whether it holds sensitive
    /// content. A picture or a file holds no body of its own, so the item
    /// stands in for it.
    private nonisolated struct RevisionOwner {
        let kind: ClipboardKind
        let text: String?
        let qrCodeText: String?
        let filePaths: [String]
    }

    /// Whether a revision holds sensitive content: the revision says so, or the
    /// user said so, or it looks like it does and the user did not say it does
    /// not. Applied alike to what an export leaves out and what an import seals.
    private static func revisionIsSensitive(
        kind: ClipboardKind,
        title: String?,
        text: String?,
        html: String?,
        rtfData: Data?,
        sensitivity: ItemSensitivity?,
        declaredSensitive: Bool,
        owner: RevisionOwner
    ) -> Bool {
        if sensitivity == .sensitive || declaredSensitive {
            return true
        }
        if sensitivity == .notSensitive {
            return false
        }
        if SensitiveContent.detectsBodySecretAtRest(
            kind: kind,
            text: text,
            qrCodeText: nil,
            html: html,
            rtfData: rtfData
        ) {
            return true
        }
        if SensitiveContent.containsSecretAtRest(in: title, detectsPasswordLikeText: false) {
            return true
        }
        if !kind.keepsBodyInRevision {
            return SensitiveContent.detectsBodySecretAtRest(
                kind: owner.kind,
                text: owner.text,
                qrCodeText: owner.qrCodeText,
                html: nil,
                rtfData: nil
            ) || owner.filePaths.contains {
                SensitiveContent.containsSecretAtRest(in: $0, detectsPasswordLikeText: false)
            }
        }
        return false
    }

    /// How many revisions, and how many bytes of their content, the items
    /// exported so far carry.
    nonisolated struct RevisionExportBudget: Sendable {
        var revisionCount = 0
        var payloadBytes = 0
    }

    /// The size an import counts a revision at.
    static func revisionPayloadByteCount(title: String?, text: String?, html: String?, rtfByteCount: Int) -> Int {
        (title?.utf8.count ?? 0) + (text?.utf8.count ?? 0) + (html?.utf8.count ?? 0) + rtfByteCount
    }

    /// The revisions an export carries, numbered again from the first one
    /// carried with none missing, or nil when none are left. A revision that
    /// expires is never exported. An archive without a passphrase also leaves
    /// out one that holds sensitive content, however the store marked it.
    ///
    /// What is carried stays within what an import accepts, so the archive can
    /// be imported again. A revision over the size cap of one revision is left
    /// out. Then the oldest revisions after the first carried go until the item
    /// is within the cap on its revisions and the archive, counting what
    /// earlier items took, is within the caps on revisions and their size.
    /// The first one carried stays unless not even it fits.
    ///
    /// When the original itself is left out (it expires, it holds sensitive
    /// content in an unencrypted export, or it is over the size cap), the
    /// earliest revision that remains is exported as the original, with no
    /// action.
    static func exportedRevisions(
        of bundle: ExportableItemBundle,
        isEncrypted: Bool,
        budget: inout RevisionExportBudget
    ) -> [ClipBookArchiveRevision]? {
        let owner = RevisionOwner(
            kind: bundle.item.kind,
            text: bundle.item.text,
            qrCodeText: bundle.item.qrCodeText,
            filePaths: bundle.item.filePaths
        )
        var surviving: [(snapshot: ClipboardRevisionSnapshot, payloadBytes: Int)] = []
        for snapshot in bundle.revisions {
            let summary = snapshot.summary
            guard summary.expiresAt == nil else {
                continue
            }
            if !isEncrypted, revisionIsSensitive(
                kind: summary.kind,
                title: summary.title,
                text: snapshot.text,
                html: snapshot.html,
                rtfData: snapshot.rtfData,
                sensitivity: summary.sensitivity,
                declaredSensitive: summary.isSensitive,
                owner: owner
            ) {
                continue
            }
            let payloadBytes = revisionPayloadByteCount(
                title: summary.title,
                text: snapshot.text,
                html: snapshot.html,
                rtfByteCount: snapshot.rtfData?.count ?? 0
            )
            guard payloadBytes <= maxRevisionPayloadBytes else {
                continue
            }
            surviving.append((snapshot, payloadBytes))
        }
        guard !surviving.isEmpty else {
            return nil
        }

        let allowedCount = min(maxRevisionsPerItem, maxTotalRevisions - budget.revisionCount)
        let allowedBytes = maxExportedTotalRevisionBytes - budget.payloadBytes
        var firstKeptAfterOriginal = 1
        var keptCount = surviving.count
        var keptBytes = surviving.reduce(0) { $0 + $1.payloadBytes }
        while (keptCount > allowedCount || keptBytes > allowedBytes), firstKeptAfterOriginal < surviving.count {
            keptBytes -= surviving[firstKeptAfterOriginal].payloadBytes
            keptCount -= 1
            firstKeptAfterOriginal += 1
        }
        guard keptCount <= allowedCount, keptBytes <= allowedBytes else {
            return nil
        }
        budget.revisionCount += keptCount
        budget.payloadBytes += keptBytes

        let kept = [surviving[0].snapshot] + surviving[firstKeptAfterOriginal...].map(\.snapshot)
        return kept.enumerated().map { index, snapshot in
            let summary = snapshot.summary
            return ClipBookArchiveRevision(
                sequence: index,
                action: index == 0 ? nil : summary.action?.rawValue,
                transformRawValue: index == 0 ? nil : summary.transformRawValue,
                createdAt: summary.createdAt,
                kind: summary.kind.rawValue,
                title: summary.title,
                text: snapshot.text,
                rtfBase64: snapshot.rtfData?.base64EncodedString(),
                html: snapshot.html,
                sensitivity: summary.sensitivity?.rawValue,
                isSensitive: summary.isSensitive ? true : nil
            )
        }
    }

    /// The encoding of the item when it fits `remainingBytes`; otherwise the
    /// encoding of the item with its oldest revisions after the original left
    /// out until it fits, numbered again from 0. The original stays unless not
    /// even it fits, and then the item is written without its history. Throws
    /// `archiveLimitExceeded` when the item does not fit without revisions.
    /// The revisions left out here stay counted in the export's revision
    /// budget, so later items are held to it a little more tightly than needed.
    static func fitEncodedItem(
        _ item: ClipBookArchiveItem,
        encoded: Data,
        encoder: JSONEncoder,
        remainingBytes: UInt64
    ) throws -> FittedArchiveItem {
        if UInt64(encoded.count) <= remainingBytes {
            return FittedArchiveItem(data: encoded, carriesRevisions: item.revisions?.isEmpty == false)
        }
        guard let revisions = item.revisions, !revisions.isEmpty else {
            throw ClipBookArchiveError.archiveLimitExceeded
        }
        var trimmed = item
        trimmed.revisions = nil
        let bareBytes = UInt64(try encoder.encode(trimmed).count)
        guard bareBytes <= remainingBytes else {
            throw ClipBookArchiveError.archiveLimitExceeded
        }

        // The key and the brackets of the array: ,"revisions":[]
        let arrayOverhead: UInt64 = 16
        var available = remainingBytes - bareBytes
        var kept: [ClipBookArchiveRevision] = []
        if available >= arrayOverhead {
            available -= arrayOverhead
            let originalBytes = UInt64(try encoder.encode(revisions[0]).count)
            if originalBytes <= available {
                available -= originalBytes
                var newest: [ClipBookArchiveRevision] = []
                for revision in revisions.dropFirst().reversed() {
                    let bytes = UInt64(try encoder.encode(revision).count) + 1 // and its comma
                    guard bytes <= available else {
                        break
                    }
                    available -= bytes
                    newest.append(revision)
                }
                kept = [revisions[0]] + newest.reversed()
            }
        }

        if kept.isEmpty {
            trimmed.modifiedAt = nil
            trimmed.lastAction = nil
            trimmed.lastTransformRawValue = nil
        } else {
            for index in kept.indices {
                kept[index].sequence = index
            }
            trimmed.revisions = kept
        }
        let result = try encoder.encode(trimmed)
        guard UInt64(result.count) <= remainingBytes else {
            throw ClipBookArchiveError.archiveLimitExceeded
        }
        return FittedArchiveItem(data: result, carriesRevisions: !kept.isEmpty)
    }

    /// An item as written to history.json, and whether it went with revisions.
    nonisolated struct FittedArchiveItem: Equatable, Sendable {
        let data: Data
        let carriesRevisions: Bool
    }

    /// Checks the revisions of an archived item against the caps and against
    /// what an item can hold, and turns them into what the store takes. Run
    /// before anything is written. With `dropsSensitiveRevisions`, a revision
    /// that holds sensitive content is left out here, so it never reaches the
    /// database.
    private static func validatedRevisions(
        for archiveItem: ClipBookArchiveItem,
        dropsSensitiveRevisions: Bool,
        totalRevisionCount: inout Int,
        totalRevisionBytes: inout Int
    ) throws -> ValidatedRevisions {
        guard let archiveRevisions = archiveItem.revisions, !archiveRevisions.isEmpty else {
            return ValidatedRevisions()
        }
        guard archiveRevisions.count <= maxRevisionsPerItem else {
            throw ClipBookArchiveError.archiveLimitExceeded
        }
        totalRevisionCount += archiveRevisions.count
        guard totalRevisionCount <= maxTotalRevisions else {
            throw ClipBookArchiveError.archiveLimitExceeded
        }

        let archiveKind = ClipboardKind(rawValue: archiveItem.kind) ?? .text
        let owner = RevisionOwner(
            kind: archiveKind,
            text: archiveItem.text,
            qrCodeText: archiveItem.qrCodeText,
            filePaths: archiveItem.filePaths
        )

        var snapshots: [ClipboardRevisionSnapshot] = []
        for (index, revision) in archiveRevisions.enumerated() {
            guard revision.sequence == index,
                  let revisionKind = ClipboardKind(rawValue: revision.kind) else {
                throw ClipBookArchiveError.corruptedArchive
            }
            // A picture or a file keeps no body in a revision, and a revision
            // of one is of the same kind.
            let holdsNoBody = !archiveKind.keepsBodyInRevision || !revisionKind.keepsBodyInRevision
            if holdsNoBody {
                guard revisionKind == archiveKind,
                      revision.text == nil, revision.html == nil, revision.rtfBase64 == nil else {
                    throw ClipBookArchiveError.corruptedArchive
                }
            }
            var rtfData: Data?
            if let rtfBase64 = revision.rtfBase64 {
                guard let decoded = Data(base64Encoded: rtfBase64) else {
                    throw ClipBookArchiveError.corruptedArchive
                }
                rtfData = decoded
            }

            let payloadBytes = revisionPayloadByteCount(
                title: revision.title,
                text: revision.text,
                html: revision.html,
                rtfByteCount: rtfData?.count ?? 0
            )
            guard payloadBytes <= maxRevisionPayloadBytes else {
                throw ClipBookArchiveError.archiveLimitExceeded
            }
            totalRevisionBytes += payloadBytes
            guard totalRevisionBytes <= maxTotalRevisionBytes else {
                throw ClipBookArchiveError.archiveLimitExceeded
            }

            let sensitivity = revision.sensitivity.flatMap(ItemSensitivity.init(rawValue:))
            let isSensitive = revisionIsSensitive(
                kind: revisionKind,
                title: revision.title,
                text: revision.text,
                html: revision.html,
                rtfData: rtfData,
                sensitivity: sensitivity,
                declaredSensitive: revision.isSensitive == true,
                owner: owner
            )
            if dropsSensitiveRevisions && isSensitive {
                continue
            }

            let action = index == 0 ? nil : revision.action.flatMap(ClipboardModificationAction.init(rawValue:))
            let byteSize = holdsNoBody
                ? archiveItem.byteSize
                : (revisionKind == .richText ? (rtfData?.count ?? 0) + (revision.html?.utf8.count ?? 0) : 0)
                    + (revision.text?.utf8.count ?? 0)
            snapshots.append(ClipboardRevisionSnapshot(
                summary: ClipboardRevisionSummary(
                    sequence: snapshots.count,
                    action: action,
                    transformRawValue: boundedTransformRawValue(revision.transformRawValue, for: action),
                    createdAt: revision.createdAt,
                    kind: revisionKind,
                    title: revision.title,
                    byteSize: byteSize,
                    preview: holdsNoBody ? nil : GRDBHistoryStore.revisionPreview(of: revision.text),
                    isSensitive: isSensitive,
                    sensitivity: sensitivity,
                    expiresAt: nil
                ),
                text: revision.text,
                html: revision.html,
                rtfData: rtfData
            ))
        }

        guard let newest = snapshots.last else {
            return ValidatedRevisions()
        }
        let lastAction = archiveItem.lastAction.flatMap(ClipboardModificationAction.init(rawValue:))
        return ValidatedRevisions(
            snapshots: snapshots,
            modifiedAt: archiveItem.modifiedAt ?? newest.summary.createdAt,
            lastAction: lastAction,
            lastTransformRawValue: boundedTransformRawValue(archiveItem.lastTransformRawValue, for: lastAction)
        )
    }

    // The name of a text transform is a short identifier, and only a transform
    // has one.
    private static func boundedTransformRawValue(
        _ rawValue: String?,
        for action: ClipboardModificationAction?
    ) -> String? {
        guard action == .transform, let rawValue, rawValue.utf8.count <= 128 else {
            return nil
        }
        return rawValue
    }

    // MARK: - Low-Level Filesystem & Formatting Utilities

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func makeStagingRoot(appropriateFor destinationParent: URL, archiveName: String) throws -> URL {
        let fileManager = FileManager.default
        if let replacementDir = try? fileManager.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: destinationParent,
            create: true
        ) {
            _ = Darwin.chmod(replacementDir.path, mode_t(0o700))
            return replacementDir
        }

        let fallbackURL = destinationParent.appendingPathComponent(
            ".\(archiveName).tmp-\(UUID().uuidString)",
            isDirectory: true
        )
        try createPrivateDirectory(at: fallbackURL)
        return fallbackURL
    }

    static func createPrivateDirectory(at url: URL) throws {
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: Int16(0o700))]
        )
        _ = Darwin.chmod(url.path, mode_t(0o700))
    }

    static func writePrivateFile(_ data: Data, to destinationURL: URL, sync: Bool = false) throws {
        try ImageAssetStore.writeExclusivePrivateFile(data, to: destinationURL, sync: sync)
    }

    /// Puts the staged file or folder in place of whatever is at the destination.
    /// The destination ends up with the staged item's own private modes, 0o600
    /// for a file and 0o700 for a folder, not those of what it replaces.
    /// `FileManager.replaceItemAt` cannot do this, and it cannot replace a file
    /// with a folder or a folder with a file, which is what an archive written
    /// in the other layout is. A symbolic link at the destination is refused.
    /// The displaced item is removed securely.
    static func replaceArchiveTarget(
        at destinationURL: URL,
        with stagedURL: URL,
        allowsRenameSwap: Bool = true
    ) throws {
        let destinationPath = destinationURL.path
        let stagedPath = stagedURL.path
        let fallbackErrnos: Set<Int32> = [ENOTSUP, EINVAL, ENOSYS]

        var destinationStat = stat()
        if Darwin.lstat(destinationPath, &destinationStat) != 0 {
            guard errno == ENOENT else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            if Darwin.renamex_np(stagedPath, destinationPath, UInt32(RENAME_EXCL)) == 0 {
                return
            }
            let renameErrno = errno
            if fallbackErrnos.contains(renameErrno) {
                if Darwin.rename(stagedPath, destinationPath) == 0 {
                    return
                }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard renameErrno == EEXIST else {
                throw POSIXError(POSIXErrorCode(rawValue: renameErrno) ?? .EIO)
            }
            // Something took the place in the meantime, so replace that.
            guard Darwin.lstat(destinationPath, &destinationStat) == 0 else {
                if Darwin.rename(stagedPath, destinationPath) == 0 {
                    return
                }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        if (destinationStat.st_mode & S_IFMT) == S_IFLNK {
            throw ClipBookArchiveError.invalidAssetPath(destinationURL.lastPathComponent)
        }

        if allowsRenameSwap {
            if Darwin.renamex_np(stagedPath, destinationPath, UInt32(RENAME_SWAP)) == 0 {
                // The staged path now holds what was there before.
                secureRemoveDirectoryTree(at: stagedURL)
                return
            }
            let swapErrno = errno
            // A file for a folder or the reverse is the usual case when an
            // archive changes layout, and a volume that cannot swap says so
            // in one of these ways. Anything else leaves the destination as it was.
            let moveInsteadErrnos = fallbackErrnos.union([EISDIR, ENOTDIR, ENOTEMPTY])
            guard moveInsteadErrnos.contains(swapErrno) else {
                throw POSIXError(POSIXErrorCode(rawValue: swapErrno) ?? .EIO)
            }
        }

        var stagedStat = stat()
        guard Darwin.lstat(stagedPath, &stagedStat) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let neitherIsDirectory = (stagedStat.st_mode & S_IFMT) != S_IFDIR
            && (destinationStat.st_mode & S_IFMT) != S_IFDIR
        if neitherIsDirectory {
            if Darwin.rename(stagedPath, destinationPath) == 0 {
                return
            }
            let renameErrno = errno
            guard renameErrno == EISDIR || renameErrno == ENOTDIR || renameErrno == ENOTEMPTY else {
                throw POSIXError(POSIXErrorCode(rawValue: renameErrno) ?? .EIO)
            }
        }

        let backupURL = destinationURL.deletingLastPathComponent().appendingPathComponent(
            ".\(destinationURL.lastPathComponent).backup-\(UUID().uuidString)",
            isDirectory: false
        )
        guard Darwin.rename(destinationPath, backupURL.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        if Darwin.rename(stagedPath, destinationPath) != 0 {
            let moveErrno = errno
            if Darwin.rename(backupURL.path, destinationPath) != 0 {
                // The earlier archive stays where it was moved to.
                NSLog("ClipBook could not put the earlier archive back; it is at \(backupURL.path)")
            }
            throw POSIXError(POSIXErrorCode(rawValue: moveErrno) ?? .EIO)
        }
        secureRemoveDirectoryTree(at: backupURL)
    }

    static func secureRemoveDirectoryTree(at rootURL: URL) {
        ImageAssetStore.secureRemoveItem(at: rootURL)
    }

    private static let exportStagingPrefix = ".export-staging-"
    private static let importExtractPrefix = ".import-extract-"
    private static let importRollbackPrefix = ".import-rollback-"
    private static let stagingDirectoryPrefixes = [exportStagingPrefix, importExtractPrefix, importRollbackPrefix]

    /// A new private folder in `supportDirectory` named by `prefix` and a
    /// fresh identifier. The prefix is one of `stagingDirectoryPrefixes`, so
    /// the sweep removes the folder if it is left behind.
    private func makePrivateScratchDirectory(prefix: String) throws -> URL {
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        let directory = supportDirectory.appendingPathComponent(
            "\(prefix)\(UUID().uuidString)",
            isDirectory: true
        )
        try Self.createPrivateDirectory(at: directory)
        return directory
    }

    /// Removes the folders an export or import left in `supportDirectory` when
    /// it did not finish. It must run only while no archive operation does,
    /// which is when the store opens. Only direct children that are folders
    /// with one of the staging prefixes are removed; a link is never followed.
    static func sweepLeftoverStagingDirectories(in supportDirectory: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: supportDirectory.path) else {
            return
        }
        for name in names where stagingDirectoryPrefixes.contains(where: { name.hasPrefix($0) }) {
            let url = supportDirectory.appendingPathComponent(name, isDirectory: true)
            var entryStat = stat()
            guard Darwin.lstat(url.path, &entryStat) == 0,
                  (entryStat.st_mode & S_IFMT) == S_IFDIR else {
                continue
            }
            secureRemoveDirectoryTree(at: url)
        }
    }

    static func readRegularFileNoFollow(
        at url: URL,
        relativePath: String,
        maxBytes: UInt64 = maxArchiveEntryBytes,
        readBudget: ArchiveReadBudget? = nil
    ) throws -> Data {
        var data = Data()
        try streamRegularFileNoFollow(
            at: url,
            relativePath: relativePath,
            maxBytes: maxBytes,
            readBudget: readBudget,
            makeOpenOrReadError: { err in POSIXError(POSIXErrorCode(rawValue: err) ?? .EIO) },
            reserveCapacity: { data.reserveCapacity($0) },
            onChunk: { chunk in
                if let base = chunk.baseAddress?.assumingMemoryBound(to: UInt8.self), chunk.count > 0 {
                    data.append(base, count: chunk.count)
                }
            }
        )
        return data
    }

    static func sha256HexNoFollow(at url: URL, relativePath: String) throws -> String {
        var hasher = SHA256()
        try streamRegularFileNoFollow(
            at: url,
            relativePath: relativePath,
            maxBytes: maxArchiveEntryBytes,
            readBudget: nil,
            makeOpenOrReadError: { _ in ClipBookArchiveError.corruptedEncryptedArchive(relativePath) },
            onChunk: { chunk in
                hasher.update(bufferPointer: chunk)
            }
        )
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func streamRegularFileNoFollow(
        at url: URL,
        relativePath: String,
        maxBytes: UInt64,
        readBudget: ArchiveReadBudget?,
        makeOpenOrReadError: (_ errnoValue: Int32) -> Error,
        reserveCapacity: (_ byteSize: Int) -> Void = { _ in },
        onChunk: (UnsafeRawBufferPointer) -> Void
    ) throws {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else {
            let err = errno
            if err == ELOOP {
                throw ClipBookArchiveError.invalidAssetPath(relativePath)
            }
            throw makeOpenOrReadError(err)
        }
        defer {
            _ = Darwin.close(fd)
        }

        var fileStat = stat()
        guard Darwin.fstat(fd, &fileStat) == 0,
              (fileStat.st_mode & S_IFMT) == S_IFREG else {
            throw ClipBookArchiveError.invalidAssetPath(relativePath)
        }

        // The size is checked before anything is reserved for it, and the bytes
        // actually read are counted too, since a file can grow while it is read.
        let declaredSize = UInt64(max(0, fileStat.st_size))
        guard declaredSize <= maxBytes else {
            throw ClipBookArchiveError.archiveLimitExceeded
        }
        try readBudget?.consume(declaredSize)
        reserveCapacity(Int(declaredSize))

        let chunkSize = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var totalRead: UInt64 = 0
        try buffer.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            while true {
                let bytesRead = Darwin.read(fd, baseAddress, chunkSize)
                if bytesRead > 0 {
                    let previousTotal = totalRead
                    totalRead += UInt64(bytesRead)
                    guard totalRead <= maxBytes else {
                        throw ClipBookArchiveError.archiveLimitExceeded
                    }
                    if totalRead > declaredSize {
                        try readBudget?.consume(totalRead - max(previousTotal, declaredSize))
                    }
                    onChunk(UnsafeRawBufferPointer(start: baseAddress, count: bytesRead))
                } else if bytesRead == 0 {
                    break
                } else if errno == EINTR {
                    continue
                } else {
                    throw makeOpenOrReadError(errno)
                }
            }
        }
    }

    static func isValidLowercaseSHA256Hex(_ hex: String) -> Bool {
        guard hex.utf8.count == 64 else {
            return false
        }
        return hex.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    static func indexExistingFilesByLowercaseStem(in directoryURL: URL) -> [String: [URL]] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return [:]
        }

        var map: [String: [URL]] = [:]
        for entry in entries {
            let stem = entry.deletingPathExtension().lastPathComponent.lowercased()
            if !stem.isEmpty {
                map[stem, default: []].append(entry)
            }
        }
        return map
    }
}
