@testable import ClipBook
import AppKit
import AppleArchive
import CryptoKit
import Darwin
import Foundation
import os
import Security
import SQLite3
import System
import Testing

@Suite
enum SQLiteHistoryStoreAndArchiveTests {
    @Suite
    struct GRDBHistoryStoreTests {
        @Test
        func capturePreservesMetadataAndRevivesTrash() throws {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                let tag = try store.createTag(name: "Reference", color: "#3B85ED")
                let initialTime = Date(timeIntervalSince1970: 1_700_000_100.125)
                let sequenceID = Date(timeIntervalSince1970: 1_700_000_100.000)

                let original = ClipboardItem.fixture(
                    kind: .image,
                    title: "Custom Diagram Title",
                    text: "Recognized OCR Text From Vision",
                    qrCodeText: "https://example.com/qr",
                    assetPath: "/Users/alice/Pictures/diagram.png",
                    imageDigest: "sha256-diagram-digest-001",
                    sourceAppName: "Preview",
                    sourceBundleIdentifier: "com.apple.Preview",
                    copiedAt: initialTime,
                    firstCopiedAt: initialTime,
                    byteSize: 4096,
                    isFavorite: true,
                    tags: [tag.id],
                    copyCount: 1,
                    copySequenceID: sequenceID,
                    copySequenceOrder: 2
                )
                let firstCaptured = try store.capture(original, updatesCopySequence: true)
                #expect(firstCaptured.id == original.id)
                #expect(firstCaptured.copySequenceID == sequenceID)
                #expect(firstCaptured.copySequenceOrder == 2)

                let trashedAt = Date(timeIntervalSince1970: 1_700_000_200.500)
                try store.moveToTrash(ids: [original.id], at: trashedAt)
                #expect(try store.fetchAll().isEmpty)
                #expect(try store.fetchTrashedItems().map(\.id) == [original.id])

                let recopyTime = Date(timeIntervalSince1970: 1_700_000_300.875)
                let recopyWithoutOCR = ClipboardItem.fixture(
                    kind: .image,
                    title: nil,
                    text: nil,
                    qrCodeText: nil,
                    assetPath: "/Users/alice/Pictures/diagram-recopy.png",
                    imageDigest: "sha256-diagram-digest-001",
                    sourceAppName: "Safari",
                    sourceBundleIdentifier: "com.apple.Safari",
                    copiedAt: recopyTime,
                    byteSize: 4096,
                    copyCount: 1
                )

                let revived = try store.capture(recopyWithoutOCR, updatesCopySequence: false)
                #expect(revived.id == original.id)
                #expect(revived.title == "Custom Diagram Title")
                #expect(revived.text == "Recognized OCR Text From Vision")
                #expect(revived.qrCodeText == "https://example.com/qr")
                #expect(revived.copyCount == 2)
                #expect(revived.deletedAt == nil)
                #expect(revived.searchText.localizedCaseInsensitiveContains("Custom Diagram Title"))
                #expect(revived.searchText.localizedCaseInsensitiveContains("Recognized OCR Text From Vision"))
                #expect(revived.searchText.localizedCaseInsensitiveContains("Reference"))

                #expect(try store.fetchTrashedItems().isEmpty)
                let activeItems = try store.fetchAll()
                #expect(activeItems.count == 1)
                let fetched = try #require(activeItems.first)
                #expect(fetched.id == original.id)
                #expect(!fetched.isContentLoaded)
                #expect(fetched.title == "Custom Diagram Title")
                let hydratedFetched = try store.loadingContent(of: fetched, scope: .body)
                #expect(hydratedFetched.text == "Recognized OCR Text From Vision")
                #expect(hydratedFetched.qrCodeText == "https://example.com/qr")
            }
        }

        @Test
        func subSecondCopiedAtPrecisionRoundTrip() throws {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                let baseEpoch = 1_700_000_000.000
                var expectedIDsInDescOrder: [UUID] = []

                for offsetMs in 0..<10 {
                    let copied = Date(timeIntervalSince1970: baseEpoch + 10.0 + Double(offsetMs) * 0.001)
                    let item = ClipboardItem.fixture(
                        kind: .text,
                        text: "Millisecond clip #\(offsetMs)",
                        copiedAt: copied
                    )
                    try store.upsert(item)
                    expectedIDsInDescOrder.insert(item.id, at: 0)
                }

                let fetched = try store.fetchAll()
                #expect(fetched.map(\.id) == expectedIDsInDescOrder)

                for (reverseIndex, item) in fetched.enumerated() {
                    let offsetMs = 9 - reverseIndex
                    let expectedCopied = baseEpoch + 10.0 + Double(offsetMs) * 0.001
                    #expect(abs(item.copiedAt.timeIntervalSince1970 - expectedCopied) < 0.000_5)
                }
            }
        }

        @Test
        func lazyFormattingAndUpsertPreservation() throws {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                let html = "<strong>Rich HTML Body</strong>"
                let rtfData = Data(#"{\rtf1\ansi\b Rich HTML Body\b0}"#.utf8)
                let richItem = ClipboardItem.fixture(
                    kind: .richText,
                    text: "Rich HTML Body",
                    rtfData: rtfData,
                    html: html
                )
                #expect(richItem.hasFormatting)
                #expect(richItem.isFormattingLoaded)

                try store.upsert(richItem)

                let fetchedUnloaded = try Self.fetchItem(richItem.id, from: store)
                #expect(fetchedUnloaded.hasFormatting)
                #expect(!fetchedUnloaded.isFormattingLoaded)
                #expect(fetchedUnloaded.html == nil)
                #expect(fetchedUnloaded.rtfData == nil)
                #expect(fetchedUnloaded.htmlDigest == richItem.htmlDigest)

                var mutatedUnloaded = fetchedUnloaded
                mutatedUnloaded.isFavorite = true
                mutatedUnloaded.title = "Pinned Rich Clip"
                try store.upsert(mutatedUnloaded)

                let reloadedUnloaded = try Self.fetchItem(richItem.id, from: store)
                #expect(reloadedUnloaded.isFavorite)
                #expect(reloadedUnloaded.title == "Pinned Rich Clip")
                #expect(!reloadedUnloaded.isFormattingLoaded)

                let withFormatting = try store.loadingContent(of: reloadedUnloaded, scope: .full)
                #expect(withFormatting.isContentLoaded)
                #expect(withFormatting.isFormattingLoaded)
                #expect(withFormatting.text == "Rich HTML Body")
                #expect(withFormatting.html == html)
                #expect(withFormatting.rtfData == rtfData)

                var stripped = withFormatting
                stripped.removeFormatting()
                #expect(!stripped.hasFormatting)
                try store.upsert(stripped)

                let afterStrip = try Self.fetchItem(richItem.id, from: store)
                #expect(!afterStrip.hasFormatting)
                let loadedAfterStrip = try store.loadingContent(of: afterStrip, scope: .full)
                #expect(loadedAfterStrip.html == nil)
                #expect(loadedAfterStrip.rtfData == nil)
            }
        }

        @Test(arguments: [0, 2, 3, 4])
        func cleanRoomMigrationScrubsLegacySecretsAndPreservesAllFields(legacyVersion: Int) throws {
            try TestSupport.withTemporaryDirectory { directory in
                let fileManager = FileManager.default
                let dbURL = directory.appendingPathComponent("History.sqlite")
                let walURL = directory.appendingPathComponent("History.sqlite-wal")
                let imagesDir = directory.appendingPathComponent("Images", isDirectory: true)
                let linkPreviewsDir = directory.appendingPathComponent("LinkPreviews", isDirectory: true)
                try fileManager.createDirectory(at: imagesDir, withIntermediateDirectories: true)
                try fileManager.createDirectory(at: linkPreviewsDir, withIntermediateDirectories: true)

                let masterKey = SymmetricKey(size: .bits256)
                let derivedKeys = ClipBookDerivedKeys(masterKey: masterKey)
                let keyProvider = InMemoryDatabaseKeyProvider(key: masterKey)

                // Unique canary markers and runtime-concatenated secret triggers (never literal token prefixes).
                let canaryFreelist = "CANARY_FREELIST_918273"
                let canaryWAL = "CANARY_WAL_918273"
                let canaryText = ["CANARY_TEXT_", "9182734567890123"].joined()
                let canaryHTML = ["CANARY_HTML_", "9182734567890123"].joined()
                let canaryRTF = ["CANARY_RTF_", "9182734567890123"].joined()
                let canaryQR = ["CANARY_QR_", "9182734567890123"].joined()
                let canaryOG = ["CANARY_OG_", "9182734567890123"].joined()
                let canarySecretPath = ["CANARY_SECRET_PATH_", "918273456"].joined()
                let allCanaries = [
                    canaryFreelist,
                    canaryWAL,
                    canaryText,
                    canaryHTML,
                    canaryRTF,
                    canaryQR,
                    canaryOG,
                    canarySecretPath,
                ]

                let secretPlainText = ["Authorization", ": Bearer ", canaryText].joined()
                let secretHTML = ["<a href=\"https://svc", ":", canaryHTML, "@internal.example.com\">Spec</a>"].joined()
                let secretRTFString = ["{\\rtf1\\ansi ", "api_key", "=", canaryRTF, "}"].joined()
                let secretRTFData = Data(secretRTFString.utf8)
                let secretQRText = ["otpauth://totp/Vault?secret=", "JBSWY3DPEHPK3PXP", "JBSWY3DP", "&issuer=", canaryQR].joined()
                let secretOGTitle = ["Dashboard ", "token", "=", canaryOG].joined()
                let secretFilePath = ["/Users/alice/.creds/prod_", "password", "=", canarySecretPath, ".env"].joined()

                let secretTextID = UUID()
                let secretRichID = UUID()
                let sensitiveImageID = UUID()
                let sensitiveLinkID = UUID()
                let sensitiveFileID = UUID()
                let plainImageID = UUID()
                let orphanTagTrashedID = UUID()
                let v2UnmigratedStringTagID = UUID()

                let sensitiveImagePNG = try TestSupport.makePNGData(pixelWidth: 40, pixelHeight: 30, color: .systemPurple)
                let plainImagePNG = try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 16, color: .systemGreen)
                let ogPreviewPNG = try TestSupport.makePNGData(pixelWidth: 32, pixelHeight: 20, color: .systemOrange)
                let ogFaviconICO = Data([0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0xAA, 0xBB, 0xCC, 0xDD])

                let sensitiveImageURL = imagesDir.appendingPathComponent("\(sensitiveImageID.uuidString).png")
                let plainImageURL = imagesDir.appendingPathComponent("\(plainImageID.uuidString).png")
                let ogPreviewURL = linkPreviewsDir.appendingPathComponent("\(sensitiveLinkID.uuidString)-preview.png")
                let ogFaviconURL = linkPreviewsDir.appendingPathComponent("\(sensitiveLinkID.uuidString)-favicon.ico")

                try sensitiveImagePNG.write(to: sensitiveImageURL)
                try plainImagePNG.write(to: plainImageURL)
                try ogPreviewPNG.write(to: ogPreviewURL)
                try ogFaviconICO.write(to: ogFaviconURL)

                let subSecondCopiedAt = 1_700_000_123.789
                let sequenceID = Date(timeIntervalSince1970: 1_700_000_100)
                let linkExpiresAt = Date(timeIntervalSince1970: 1_700_050_000.500)
                let linkFetchedAt = Date(timeIntervalSince1970: 1_700_000_400)
                let trashedDeletedAt = Date(timeIntervalSince1970: 1_700_000_999.250)

                // Sanity-check that every secret fixture genuinely triggers SensitiveContent.shouldEncryptAtRest.
                #expect(SensitiveContent.shouldEncryptAtRest(ClipboardItem.fixture(kind: .text, text: secretPlainText)))
                #expect(SensitiveContent.shouldEncryptAtRest(
                    ClipboardItem.fixture(kind: .richText, text: "Benign Rich Heading", rtfData: secretRTFData, html: secretHTML)
                ))
                #expect(SensitiveContent.shouldEncryptAtRest(
                    ClipboardItem.fixture(kind: .image, text: "Badge", qrCodeText: secretQRText, assetPath: sensitiveImageURL.path)
                ))
                #expect(SensitiveContent.shouldEncryptAtRest(
                    ClipboardItem.fixture(
                        kind: .link,
                        text: "https://portal.example.com/overview",
                        linkPreviewDetails: LinkPreviewDetails(
                            url: "https://portal.example.com/overview",
                            title: secretOGTitle,
                            description: "Private portal",
                            imagePath: ogPreviewURL.path,
                            faviconPath: ogFaviconURL.path,
                            fetchedAt: linkFetchedAt
                        )
                    )
                ))
                #expect(SensitiveContent.shouldEncryptAtRest(
                    ClipboardItem.fixture(kind: .file, text: nil, filePaths: [secretFilePath])
                ))

                try Self.createSynthesizedLegacyDatabase(
                    at: dbURL,
                    walURL: walURL,
                    legacyVersion: legacyVersion,
                    canaryFreelist: canaryFreelist,
                    canaryWAL: canaryWAL,
                    secretTextID: secretTextID,
                    secretPlainText: secretPlainText,
                    subSecondCopiedAt: subSecondCopiedAt,
                    sequenceID: sequenceID,
                    secretRichID: secretRichID,
                    secretHTML: secretHTML,
                    secretRTFData: secretRTFData,
                    sensitiveImageID: sensitiveImageID,
                    sensitiveImagePath: sensitiveImageURL.path,
                    secretQRText: secretQRText,
                    sensitiveLinkID: sensitiveLinkID,
                    secretOGTitle: secretOGTitle,
                    ogPreviewPath: ogPreviewURL.path,
                    ogFaviconPath: ogFaviconURL.path,
                    linkFetchedAt: linkFetchedAt,
                    linkExpiresAt: linkExpiresAt,
                    sensitiveFileID: sensitiveFileID,
                    secretFilePath: secretFilePath,
                    plainImageID: plainImageID,
                    plainImagePath: plainImageURL.path,
                    orphanTagTrashedID: orphanTagTrashedID,
                    trashedDeletedAt: trashedDeletedAt,
                    v2UnmigratedStringTagID: v2UnmigratedStringTagID
                )

                // Pre-migration proof: dirty freelist pages, uncheckpointed WAL frames, and PNG magic exist on disk.
                let preMigrationDBBytes = try Data(contentsOf: dbURL)
                let preMigrationWALBytes = try Data(contentsOf: walURL)
                let pngMagic = Data([0x89, 0x50, 0x4E, 0x47])
                #expect(preMigrationDBBytes.range(of: Data(canaryFreelist.utf8)) != nil)
                #expect(preMigrationWALBytes.range(of: Data(canaryWAL.utf8)) != nil)
                #expect(try Data(contentsOf: sensitiveImageURL).starts(with: pngMagic))

                let expectedHTMLDigest = ClipboardItem.fixture(
                    kind: .richText,
                    text: "Benign Rich Heading",
                    rtfData: secretRTFData,
                    html: secretHTML
                ).htmlDigest
                let expectedSensitiveImageDigest = HistoryCrypto.imageDigest(forPNGData: sensitiveImagePNG, keys: derivedKeys)
                let expectedPlainImageDigest = HistoryCrypto.imageDigest(forPNGData: plainImagePNG, keys: derivedKeys)

                // Run clean-room migration on GRDBHistoryStore initialization.
                do {
                    let store = GRDBHistoryStore(directory: directory, keyProvider: keyProvider)
                    defer { store.close() }
                    #expect(store.lockState == .unlocked)

                    // 1. Recursive raw-disk byte scan across EVERY file in supportDirectory.
                    let allFiles = try Self.allRegularFilesRecursively(in: directory)
                    #expect(!allFiles.isEmpty)
                    for fileURL in allFiles {
                        let name = fileURL.lastPathComponent
                        #expect(!name.contains(".migrating"))
                        #expect(!name.hasSuffix(".scrubbing"))

                        let rawBytes = try Data(contentsOf: fileURL)
                        for canary in allCanaries {
                            for (encodingLabel, needle) in Self.canaryBytePatterns(for: canary) {
                                #expect(
                                    rawBytes.range(of: needle) == nil,
                                    "Found \(canary) (\(encodingLabel)) in \(fileURL.path)"
                                )
                            }
                        }

                        // Sensitive .enc assets and History.sqlite* must contain 0 PNG magic headers.
                        if fileURL.resolvingSymlinksInPath().standardizedFileURL != plainImageURL.resolvingSymlinksInPath().standardizedFileURL {
                            #expect(
                                rawBytes.range(of: pngMagic) == nil,
                                "Unexpected PNG magic header in \(fileURL.path)"
                            )
                        }
                    }

                    // Plain sensitive source files were securely unlinked; non-sensitive PNG stayed plain.
                    #expect(!fileManager.fileExists(atPath: sensitiveImageURL.path))
                    #expect(!fileManager.fileExists(atPath: ogPreviewURL.path))
                    #expect(!fileManager.fileExists(atPath: ogFaviconURL.path))
                    #expect(fileManager.fileExists(atPath: plainImageURL.path))
                    #expect(try Data(contentsOf: plainImageURL) == plainImagePNG)

                    let (schemaVersion, hasFTSTable, hasPayloadCol) = try Self.inspectDatabaseState(at: dbURL)
                    #expect(schemaVersion == Int32(GRDBHistoryStore.currentSchemaVersion))
                    #expect(!hasFTSTable)
                    #expect(!hasPayloadCol)

                    // 2. Verify tags (v0 string-tag -> #3B85ED Tag.ID mapping vs v2+ non-rerun).
                    let migratedTags = try store.fetchTags()
                    let tagByName = Dictionary(uniqueKeysWithValues: migratedTags.map { ($0.name, $0) })
                    let legacyTag = try #require(tagByName["LegacyTag"])
                    let opsTag = try #require(tagByName["OpsTag"])
                    if legacyVersion == 0 {
                        #expect(legacyTag.color == "#3B85ED")
                        #expect(opsTag.color == "#3B85ED")
                        #expect(migratedTags.count == 2)
                    } else {
                        #expect(tagByName["UnmigratedV2StringTag"] == nil)
                        #expect(migratedTags.count == 2)
                    }

                    // 3. Verify all hydrated items, digests, dimensions, ordering, expiry, and Trash state.
                    let activeItems = try store.fetchAll()
                    let activeByID = Dictionary(uniqueKeysWithValues: activeItems.map { ($0.id, $0) })

                    let migratedSecretText = try #require(activeByID[secretTextID])
                    #expect(!migratedSecretText.isContentLoaded)
                    #expect(try store.loadingContent(of: migratedSecretText, scope: .body).text == secretPlainText)
                    #expect(migratedSecretText.isFavorite)
                    #expect(migratedSecretText.favoriteOrder == 3)
                    #expect(abs(migratedSecretText.copiedAt.timeIntervalSince1970 - subSecondCopiedAt) < 0.000_5)
                    #expect(migratedSecretText.copySequenceID == sequenceID)
                    #expect(migratedSecretText.copySequenceOrder == 1)
                    #expect(Set(migratedSecretText.tags) == Set([legacyTag.id, opsTag.id]))
                    if legacyVersion >= 2 {
                        #expect(migratedSecretText.tagOrders == [legacyTag.id: 5, opsTag.id: 2])
                    }

                    let migratedSecretRich = try #require(activeByID[secretRichID])
                    #expect(!migratedSecretRich.isContentLoaded)
                    #expect(migratedSecretRich.hasFormatting)
                    #expect(migratedSecretRich.htmlDigest == expectedHTMLDigest)
                    let hydratedRich = try store.loadingContent(of: migratedSecretRich, scope: .full)
                    #expect(hydratedRich.text == "Benign Rich Heading")
                    #expect(hydratedRich.html == secretHTML)
                    #expect(hydratedRich.rtfData == secretRTFData)

                    let migratedSensImage = try #require(activeByID[sensitiveImageID])
                    #expect(!migratedSensImage.isContentLoaded)
                    #expect(try store.loadingContent(of: migratedSensImage, scope: .body).qrCodeText == secretQRText)
                    #expect(migratedSensImage.imageDigest == expectedSensitiveImageDigest)
                    #expect(migratedSensImage.imageDimensions?.width == 40)
                    #expect(migratedSensImage.imageDimensions?.height == 30)
                    let sensEncPath = try #require(migratedSensImage.assetPath)
                    #expect(sensEncPath.hasSuffix(".enc"))
                    let assetReader = ImageAssetStore(supportDirectory: directory)
                    #expect(
                        try assetReader.readPNGData(
                            at: URL(fileURLWithPath: sensEncPath),
                            role: .image,
                            clipID: sensitiveImageID,
                            keys: derivedKeys,
                            requiresEncryption: true
                        ) == sensitiveImagePNG
                    )

                    let migratedSensLink = try #require(activeByID[sensitiveLinkID])
                    let expectedLinkExpiresAt = legacyVersion >= 4 ? linkExpiresAt.timeIntervalSince1970 : 1_700_050_000.0
                    #expect(abs((migratedSensLink.expiresAt?.timeIntervalSince1970 ?? 0) - expectedLinkExpiresAt) < 0.000_5)
                    let migratedPreview = try #require(migratedSensLink.linkPreviewDetails)
                    #expect(migratedPreview.title == secretOGTitle)
                    let encPreviewPath = try #require(migratedPreview.imagePath)
                    let encFaviconPath = try #require(migratedPreview.faviconPath)
                    #expect(encPreviewPath.hasSuffix(".enc"))
                    #expect(encFaviconPath.hasSuffix(".enc"))
                    #expect(
                        try assetReader.readPNGData(
                            at: URL(fileURLWithPath: encPreviewPath),
                            role: .linkPreview,
                            clipID: sensitiveLinkID,
                            keys: derivedKeys,
                            requiresEncryption: true
                        ) == ogPreviewPNG
                    )
                    #expect(
                        try assetReader.readPNGData(
                            at: URL(fileURLWithPath: encFaviconPath),
                            role: .linkFavicon,
                            clipID: sensitiveLinkID,
                            keys: derivedKeys,
                            requiresEncryption: true
                        ) == ogFaviconICO
                    )

                    let migratedSensFile = try #require(activeByID[sensitiveFileID])
                    #expect(migratedSensFile.filePaths == [secretFilePath])

                    let migratedPlainImage = try #require(activeByID[plainImageID])
                    #expect(migratedPlainImage.assetPath == plainImageURL.path)
                    #expect(migratedPlainImage.imageDigest == expectedPlainImageDigest)
                    #expect(migratedPlainImage.imageDimensions?.width == 24)
                    #expect(migratedPlainImage.imageDimensions?.height == 16)

                    if legacyVersion == 4 {
                        #expect(activeByID[orphanTagTrashedID] == nil)
                        let trashed = try store.fetchTrashedItems()
                        #expect(trashed.map(\.id) == [orphanTagTrashedID])
                        let trashedItem = try #require(trashed.first)
                        #expect(trashedItem.tags.isEmpty)
                        #expect(abs((trashedItem.deletedAt?.timeIntervalSince1970 ?? 0) - trashedDeletedAt.timeIntervalSince1970) < 0.000_5)
                    } else {
                        let nonTrashedOrphan = try #require(activeByID[orphanTagTrashedID])
                        #expect(nonTrashedOrphan.tags.isEmpty)
                    }

                    // 4. Re-copy deduplication matches migrated keyed contentKey (both text & image).
                    let recopiedSecretText = try store.capture(
                        ClipboardItem.fixture(
                            kind: .text,
                            text: secretPlainText,
                            copiedAt: Date(timeIntervalSince1970: 1_700_002_000)
                        ),
                        updatesCopySequence: false
                    )
                    #expect(recopiedSecretText.id == secretTextID)
                    #expect(recopiedSecretText.copyCount == 3)

                    let recopiedPlainImage = try store.capture(
                        ClipboardItem.fixture(
                            kind: .image,
                            text: nil,
                            assetPath: plainImageURL.path,
                            imageDigest: expectedPlainImageDigest,
                            copiedAt: Date(timeIntervalSince1970: 1_700_002_001)
                        ),
                        updatesCopySequence: false
                    )
                    #expect(recopiedPlainImage.id == plainImageID)
                    #expect(recopiedPlainImage.copyCount == 2)
                }

                // 5. v5 close-and-reopen idempotence check sharing the same InMemoryDatabaseKeyProvider.
                do {
                    let reopenedStore = GRDBHistoryStore(directory: directory, keyProvider: keyProvider)
                    defer { reopenedStore.close() }
                    #expect(reopenedStore.lockState == .unlocked)

                    let reopenedActive = try reopenedStore.fetchAll()
                    let reopenedByID = Dictionary(uniqueKeysWithValues: reopenedActive.map { ($0.id, $0) })
                    let reopenedSecretTextHeader = try #require(reopenedByID[secretTextID])
                    #expect(!reopenedSecretTextHeader.isContentLoaded)
                    #expect(reopenedSecretTextHeader.copyCount == 3)
                    #expect(try reopenedStore.loadingContent(of: reopenedSecretTextHeader, scope: .body).text == secretPlainText)
                    #expect(reopenedByID[sensitiveImageID]?.imageDigest == expectedSensitiveImageDigest)
                    #expect(reopenedByID[plainImageID]?.copyCount == 2)

                    let reopenedRich = try reopenedStore.loadingContent(
                        of: try #require(reopenedByID[secretRichID]),
                        scope: .full
                    )
                    #expect(reopenedRich.html == secretHTML)
                    #expect(reopenedRich.rtfData == secretRTFData)

                    if legacyVersion == 4 {
                        #expect(try reopenedStore.fetchTrashedItems().map(\.id) == [orphanTagTrashedID])
                    }
                }
            }
        }

        @Test
        func nestedPerformInTransactionReentrancyCommitAndRollback() throws {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                // 1. Nested performInTransaction commit + uncommitted write visibility inside transaction.
                var committedOuterID: UUID?
                var committedInnerID: UUID?
                var committedTagID: ClipBook.Tag.ID?

                try store.performInTransaction {
                    let tag = try store.createTag(name: "NestedCommitTag", color: "#11AA44")
                    committedTagID = tag.id
                    #expect(try store.fetchTags().map(\.id) == [tag.id])

                    let outerItem = try store.capture(
                        ClipboardItem.fixture(
                            kind: .text,
                            text: "Outer transaction clip",
                            copiedAt: Date(timeIntervalSince1970: 1_700_000_100),
                            tags: [tag.id]
                        ),
                        updatesCopySequence: false
                    )
                    committedOuterID = outerItem.id
                    #expect(try store.fetchAll().map(\.id) == [outerItem.id])

                    try store.performInTransaction {
                        let innerItem = try store.capture(
                            ClipboardItem.fixture(
                                kind: .text,
                                text: "Inner transaction clip",
                                copiedAt: Date(timeIntervalSince1970: 1_700_000_200),
                                tags: [tag.id]
                            ),
                            updatesCopySequence: false
                        )
                        committedInnerID = innerItem.id
                        #expect(try store.fetchAll().count == 2)
                    }

                    #expect(try store.fetchAll().count == 2)
                }

                #expect(try store.fetchTags().map(\.id) == [try #require(committedTagID)])
                #expect(try store.fetchAll().map(\.id) == [try #require(committedInnerID), try #require(committedOuterID)])

                // 2. Nested performInTransaction mid-flight throw rolls back outer + inner writes cleanly.
                struct IntentionalMidFlightRollback: Error {}

                #expect(throws: IntentionalMidFlightRollback.self) {
                    try store.performInTransaction {
                        let transientTag = try store.createTag(name: "RolledBackTag", color: "#EE3322")
                        _ = try store.capture(
                            ClipboardItem.fixture(
                                kind: .text,
                                text: "Uncommitted outer clip",
                                copiedAt: Date(timeIntervalSince1970: 1_700_000_300),
                                tags: [transientTag.id]
                            ),
                            updatesCopySequence: false
                        )
                        #expect(try store.fetchTags().count == 2)
                        #expect(try store.fetchAll().count == 3)

                        try store.performInTransaction {
                            _ = try store.capture(
                                ClipboardItem.fixture(
                                    kind: .text,
                                    text: "Uncommitted inner clip",
                                    copiedAt: Date(timeIntervalSince1970: 1_700_000_400),
                                    tags: [transientTag.id]
                                ),
                                updatesCopySequence: false
                            )
                            #expect(try store.fetchAll().count == 4)
                            throw IntentionalMidFlightRollback()
                        }
                    }
                }

                #expect(try store.fetchTags().map(\.id) == [try #require(committedTagID)])
                #expect(try store.fetchAll().map(\.id) == [try #require(committedInnerID), try #require(committedOuterID)])
            }
        }

        @Test
        func unloadedHeadersScopedLoadingContentAndUpsertPreservation() throws {
            try TestSupport.withTemporaryDirectory { directory in
                let fileManager = FileManager.default
                let keyProvider = InMemoryDatabaseKeyProvider()
                let store = GRDBHistoryStore(
                    directory: directory,
                    keyProvider: keyProvider
                )
                defer { store.close() }

                // 1. 50 KB unloaded header preservation + storedContentKey + deduplication.
                let body50KB = "FirstHeading\n" + String(repeating: "k", count: 50_000)
                let saved50KB = try store.saveAndReconcileItem(
                    ClipboardItem.fixture(
                        kind: .text,
                        text: body50KB,
                        copiedAt: Date(timeIntervalSince1970: 1_700_000_100)
                    ),
                    convertingExternalAssets: true
                )
                #expect(saved50KB.storedContentKey != nil)

                var unloaded50KB = try #require(try store.fetchAll().first { $0.id == saved50KB.id })
                #expect(!unloaded50KB.isContentLoaded)
                #expect(unloaded50KB.text == nil)
                #expect(unloaded50KB.characterCount == body50KB.count)
                #expect(unloaded50KB.storedContentKey == saved50KB.storedContentKey)
                #expect(unloaded50KB.searchText.isEmpty)

                unloaded50KB.isFavorite = true
                unloaded50KB.title = "Pinned 50KB Header"
                try store.upsert(unloaded50KB)

                let hydratedAfterUpsert = try store.loadingContent(of: unloaded50KB, scope: .body)
                #expect(hydratedAfterUpsert.isContentLoaded)
                #expect(hydratedAfterUpsert.text == body50KB)

                // Even if storedContentKey is nil on an unloaded header, upsert recomputes it from clip_contents.text.
                var clearedKeyHeader = try #require(try store.fetchAll().first { $0.id == saved50KB.id })
                clearedKeyHeader.storedContentKey = nil
                clearedKeyHeader.favoriteOrder = 9
                try store.upsert(clearedKeyHeader)

                let deduped50KB = try store.capture(
                    ClipboardItem.fixture(
                        kind: .text,
                        text: body50KB,
                        copiedAt: Date(timeIntervalSince1970: 1_700_000_150)
                    ),
                    updatesCopySequence: false
                )
                #expect(deduped50KB.id == saved50KB.id)
                #expect(deduped50KB.copyCount == 2)

                // 2. saveAndReconcileItem .png <-> .enc reconciliation & storedContentKey population.
                let imagesDir = directory.appendingPathComponent("Images", isDirectory: true)
                try fileManager.createDirectory(at: imagesDir, withIntermediateDirectories: true)
                let imgID = UUID()
                let plainImgURL = imagesDir.appendingPathComponent("\(imgID.uuidString).png")
                let imgBytes = try TestSupport.makePNGData(pixelWidth: 20, pixelHeight: 20, color: .systemTeal)
                try imgBytes.write(to: plainImgURL)

                var sensitiveImg = ClipboardItem.fixture(
                    id: imgID,
                    kind: .image,
                    text: nil,
                    assetPath: plainImgURL.path,
                    imageDigest: "digest-reconcile-img",
                    copiedAt: Date(timeIntervalSince1970: 1_700_000_200),
                    sensitivity: .sensitive
                )
                sensitiveImg = try store.saveAndReconcileItem(sensitiveImg, convertingExternalAssets: true)
                #expect(sensitiveImg.storedContentKey != nil)
                #expect(sensitiveImg.assetPath?.hasSuffix(".enc") == true)
                #expect(!fileManager.fileExists(atPath: plainImgURL.path))
                #expect(fileManager.fileExists(atPath: try #require(sensitiveImg.assetPath)))

                sensitiveImg.sensitivity = .notSensitive
                let decryptedImg = try store.saveAndReconcileItem(sensitiveImg, convertingExternalAssets: true)
                #expect(decryptedImg.assetPath == plainImgURL.path)
                #expect(try Data(contentsOf: plainImgURL) == imgBytes)

                // 3. upsert detaches removed tags from clip_tags without truncating -wal when needsFreePageRelease == false.
                let tagOne = try store.createTag(name: "AlphaTag", color: "#112233")
                let tagTwo = try store.createTag(name: "BetaTag", color: "#445566")
                var taggedPlain = ClipboardItem.fixture(
                    kind: .text,
                    text: "Ordinary non-sensitive tagged note",
                    copiedAt: Date(timeIntervalSince1970: 1_700_000_250),
                    tags: [tagOne.id, tagTwo.id]
                )
                taggedPlain.tagOrders = [tagOne.id: 1, tagTwo.id: 2]
                try store.upsert(taggedPlain)

                // Drain any prior free-page release from earlier steps so needsFreePageRelease starts false.
                store.flushPendingFreePageRelease()

                taggedPlain.tags = [tagOne.id]
                try store.upsert(taggedPlain)
                store.flushPendingFreePageRelease()

                let walURL = directory.appendingPathComponent("History.sqlite-wal")
                let walSizeAfterPlainTagDetach = (try? fileManager.attributesOfItem(atPath: walURL.path)[.size] as? Int64) ?? 0
                #expect(walSizeAfterPlainTagDetach > 0)

                let fetchedTagged = try #require(try store.fetchAll().first { $0.id == taggedPlain.id })
                #expect(fetchedTagged.tags == [tagOne.id])
                #expect(fetchedTagged.tagOrders == [tagOne.id: 1])

                // 4. Scoped loadingContent(of:scope:) (.body, .preview, .full) + upsert formatting preservation.
                let rtfBytes = try TestSupport.makeRTFData(text: "Scoped Rich Body")
                let htmlMarkup = "<section><h2>Scoped Rich Body</h2><p>Paragraph</p></section>"
                let richItem = ClipboardItem.fixture(
                    kind: .richText,
                    title: "Initial Scoped Title",
                    text: "Scoped Rich Body",
                    qrCodeText: "https://clipbook.app/scoped-qr",
                    rtfData: rtfBytes,
                    html: htmlMarkup,
                    copiedAt: Date(timeIntervalSince1970: 1_700_000_300),
                    tags: [tagOne.id]
                )
                try store.upsert(richItem)

                let richHeader1 = try #require(try store.fetchAll().first { $0.id == richItem.id })
                #expect(!richHeader1.isContentLoaded)
                #expect(richHeader1.hasFormatting)
                #expect(!richHeader1.isPreviewFormattingLoaded)
                #expect(!richHeader1.isFormattingLoaded)
                #expect(richHeader1.rtfData == nil)
                #expect(richHeader1.html == nil)

                var bodyOnly = try store.loadingContent(of: richHeader1, scope: .body)
                #expect(bodyOnly.isContentLoaded)
                #expect(bodyOnly.text == "Scoped Rich Body")
                #expect(bodyOnly.qrCodeText == "https://clipbook.app/scoped-qr")
                #expect(bodyOnly.searchText.localizedCaseInsensitiveContains("AlphaTag"))
                #expect(bodyOnly.rtfData == nil)
                #expect(bodyOnly.html == nil)
                #expect(!bodyOnly.isPreviewFormattingLoaded)
                #expect(!bodyOnly.isFormattingLoaded)

                bodyOnly.title = "Updated After Body Scope"
                try store.upsert(bodyOnly)

                let richHeader2 = try #require(try store.fetchAll().first { $0.id == richItem.id })
                #expect(richHeader2.title == "Updated After Body Scope")
                var previewOnly = try store.loadingContent(of: richHeader2, scope: .preview)
                #expect(previewOnly.isContentLoaded)
                #expect(previewOnly.rtfData == rtfBytes)
                #expect(previewOnly.html == nil)
                #expect(previewOnly.isPreviewFormattingLoaded)
                #expect(!previewOnly.isFormattingLoaded)

                previewOnly.title = "Updated After Preview Scope"
                try store.upsert(previewOnly)

                let richHeader3 = try #require(try store.fetchAll().first { $0.id == richItem.id })
                #expect(richHeader3.title == "Updated After Preview Scope")
                let upgradedFromPreview = try store.loadingContent(of: previewOnly, scope: .full)
                #expect(upgradedFromPreview.isFormattingLoaded)
                #expect(upgradedFromPreview.rtfData == rtfBytes)
                #expect(upgradedFromPreview.html == htmlMarkup)

                let fullFromUnloaded = try store.loadingContent(of: richHeader3, scope: .full)
                #expect(fullFromUnloaded.isFormattingLoaded)
                #expect(fullFromUnloaded.rtfData == rtfBytes)
                #expect(fullFromUnloaded.html == htmlMarkup)
            }
        }

        @Test
        func fetchSearchTextsRejectsNumericColumnsAndStoredUTF8DecodingMatchesFoundation() throws {
            // Stored UTF-8 decoding must agree with Foundation on every edge case, whichever
            // implementation the running OS selects.
            let utf8Samples: [[UInt8]] = [
                [],
                Array("plain ascii".utf8),
                Array("Café Straße 東京 🚀".utf8),
                [0xEF, 0xBB, 0xBF, 0x41],
                [0x41, 0xEF, 0xBB, 0xBF, 0x42],
                [0x41, 0x00, 0x42],
                [0x00],
                [0xFF],
                [0x41, 0x80],
                [0xC3],
                [0xC3, 0x28],
                [0xC0, 0xAF],
                [0xE0, 0x80, 0xAF],
                [0xED, 0xA0, 0x80],
                [0xED, 0xBF, 0xBF],
                [0xF4, 0x90, 0x80, 0x80],
                [0xF0, 0x9F, 0x9A],
                [0xF0, 0x9F, 0x9A, 0x80],
                [0xEF, 0xBF, 0xBE],
                [0xEF, 0xBF, 0xBF],
                [0x65, 0xCC, 0x81],
            ]
            for bytes in utf8Samples {
                let data = Data(bytes)
                let expected = String(data: data, encoding: .utf8)
                let actual = try? GRDBHistoryStore.decodeUTF8String(data)
                #expect(actual == expected, "UTF-8 decoding differs for bytes \(bytes)")
                if let actual, let expected {
                    #expect(Array(actual.utf8) == Array(expected.utf8), "UTF-8 bytes differ for \(bytes)")
                }
            }

            // A numeric value in a text or blob column of a plain row yields no search text.
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let columns = [
                    ("clips", "title", "id"),
                    ("clips", "filePathsData", "id"),
                    ("clips", "linkPreviewData", "id"),
                    ("clip_contents", "text", "clipId"),
                    ("clip_contents", "qrCodeText", "clipId"),
                ]
                var tamperedIDs: [UUID] = []
                for (index, _) in columns.enumerated() {
                    let item = ClipboardItem.fixture(
                        kind: .text,
                        title: "NumericTamperTitle\(index)",
                        text: "NumericTamperBody\(index)",
                        copiedAt: Date(timeIntervalSince1970: 1_700_100_000 + Double(index))
                    )
                    try store.upsert(item)
                    tamperedIDs.append(item.id)
                }
                let intact = ClipboardItem.fixture(
                    kind: .text,
                    text: "NumericTamperIntactBody",
                    copiedAt: Date(timeIntervalSince1970: 1_700_100_100)
                )
                try store.upsert(intact)

                let before = try #require(
                    try store.fetchSearchTexts(
                        for: tamperedIDs + [intact.id],
                        trashed: false,
                        tagNamesByID: [:],
                        isCancelled: { false }
                    )
                )
                for index in tamperedIDs.indices {
                    #expect(before[index]?.contains("NumericTamperBody\(index)") == true)
                }

                var rawDB: OpaquePointer?
                let dbPath = directory.appendingPathComponent("History.sqlite").path
                #expect(sqlite3_open_v2(dbPath, &rawDB, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
                for (index, column) in columns.enumerated() {
                    let value = index % 2 == 0 ? "424242" : "42.5"
                    let sql = "UPDATE \(column.0) SET \(column.1) = \(value) WHERE \(column.2) = '\(tamperedIDs[index].uuidString)';"
                    #expect(sqlite3_exec(rawDB, sql, nil, nil, nil) == SQLITE_OK, "Failed: \(sql)")
                    #expect(sqlite3_changes(rawDB) == 1, "No row changed: \(sql)")
                }
                sqlite3_close(rawDB)

                let after = try #require(
                    try store.fetchSearchTexts(
                        for: tamperedIDs + [intact.id],
                        trashed: false,
                        tagNamesByID: [:],
                        isCancelled: { false }
                    )
                )
                for index in tamperedIDs.indices {
                    #expect(after[index] == "", "Numeric \(columns[index].1) produced search text \(String(reflecting: after[index]))")
                }
                #expect(after[tamperedIDs.count]?.contains("NumericTamperIntactBody") == true)
            }
        }

        @Test
        func fetchSearchTextsPositionalAlignmentCursorScanEncryptionAndCancellation() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let fileManager = FileManager.default
                let imagesDir = directory.appendingPathComponent("Images", isDirectory: true)
                try fileManager.createDirectory(at: imagesDir, withIntermediateDirectories: true)

                let secretTag = try store.createTag(name: "InfraVault", color: "#9933CC")
                let batchTag = try store.createTag(name: "BulkTag", color: "#2288EE")
                let tagNamesByID = [
                    secretTag.id: secretTag.name,
                    batchTag.id: batchTag.name,
                ]

                let secretToken = ["Authorization", ": Bearer ", "SEARCH_ENCRYPTED_", "TOKEN_445566"].joined()
                let encryptedTextItem = ClipboardItem.fixture(
                    kind: .text,
                    title: "Encrypted Webhook Label",
                    text: secretToken,
                    qrCodeText: "QR_SECRET_MARKER_7788",
                    copiedAt: Date(timeIntervalSince1970: 1_700_000_010),
                    tags: [secretTag.id]
                )
                #expect(SensitiveContent.shouldEncryptAtRest(encryptedTextItem))
                try store.upsert(encryptedTextItem)

                let encImageID = UUID()
                let encImageSrcURL = imagesDir.appendingPathComponent("\(encImageID.uuidString).png")
                try TestSupport.makePNGData(pixelWidth: 16, pixelHeight: 16).write(to: encImageSrcURL)
                let encryptedImageItem = try store.saveAndReconcileItem(
                    ClipboardItem.fixture(
                        id: encImageID,
                        kind: .image,
                        title: "Diagram Caption",
                        text: "Vision OCR Payload",
                        assetPath: encImageSrcURL.path,
                        copiedAt: Date(timeIntervalSince1970: 1_700_000_020),
                        sensitivity: .sensitive
                    ),
                    convertingExternalAssets: true
                )
                #expect(encryptedImageItem.assetPath?.hasSuffix(".enc") == true)

                let trashedItem = ClipboardItem.fixture(
                    kind: .text,
                    text: "Trashed Searchable Note",
                    copiedAt: Date(timeIntervalSince1970: 1_700_000_030)
                )
                try store.upsert(trashedItem)
                try store.moveToTrash(ids: [trashedItem.id], at: Date(timeIntervalSince1970: 1_700_000_040))

                let missingID = UUID()

                // 1. <= 500 IDs (`IN (...)` path) with missing, trashed-mismatched, encrypted, image, and duplicate IDs.
                let smallQueryIDs = [
                    missingID,
                    encryptedTextItem.id,
                    trashedItem.id,
                    encryptedImageItem.id,
                    encryptedTextItem.id,
                ]
                let smallActiveResults = try #require(
                    try store.fetchSearchTexts(
                        for: smallQueryIDs,
                        trashed: false,
                        tagNamesByID: tagNamesByID,
                        isCancelled: { false }
                    )
                )
                #expect(smallActiveResults.count == smallQueryIDs.count)
                #expect(smallActiveResults[0] == nil)
                #expect(smallActiveResults[2] == nil)
                #expect(smallActiveResults[1] == smallActiveResults[4])

                let decryptedSearch = try #require(smallActiveResults[1])
                #expect(decryptedSearch.contains("SEARCH_ENCRYPTED_TOKEN_445566"))
                #expect(decryptedSearch.contains("Encrypted Webhook Label"))
                #expect(decryptedSearch.contains("QR_SECRET_MARKER_7788"))
                #expect(decryptedSearch.contains("InfraVault"))

                let imageSearch = try #require(smallActiveResults[3])
                #expect(imageSearch.contains("Vision OCR Payload"))
                #expect(imageSearch.contains("Diagram Caption"))
                #expect(!imageSearch.localizedCaseInsensitiveContains(encImageID.uuidString))
                #expect(!imageSearch.localizedCaseInsensitiveContains(".enc"))

                // Trashed == true flips visibility: trashedItem resolves while active items return nil.
                let smallTrashedResults = try #require(
                    try store.fetchSearchTexts(
                        for: [encryptedTextItem.id, trashedItem.id, missingID],
                        trashed: true,
                        tagNamesByID: tagNamesByID,
                        isCancelled: { false }
                    )
                )
                #expect(smallTrashedResults[0] == nil)
                #expect(smallTrashedResults[1]?.contains("Trashed Searchable Note") == true)
                #expect(smallTrashedResults[2] == nil)

                // 2. 1,200-ID sequential LEFT JOIN cursor scan (> 500 batch threshold).
                var bulkIDs: [UUID] = []
                bulkIDs.reserveCapacity(1_198)
                try store.performInTransaction {
                    for index in 0..<1_198 {
                        let id = UUID()
                        bulkIDs.append(id)
                        let isEncryptedRow = (index % 250 == 0)
                        let rowText = isEncryptedRow
                            ? ["api_key", "=", "BULK_SECRET_", "\(index)_990011223344"].joined()
                            : "BulkCursorEntry_\(index)"
                        let clip = ClipboardItem.fixture(
                            id: id,
                            kind: .text,
                            text: rowText,
                            copiedAt: Date(timeIntervalSince1970: 1_700_010_000 + Double(index)),
                            tags: (index % 100 == 0) ? [batchTag.id] : []
                        )
                        try store.upsert(clip)
                    }
                }

                // Build a 1,200-element ID array in reverse order with a missing ID at 333 and trashed ID at 777.
                var cursorQueryIDs = Array(bulkIDs.reversed())
                cursorQueryIDs.insert(missingID, at: 333)
                cursorQueryIDs.insert(trashedItem.id, at: 777)
                #expect(cursorQueryIDs.count == 1_200)

                let cursorResults = try #require(
                    try store.fetchSearchTexts(
                        for: cursorQueryIDs,
                        trashed: false,
                        tagNamesByID: tagNamesByID,
                        isCancelled: { false }
                    )
                )
                #expect(cursorResults.count == 1_200)
                #expect(cursorResults[333] == nil)
                #expect(cursorResults[777] == nil)

                // Verify positional alignment across both plain and encrypted rows in the 1,200-item result.
                for (pos, queriedID) in cursorQueryIDs.enumerated() {
                    if pos == 333 || pos == 777 {
                        #expect(cursorResults[pos] == nil)
                        continue
                    }
                    let slot = try #require(cursorResults[pos])
                    if let originalIndex = bulkIDs.firstIndex(of: queriedID),
                       (originalIndex == 0 || originalIndex == 500 || originalIndex == 1_000 || originalIndex == 1_197) {
                        if originalIndex % 250 == 0 {
                            #expect(slot.contains("BULK_SECRET_\(originalIndex)_990011223344"))
                        } else {
                            #expect(slot.contains("BulkCursorEntry_\(originalIndex)"))
                        }
                        if originalIndex % 100 == 0 {
                            #expect(slot.contains("BulkTag"))
                        }
                    }
                }

                // 3. Cancellation returns outer nil (both immediate and mid-cursor scan).
                #expect(
                    try store.fetchSearchTexts(
                        for: smallQueryIDs,
                        trashed: false,
                        tagNamesByID: tagNamesByID,
                        isCancelled: { true }
                    ) == nil
                )

                var cancelCheckCount = 0
                let midScanCancelled = try store.fetchSearchTexts(
                    for: cursorQueryIDs,
                    trashed: false,
                    tagNamesByID: tagNamesByID,
                    isCancelled: {
                        cancelCheckCount += 1
                        return cancelCheckCount >= 3
                    }
                )
                #expect(midScanCancelled == nil)
                #expect(cancelCheckCount >= 3)

                // 4. > searchInClauseChunkedMaxIDs (25,001 unique IDs) exercises the full-table scan fallback
                //    with positional alignment, trashed: true/false filtering, and cancellation.
                let fullScanCount = GRDBHistoryStore.searchInClauseChunkedMaxIDs + 1
                var fullScanIDs = (0..<(fullScanCount - 3)).map { _ in UUID() }
                fullScanIDs.insert(bulkIDs[0], at: 0)
                fullScanIDs.insert(bulkIDs[500], at: 12_500)
                fullScanIDs.insert(trashedItem.id, at: fullScanCount - 1)
                #expect(fullScanIDs.count == fullScanCount)

                let fullScanActive = try #require(
                    try store.fetchSearchTexts(
                        for: fullScanIDs,
                        trashed: false,
                        tagNamesByID: tagNamesByID,
                        isCancelled: { false }
                    )
                )
                #expect(fullScanActive.count == fullScanCount)
                #expect(try #require(fullScanActive[0]).contains("BULK_SECRET_0_990011223344"))
                #expect(try #require(fullScanActive[0]).contains("BulkTag"))
                #expect(try #require(fullScanActive[12_500]).contains("BULK_SECRET_500_990011223344"))
                #expect(fullScanActive[1] == nil)
                #expect(fullScanActive[fullScanCount - 1] == nil)

                let fullScanTrashed = try #require(
                    try store.fetchSearchTexts(
                        for: fullScanIDs,
                        trashed: true,
                        tagNamesByID: tagNamesByID,
                        isCancelled: { false }
                    )
                )
                #expect(fullScanTrashed[0] == nil)
                #expect(try #require(fullScanTrashed[fullScanCount - 1]).contains("Trashed Searchable Note"))

                let fullScanCancelled = try store.fetchSearchTexts(
                    for: fullScanIDs,
                    trashed: false,
                    tagNamesByID: tagNamesByID,
                    isCancelled: { true }
                )
                #expect(fullScanCancelled == nil)
            }
        }

        @Test
        func setSensitivityRoundTripExpiryRulesAndConcurrentReaderWALScrubbing() throws {
            try TestSupport.withTemporaryDirectory { directory in
                let fileManager = FileManager.default
                let dbURL = directory.appendingPathComponent("History.sqlite")
                let walURL = directory.appendingPathComponent("History.sqlite-wal")
                let imagesDir = directory.appendingPathComponent("Images", isDirectory: true)
                try fileManager.createDirectory(at: imagesDir, withIntermediateDirectories: true)

                let keyProvider = InMemoryDatabaseKeyProvider()
                let store = GRDBHistoryStore(directory: directory, keyProvider: keyProvider)
                defer { store.close() }

                // 1. .none -> .sensitive -> .notSensitive -> .sensitive DB + .png <-> .enc round-trip.
                let imgID = UUID()
                let plainImgURL = imagesDir.appendingPathComponent("\(imgID.uuidString).png")
                let encImgURL = imagesDir.appendingPathComponent("\(imgID.uuidString).enc")
                let pngBytes = try TestSupport.makePNGData(pixelWidth: 28, pixelHeight: 20, color: .systemIndigo)
                let pngMagic = Data([0x89, 0x50, 0x4E, 0x47])
                try pngBytes.write(to: plainImgURL)

                let initialImage = try store.saveAndReconcileItem(
                    ClipboardItem.fixture(
                        id: imgID,
                        kind: .image,
                        title: "Toggle Sensitivity Image",
                        text: "Benign OCR",
                        assetPath: plainImgURL.path,
                        imageDigest: "img-toggle-digest",
                        copiedAt: Date(timeIntervalSince1970: 1_700_000_100),
                        sensitivity: nil
                    ),
                    convertingExternalAssets: true
                )
                #expect(initialImage.sensitivity == nil)
                #expect(initialImage.assetPath == plainImgURL.path)
                #expect(fileManager.fileExists(atPath: plainImgURL.path))
                #expect(!fileManager.fileExists(atPath: encImgURL.path))

                let markedSensitive1 = try #require(try store.setSensitivity(.sensitive, for: imgID))
                #expect(markedSensitive1.sensitivity == .sensitive)
                #expect(markedSensitive1.assetPath == encImgURL.path)
                #expect(!fileManager.fileExists(atPath: plainImgURL.path))
                #expect(fileManager.fileExists(atPath: encImgURL.path))
                #expect(try Data(contentsOf: encImgURL).range(of: pngMagic) == nil)
                #expect(try Self.queryInt(at: dbURL, "SELECT isEncrypted FROM clips WHERE id = '\(imgID.uuidString)';") == 1)

                let markedNotSensitive = try #require(try store.setSensitivity(.notSensitive, for: imgID))
                #expect(markedNotSensitive.sensitivity == .notSensitive)
                #expect(markedNotSensitive.assetPath == plainImgURL.path)
                #expect(fileManager.fileExists(atPath: plainImgURL.path))
                #expect(!fileManager.fileExists(atPath: encImgURL.path))
                #expect(try Data(contentsOf: plainImgURL) == pngBytes)
                #expect(try Self.queryInt(at: dbURL, "SELECT isEncrypted FROM clips WHERE id = '\(imgID.uuidString)';") == 0)

                let markedSensitive2 = try #require(try store.setSensitivity(.sensitive, for: imgID))
                #expect(markedSensitive2.sensitivity == .sensitive)
                #expect(markedSensitive2.assetPath == encImgURL.path)
                #expect(!fileManager.fileExists(atPath: plainImgURL.path))
                #expect(fileManager.fileExists(atPath: encImgURL.path))
                #expect(try Self.queryInt(at: dbURL, "SELECT isEncrypted FROM clips WHERE id = '\(imgID.uuidString)';") == 1)

                // 2. expiresAt clearing rules on setSensitivity(.notSensitive, for:):
                //    - existing.sensitivity == nil (auto-detected secret) -> clears expiresAt to nil
                //    - existing.sensitivity == .sensitive (ConcealedType) -> preserves expiresAt
                let autoExpiry = Date(timeIntervalSince1970: 1_700_005_000)
                var autoSecretItem = ClipboardItem.fixture(
                    kind: .text,
                    text: ["Authorization", ": Bearer ", "AUTO_EXPIRY_", "SECRET_11223344"].joined(),
                    copiedAt: Date(timeIntervalSince1970: 1_700_000_200),
                    sensitivity: nil
                )
                autoSecretItem.expiresAt = autoExpiry
                #expect(SensitiveContent.shouldEncryptAtRest(autoSecretItem))
                try store.upsert(autoSecretItem)

                let clearedAuto = try #require(try store.setSensitivity(.notSensitive, for: autoSecretItem.id))
                #expect(clearedAuto.sensitivity == .notSensitive)
                #expect(clearedAuto.expiresAt == nil)

                let concealedExpiry = Date(timeIntervalSince1970: 1_700_006_000)
                var concealedItem = ClipboardItem.fixture(
                    kind: .text,
                    text: "Concealed clipboard value",
                    copiedAt: Date(timeIntervalSince1970: 1_700_000_250),
                    sensitivity: .sensitive
                )
                concealedItem.expiresAt = concealedExpiry
                try store.upsert(concealedItem)

                let preservedConcealed = try #require(try store.setSensitivity(.notSensitive, for: concealedItem.id))
                #expect(preservedConcealed.sensitivity == .notSensitive)
                #expect(preservedConcealed.expiresAt == concealedExpiry)

                // 3. Concurrent-reader WAL scrubbing:
                //    Seed plaintext canaries into both History.sqlite and History.sqlite-wal, hold an active
                //    DatabasePool reader snapshot via fetchItems(where:), verify delete + 0 -> 1 encryption
                //    upgrade return without blocking on the reader, then release the reader and flush to
                //    truncate History.sqlite-wal to 0 bytes with 0 plaintext canary occurrences on disk.
                let canaryDeleteMain = "CANARY_CONCURRENT_DELETE_MAIN_314159"
                let canaryDeleteWAL = "CANARY_CONCURRENT_DELETE_WAL_314159"
                let canaryUpgradePlain = "CANARY_CONCURRENT_UPGRADE_PLAIN_314159"

                var deleteTarget = ClipboardItem.fixture(
                    kind: .text,
                    text: canaryDeleteMain,
                    copiedAt: Date(timeIntervalSince1970: 1_700_000_300)
                )
                let upgradeTarget = ClipboardItem.fixture(
                    kind: .text,
                    text: canaryUpgradePlain,
                    copiedAt: Date(timeIntervalSince1970: 1_700_000_310)
                )
                try store.upsert(deleteTarget)
                try store.upsert(upgradeTarget)

                // Flush once so canaryDeleteMain and canaryUpgradePlain reside in History.sqlite main pages,
                // then write canaryDeleteWAL into History.sqlite-wal.
                try store.delete(autoSecretItem.id)
                store.flushPendingFreePageRelease()
                deleteTarget.text = canaryDeleteWAL
                try store.upsert(deleteTarget)

                #expect(try Data(contentsOf: dbURL).range(of: Data(canaryUpgradePlain.utf8)) != nil)
                #expect(try Data(contentsOf: walURL).range(of: Data(canaryDeleteWAL.utf8)) != nil)

                let readerSnapshotAcquired = DispatchSemaphore(value: 0)
                let releaseReaderSnapshot = DispatchSemaphore(value: 0)
                let readerCompleted = DispatchSemaphore(value: 0)
                let didPauseOnce = OSAllocatedUnfairLock(initialState: false)

                DispatchQueue.global(qos: .userInitiated).async {
                    _ = try? store.fetchItems { _ in
                        let shouldPause = didPauseOnce.withLock { paused -> Bool in
                            if paused { return false }
                            paused = true
                            return true
                        }
                        if shouldPause {
                            readerSnapshotAcquired.signal()
                            _ = releaseReaderSnapshot.wait(timeout: .now() + 10)
                        }
                        return true
                    }
                    readerCompleted.signal()
                }

                #expect(readerSnapshotAcquired.wait(timeout: .now() + 5) == .success)

                // Both writes must complete immediately while the DatabasePool reader is still blocked!
                let writeStart = ContinuousClock.now
                try store.delete(deleteTarget.id)
                let upgradedWhileReaderActive = try #require(
                    try store.setSensitivity(.sensitive, for: upgradeTarget.id)
                )
                let writeDuration = ContinuousClock.now - writeStart
                #expect(upgradedWhileReaderActive.sensitivity == .sensitive)
                #expect(writeDuration < .seconds(2))

                // Now let the active reader snapshot finish and drain the barrier free-page + WAL truncation pass.
                releaseReaderSnapshot.signal()
                #expect(readerCompleted.wait(timeout: .now() + 5) == .success)
                store.flushPendingFreePageRelease()

                let walSizeAfterFlush = (try? fileManager.attributesOfItem(atPath: walURL.path)[.size] as? Int64) ?? 0
                #expect(walSizeAfterFlush == 0)

                for checkURL in [dbURL, walURL] where fileManager.fileExists(atPath: checkURL.path) {
                    let rawBytes = try Data(contentsOf: checkURL)
                    for canary in [canaryDeleteMain, canaryDeleteWAL, canaryUpgradePlain] {
                        for (label, needle) in Self.canaryBytePatterns(for: canary) {
                            #expect(
                                rawBytes.range(of: needle) == nil,
                                "Found \(canary) (\(label)) in \(checkURL.lastPathComponent)"
                            )
                        }
                    }
                }

                // Upgraded item still decrypts cleanly via GRDBHistoryStore.
                let fetchedUpgraded = try #require(try store.fetchAll().first { $0.id == upgradeTarget.id })
                #expect(!fetchedUpgraded.isContentLoaded)
                #expect(try store.loadingContent(of: fetchedUpgraded, scope: .body).text == canaryUpgradePlain)
            }
        }

        @Test
        func clipTagsCascadeDeleteOnTrashedItems() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = directory.appendingPathComponent("History.sqlite")
                let tagKeep = try store.createTag(name: "CascadeKeep", color: "#1188CC")
                let tagDrop = try store.createTag(name: "CascadeDrop", color: "#CC4411")

                let trashedOne = ClipboardItem.fixture(
                    kind: .text,
                    text: "Trashed clip one",
                    copiedAt: Date(timeIntervalSince1970: 1_700_000_100),
                    isFavorite: true,
                    tags: [tagKeep.id, tagDrop.id]
                )
                let trashedTwo = ClipboardItem.fixture(
                    kind: .text,
                    text: "Trashed clip two",
                    copiedAt: Date(timeIntervalSince1970: 1_700_000_200),
                    tags: [tagKeep.id]
                )
                try store.upsert(trashedOne)
                try store.upsert(trashedTwo)
                try store.moveToTrash(
                    ids: [trashedOne.id, trashedTwo.id],
                    at: Date(timeIntervalSince1970: 1_700_000_300)
                )

                // Deleting a tag cascades into clip_tags even on trashed items.
                try store.deleteTag(id: tagDrop.id)
                let afterTagDelete = try #require(try store.fetchTrashedItems().first { $0.id == trashedOne.id })
                #expect(afterTagDelete.tags == [tagKeep.id])

                // Deleting a trashed clip cascades into clip_tags and clip_contents.
                try store.delete(trashedOne.id)
                store.flushPendingFreePageRelease()
                #expect(
                    try Self.queryInt(
                        at: dbURL,
                        "SELECT count(*) FROM clip_tags WHERE clipId = '\(trashedOne.id.uuidString)';"
                    ) == 0
                )
                #expect(
                    try Self.queryInt(
                        at: dbURL,
                        "SELECT count(*) FROM clip_contents WHERE clipId = '\(trashedOne.id.uuidString)';"
                    ) == 0
                )

                // clear(keepingFavoritesAndTaggedItems: true) deletes remaining trashed items and cascades clip_tags.
                try store.clear(keepingFavoritesAndTaggedItems: true)
                store.flushPendingFreePageRelease()
                #expect(try store.fetchTrashedItems().isEmpty)
                #expect(
                    try Self.queryInt(
                        at: dbURL,
                        "SELECT count(*) FROM clip_tags WHERE clipId = '\(trashedTwo.id.uuidString)';"
                    ) == 0
                )
            }
        }

        @Test
        func rowTamperAndPlaintextDowngradeIsolation() throws {
            try TestSupport.withTemporaryDirectory { directory in
                let fileManager = FileManager.default
                let dbURL = directory.appendingPathComponent("History.sqlite")
                let imagesDir = directory.appendingPathComponent("Images", isDirectory: true)
                try fileManager.createDirectory(at: imagesDir, withIntermediateDirectories: true)

                let masterKey = SymmetricKey(size: .bits256)
                let derivedKeys = ClipBookDerivedKeys(masterKey: masterKey)
                let keyProvider = InMemoryDatabaseKeyProvider(key: masterKey)

                let healthyID = UUID()
                let tamperedTextID = UUID()
                let tamperedTitleID = UUID()
                let plainAssetPathID = UUID()
                let downgradedPNGPathID = UUID()

                for id in [plainAssetPathID, downgradedPNGPathID] {
                    let imgURL = imagesDir.appendingPathComponent("\(id.uuidString).png")
                    try TestSupport.makePNGData(pixelWidth: 16, pixelHeight: 16).write(to: imgURL)
                }

                // Seed 1 healthy item + 4 encrypted items to tamper individually.
                do {
                    let seedStore = GRDBHistoryStore(directory: directory, keyProvider: keyProvider)
                    defer { seedStore.close() }

                    try seedStore.upsert(
                        ClipboardItem.fixture(
                            id: healthyID,
                            kind: .text,
                            text: "Healthy surviving item",
                            copiedAt: Date(timeIntervalSince1970: 1_700_000_500)
                        )
                    )

                    let tamperedTextItem = ClipboardItem.fixture(
                        id: tamperedTextID,
                        kind: .text,
                        title: "Valid Title",
                        text: ["Authorization", ": Bearer ", "TAMPER_TEXT_", "1111222233334444"].joined(),
                        copiedAt: Date(timeIntervalSince1970: 1_700_000_400)
                    )
                    let tamperedTitleItem = ClipboardItem.fixture(
                        id: tamperedTitleID,
                        kind: .text,
                        title: "Encrypted Title To Tamper",
                        text: ["Authorization", ": Bearer ", "TAMPER_TITLE_", "2222333344445555"].joined(),
                        copiedAt: Date(timeIntervalSince1970: 1_700_000_300)
                    )
                    let plainAssetPathItem = ClipboardItem.fixture(
                        id: plainAssetPathID,
                        kind: .image,
                        title: "Encrypted Image 1",
                        assetPath: imagesDir.appendingPathComponent("\(plainAssetPathID.uuidString).png").path,
                        copiedAt: Date(timeIntervalSince1970: 1_700_000_200),
                        sensitivity: .sensitive
                    )
                    let downgradedPNGPathItem = ClipboardItem.fixture(
                        id: downgradedPNGPathID,
                        kind: .image,
                        title: "Encrypted Image 2",
                        assetPath: imagesDir.appendingPathComponent("\(downgradedPNGPathID.uuidString).png").path,
                        copiedAt: Date(timeIntervalSince1970: 1_700_000_100),
                        sensitivity: .sensitive
                    )

                    #expect(SensitiveContent.shouldEncryptAtRest(tamperedTextItem))
                    #expect(SensitiveContent.shouldEncryptAtRest(tamperedTitleItem))
                    #expect(SensitiveContent.shouldEncryptAtRest(plainAssetPathItem))
                    #expect(SensitiveContent.shouldEncryptAtRest(downgradedPNGPathItem))

                    try seedStore.upsert(tamperedTextItem)
                    try seedStore.upsert(tamperedTitleItem)
                    _ = try seedStore.saveAndReconcileItem(plainAssetPathItem, convertingExternalAssets: true)
                    _ = try seedStore.saveAndReconcileItem(downgradedPNGPathItem, convertingExternalAssets: true)
                }

                // Apply 4 distinct tamper / downgrade attacks directly in SQLite:
                // 1) Plaintext UTF-8 bytes in clip_contents.text on an isEncrypted == 1 row
                // 2) Plaintext UTF-8 bytes in clips.title on an isEncrypted == 1 row
                // 3) Plaintext UTF-8 bytes in clips.assetPath on an isEncrypted == 1 row
                // 4) Validly AES-GCM-sealed downgraded ".png" path in clips.assetPath on an isEncrypted == 1 row
                let sealedDowngradedPNGPath = try HistoryCrypto.sealColumn(
                    Data(imagesDir.appendingPathComponent("\(downgradedPNGPathID.uuidString).png").path.utf8),
                    table: "clips",
                    column: "assetPath",
                    clipID: downgradedPNGPathID,
                    keys: derivedKeys
                )
                try Self.executeSQL(at: dbURL, """
                    UPDATE clip_contents SET text = \(Self.sqlHex(Data("injected plaintext body".utf8)))
                    WHERE clipId = '\(tamperedTextID.uuidString)';
                    UPDATE clips SET title = \(Self.sqlHex(Data("injected plaintext title".utf8)))
                    WHERE id = '\(tamperedTitleID.uuidString)';
                    UPDATE clips SET assetPath = \(Self.sqlHex(Data(imagesDir.appendingPathComponent("\(plainAssetPathID.uuidString).enc").path.utf8)))
                    WHERE id = '\(plainAssetPathID.uuidString)';
                    UPDATE clips SET assetPath = \(Self.sqlHex(sealedDowngradedPNGPath))
                    WHERE id = '\(downgradedPNGPathID.uuidString)';
                    """)

                // Verify batch isolation + strict authenticationFailed throws across loadingContent, fetchStoredFilePaths, and setSensitivity.
                do {
                    let store = GRDBHistoryStore(directory: directory, keyProvider: keyProvider)
                    defer { store.close() }

                    let allItems = try store.fetchAll()
                    #expect(allItems.count == 5)
                    let byID = Dictionary(uniqueKeysWithValues: allItems.map { ($0.id, $0) })

                    let healthy = try #require(byID[healthyID])
                    #expect(!healthy.isContentLoaded)
                    #expect(healthy.previewText == "Healthy surviving item")
                    #expect(try store.loadingContent(of: healthy, scope: .body).text == "Healthy surviving item")

                    // tamperedTextID only tampered clip_contents.text (which unloaded fetchAll() skips);
                    // hydrating its body or changing sensitivity strictly throws authenticationFailed.
                    let tamperedTextHeader = try #require(byID[tamperedTextID])
                    #expect(!tamperedTextHeader.isContentLoaded)
                    #expect(tamperedTextHeader.title == "Valid Title")
                    #expect(throws: HistoryStoreError.authenticationFailed) {
                        _ = try store.loadingContent(of: tamperedTextHeader, scope: .body)
                    }
                    #expect(throws: HistoryStoreError.authenticationFailed) {
                        _ = try store.setSensitivity(.notSensitive, for: tamperedTextID)
                    }

                    for corruptID in [tamperedTitleID, plainAssetPathID, downgradedPNGPathID] {
                        let placeholder = try #require(byID[corruptID])
                        #expect(placeholder.sensitivity == .sensitive)
                        #expect(placeholder.assetPath == nil)
                        #expect(placeholder.title == nil)
                        #expect(placeholder.textPreview == nil)
                        #expect(placeholder.searchText.isEmpty)
                        #expect(!placeholder.isContentLoaded)

                        #expect(throws: HistoryStoreError.authenticationFailed) {
                            _ = try store.loadingContent(of: placeholder, scope: .body)
                        }
                        #expect(throws: HistoryStoreError.authenticationFailed) {
                            _ = try store.setSensitivity(.notSensitive, for: corruptID)
                        }
                    }

                    // fetchStoredFilePaths strictly throws authenticationFailed on tampered/downgraded assetPath!
                    #expect(throws: HistoryStoreError.authenticationFailed) {
                        _ = try store.fetchStoredFilePaths()
                    }

                    // Isolate downgradedPNGPathID alone as the only assetPath row to prove the sealed .png downgrade
                    // independently triggers authenticationFailed in fetchStoredFilePaths.
                    try store.delete(plainAssetPathID)
                    #expect(throws: HistoryStoreError.authenticationFailed) {
                        _ = try store.fetchStoredFilePaths()
                    }
                }
            }
        }

        @Test
        func upsertAndSaveAndReconcileRejectCorruptEncryptedPlaceholdersWithoutOverwriting() throws {
            try TestSupport.withTemporaryDirectory { directory in
                let fileManager = FileManager.default
                let dbURL = directory.appendingPathComponent("History.sqlite")
                let imagesDir = directory.appendingPathComponent("Images", isDirectory: true)
                try fileManager.createDirectory(at: imagesDir, withIntermediateDirectories: true)

                let masterKey = SymmetricKey(size: .bits256)
                let keyProvider = InMemoryDatabaseKeyProvider(key: masterKey)

                let healthyID = UUID()
                let corruptTextID = UUID()
                let corruptImageID = UUID()
                let sourcePNG = imagesDir.appendingPathComponent("\(corruptImageID.uuidString).png")
                try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 24, color: .systemTeal).write(to: sourcePNG)
                var encAssetURL: URL!

                do {
                    let seedStore = GRDBHistoryStore(directory: directory, keyProvider: keyProvider)
                    defer { seedStore.close() }

                    try seedStore.upsert(
                        ClipboardItem.fixture(
                            id: healthyID,
                            kind: .text,
                            text: "Healthy control clip",
                            copiedAt: Date(timeIntervalSince1970: 1_700_200_300)
                        )
                    )

                    let secretTextItem = ClipboardItem.fixture(
                        id: corruptTextID,
                        kind: .text,
                        title: "Protected Secret Title",
                        text: ["Authorization", ": Bearer ", "PLACEHOLDER_GUARD_", "4455667788990011"].joined(),
                        copiedAt: Date(timeIntervalSince1970: 1_700_200_200)
                    )
                    #expect(SensitiveContent.shouldEncryptAtRest(secretTextItem))
                    try seedStore.upsert(secretTextItem)

                    let secretImageItem = ClipboardItem.fixture(
                        id: corruptImageID,
                        kind: .image,
                        title: "Protected Image Title",
                        text: ["Authorization", ": Bearer ", "IMAGE_PLACEHOLDER_", "9988776655443322"].joined(),
                        assetPath: sourcePNG.path,
                        copiedAt: Date(timeIntervalSince1970: 1_700_200_100),
                        sensitivity: .sensitive
                    )
                    let savedImage = try seedStore.saveAndReconcileItem(secretImageItem, convertingExternalAssets: true)
                    encAssetURL = URL(fileURLWithPath: try #require(savedImage.assetPath))
                }

                // Tamper encrypted header columns on both secret rows while keeping clip_contents.text and the .enc asset intact.
                try Self.executeSQL(at: dbURL, """
                    UPDATE clips SET title = \(Self.sqlHex(Data("corrupted-header-title".utf8)))
                    WHERE id = '\(corruptTextID.uuidString)';
                    UPDATE clips SET assetPath = \(Self.sqlHex(Data("corrupted-header-asset-path".utf8)))
                    WHERE id = '\(corruptImageID.uuidString)';
                    """)

                func snapshotRowState(for id: UUID) throws -> String {
                    try #require(
                        try Self.queryText(
                            at: dbURL,
                            """
                            SELECT c.isEncrypted || '|' || c.isFavorite || '|' || coalesce(hex(c.title), 'NULL')
                                || '|' || coalesce(hex(c.textPreview), 'NULL') || '|' || coalesce(hex(c.assetPath), 'NULL')
                                || '|' || coalesce(hex(cc.text), 'NULL')
                            FROM clips c
                            LEFT JOIN clip_contents cc ON cc.clipId = c.id
                            WHERE c.id = '\(id.uuidString)';
                            """
                        )
                    )
                }

                let baselineTextRow = try snapshotRowState(for: corruptTextID)
                let baselineImageRow = try snapshotRowState(for: corruptImageID)
                let baselineEncBytes = try Data(contentsOf: encAssetURL)

                do {
                    let store = GRDBHistoryStore(directory: directory, keyProvider: keyProvider)
                    defer { store.close() }

                    let byID = Dictionary(uniqueKeysWithValues: try store.fetchAll().map { ($0.id, $0) })
                    let healthy = try #require(byID[healthyID])
                    #expect(!healthy.isCorruptPlaceholder)

                    for corruptID in [corruptTextID, corruptImageID] {
                        let placeholder = try #require(byID[corruptID])
                        #expect(placeholder.isCorruptPlaceholder)
                        #expect(placeholder.unloadingContent().isCorruptPlaceholder)
                        #expect(placeholder.withLoadedContent(text: "forged-body", qrCodeText: nil).isCorruptPlaceholder)

                        var mutatedUnloaded = placeholder
                        mutatedUnloaded.isFavorite = true
                        mutatedUnloaded.title = "Attempted Overwrite Title"
                        #expect(throws: HistoryStoreError.authenticationFailed) {
                            try store.upsert(mutatedUnloaded)
                        }
                        #expect(throws: HistoryStoreError.authenticationFailed) {
                            _ = try store.saveAndReconcileItem(mutatedUnloaded, convertingExternalAssets: false)
                        }
                        #expect(throws: HistoryStoreError.authenticationFailed) {
                            _ = try store.saveAndReconcileItem(mutatedUnloaded, convertingExternalAssets: true)
                        }

                        let mutatedLoaded = mutatedUnloaded.withLoadedContent(
                            text: "Attempted Overwrite Plaintext Body",
                            qrCodeText: nil
                        )
                        #expect(throws: HistoryStoreError.authenticationFailed) {
                            try store.upsert(mutatedLoaded)
                        }
                        #expect(throws: HistoryStoreError.authenticationFailed) {
                            _ = try store.saveAndReconcileItem(mutatedLoaded, convertingExternalAssets: true)
                        }

                        // Even a caller passing a non-placeholder unloaded header for the tampered ID is blocked by header authentication.
                        let synthesizedUnloaded = ClipboardItem.fromStoredHeader(
                            id: corruptID,
                            kind: placeholder.kind,
                            title: "Bypassed Flag Attempt",
                            textPreview: nil,
                            characterCount: 0,
                            containsPreviewSecret: true,
                            containsRestSecret: true,
                            hasRecognizedText: false,
                            hasQRCodeText: false,
                            isSVGText: false,
                            hasFormatting: false,
                            htmlDigest: nil,
                            imageDigest: nil,
                            imageWidth: nil,
                            imageHeight: nil,
                            assetPath: nil,
                            filePaths: [],
                            sourceAppName: placeholder.sourceAppName,
                            sourceBundleIdentifier: placeholder.sourceBundleIdentifier,
                            copiedAt: placeholder.copiedAt,
                            firstCopiedAt: placeholder.firstCopiedAt,
                            byteSize: placeholder.byteSize,
                            isFavorite: true,
                            tags: [],
                            tagOrders: [:],
                            copyCount: placeholder.copyCount,
                            linkPreviewDetails: nil,
                            copySequenceID: nil,
                            copySequenceOrder: nil,
                            favoriteOrder: nil,
                            sensitivity: .sensitive,
                            expiresAt: nil,
                            deletedAt: nil,
                            storedContentKey: nil,
                            isCorruptPlaceholder: false
                        )
                        #expect(!synthesizedUnloaded.isCorruptPlaceholder)
                        #expect(throws: HistoryStoreError.authenticationFailed) {
                            try store.upsert(synthesizedUnloaded)
                        }
                        #expect(throws: HistoryStoreError.authenticationFailed) {
                            _ = try store.saveAndReconcileItem(synthesizedUnloaded, convertingExternalAssets: true)
                        }
                    }

                    store.flushPendingFreePageRelease()
                }

                #expect(try snapshotRowState(for: corruptTextID) == baselineTextRow)
                #expect(try snapshotRowState(for: corruptImageID) == baselineImageRow)
                #expect(try Data(contentsOf: encAssetURL) == baselineEncBytes)
            }
        }

        @Test
        func storeLockStateFailClosedAndRetryUnlockRecovery() throws {
            try TestSupport.withTemporaryDirectory { directory in
                let fileManager = FileManager.default
                let dbURL = directory.appendingPathComponent("History.sqlite")
                let walURL = directory.appendingPathComponent("History.sqlite-wal")
                let shmURL = directory.appendingPathComponent("History.sqlite-shm")
                let imagesDir = directory.appendingPathComponent("Images", isDirectory: true)
                try fileManager.createDirectory(at: imagesDir, withIntermediateDirectories: true)

                let originalKey = SymmetricKey(size: .bits256)
                let seedProvider = InMemoryDatabaseKeyProvider(key: originalKey)

                let textClipID = UUID()
                let encImageID = UUID()
                let srcPNG = imagesDir.appendingPathComponent("\(encImageID.uuidString).png")
                try TestSupport.makePNGData(pixelWidth: 20, pixelHeight: 20).write(to: srcPNG)
                var encAssetURL: URL!

                do {
                    let seedStore = GRDBHistoryStore(directory: directory, keyProvider: seedProvider)
                    defer { seedStore.close() }

                    let secretTextItem = ClipboardItem.fixture(
                        id: textClipID,
                        kind: .text,
                        text: ["Authorization", ": Bearer ", "LOCK_STATE_", "SECRET_555566667777"].joined(),
                        copiedAt: Date(timeIntervalSince1970: 1_700_000_100)
                    )
                    #expect(SensitiveContent.shouldEncryptAtRest(secretTextItem))
                    try seedStore.upsert(secretTextItem)
                    let savedImg = try seedStore.saveAndReconcileItem(
                        ClipboardItem.fixture(
                            id: encImageID,
                            kind: .image,
                            assetPath: srcPNG.path,
                            copiedAt: Date(timeIntervalSince1970: 1_700_000_200),
                            sensitivity: .sensitive
                        ),
                        convertingExternalAssets: true
                    )
                    encAssetURL = URL(fileURLWithPath: try #require(savedImg.assetPath))
                }

                // Backdate History.sqlite mtime so any accidental write/open mutation visibly changes st_mtimespec.
                let fixedMtime = Date(timeIntervalSince1970: 1_700_000_000)
                try fileManager.setAttributes([.modificationDate: fixedMtime], ofItemAtPath: dbURL.path)
                let dbBytesBaseline = try Data(contentsOf: dbURL)
                let encBytesBaseline = try Data(contentsOf: encAssetURL)
                var statBaseline = stat()
                #expect(Darwin.lstat(dbURL.path, &statBaseline) == 0)

                // 1. errSecItemNotFound -> .locked(.notFound) on existing v5 DB (leaves DB bytes/mtime & .enc untouched).
                let keychainState = OSAllocatedUnfairLock<Data?>(initialState: nil)
                let addCallCount = OSAllocatedUnfairLock(initialState: 0)
                let mockClient = SecItemClient(
                    copyMatching: { _, result in
                        guard let stored = keychainState.withLock({ $0 }) else {
                            return errSecItemNotFound
                        }
                        result?.pointee = stored as CFData
                        return errSecSuccess
                    },
                    add: { _, _ in
                        addCallCount.withLock { $0 += 1 }
                        return errSecSuccess
                    }
                )
                let keychainProvider = SystemKeychainKeyProvider(client: mockClient, allowsTestClient: true)

                do {
                    let lockedStore = GRDBHistoryStore(directory: directory, keyProvider: keychainProvider)
                    defer { lockedStore.close() }

                    #expect(lockedStore.lockState == .locked(.notFound))
                    #expect(addCallCount.withLock { $0 } == 0)

                    var statAfterLockedInit = stat()
                    #expect(Darwin.lstat(dbURL.path, &statAfterLockedInit) == 0)
                    #expect(statAfterLockedInit.st_mtimespec.tv_sec == statBaseline.st_mtimespec.tv_sec)
                    #expect(statAfterLockedInit.st_mtimespec.tv_nsec == statBaseline.st_mtimespec.tv_nsec)
                    #expect(try Data(contentsOf: dbURL) == dbBytesBaseline)
                    #expect(!fileManager.fileExists(atPath: walURL.path))
                    #expect(!fileManager.fileExists(atPath: shmURL.path))
                    #expect(try Data(contentsOf: encAssetURL) == encBytesBaseline)

                    #expect(throws: HistoryStoreError.encryptionKeyUnavailable(.notFound)) {
                        _ = try lockedStore.fetchAll()
                    }
                    #expect(throws: HistoryStoreError.encryptionKeyUnavailable(.notFound)) {
                        _ = try lockedStore.fetchStoredFilePaths()
                    }
                    #expect(throws: HistoryStoreError.encryptionKeyUnavailable(.notFound)) {
                        _ = try lockedStore.capture(
                            ClipboardItem.fixture(kind: .text, text: "Blocked while locked"),
                            updatesCopySequence: false
                        )
                    }

                    // Restore key into Keychain and recover via retryUnlock().
                    keychainState.withLock { $0 = MasterKeyHexCodec.encode(originalKey) }
                    try lockedStore.retryUnlock()
                    #expect(lockedStore.lockState == .unlocked)
                    #expect(Set(try lockedStore.fetchAll().map(\.id)) == [textClipID, encImageID])
                }

                // 2. Wrong master key -> .keyMismatch on existing v5 DB (leaves DB bytes/mtime & .enc untouched).
                try fileManager.setAttributes([.modificationDate: fixedMtime], ofItemAtPath: dbURL.path)
                let dbBytesBeforeMismatch = try Data(contentsOf: dbURL)
                var statBeforeMismatch = stat()
                #expect(Darwin.lstat(dbURL.path, &statBeforeMismatch) == 0)

                let mutableKeyProvider = InMemoryDatabaseKeyProvider(key: SymmetricKey(size: .bits256))
                do {
                    let mismatchStore = GRDBHistoryStore(directory: directory, keyProvider: mutableKeyProvider)
                    defer { mismatchStore.close() }

                    #expect(mismatchStore.lockState == .keyMismatch)

                    var statAfterMismatch = stat()
                    #expect(Darwin.lstat(dbURL.path, &statAfterMismatch) == 0)
                    #expect(statAfterMismatch.st_mtimespec.tv_sec == statBeforeMismatch.st_mtimespec.tv_sec)
                    #expect(statAfterMismatch.st_mtimespec.tv_nsec == statBeforeMismatch.st_mtimespec.tv_nsec)
                    #expect(try Data(contentsOf: dbURL) == dbBytesBeforeMismatch)
                    #expect(!fileManager.fileExists(atPath: walURL.path))
                    #expect(!fileManager.fileExists(atPath: shmURL.path))
                    #expect(try Data(contentsOf: encAssetURL) == encBytesBaseline)

                    #expect(throws: HistoryStoreError.encryptionKeyMismatch) {
                        _ = try mismatchStore.fetchAll()
                    }
                    #expect(throws: HistoryStoreError.encryptionKeyMismatch) {
                        _ = try mismatchStore.fetchStoredFilePaths()
                    }

                    // Install matching key and recover via retryUnlock().
                    mutableKeyProvider.setKey(originalKey)
                    try mismatchStore.retryUnlock()
                    #expect(mismatchStore.lockState == .unlocked)
                    #expect(Set(try mismatchStore.fetchAll().map(\.id)) == [textClipID, encImageID])
                    #expect(try Data(contentsOf: encAssetURL) == encBytesBaseline)
                }
            }
        }

        @Test
        func startupMigrationCutoverAndPostCommitDualAssetCrashRecovery() throws {
            try TestSupport.withTemporaryDirectory { rootDir in
                let fileManager = FileManager.default

                func makeLegacyV4MainAndWALSnapshots(
                    mainID: UUID,
                    mainText: String,
                    walID: UUID,
                    walText: String
                ) throws -> (dbBytes: Data, walBytes: Data) {
                    let scratchDir = rootDir.appendingPathComponent("Scratch-\(UUID().uuidString)", isDirectory: true)
                    try fileManager.createDirectory(at: scratchDir, withIntermediateDirectories: true)
                    defer { try? fileManager.removeItem(at: scratchDir) }

                    let scratchDB = scratchDir.appendingPathComponent("History.sqlite")
                    let scratchWAL = scratchDir.appendingPathComponent("History.sqlite-wal")
                    var dbSnapshot = Data()
                    var walSnapshot = Data()

                    try Self.withDatabase(at: scratchDB) { db in
                        func exec(_ sql: String) throws {
                            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                                throw TestSQLiteFixtureError.stepFailed(String(cString: sqlite3_errmsg(db)))
                            }
                        }

                        func insertV4TextClip(id: UUID, text: String, copiedAt: Double) throws {
                            let payloadObj: [String: Any] = [
                                "id": id.uuidString,
                                "kind": ClipboardKind.text.rawValue,
                                "text": text,
                                "filePaths": [String](),
                                "sourceAppName": "LegacyApp",
                                "copiedAt": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: copiedAt)),
                                "byteSize": text.utf8.count,
                                "isFavorite": false,
                                "tags": [Int](),
                                "searchText": text,
                                "copyCount": 1,
                            ]
                            let payloadData = try JSONSerialization.data(withJSONObject: payloadObj, options: [.sortedKeys])
                            try exec("""
                                INSERT INTO clips (id, kind, copiedAt, favorite, sourceApp, searchText, contentKey, payload, html, rtf, deletedAt, expiresAt)
                                VALUES ('\(id.uuidString)', 'text', \(copiedAt), 0, 'LegacyApp', '\(text)', '', \(Self.sqlHex(payloadData)), NULL, NULL, NULL, NULL);
                                """)
                        }

                        try exec("""
                            PRAGMA auto_vacuum = NONE;
                            PRAGMA secure_delete = OFF;
                            PRAGMA journal_mode = WAL;
                            PRAGMA synchronous = NORMAL;
                            PRAGMA wal_autocheckpoint = 0;
                            CREATE TABLE tags (
                                id INTEGER PRIMARY KEY AUTOINCREMENT,
                                name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                                color TEXT NOT NULL
                            );
                            CREATE TABLE clips (
                                id TEXT PRIMARY KEY,
                                kind TEXT NOT NULL,
                                copiedAt REAL NOT NULL,
                                favorite INTEGER NOT NULL,
                                sourceApp TEXT,
                                searchText TEXT NOT NULL,
                                contentKey TEXT NOT NULL DEFAULT '',
                                payload BLOB NOT NULL,
                                html TEXT,
                                rtf BLOB,
                                deletedAt REAL,
                                expiresAt REAL
                            );
                            PRAGMA user_version = 4;
                            """)

                        try insertV4TextClip(id: mainID, text: mainText, copiedAt: 1_700_000_100)
                        try exec("PRAGMA wal_checkpoint(TRUNCATE);")
                        try insertV4TextClip(id: walID, text: walText, copiedAt: 1_700_000_200)

                        dbSnapshot = try Data(contentsOf: scratchDB)
                        walSnapshot = try Data(contentsOf: scratchWAL)
                    }

                    #expect(dbSnapshot.range(of: Data(walText.utf8)) == nil)
                    #expect(walSnapshot.range(of: Data(walText.utf8)) != nil)
                    return (dbSnapshot, walSnapshot)
                }

                // Case A: Incomplete History.v5.migrating.sqlite (user_version = 0) + History.sqlite.scrubbing + History.sqlite-wal.scrubbing with History.sqlite absent.
                let dirA = rootDir.appendingPathComponent("CaseA", isDirectory: true)
                try fileManager.createDirectory(at: dirA, withIntermediateDirectories: true)
                let dbURLA = dirA.appendingPathComponent("History.sqlite")
                let migratingURLA = dirA.appendingPathComponent("History.v5.migrating.sqlite")
                let scrubbingDBA = dirA.appendingPathComponent("History.sqlite.scrubbing")
                let scrubbingWALA = dirA.appendingPathComponent("History.sqlite-wal.scrubbing")

                let mainIDA = UUID()
                let walIDA = UUID()
                let snapshotsA = try makeLegacyV4MainAndWALSnapshots(
                    mainID: mainIDA,
                    mainText: "RecoveredLegacyMainRowA",
                    walID: walIDA,
                    walText: "RecoveredLegacyWALRowA"
                )
                try snapshotsA.dbBytes.write(to: scrubbingDBA, options: .atomic)
                try snapshotsA.walBytes.write(to: scrubbingWALA, options: .atomic)
                try Self.executeSQL(
                    at: migratingURLA,
                    """
                    CREATE TABLE store_metadata (key TEXT PRIMARY KEY NOT NULL, value BLOB NOT NULL);
                    PRAGMA user_version = 0;
                    """
                )
                #expect(!fileManager.fileExists(atPath: dbURLA.path))
                #expect(try Self.queryInt(at: migratingURLA, "PRAGMA user_version;") == 0)

                do {
                    let storeA = GRDBHistoryStore(directory: dirA, keyProvider: InMemoryDatabaseKeyProvider())
                    defer { storeA.close() }
                    #expect(storeA.lockState == .unlocked)
                    let itemsA = try storeA.fetchAll()
                    #expect(Set(itemsA.map(\.id)) == [mainIDA, walIDA])
                    let hydratedTextsA = Set(try itemsA.compactMap { try storeA.loadingContent(of: $0, scope: .body).text })
                    #expect(hydratedTextsA == ["RecoveredLegacyMainRowA", "RecoveredLegacyWALRowA"])
                    #expect(try Self.inspectDatabaseState(at: dbURLA).schemaVersion == Int32(GRDBHistoryStore.currentSchemaVersion))

                    for fileURL in try Self.allRegularFilesRecursively(in: dirA) {
                        let name = fileURL.lastPathComponent
                        #expect(!name.contains(".migrating"))
                        #expect(!name.hasSuffix(".scrubbing"))
                    }
                }

                // Case B: Completed v5 History.v5.migrating.sqlite (matching key_verifier_v1) + History.sqlite.scrubbing with secret canary and History.sqlite absent.
                let seedDirB = rootDir.appendingPathComponent("SeedB", isDirectory: true)
                let dirB = rootDir.appendingPathComponent("CaseB", isDirectory: true)
                try fileManager.createDirectory(at: seedDirB, withIntermediateDirectories: true)
                try fileManager.createDirectory(at: dirB, withIntermediateDirectories: true)

                let masterKeyB = SymmetricKey(size: .bits256)
                let keyProviderB = InMemoryDatabaseKeyProvider(key: masterKeyB)
                let promotedClipID = UUID()
                do {
                    let seedStoreB = GRDBHistoryStore(directory: seedDirB, keyProvider: keyProviderB)
                    try seedStoreB.upsert(
                        ClipboardItem.fixture(
                            id: promotedClipID,
                            kind: .text,
                            text: "PromotedCompletedV5Clip",
                            copiedAt: Date(timeIntervalSince1970: 1_700_000_300)
                        )
                    )
                    seedStoreB.close()
                }

                let seedDBURLB = seedDirB.appendingPathComponent("History.sqlite")
                try Self.executeSQL(at: seedDBURLB, "PRAGMA journal_mode = DELETE;")

                let dbURLB = dirB.appendingPathComponent("History.sqlite")
                let migratingURLB = dirB.appendingPathComponent("History.v5.migrating.sqlite")
                let scrubbingDBB = dirB.appendingPathComponent("History.sqlite.scrubbing")
                try fileManager.copyItem(
                    at: seedDBURLB,
                    to: migratingURLB
                )
                try RevisionStoreTests.downgradeToV5(at: migratingURLB)
                #expect(!fileManager.fileExists(atPath: dbURLB.path))
                #expect(try Self.queryInt(at: migratingURLB, "PRAGMA user_version;") == 5)

                let secretCanaryB = ["sk", "-proj-", "CANARY_CUTOVER_B_", "8473625190abcdef"].joined()
                let scrubbingPayloadB = Data(repeating: 0x42, count: 128) + Data(secretCanaryB.utf8) + Data(repeating: 0x24, count: 128)
                try scrubbingPayloadB.write(to: scrubbingDBB, options: .atomic)
                let scrubbingFDB = Darwin.open(scrubbingDBB.path, O_RDONLY)
                #expect(scrubbingFDB >= 0)
                defer {
                    if scrubbingFDB >= 0 { Darwin.close(scrubbingFDB) }
                }

                do {
                    let storeB = GRDBHistoryStore(directory: dirB, keyProvider: keyProviderB)
                    defer { storeB.close() }
                    #expect(storeB.lockState == .unlocked)
                    #expect(fileManager.fileExists(atPath: dbURLB.path))
                    #expect(!fileManager.fileExists(atPath: migratingURLB.path))
                    #expect(!fileManager.fileExists(atPath: scrubbingDBB.path))

                    let itemsB = try storeB.fetchAll()
                    #expect(itemsB.map(\.id) == [promotedClipID])
                    #expect(try storeB.loadingContent(of: try #require(itemsB.first), scope: .body).text == "PromotedCompletedV5Clip")
                    #expect(try Self.inspectDatabaseState(at: dbURLB).schemaVersion == Int32(GRDBHistoryStore.currentSchemaVersion))
                    #expect(
                        try Self.queryInt(
                            at: dbURLB,
                            "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name IN ('clip_revisions', 'clip_revision_blobs');"
                        ) == 2
                    )

                    var zeroedBytesB = [UInt8](repeating: 0xFF, count: scrubbingPayloadB.count)
                    let readScrubbedB = Darwin.pread(scrubbingFDB, &zeroedBytesB, zeroedBytesB.count, 0)
                    #expect(readScrubbedB == zeroedBytesB.count)
                    #expect(zeroedBytesB.allSatisfy { $0 == 0 })

                    for fileURL in try Self.allRegularFilesRecursively(in: dirB) {
                        let name = fileURL.lastPathComponent
                        #expect(!name.contains(".migrating"))
                        #expect(!name.hasSuffix(".scrubbing"))
                        let rawBytes = try Data(contentsOf: fileURL)
                        for (encodingLabel, needle) in Self.canaryBytePatterns(for: secretCanaryB) {
                            #expect(
                                rawBytes.range(of: needle) == nil,
                                "Found canary (\(encodingLabel)) in \(fileURL.path)"
                            )
                        }
                    }
                }

                // Case C: Hardlinked History.sqlite == History.sqlite.scrubbing (same inode) + History.sqlite-wal.scrubbing.
                let dirC = rootDir.appendingPathComponent("CaseC", isDirectory: true)
                try fileManager.createDirectory(at: dirC, withIntermediateDirectories: true)
                let dbURLC = dirC.appendingPathComponent("History.sqlite")
                let walURLC = dirC.appendingPathComponent("History.sqlite-wal")
                let scrubbingDBC = dirC.appendingPathComponent("History.sqlite.scrubbing")
                let scrubbingWALC = dirC.appendingPathComponent("History.sqlite-wal.scrubbing")

                let mainIDC = UUID()
                let walIDC = UUID()
                let snapshotsC = try makeLegacyV4MainAndWALSnapshots(
                    mainID: mainIDC,
                    mainText: "HardlinkedMainRowC",
                    walID: walIDC,
                    walText: "HardlinkedWALRowC"
                )
                try snapshotsC.dbBytes.write(to: dbURLC, options: .atomic)
                #expect(Darwin.link(dbURLC.path, scrubbingDBC.path) == 0)
                try snapshotsC.walBytes.write(to: scrubbingWALC, options: .atomic)

                var dbStatC = stat()
                var scrubStatC = stat()
                #expect(Darwin.lstat(dbURLC.path, &dbStatC) == 0)
                #expect(Darwin.lstat(scrubbingDBC.path, &scrubStatC) == 0)
                #expect(dbStatC.st_ino == scrubStatC.st_ino)
                #expect(!fileManager.fileExists(atPath: walURLC.path))

                do {
                    let storeC = GRDBHistoryStore(directory: dirC, keyProvider: InMemoryDatabaseKeyProvider())
                    defer { storeC.close() }
                    #expect(storeC.lockState == .unlocked)
                    let itemsC = try storeC.fetchAll()
                    #expect(Set(itemsC.map(\.id)) == [mainIDC, walIDC])
                    let hydratedTextsC = Set(try itemsC.compactMap { try storeC.loadingContent(of: $0, scope: .body).text })
                    #expect(hydratedTextsC == ["HardlinkedMainRowC", "HardlinkedWALRowC"])
                    #expect(try Self.inspectDatabaseState(at: dbURLC).schemaVersion == Int32(GRDBHistoryStore.currentSchemaVersion))
                    #expect(!fileManager.fileExists(atPath: scrubbingDBC.path))
                    #expect(!fileManager.fileExists(atPath: scrubbingWALC.path))
                }

                // Case D: Coexisting .png + .enc in Images/ and LinkPreviews/ for encrypted (isEncrypted == 1) and plain (isEncrypted == 0) clips.
                let dirD = rootDir.appendingPathComponent("CaseD", isDirectory: true)
                try fileManager.createDirectory(at: dirD, withIntermediateDirectories: true)
                let dbURLD = dirD.appendingPathComponent("History.sqlite")
                let imagesDirD = dirD.appendingPathComponent("Images", isDirectory: true)
                let linkPreviewsDirD = dirD.appendingPathComponent("LinkPreviews", isDirectory: true)

                let masterKeyD = SymmetricKey(size: .bits256)
                let keyProviderD = InMemoryDatabaseKeyProvider(key: masterKeyD)
                let encImgID = UUID()
                let encLinkID = UUID()
                let plainImgID = UUID()
                let plainLinkID = UUID()

                let encImgPNG = try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 24, color: .systemRed)
                let encPreviewPNG = try TestSupport.makePNGData(pixelWidth: 32, pixelHeight: 20, color: .systemPink)
                let plainImgPNG = try TestSupport.makePNGData(pixelWidth: 20, pixelHeight: 20, color: .systemGreen)
                let plainPreviewPNG = try TestSupport.makePNGData(pixelWidth: 28, pixelHeight: 18, color: .systemBlue)

                do {
                    let seedStoreD = GRDBHistoryStore(directory: dirD, keyProvider: keyProviderD)
                    let encImgURL = try seedStoreD.writeManagedAsset(pngData: encImgPNG, role: .image, clipID: encImgID, encrypted: true)
                    let encPreviewURL = try seedStoreD.writeManagedAsset(pngData: encPreviewPNG, role: .linkPreview, clipID: encLinkID, encrypted: true)
                    let plainImgURL = try seedStoreD.writeManagedAsset(pngData: plainImgPNG, role: .image, clipID: plainImgID, encrypted: false)
                    let plainPreviewURL = try seedStoreD.writeManagedAsset(pngData: plainPreviewPNG, role: .linkPreview, clipID: plainLinkID, encrypted: false)

                    _ = try seedStoreD.saveAndReconcileItem(
                        ClipboardItem.fixture(
                            id: encImgID,
                            kind: .image,
                            assetPath: encImgURL.path,
                            imageDigest: "enc-img-d",
                            copiedAt: Date(timeIntervalSince1970: 1_700_000_400),
                            sensitivity: .sensitive
                        ),
                        convertingExternalAssets: true
                    )
                    _ = try seedStoreD.saveAndReconcileItem(
                        ClipboardItem.fixture(
                            id: encLinkID,
                            kind: .link,
                            text: "https://internal.example.com/secret",
                            copiedAt: Date(timeIntervalSince1970: 1_700_000_410),
                            linkPreviewDetails: LinkPreviewDetails(
                                url: "https://internal.example.com/secret",
                                title: "Internal Card",
                                description: nil,
                                imagePath: encPreviewURL.path,
                                faviconPath: nil,
                                fetchedAt: Date(timeIntervalSince1970: 1_700_000_410)
                            ),
                            sensitivity: .sensitive
                        ),
                        convertingExternalAssets: true
                    )
                    _ = try seedStoreD.saveAndReconcileItem(
                        ClipboardItem.fixture(
                            id: plainImgID,
                            kind: .image,
                            assetPath: plainImgURL.path,
                            imageDigest: "plain-img-d",
                            copiedAt: Date(timeIntervalSince1970: 1_700_000_420),
                            sensitivity: nil
                        ),
                        convertingExternalAssets: true
                    )
                    _ = try seedStoreD.saveAndReconcileItem(
                        ClipboardItem.fixture(
                            id: plainLinkID,
                            kind: .link,
                            text: "https://public.example.com/post",
                            copiedAt: Date(timeIntervalSince1970: 1_700_000_430),
                            linkPreviewDetails: LinkPreviewDetails(
                                url: "https://public.example.com/post",
                                title: "Public Post",
                                description: nil,
                                imagePath: plainPreviewURL.path,
                                faviconPath: nil,
                                fetchedAt: Date(timeIntervalSince1970: 1_700_000_430)
                            ),
                            sensitivity: nil
                        ),
                        convertingExternalAssets: true
                    )

                    _ = try seedStoreD.writeManagedAsset(pngData: plainImgPNG, role: .image, clipID: plainImgID, encrypted: true)
                    _ = try seedStoreD.writeManagedAsset(pngData: plainPreviewPNG, role: .linkPreview, clipID: plainLinkID, encrypted: true)
                    seedStoreD.close()
                }

                #expect(try Self.queryInt(at: dbURLD, "SELECT isEncrypted FROM clips WHERE id = '\(encImgID.uuidString)';") == 1)
                #expect(try Self.queryInt(at: dbURLD, "SELECT isEncrypted FROM clips WHERE id = '\(encLinkID.uuidString)';") == 1)
                #expect(try Self.queryInt(at: dbURLD, "SELECT isEncrypted FROM clips WHERE id = '\(plainImgID.uuidString)';") == 0)
                #expect(try Self.queryInt(at: dbURLD, "SELECT isEncrypted FROM clips WHERE id = '\(plainLinkID.uuidString)';") == 0)

                let keptEncImgURL = imagesDirD.appendingPathComponent("\(encImgID.uuidString).enc")
                let orphanPlainForEncImgURL = imagesDirD.appendingPathComponent("\(encImgID.uuidString).png")
                let keptEncPreviewURL = linkPreviewsDirD.appendingPathComponent("\(encLinkID.uuidString)-preview.enc")
                let orphanPlainForEncPreviewURL = linkPreviewsDirD.appendingPathComponent("\(encLinkID.uuidString)-preview.png")

                let keptPlainImgURL = imagesDirD.appendingPathComponent("\(plainImgID.uuidString).png")
                let orphanEncForPlainImgURL = imagesDirD.appendingPathComponent("\(plainImgID.uuidString).enc")
                let keptPlainPreviewURL = linkPreviewsDirD.appendingPathComponent("\(plainLinkID.uuidString)-preview.png")
                let orphanEncForPlainPreviewURL = linkPreviewsDirD.appendingPathComponent("\(plainLinkID.uuidString)-preview.enc")

                try encImgPNG.write(to: orphanPlainForEncImgURL, options: .atomic)
                try encPreviewPNG.write(to: orphanPlainForEncPreviewURL, options: .atomic)

                for url in [
                    keptEncImgURL, orphanPlainForEncImgURL,
                    keptEncPreviewURL, orphanPlainForEncPreviewURL,
                    keptPlainImgURL, orphanEncForPlainImgURL,
                    keptPlainPreviewURL, orphanEncForPlainPreviewURL,
                ] {
                    #expect(fileManager.fileExists(atPath: url.path))
                }

                let orphanFDs = [
                    orphanPlainForEncImgURL,
                    orphanPlainForEncPreviewURL,
                    orphanEncForPlainImgURL,
                    orphanEncForPlainPreviewURL,
                ].map { Darwin.open($0.path, O_RDONLY) }
                #expect(orphanFDs.allSatisfy { $0 >= 0 })
                defer {
                    for fd in orphanFDs where fd >= 0 { Darwin.close(fd) }
                }

                do {
                    let reopenedStoreD = GRDBHistoryStore(directory: dirD, keyProvider: keyProviderD)
                    defer { reopenedStoreD.close() }
                    #expect(reopenedStoreD.lockState == .unlocked)
                    _ = try reopenedStoreD.fetchAll()

                    #expect(fileManager.fileExists(atPath: keptEncImgURL.path))
                    #expect(fileManager.fileExists(atPath: keptEncPreviewURL.path))
                    #expect(fileManager.fileExists(atPath: keptPlainImgURL.path))
                    #expect(fileManager.fileExists(atPath: keptPlainPreviewURL.path))
                    #expect(try Data(contentsOf: keptPlainImgURL) == plainImgPNG)
                    #expect(try Data(contentsOf: keptPlainPreviewURL) == plainPreviewPNG)
                    #expect(
                        try ImageAssetStore.readAssetData(
                            at: keptEncImgURL,
                            role: .image,
                            ownerClipID: encImgID,
                            requiresEncryption: true
                        ) == encImgPNG
                    )
                    #expect(
                        try ImageAssetStore.readAssetData(
                            at: keptEncPreviewURL,
                            role: .linkPreview,
                            ownerClipID: encLinkID,
                            requiresEncryption: true
                        ) == encPreviewPNG
                    )

                    #expect(!fileManager.fileExists(atPath: orphanPlainForEncImgURL.path))
                    #expect(!fileManager.fileExists(atPath: orphanPlainForEncPreviewURL.path))
                    #expect(!fileManager.fileExists(atPath: orphanEncForPlainImgURL.path))
                    #expect(!fileManager.fileExists(atPath: orphanEncForPlainPreviewURL.path))

                    for fd in orphanFDs {
                        var header = [UInt8](repeating: 0xFF, count: 16)
                        let readCount = Darwin.pread(fd, &header, header.count, 0)
                        #expect(readCount == header.count)
                        #expect(header.allSatisfy { $0 == 0 })
                    }
                }
            }
        }

        @Test
        func saveAndReconcileItemScrubsClearedOrReplacedManagedAssetsOnCommitAndPreservesThemOnRollback() throws {
            struct IntentionalAssetRollbackError: Error {}

            try TestSupport.withTemporaryDirectory { rootDir in
                let fileManager = FileManager.default
                let supportDir = rootDir.appendingPathComponent("Support", isDirectory: true)
                let externalDir = rootDir.appendingPathComponent("External", isDirectory: true)
                try fileManager.createDirectory(at: supportDir, withIntermediateDirectories: true)
                try fileManager.createDirectory(at: externalDir, withIntermediateDirectories: true)

                let store = GRDBHistoryStore(directory: supportDir, keyProvider: InMemoryDatabaseKeyProvider())
                defer { store.close() }

                let imgID = UUID()
                let linkID = UUID()
                let jpegHeaderBytes = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0xAA, 0xBB, 0xCC, 0xDD])
                let icoBytes = Data([0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x10, 0x10, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88])

                let initialImgURL = try store.writeManagedAsset(
                    pngData: jpegHeaderBytes,
                    role: .image,
                    clipID: imgID,
                    encrypted: false,
                    preferredPlainExtension: "jpg"
                )
                let initialPreviewURL = try store.writeManagedAsset(
                    pngData: jpegHeaderBytes,
                    role: .linkPreview,
                    clipID: linkID,
                    encrypted: false,
                    preferredPlainExtension: "jpg"
                )
                let initialFaviconURL = try store.writeManagedAsset(
                    pngData: icoBytes,
                    role: .linkFavicon,
                    clipID: linkID,
                    encrypted: false,
                    preferredPlainExtension: "ico"
                )
                #expect(initialImgURL.pathExtension == "jpg")
                #expect(initialPreviewURL.pathExtension == "jpg")
                #expect(initialFaviconURL.pathExtension == "ico")

                let fetchedAt = Date(timeIntervalSince1970: 1_700_000_500)
                var savedImg = try store.saveAndReconcileItem(
                    ClipboardItem.fixture(
                        id: imgID,
                        kind: .image,
                        assetPath: initialImgURL.path,
                        imageDigest: "img-jpg-digest",
                        copiedAt: fetchedAt
                    ),
                    convertingExternalAssets: true
                )
                var savedLink = try store.saveAndReconcileItem(
                    ClipboardItem.fixture(
                        id: linkID,
                        kind: .link,
                        text: "https://example.com/resource",
                        copiedAt: fetchedAt.addingTimeInterval(10),
                        linkPreviewDetails: LinkPreviewDetails(
                            url: "https://example.com/resource",
                            title: "Initial Resource",
                            description: "Initial preview",
                            imagePath: initialPreviewURL.path,
                            faviconPath: initialFaviconURL.path,
                            fetchedAt: fetchedAt
                        )
                    ),
                    convertingExternalAssets: true
                )

                let extImgPNGBytes = try TestSupport.makePNGData(pixelWidth: 26, pixelHeight: 20, color: .systemBlue)
                let extPreviewPNGBytes = try TestSupport.makePNGData(pixelWidth: 36, pixelHeight: 22, color: .systemCyan)
                let extFaviconPNGBytes = try TestSupport.makePNGData(pixelWidth: 16, pixelHeight: 16, color: .systemMint)
                let extImgURL = externalDir.appendingPathComponent("next-image.png")
                let extPreviewURL = externalDir.appendingPathComponent("next-preview.png")
                let extFaviconURL = externalDir.appendingPathComponent("next-favicon.png")
                try extImgPNGBytes.write(to: extImgURL)
                try extPreviewPNGBytes.write(to: extPreviewURL)
                try extFaviconPNGBytes.write(to: extFaviconURL)

                let managedImgPNGURL = supportDir.appendingPathComponent("Images/\(imgID.uuidString).png")
                let managedPreviewPNGURL = supportDir.appendingPathComponent("LinkPreviews/\(linkID.uuidString)-preview.png")
                let managedFaviconPNGURL = supportDir.appendingPathComponent("LinkPreviews/\(linkID.uuidString)-favicon.png")

                #expect(throws: IntentionalAssetRollbackError.self) {
                    try store.performInTransaction {
                        var nextImg = savedImg
                        nextImg.assetPath = extImgURL.path
                        _ = try store.saveAndReconcileItem(nextImg, convertingExternalAssets: true)

                        var nextLink = savedLink
                        nextLink.linkPreviewDetails = LinkPreviewDetails(
                            url: "https://example.com/resource",
                            title: "Updated Resource",
                            description: "Updated preview",
                            imagePath: extPreviewURL.path,
                            faviconPath: extFaviconURL.path,
                            fetchedAt: fetchedAt
                        )
                        _ = try store.saveAndReconcileItem(nextLink, convertingExternalAssets: true)

                        #expect(fileManager.fileExists(atPath: managedImgPNGURL.path))
                        #expect(fileManager.fileExists(atPath: initialImgURL.path))
                        throw IntentionalAssetRollbackError()
                    }
                }
                #expect(!fileManager.fileExists(atPath: managedImgPNGURL.path))
                #expect(!fileManager.fileExists(atPath: managedPreviewPNGURL.path))
                #expect(!fileManager.fileExists(atPath: managedFaviconPNGURL.path))
                #expect(try Data(contentsOf: initialImgURL) == jpegHeaderBytes)
                #expect(try Data(contentsOf: initialPreviewURL) == jpegHeaderBytes)
                #expect(try Data(contentsOf: initialFaviconURL) == icoBytes)
                #expect(try Self.fetchItem(imgID, from: store).assetPath == initialImgURL.path)
                #expect(try Self.fetchItem(linkID, from: store).linkPreviewDetails?.imagePath == initialPreviewURL.path)
                #expect(try Self.fetchItem(linkID, from: store).linkPreviewDetails?.faviconPath == initialFaviconURL.path)

                #expect(throws: IntentionalAssetRollbackError.self) {
                    try store.performInTransaction {
                        var clearingImg = savedImg
                        clearingImg.assetPath = nil
                        _ = try store.saveAndReconcileItem(clearingImg, convertingExternalAssets: true)

                        var clearingLink = savedLink
                        clearingLink.linkPreviewDetails = nil
                        _ = try store.saveAndReconcileItem(clearingLink, convertingExternalAssets: true)

                        throw IntentionalAssetRollbackError()
                    }
                }
                #expect(try Data(contentsOf: initialImgURL) == jpegHeaderBytes)
                #expect(try Data(contentsOf: initialPreviewURL) == jpegHeaderBytes)
                #expect(try Data(contentsOf: initialFaviconURL) == icoBytes)
                #expect(try Self.fetchItem(imgID, from: store).assetPath == initialImgURL.path)
                #expect(try Self.fetchItem(linkID, from: store).linkPreviewDetails?.imagePath == initialPreviewURL.path)
                #expect(try Self.fetchItem(linkID, from: store).linkPreviewDetails?.faviconPath == initialFaviconURL.path)

                let initialFDs = [initialImgURL, initialPreviewURL, initialFaviconURL].map { Darwin.open($0.path, O_RDONLY) }
                #expect(initialFDs.allSatisfy { $0 >= 0 })
                defer {
                    for fd in initialFDs where fd >= 0 { Darwin.close(fd) }
                }

                savedImg.assetPath = extImgURL.path
                savedImg = try store.saveAndReconcileItem(savedImg, convertingExternalAssets: true)

                savedLink.linkPreviewDetails = LinkPreviewDetails(
                    url: "https://example.com/resource",
                    title: "Updated Resource",
                    description: "Updated preview",
                    imagePath: extPreviewURL.path,
                    faviconPath: extFaviconURL.path,
                    fetchedAt: fetchedAt
                )
                savedLink = try store.saveAndReconcileItem(savedLink, convertingExternalAssets: true)

                #expect(!fileManager.fileExists(atPath: initialImgURL.path))
                #expect(!fileManager.fileExists(atPath: initialPreviewURL.path))
                #expect(!fileManager.fileExists(atPath: initialFaviconURL.path))
                #expect(try Data(contentsOf: managedImgPNGURL) == extImgPNGBytes)
                #expect(try Data(contentsOf: managedPreviewPNGURL) == extPreviewPNGBytes)
                #expect(try Data(contentsOf: managedFaviconPNGURL) == extFaviconPNGBytes)

                for fd in initialFDs {
                    var scrubbed = [UInt8](repeating: 0xFF, count: 16)
                    let readCount = Darwin.pread(fd, &scrubbed, scrubbed.count, 0)
                    #expect(readCount == scrubbed.count)
                    #expect(scrubbed.allSatisfy { $0 == 0 })
                }

                let activePNGFDs = [managedImgPNGURL, managedPreviewPNGURL, managedFaviconPNGURL].map {
                    Darwin.open($0.path, O_RDONLY)
                }
                #expect(activePNGFDs.allSatisfy { $0 >= 0 })
                defer {
                    for fd in activePNGFDs where fd >= 0 { Darwin.close(fd) }
                }

                var clearedImg = try store.loadingContent(of: savedImg, scope: .body)
                clearedImg.assetPath = nil
                _ = try store.saveAndReconcileItem(clearedImg, convertingExternalAssets: true)

                var clearedLink = try store.loadingContent(of: savedLink, scope: .body)
                clearedLink.linkPreviewDetails = nil
                _ = try store.saveAndReconcileItem(clearedLink, convertingExternalAssets: true)

                #expect(!fileManager.fileExists(atPath: managedImgPNGURL.path))
                #expect(!fileManager.fileExists(atPath: managedPreviewPNGURL.path))
                #expect(!fileManager.fileExists(atPath: managedFaviconPNGURL.path))
                #expect(try Self.fetchItem(imgID, from: store).assetPath == nil)
                #expect(try Self.fetchItem(linkID, from: store).linkPreviewDetails == nil)

                for fd in activePNGFDs {
                    var scrubbed = [UInt8](repeating: 0xFF, count: 16)
                    let readCount = Darwin.pread(fd, &scrubbed, scrubbed.count, 0)
                    #expect(readCount == scrubbed.count)
                    #expect(scrubbed.allSatisfy { $0 == 0 })
                }
            }
        }

        @Test
        @MainActor
        func fetchItemsWhereHydratesLongPlainAndEncryptedBodyAndQRCodeTextWhileCoordinatorSweepsHeaders() throws {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                let plainTag = try store.createTag(name: "PlainHydratedTag", color: "#1E88E5")
                let encryptedTag = try store.createTag(name: "EncryptedHydratedTag", color: "#E53935")

                let plainTailMarker = [" FetchPlainBodyMarker", "9911"].joined()
                let encryptedTailMarker = [" FetchEncryptedBodyMarker", "8822"].joined()
                let plainQRTailMarker = [" FetchPlainQRMarker", "7733"].joined()
                let encryptedQRTailMarker = [" FetchEncryptedQRMarker", "6644"].joined()

                let plainLongText = String(repeating: "p", count: 12_500) + plainTailMarker
                let encryptedLongText = String(repeating: "e", count: 12_500) + encryptedTailMarker
                let plainLongOCR = String(repeating: "o", count: 10_200) + "_OCR_PLAIN"
                let encryptedLongOCR = String(repeating: "s", count: 10_200) + "_OCR_ENC"
                let plainLongQR = String(repeating: "q", count: 9_200) + plainQRTailMarker
                let encryptedLongQR = String(repeating: "r", count: 9_200) + encryptedQRTailMarker

                let plainTextItem = ClipboardItem.fixture(
                    kind: .text,
                    text: plainLongText,
                    sourceAppName: "Notes",
                    sourceBundleIdentifier: "com.apple.Notes",
                    copiedAt: Date(timeIntervalSince1970: 1_700_001_010),
                    isFavorite: true,
                    tags: [plainTag.id]
                )
                let encryptedTextItem = ClipboardItem.fixture(
                    kind: .text,
                    text: encryptedLongText,
                    sourceAppName: "Terminal",
                    sourceBundleIdentifier: "com.apple.Terminal",
                    copiedAt: Date(timeIntervalSince1970: 1_700_001_020),
                    isFavorite: true,
                    tags: [encryptedTag.id],
                    sensitivity: .sensitive
                )

                let pngData = try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 24, color: .systemBlue)
                let plainImgID = UUID()
                let plainImgURL = try store.writeManagedAsset(pngData: pngData, role: .image, clipID: plainImgID, encrypted: false)
                let plainImgItem = ClipboardItem.fixture(
                    id: plainImgID,
                    kind: .image,
                    text: plainLongOCR,
                    qrCodeText: plainLongQR,
                    assetPath: plainImgURL.path,
                    imageDigest: store.computeImageDigest(forPNGData: pngData),
                    copiedAt: Date(timeIntervalSince1970: 1_700_001_030),
                    isFavorite: true
                )

                let encImgID = UUID()
                let encImgURL = try store.writeManagedAsset(pngData: pngData, role: .image, clipID: encImgID, encrypted: true)
                let encImgItem = ClipboardItem.fixture(
                    id: encImgID,
                    kind: .image,
                    text: encryptedLongOCR,
                    qrCodeText: encryptedLongQR,
                    assetPath: encImgURL.path,
                    imageDigest: store.computeImageDigest(forPNGData: pngData),
                    copiedAt: Date(timeIntervalSince1970: 1_700_001_040),
                    isFavorite: true,
                    sensitivity: .sensitive
                )

                let nonMatchingItem = ClipboardItem.fixture(
                    kind: .text,
                    text: String(repeating: "x", count: 10_000),
                    copiedAt: Date(timeIntervalSince1970: 1_700_001_050),
                    isFavorite: true
                )
                let trashedMatchingItem = ClipboardItem.fixture(
                    kind: .text,
                    text: String(repeating: "t", count: 12_000) + plainTailMarker,
                    copiedAt: Date(timeIntervalSince1970: 1_700_001_060)
                )

                for item in [plainTextItem, encryptedTextItem, plainImgItem, encImgItem, nonMatchingItem, trashedMatchingItem] {
                    _ = try store.saveAndReconcileItem(item, convertingExternalAssets: true)
                }
                try store.moveToTrash(ids: [trashedMatchingItem.id], at: Date(timeIntervalSince1970: 1_700_001_070))

                // Compact headers from fetchAll() leave >8 KB bodies and qrCodeText unloaded.
                let allHeaders = try store.fetchAll()
                #expect(allHeaders.count == 5)
                for header in allHeaders {
                    #expect(!header.isContentLoaded)
                    #expect(header.qrCodeText == nil)
                }

                // fetchItems(where:) hydrates full >8,096-char text and qrCodeText before evaluating isIncluded across plain & encrypted rows.
                let matched = try store.fetchItems { item in
                    item.text?.contains(plainTailMarker) == true
                        || item.text?.contains(encryptedTailMarker) == true
                        || item.qrCodeText?.contains(plainQRTailMarker) == true
                        || item.qrCodeText?.contains(encryptedQRTailMarker) == true
                }
                #expect(matched.map(\.id) == [encImgItem.id, plainImgItem.id, encryptedTextItem.id, plainTextItem.id])
                for item in matched {
                    #expect(item.isContentLoaded)
                }

                let byID = Dictionary(uniqueKeysWithValues: matched.map { ($0.id, $0) })
                #expect(byID[plainTextItem.id]?.text == plainLongText)
                #expect(byID[plainTextItem.id]?.searchText.contains("PlainHydratedTag") == true)
                #expect(byID[plainTextItem.id]?.searchText.contains(plainTailMarker) == true)

                #expect(byID[encryptedTextItem.id]?.text == encryptedLongText)
                #expect(byID[encryptedTextItem.id]?.searchText.contains("EncryptedHydratedTag") == true)
                #expect(byID[encryptedTextItem.id]?.searchText.contains(encryptedTailMarker) == true)

                #expect(byID[plainImgItem.id]?.text == plainLongOCR)
                #expect(byID[plainImgItem.id]?.qrCodeText == plainLongQR)
                #expect(byID[plainImgItem.id]?.searchText.contains(plainQRTailMarker) == true)

                #expect(byID[encImgItem.id]?.text == encryptedLongOCR)
                #expect(byID[encImgItem.id]?.qrCodeText == encryptedLongQR)
                #expect(byID[encImgItem.id]?.searchText.contains(encryptedQRTailMarker) == true)

                // Verify AppCoordinator settings sweeps scan compact headers via fetchAll() without invoking fetchItems(where:) or loadingContent.
                let (harness, spyStore, _) = try TestSupport.makeSpiedTestCoordinator()
                defer { harness.cleanup() }
                try harness.seedHistory([plainTextItem, encryptedTextItem])
                harness.model.preferences.keepFavoritesOnClearHistory = true
                spyStore.resetRecordedCalls()

                harness.coordinator.addIgnoredApplications(atPaths: ["/Applications/NonexistentIgnoredAppForHeaderSweep.app"])
                harness.coordinator.setSensitiveContentLifetime(ContentLifetime.dontSave)

                #expect(spyStore.fetchItemsWhereCalls == 0)
                #expect(spyStore.loadingContentCalls.isEmpty)
            }
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func recapturingContentMatchingCorruptEncryptedRowSkipsPlaceholderAndPreservesExistingEncAsset() async throws {
            try await TestSupport.withTemporaryDirectory { supportDir in
                let keyProvider = InMemoryDatabaseKeyProvider()
                let pngBytes = try TestSupport.makePNGData(pixelWidth: 20, pixelHeight: 20, color: .systemPurple)
                let corruptTextID = UUID()
                let corruptImageID = UUID()
                let sharedSecretText = ["CorruptRecapturePayload_", "Alpha9911"].joined()
                let corruptImageURL: URL
                let originalEncBytes: Data

                do {
                    let seedStore = GRDBHistoryStore(directory: supportDir, keyProvider: keyProvider)
                    defer { seedStore.close() }

                    let seededText = ClipboardItem.fixture(
                        id: corruptTextID,
                        kind: .text,
                        title: "Encrypted Title",
                        text: sharedSecretText,
                        copiedAt: Date(timeIntervalSince1970: 1_700_010_010),
                        sensitivity: .sensitive
                    )
                    _ = try seedStore.saveAndReconcileItem(seededText)

                    corruptImageURL = try seedStore.writeManagedAsset(
                        pngData: pngBytes,
                        role: .image,
                        clipID: corruptImageID,
                        encrypted: true
                    )
                    originalEncBytes = try Data(contentsOf: corruptImageURL)
                    let seededImage = ClipboardItem.fixture(
                        id: corruptImageID,
                        kind: .image,
                        title: "Encrypted Screenshot Title",
                        text: "OCR text",
                        assetPath: corruptImageURL.path,
                        imageDigest: seedStore.computeImageDigest(forPNGData: pngBytes),
                        copiedAt: Date(timeIntervalSince1970: 1_700_010_020),
                        sensitivity: .sensitive
                    )
                    _ = try seedStore.saveAndReconcileItem(seededImage)
                    seedStore.flushPendingFreePageRelease()
                }

                // Corrupt only the sealed `clips.title` column on both rows so `contentKey` still matches!
                let dbURL = supportDir.appendingPathComponent("History.sqlite")
                var rawDB: OpaquePointer?
                #expect(sqlite3_open_v2(dbURL.path, &rawDB, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
                defer { if let rawDB { sqlite3_close(rawDB) } }
                for targetID in [corruptTextID, corruptImageID] {
                    let corruptSQL = "UPDATE clips SET title = X'01FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF' WHERE id = '\(targetID.uuidString)';"
                    #expect(sqlite3_exec(rawDB, corruptSQL, nil, nil, nil) == SQLITE_OK)
                }
                sqlite3_close(rawDB)
                rawDB = nil

                let store = GRDBHistoryStore(directory: supportDir, keyProvider: keyProvider)
                defer { store.close() }

                // 1. Re-capturing identical text skips the corrupt placeholder and inserts a new healthy row.
                let recapturedText = try store.capture(
                    ClipboardItem.fixture(
                        kind: .text,
                        text: sharedSecretText,
                        copiedAt: Date(timeIntervalSince1970: 1_700_010_030),
                        sensitivity: .sensitive
                    ),
                    updatesCopySequence: false
                )
                #expect(recapturedText.id != corruptTextID)
                #expect(!recapturedText.isCorruptPlaceholder)
                #expect(try store.loadingContent(of: recapturedText, scope: .body).text == sharedSecretText)

                // 2. Re-capturing identical PNG via PasteboardMonitor leaves `Images/<corruptImageID>.enc` intact and captures a new healthy image row.
                let pasteboard = NSPasteboard.withUniqueName()
                defer { pasteboard.releaseGlobally() }
                let monitor = PasteboardMonitor(
                    historyStore: store,
                    fileManager: .default,
                    pasteboard: pasteboard,
                    recognizeImageData: { _ in .empty }
                )
                defer { monitor.stop() }
                var prefs = AppPreferences()
                prefs.confidentialContentLifetime = ContentLifetime.keep
                monitor.updatePreferences(prefs)

                pasteboard.clearContents()
                #expect(pasteboard.setData(pngBytes, forType: .png))
                pasteboard.setData(Data(), forType: PasteboardReader.concealedType)
                let pollTask = try #require(monitor.poll())
                await pollTask.value

                let allHeaders = try store.fetchAll()
                let corruptPlaceholder = try #require(allHeaders.first { $0.id == corruptImageID })
                #expect(corruptPlaceholder.isCorruptPlaceholder)
                let healthyImageHeader = try #require(allHeaders.first { $0.kind == .image && $0.id != corruptImageID })
                #expect(!healthyImageHeader.isCorruptPlaceholder)
                #expect(healthyImageHeader.assetPath != corruptImageURL.path)
                #expect(FileManager.default.fileExists(atPath: corruptImageURL.path))
                #expect(try Data(contentsOf: corruptImageURL) == originalEncBytes)
            }
        }

        @Test
        func capturePreservesLiveOnDiskAssetPathOverStaleDeletedPath() throws {
            try TestSupport.withTemporaryDirectory { supportDir in
                let keyProvider = InMemoryDatabaseKeyProvider()
                let store = GRDBHistoryStore(directory: supportDir, keyProvider: keyProvider)
                defer { store.close() }

                let clipID = UUID()
                let pngBytes = try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 24, color: .systemGreen)
                let livePNGURL = try store.writeManagedAsset(
                    pngData: pngBytes,
                    role: .image,
                    clipID: clipID,
                    encrypted: false
                )
                let digest = store.computeImageDigest(forPNGData: pngBytes)
                let initialItem = ClipboardItem.fixture(
                    id: clipID,
                    kind: .image,
                    assetPath: livePNGURL.path,
                    imageDigest: digest,
                    copiedAt: Date(timeIntervalSince1970: 1_710_100_000)
                )
                _ = try store.capture(initialItem, updatesCopySequence: false)

                let staleDeletedEncPath = supportDir
                    .appendingPathComponent("Images", isDirectory: true)
                    .appendingPathComponent("\(clipID.uuidString).enc", isDirectory: false)
                    .path
                #expect(!FileManager.default.fileExists(atPath: staleDeletedEncPath))

                let staleRecopy = ClipboardItem.fixture(
                    id: UUID(),
                    kind: .image,
                    assetPath: staleDeletedEncPath,
                    imageDigest: digest,
                    copiedAt: Date(timeIntervalSince1970: 1_710_100_010)
                )
                let updated = try store.capture(staleRecopy, updatesCopySequence: false)
                #expect(updated.id == clipID)
                #expect(updated.assetPath == livePNGURL.path)
                #expect(FileManager.default.fileExists(atPath: livePNGURL.path))
            }
        }

        @Test
        func customHistoryStoreCacheHooksFireOnlyAfterCommitAndPairAcrossOpenAndClose() throws {
            nonisolated struct HookLog: Sendable {
                var registeredOwners: [UUID] = []
                var unregisteredOwners: [UUID] = []
                var removedSVGIDs: [UUID] = []
                var purgedOwnerSVGs: [UUID] = []
                var removedThumbnailPaths: [String] = []
                var removedThumbnailDirs: [URL] = []
                var removedDragDirs: [URL] = []
                var sensitiveCacheClears: Int = 0
            }

            try TestSupport.withTemporaryDirectory { supportDir in
                let logLock = OSAllocatedUnfairLock<HookLog>(initialState: HookLog())
                let hooks = HistoryStoreCacheHooks(
                    registerSVGTextLoader: { _, _, ownerID in
                        logLock.withLock { $0.registeredOwners.append(ownerID) }
                    },
                    unregisterSVGTextLoader: { ownerID in
                        logLock.withLock { $0.unregisteredOwners.append(ownerID) }
                    },
                    removeSVGRendering: { clipID in
                        logLock.withLock { $0.removedSVGIDs.append(clipID) }
                    },
                    removeOwnerSVGRenderings: { ownerID in
                        logLock.withLock { $0.purgedOwnerSVGs.append(ownerID) }
                    },
                    removeThumbnailsForPath: { path in
                        logLock.withLock { $0.removedThumbnailPaths.append(path) }
                    },
                    removeThumbnailsInDirectory: { dir in
                        logLock.withLock { $0.removedThumbnailDirs.append(dir) }
                    },
                    removeDragCopiesInDirectory: { dir in
                        logLock.withLock { $0.removedDragDirs.append(dir) }
                    },
                    removeAllSensitiveContentCaches: {
                        logLock.withLock { $0.sensitiveCacheClears += 1 }
                    }
                )

                let store = GRDBHistoryStore(
                    directory: supportDir,
                    keyProvider: InMemoryDatabaseKeyProvider(),
                    cacheHooks: hooks
                )

                let afterOpen = logLock.withLock { $0 }
                #expect(afterOpen.registeredOwners.count == 1)
                let ownerID = try #require(afterOpen.registeredOwners.first)

                let svgMarkup = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\"><rect width=\"16\" height=\"16\"/></svg>"
                let svgItem = try store.saveAndReconcileItem(ClipboardItem.fixture(kind: .text, text: svgMarkup))
                let pngBytes = try TestSupport.makePNGData(pixelWidth: 12, pixelHeight: 12, color: .systemTeal)
                let imgID = UUID()
                let imgURL = try store.writeManagedAsset(pngData: pngBytes, role: .image, clipID: imgID, encrypted: false)
                let imgItem = try store.saveAndReconcileItem(
                    ClipboardItem.fixture(
                        id: imgID,
                        kind: .image,
                        assetPath: imgURL.path,
                        imageDigest: store.computeImageDigest(forPNGData: pngBytes)
                    )
                )

                // Rolled-back transaction must NOT invoke post-commit cache evictions!
                struct RollbackSentinel: Error {}
                let preRollbackSnapshot = logLock.withLock { $0 }
                #expect(throws: RollbackSentinel.self) {
                    try store.performInTransaction {
                        _ = try store.setSensitivity(.sensitive, for: svgItem.id)
                        _ = try store.setSensitivity(.sensitive, for: imgItem.id)
                        try store.clear()
                        throw RollbackSentinel()
                    }
                }
                let postRollbackSnapshot = logLock.withLock { $0 }
                #expect(postRollbackSnapshot.removedSVGIDs == preRollbackSnapshot.removedSVGIDs)
                #expect(postRollbackSnapshot.purgedOwnerSVGs == preRollbackSnapshot.purgedOwnerSVGs)
                #expect(postRollbackSnapshot.removedThumbnailPaths == preRollbackSnapshot.removedThumbnailPaths)

                // Committed encryption upgrades & clear() fire post-commit hooks cleanly.
                _ = try store.setSensitivity(.sensitive, for: svgItem.id)
                _ = try store.setSensitivity(.sensitive, for: imgItem.id)
                try store.clear()

                let afterCommit = logLock.withLock { $0 }
                #expect(afterCommit.removedSVGIDs.contains(svgItem.id))
                #expect(afterCommit.removedThumbnailPaths.contains(imgURL.path))
                #expect(afterCommit.purgedOwnerSVGs == [ownerID])

                store.close()
                let afterClose = logLock.withLock { $0 }
                #expect(afterClose.unregisteredOwners == [ownerID])
                #expect(afterClose.removedThumbnailDirs == [supportDir])
                #expect(afterClose.removedDragDirs == [supportDir])
                #expect(afterClose.sensitiveCacheClears >= 1)
            }
        }

        @Test
        func plainToEncryptedUpgradeClearsSensitiveCachesAtCommitOnly() throws {
            try TestSupport.withTemporaryDirectory { supportDir in
                let clears = OSAllocatedUnfairLock<Int>(initialState: 0)
                let hooks = HistoryStoreCacheHooks(
                    registerSVGTextLoader: { _, _, _ in },
                    unregisterSVGTextLoader: { _ in },
                    removeSVGRendering: { _ in },
                    removeOwnerSVGRenderings: { _ in },
                    removeThumbnailsForPath: { _ in },
                    removeThumbnailsInDirectory: { _ in },
                    removeDragCopiesInDirectory: { _ in },
                    removeAllSensitiveContentCaches: { clears.withLock { $0 += 1 } }
                )
                let store = GRDBHistoryStore(
                    directory: supportDir,
                    keyProvider: InMemoryDatabaseKeyProvider(),
                    cacheHooks: hooks
                )
                defer { store.close() }

                let plain = ClipboardItem.fixture(kind: .text, text: "ordinary note")
                _ = try store.saveAndReconcileItem(plain)
                let baseline = clears.withLock { $0 }

                // Re-saving an unchanged plain item: no plain -> encrypted flip, no purge.
                _ = try store.saveAndReconcileItem(plain)
                #expect(clears.withLock { $0 } == baseline)

                // A flip inside a rolled-back transaction must not purge.
                struct RollbackSentinel: Error {}
                #expect(throws: RollbackSentinel.self) {
                    try store.performInTransaction {
                        _ = try store.setSensitivity(.sensitive, for: plain.id)
                        throw RollbackSentinel()
                    }
                }
                #expect(clears.withLock { $0 } == baseline)

                // Existing plain row re-saved as sensitive: purge fires at commit, before close().
                var flipped = plain
                flipped.sensitivity = .sensitive
                _ = try store.saveAndReconcileItem(flipped)
                #expect(clears.withLock { $0 } == baseline + 1)

                // Already-encrypted row re-saved as sensitive: no flip, no purge.
                _ = try store.saveAndReconcileItem(flipped)
                #expect(clears.withLock { $0 } == baseline + 1)

                // setSensitivity path flips a second plain row.
                let second = try store.saveAndReconcileItem(ClipboardItem.fixture(kind: .text, text: "another note"))
                #expect(clears.withLock { $0 } == baseline + 1)
                _ = try store.setSensitivity(.sensitive, for: second.id)
                #expect(clears.withLock { $0 } == baseline + 2)
            }
        }

        @Test
        func existingV5OpenBackfillsSVGPartialIndexAndBatchSyncHelpersHandleEdgeCases() throws {
            try TestSupport.withTemporaryDirectory { supportDir in
                let keyProvider = InMemoryDatabaseKeyProvider()
                let svgMarkup = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"12\" height=\"12\"><circle cx=\"6\" cy=\"6\" r=\"5\"/></svg>"

                do {
                    let store = GRDBHistoryStore(directory: supportDir, keyProvider: keyProvider)
                    defer { store.close() }
                    _ = try store.saveAndReconcileItem(ClipboardItem.fixture(kind: .text, text: svgMarkup))
                }

                let dbURL = supportDir.appendingPathComponent("History.sqlite")
                #expect(try Self.queryInt(at: dbURL, "SELECT count(*) FROM sqlite_master WHERE type = 'index' AND name = 'idx_clips_svg';") == 1)

                var rawDB: OpaquePointer?
                #expect(sqlite3_open_v2(dbURL.path, &rawDB, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
                defer { if let rawDB { sqlite3_close(rawDB) } }
                #expect(sqlite3_exec(rawDB, "DROP INDEX idx_clips_svg;", nil, nil, nil) == SQLITE_OK)
                sqlite3_close(rawDB)
                rawDB = nil
                #expect(try Self.queryInt(at: dbURL, "SELECT count(*) FROM sqlite_master WHERE type = 'index' AND name = 'idx_clips_svg';") == 0)

                // Reopening the existing v5 store backfills idx_clips_svg automatically.
                let reopened = GRDBHistoryStore(directory: supportDir, keyProvider: keyProvider)
                defer { reopened.close() }
                let fetched = try reopened.fetchAll()
                #expect(fetched.count == 1)
                #expect(fetched.first?.isSVGText == true)
                reopened.close()
                #expect(try Self.queryInt(at: dbURL, "SELECT count(*) FROM sqlite_master WHERE type = 'index' AND name = 'idx_clips_svg';") == 1)

                // Exercise ImageAssetStore.fullFsyncBatch & secureUnlinkBatch on empty, missing+valid, and hard-linked files.
                ImageAssetStore.fullFsyncBatch([] as [URL])
                ImageAssetStore.secureUnlinkBatch([] as [URL])

                let missingURL = supportDir.appendingPathComponent("missing-batch-file.bin")
                let validA = supportDir.appendingPathComponent("batch-a.bin")
                let validB = supportDir.appendingPathComponent("batch-b.bin")
                let pinA = supportDir.appendingPathComponent("batch-a.pin")
                let pinB = supportDir.appendingPathComponent("batch-b.pin")
                try Data(repeating: 0x5A, count: 4096).write(to: validA)
                try Data(repeating: 0x3C, count: 2048).write(to: validB)
                #expect(Darwin.link(validA.path, pinA.path) == 0)
                #expect(Darwin.link(validB.path, pinB.path) == 0)

                ImageAssetStore.fullFsyncBatch([missingURL, validA, validB])
                #expect(FileManager.default.fileExists(atPath: validA.path))
                #expect(FileManager.default.fileExists(atPath: validB.path))

                ImageAssetStore.secureUnlinkBatch([missingURL, validA, validB])
                #expect(!FileManager.default.fileExists(atPath: validA.path))
                #expect(!FileManager.default.fileExists(atPath: validB.path))
                let zeroedBytesA = try Data(contentsOf: pinA)
                #expect(zeroedBytesA.count == 4096)
                #expect(zeroedBytesA.allSatisfy { $0 == 0 })
                let zeroedBytesB = try Data(contentsOf: pinB)
                #expect(zeroedBytesB.count == 2048)
                #expect(zeroedBytesB.allSatisfy { $0 == 0 })

                // Exercise ImageAssetStore.secureRemoveItem on a nested tree with hard-linked files.
                let nestedTreeRoot = supportDir.appendingPathComponent("nested-scrub-tree", isDirectory: true)
                let nestedLeafDir = nestedTreeRoot.appendingPathComponent("level1/level2", isDirectory: true)
                try FileManager.default.createDirectory(at: nestedLeafDir, withIntermediateDirectories: true)
                let treeFileA = nestedLeafDir.appendingPathComponent("secret.bin")
                let treeFileAHardLink = nestedTreeRoot.appendingPathComponent("secret.bin.pin")
                let externalPin = supportDir.appendingPathComponent("nested-secret-external.pin")
                try Data(repeating: 0x7E, count: 3072).write(to: treeFileA)
                #expect(Darwin.link(treeFileA.path, treeFileAHardLink.path) == 0)
                #expect(Darwin.link(treeFileA.path, externalPin.path) == 0)

                ImageAssetStore.secureRemoveItem(at: nestedTreeRoot)
                #expect(!FileManager.default.fileExists(atPath: nestedTreeRoot.path))
                let zeroedTreeBytes = try Data(contentsOf: externalPin)
                #expect(zeroedTreeBytes.count == 3072)
                #expect(zeroedTreeBytes.allSatisfy { $0 == 0 })
            }
        }

        @Test
        func legacyLayoutStoresAboveKnownVersionsMigrateOrFailKeepingTheSource() throws {
            try TestSupport.withTemporaryDirectory { rootDir in
                let fileManager = FileManager.default
                let undecodablePayload = Data("{\"unknownFormat\":true}".utf8)

                // Builds a legacy-layout History.sqlite. With leavesWAL the rows stay in an
                // uncheckpointed History.sqlite-wal, as an app that did not close cleanly leaves them.
                func makeLegacyStore(
                    named name: String,
                    userVersion: Int,
                    includesClipsTable: Bool = true,
                    includesTagsTable: Bool = true,
                    includesPayloadColumn: Bool = true,
                    includesExpiresAtColumn: Bool = true,
                    extraClipColumn: String? = nil,
                    extraTagColumn: String? = nil,
                    extraTable: String? = nil,
                    leavesWAL: Bool = false,
                    clips: [(id: UUID, text: String, tagIDs: [Int], payloadOverride: Data?)]
                ) throws -> (directory: URL, dbURL: URL) {
                    let directory = rootDir.appendingPathComponent(name, isDirectory: true)
                    let scratchDir = rootDir.appendingPathComponent("Scratch-\(name)", isDirectory: true)
                    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                    try fileManager.createDirectory(at: scratchDir, withIntermediateDirectories: true)
                    defer { try? fileManager.removeItem(at: scratchDir) }

                    let scratchDB = scratchDir.appendingPathComponent("History.sqlite")
                    let scratchWAL = scratchDir.appendingPathComponent("History.sqlite-wal")
                    let dbURL = directory.appendingPathComponent("History.sqlite")
                    let walURL = directory.appendingPathComponent("History.sqlite-wal")

                    try Self.withDatabase(at: scratchDB) { db in
                        func exec(_ sql: String) throws {
                            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                                throw TestSQLiteFixtureError.stepFailed(String(cString: sqlite3_errmsg(db)))
                            }
                        }

                        if leavesWAL {
                            try exec("""
                                PRAGMA journal_mode = WAL;
                                PRAGMA wal_autocheckpoint = 0;
                                """)
                        }
                        if let extraTable {
                            try exec("CREATE TABLE \(extraTable) (id INTEGER PRIMARY KEY);")
                        }
                        if includesTagsTable {
                            let extraColumn = extraTagColumn.map { ",\n    \($0) TEXT" } ?? ""
                            try exec("""
                                CREATE TABLE tags (
                                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                                    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                                    color TEXT NOT NULL\(extraColumn)
                                );
                                INSERT INTO tags (id, name, color) VALUES (1, 'LegacyTag', '#3B85ED');
                                """)
                        }
                        if includesClipsTable {
                            let payloadColumn = includesPayloadColumn ? "payload BLOB NOT NULL," : ""
                            let expiresAtColumn = includesExpiresAtColumn ? ",\n    expiresAt REAL" : ""
                            let extraColumn = extraClipColumn.map { ",\n    \($0) TEXT" } ?? ""
                            try exec("""
                                CREATE TABLE clips (
                                    id TEXT PRIMARY KEY,
                                    kind TEXT NOT NULL,
                                    copiedAt REAL NOT NULL,
                                    favorite INTEGER NOT NULL,
                                    sourceApp TEXT,
                                    searchText TEXT NOT NULL,
                                    contentKey TEXT NOT NULL DEFAULT '',
                                    \(payloadColumn)
                                    html TEXT,
                                    rtf BLOB,
                                    deletedAt REAL\(expiresAtColumn)\(extraColumn)
                                );
                                """)
                        }
                        try exec("PRAGMA user_version = \(userVersion);")
                        if leavesWAL {
                            try exec("PRAGMA wal_checkpoint(TRUNCATE);")
                        }

                        for (offset, clip) in clips.enumerated() {
                            let copiedAt = 1_700_000_100 + Double(offset)
                            let payloadObj: [String: Any] = [
                                "id": clip.id.uuidString,
                                "kind": ClipboardKind.text.rawValue,
                                "text": clip.text,
                                "filePaths": [String](),
                                "sourceAppName": "LegacyApp",
                                "copiedAt": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: copiedAt)),
                                "byteSize": clip.text.utf8.count,
                                "isFavorite": false,
                                "tags": clip.tagIDs,
                                "searchText": clip.text,
                                "copyCount": 1,
                            ]
                            let payloadData = try clip.payloadOverride
                                ?? JSONSerialization.data(withJSONObject: payloadObj, options: [.sortedKeys])
                            let payloadNames = includesPayloadColumn ? ", payload" : ""
                            let payloadValues = includesPayloadColumn ? ", \(Self.sqlHex(payloadData))" : ""
                            try exec("""
                                INSERT INTO clips (id, kind, copiedAt, favorite, sourceApp, searchText, contentKey\(payloadNames))
                                VALUES ('\(clip.id.uuidString)', 'text', \(copiedAt), 0, 'LegacyApp', '\(clip.text)', 'stale-key'\(payloadValues));
                                """)
                        }

                        // Copy while the connection is open so an uncheckpointed WAL survives.
                        try fileManager.copyItem(at: scratchDB, to: dbURL)
                        if leavesWAL {
                            try fileManager.copyItem(at: scratchWAL, to: walURL)
                        }
                    }
                    if leavesWAL {
                        #expect((try Data(contentsOf: walURL)).count > 0)
                    }
                    return (directory, dbURL)
                }

                func expectRejectedAndUntouched(
                    _ legacy: (directory: URL, dbURL: URL),
                    message expectedMessage: String,
                    userVersion: Int,
                    clipCount: Int?,
                    comparesBytes: Bool = true
                ) throws {
                    let bytesBefore = try Data(contentsOf: legacy.dbURL)
                    do {
                        let store = GRDBHistoryStore(directory: legacy.directory, keyProvider: InMemoryDatabaseKeyProvider())
                        defer { store.close() }
                        do {
                            _ = try store.fetchAll()
                            Issue.record("Expected \(legacy.directory.lastPathComponent) to be rejected")
                        } catch HistoryStoreError.migrationFailed(let message) {
                            #expect(message.contains(expectedMessage))
                        }
                    }
                    // Opening a source that has a WAL checkpoints it, which rewrites the file but keeps every row.
                    if comparesBytes {
                        #expect(try Data(contentsOf: legacy.dbURL) == bytesBefore)
                    }
                    #expect(try Self.queryInt(at: legacy.dbURL, "PRAGMA user_version;") == userVersion)
                    if let clipCount {
                        #expect(try Self.queryInt(at: legacy.dbURL, "SELECT count(*) FROM clips;") == clipCount)
                    }
                    #expect(
                        try Self.queryInt(
                            at: legacy.dbURL,
                            "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'store_metadata';"
                        ) == 0
                    )
                    for fileURL in try Self.allRegularFilesRecursively(in: legacy.directory) {
                        let name = fileURL.lastPathComponent
                        #expect(!name.contains(".migrating"))
                        #expect(!name.hasSuffix(".scrubbing"))
                    }
                }

                // A legacy-layout store above the last known legacy version migrates like v4, including
                // rows still in the WAL and tag links. Its clips table has no expiresAt column.
                let firstID = UUID()
                let secondID = UUID()
                let sameVersion = try makeLegacyStore(
                    named: "SameVersion",
                    userVersion: 5,
                    includesExpiresAtColumn: false,
                    leavesWAL: true,
                    clips: [
                        (firstID, "LegacyLayoutVersionFiveFirst", [1], nil),
                        (secondID, "LegacyLayoutVersionFiveSecond", [], nil),
                    ]
                )
                do {
                    let store = GRDBHistoryStore(directory: sameVersion.directory, keyProvider: InMemoryDatabaseKeyProvider())
                    defer { store.close() }
                    #expect(store.lockState == .unlocked)
                    let items = try store.fetchAll()
                    #expect(Set(items.map(\.id)) == [firstID, secondID])
                    let texts = Set(try items.compactMap { try store.loadingContent(of: $0, scope: .body).text })
                    #expect(texts == ["LegacyLayoutVersionFiveFirst", "LegacyLayoutVersionFiveSecond"])
                    #expect(items.first { $0.id == firstID }?.tags == [1])
                    #expect(items.first { $0.id == secondID }?.tags == [])
                    #expect(try store.fetchTags().map(\.name) == ["LegacyTag"])
                }
                let migratedState = try Self.inspectDatabaseState(at: sameVersion.dbURL)
                #expect(migratedState.schemaVersion == Int32(GRDBHistoryStore.currentSchemaVersion))
                #expect(!migratedState.hasPayloadColumn)
                #expect(
                    try Self.queryInt(
                        at: sameVersion.dbURL,
                        "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'store_metadata';"
                    ) == 1
                )

                // A higher, unknown version migrates too when every row decodes. A leftover
                // clips_fts table is part of the known legacy layout.
                let higherID = UUID()
                let higherVersion = try makeLegacyStore(
                    named: "HigherVersion",
                    userVersion: 7,
                    extraTable: "clips_fts",
                    clips: [(higherID, "LegacyLayoutVersionSeven", [], nil)]
                )
                do {
                    let store = GRDBHistoryStore(directory: higherVersion.directory, keyProvider: InMemoryDatabaseKeyProvider())
                    defer { store.close() }
                    #expect(try store.fetchAll().map(\.id) == [higherID])
                }
                #expect(try Self.inspectDatabaseState(at: higherVersion.dbURL).schemaVersion == Int32(GRDBHistoryStore.currentSchemaVersion))

                // An unknown version with no rows migrates to an empty store.
                let emptyClips = try makeLegacyStore(named: "EmptyClips", userVersion: 5, clips: [])
                do {
                    let store = GRDBHistoryStore(directory: emptyClips.directory, keyProvider: InMemoryDatabaseKeyProvider())
                    defer { store.close() }
                    #expect(try store.fetchAll().isEmpty)
                }
                #expect(try Self.inspectDatabaseState(at: emptyClips.dbURL).schemaVersion == Int32(GRDBHistoryStore.currentSchemaVersion))

                // An unknown version with a row that does not decode fails and leaves the source as it was.
                try expectRejectedAndUntouched(
                    try makeLegacyStore(
                        named: "Undecodable",
                        userVersion: 7,
                        clips: [
                            (UUID(), "LegacyLayoutUndecodable", [], undecodablePayload),
                            (UUID(), "LegacyLayoutDecodable", [], nil),
                        ]
                    ),
                    message: "Undecodable clip in legacy store at schema version 7",
                    userVersion: 7,
                    clipCount: 2
                )
                try expectRejectedAndUntouched(
                    try makeLegacyStore(
                        named: "UndecodableInWAL",
                        userVersion: 5,
                        leavesWAL: true,
                        clips: [
                            (UUID(), "LegacyLayoutWALDecodable", [], nil),
                            (UUID(), "LegacyLayoutWALUndecodable", [], undecodablePayload),
                        ]
                    ),
                    message: "Undecodable clip in legacy store at schema version 5",
                    userVersion: 5,
                    clipCount: 2,
                    comparesBytes: false
                )

                // A known version still drops a row that does not decode.
                let knownID = UUID()
                let knownVersion = try makeLegacyStore(
                    named: "KnownVersion",
                    userVersion: 4,
                    clips: [
                        (knownID, "LegacyLayoutKnownDecodable", [], nil),
                        (UUID(), "LegacyLayoutKnownUndecodable", [], undecodablePayload),
                    ]
                )
                do {
                    let store = GRDBHistoryStore(directory: knownVersion.directory, keyProvider: InMemoryDatabaseKeyProvider())
                    defer { store.close() }
                    #expect(try store.fetchAll().map(\.id) == [knownID])
                }

                // Without store_metadata, a version above the last known legacy one is rejected unless
                // every table and column is one the legacy layout had through v4.
                let missingMetadata = "Missing store_metadata on schema version 5"
                try expectRejectedAndUntouched(
                    try makeLegacyStore(
                        named: "MissingPayload",
                        userVersion: 5,
                        includesPayloadColumn: false,
                        clips: [(UUID(), "UnrecognisedLayoutMissingPayload", [], nil)]
                    ),
                    message: missingMetadata,
                    userVersion: 5,
                    clipCount: 1
                )
                try expectRejectedAndUntouched(
                    try makeLegacyStore(
                        named: "UnknownColumn",
                        userVersion: 5,
                        extraClipColumn: "futureColumn",
                        clips: [(UUID(), "UnrecognisedLayoutUnknownColumn", [], nil)]
                    ),
                    message: missingMetadata,
                    userVersion: 5,
                    clipCount: 1
                )
                try expectRejectedAndUntouched(
                    try makeLegacyStore(
                        named: "MissingTags",
                        userVersion: 5,
                        includesTagsTable: false,
                        clips: [(UUID(), "UnrecognisedLayoutMissingTags", [], nil)]
                    ),
                    message: missingMetadata,
                    userVersion: 5,
                    clipCount: 1
                )
                try expectRejectedAndUntouched(
                    try makeLegacyStore(
                        named: "UnknownTagColumn",
                        userVersion: 5,
                        extraTagColumn: "futureColumn",
                        clips: [(UUID(), "UnrecognisedLayoutUnknownTagColumn", [], nil)]
                    ),
                    message: missingMetadata,
                    userVersion: 5,
                    clipCount: 1
                )
                try expectRejectedAndUntouched(
                    try makeLegacyStore(
                        named: "UnknownTable",
                        userVersion: 5,
                        extraTable: "pinboards",
                        clips: [(UUID(), "UnrecognisedLayoutUnknownTable", [], nil)]
                    ),
                    message: missingMetadata,
                    userVersion: 5,
                    clipCount: 1
                )
                try expectRejectedAndUntouched(
                    try makeLegacyStore(named: "MissingClips", userVersion: 5, includesClipsTable: false, clips: []),
                    message: missingMetadata,
                    userVersion: 5,
                    clipCount: nil
                )

                // The same unknown column is ignored at a known version.
                let knownColumnID = UUID()
                let knownVersionExtraColumn = try makeLegacyStore(
                    named: "KnownVersionUnknownColumn",
                    userVersion: 4,
                    extraClipColumn: "futureColumn",
                    clips: [(knownColumnID, "KnownVersionUnknownColumn", [], nil)]
                )
                do {
                    let store = GRDBHistoryStore(directory: knownVersionExtraColumn.directory, keyProvider: InMemoryDatabaseKeyProvider())
                    defer { store.close() }
                    #expect(try store.fetchAll().map(\.id) == [knownColumnID])
                }
            }
        }

        // MARK: - Legacy Fixture Synthesis & Raw-Disk Scan Helpers

        private static func createSynthesizedLegacyDatabase(
            at dbURL: URL,
            walURL: URL,
            legacyVersion: Int,
            canaryFreelist: String,
            canaryWAL: String,
            secretTextID: UUID,
            secretPlainText: String,
            subSecondCopiedAt: Double,
            sequenceID: Date,
            secretRichID: UUID,
            secretHTML: String,
            secretRTFData: Data,
            sensitiveImageID: UUID,
            sensitiveImagePath: String,
            secretQRText: String,
            sensitiveLinkID: UUID,
            secretOGTitle: String,
            ogPreviewPath: String,
            ogFaviconPath: String,
            linkFetchedAt: Date,
            linkExpiresAt: Date,
            sensitiveFileID: UUID,
            secretFilePath: String,
            plainImageID: UUID,
            plainImagePath: String,
            orphanTagTrashedID: UUID,
            trashedDeletedAt: Date,
            v2UnmigratedStringTagID: UUID
        ) throws {
            var dbSnapshot = Data()
            var walSnapshot = Data()

            try withDatabase(at: dbURL) { db in
                func exec(_ sql: String) throws {
                    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                        throw TestSQLiteFixtureError.stepFailed(String(cString: sqlite3_errmsg(db)))
                    }
                }

                try exec("""
                    PRAGMA auto_vacuum = NONE;
                    PRAGMA secure_delete = OFF;
                    PRAGMA journal_mode = WAL;
                    PRAGMA synchronous = NORMAL;
                    PRAGMA wal_autocheckpoint = 0;
                    """)

                switch legacyVersion {
                case 0:
                    try exec("""
                        CREATE TABLE clips (
                            id TEXT PRIMARY KEY,
                            kind TEXT NOT NULL,
                            copiedAt REAL NOT NULL,
                            favorite INTEGER NOT NULL,
                            sourceApp TEXT,
                            searchText TEXT NOT NULL,
                            payload BLOB NOT NULL
                        );
                        CREATE TABLE clips_fts (content TEXT);
                        PRAGMA user_version = 0;
                        """)
                case 2:
                    try exec("""
                        CREATE TABLE tags (
                            id INTEGER PRIMARY KEY AUTOINCREMENT,
                            name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                            color TEXT NOT NULL
                        );
                        CREATE TABLE clips (
                            id TEXT PRIMARY KEY,
                            kind TEXT NOT NULL,
                            copiedAt REAL NOT NULL,
                            favorite INTEGER NOT NULL,
                            sourceApp TEXT,
                            searchText TEXT NOT NULL,
                            contentKey TEXT NOT NULL DEFAULT '',
                            payload BLOB NOT NULL
                        );
                        PRAGMA user_version = 2;
                        """)
                case 3:
                    try exec("""
                        CREATE TABLE tags (
                            id INTEGER PRIMARY KEY AUTOINCREMENT,
                            name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                            color TEXT NOT NULL
                        );
                        CREATE TABLE clips (
                            id TEXT PRIMARY KEY,
                            kind TEXT NOT NULL,
                            copiedAt REAL NOT NULL,
                            favorite INTEGER NOT NULL,
                            sourceApp TEXT,
                            searchText TEXT NOT NULL,
                            contentKey TEXT NOT NULL DEFAULT '',
                            payload BLOB NOT NULL,
                            html TEXT,
                            rtf BLOB
                        );
                        PRAGMA user_version = 3;
                        """)
                default:
                    try exec("""
                        CREATE TABLE tags (
                            id INTEGER PRIMARY KEY AUTOINCREMENT,
                            name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                            color TEXT NOT NULL
                        );
                        CREATE TABLE clips (
                            id TEXT PRIMARY KEY,
                            kind TEXT NOT NULL,
                            copiedAt REAL NOT NULL,
                            favorite INTEGER NOT NULL,
                            sourceApp TEXT,
                            searchText TEXT NOT NULL,
                            contentKey TEXT NOT NULL DEFAULT '',
                            payload BLOB NOT NULL,
                            html TEXT,
                            rtf BLOB,
                            deletedAt REAL,
                            expiresAt REAL
                        );
                        PRAGMA user_version = 4;
                        """)
                }

                if legacyVersion >= 2 {
                    try exec("""
                        INSERT INTO tags (id, name, color) VALUES (1, 'LegacyTag', '#3B85ED');
                        INSERT INTO tags (id, name, color) VALUES (2, 'OpsTag', '#FF8800');
                        """)
                }

                func insertLegacyRow(
                    id: UUID,
                    kind: ClipboardKind,
                    copiedAt: Double,
                    favorite: Bool = false,
                    sourceApp: String = "LegacyApp",
                    searchText: String,
                    payloadDict: [String: Any],
                    columnHTML: String? = nil,
                    columnRTF: Data? = nil,
                    deletedAt: Double? = nil,
                    expiresAt: Double? = nil
                ) throws {
                    var merged: [String: Any] = [
                        "id": id.uuidString,
                        "kind": kind.rawValue,
                        "filePaths": [String](),
                        "sourceAppName": sourceApp,
                        "copiedAt": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: copiedAt)),
                        "byteSize": 64,
                        "isFavorite": favorite,
                        "tags": [Int](),
                        "searchText": searchText,
                        "copyCount": 1,
                    ]
                    merged.merge(payloadDict) { _, new in new }
                    let payloadData = try JSONSerialization.data(withJSONObject: merged, options: [.sortedKeys])

                    switch legacyVersion {
                    case 0:
                        try exec("""
                            INSERT INTO clips (id, kind, copiedAt, favorite, sourceApp, searchText, payload)
                            VALUES ('\(id.uuidString)', '\(kind.rawValue)', \(copiedAt), \(favorite ? 1 : 0), '\(sourceApp)', '\(searchText)', \(sqlHex(payloadData)));
                            """)
                    case 2:
                        try exec("""
                            INSERT INTO clips (id, kind, copiedAt, favorite, sourceApp, searchText, contentKey, payload)
                            VALUES ('\(id.uuidString)', '\(kind.rawValue)', \(copiedAt), \(favorite ? 1 : 0), '\(sourceApp)', '\(searchText)', '', \(sqlHex(payloadData)));
                            """)
                    case 3:
                        let htmlLiteral = columnHTML.map { "'\($0.replacingOccurrences(of: "'", with: "''"))'" } ?? "NULL"
                        let rtfLiteral = columnRTF.map(sqlHex) ?? "NULL"
                        try exec("""
                            INSERT INTO clips (id, kind, copiedAt, favorite, sourceApp, searchText, contentKey, payload, html, rtf)
                            VALUES ('\(id.uuidString)', '\(kind.rawValue)', \(copiedAt), \(favorite ? 1 : 0), '\(sourceApp)', '\(searchText)', '', \(sqlHex(payloadData)), \(htmlLiteral), \(rtfLiteral));
                            """)
                    default:
                        let htmlLiteral = columnHTML.map { "'\($0.replacingOccurrences(of: "'", with: "''"))'" } ?? "NULL"
                        let rtfLiteral = columnRTF.map(sqlHex) ?? "NULL"
                        let deletedLiteral = deletedAt.map { String($0) } ?? "NULL"
                        let expiresLiteral = expiresAt.map { String($0) } ?? "NULL"
                        try exec("""
                            INSERT INTO clips (id, kind, copiedAt, favorite, sourceApp, searchText, contentKey, payload, html, rtf, deletedAt, expiresAt)
                            VALUES ('\(id.uuidString)', '\(kind.rawValue)', \(copiedAt), \(favorite ? 1 : 0), '\(sourceApp)', '\(searchText)', '', \(sqlHex(payloadData)), \(htmlLiteral), \(rtfLiteral), \(deletedLiteral), \(expiresLiteral));
                            """)
                    }
                }

                // 1. Seed dirty freelist pages inside History.sqlite (checkpointed, then deleted without VACUUM).
                let freelistID = UUID()
                let freelistFiller = String(repeating: "\(canaryFreelist)-", count: 240)
                try insertLegacyRow(
                    id: freelistID,
                    kind: .text,
                    copiedAt: 1_700_000_010,
                    searchText: freelistFiller,
                    payloadDict: ["text": freelistFiller]
                )
                try exec("PRAGMA wal_checkpoint(TRUNCATE);")
                try exec("DELETE FROM clips WHERE id = '\(freelistID.uuidString)';")
                try exec("PRAGMA wal_checkpoint(TRUNCATE);")

                // 2. Seed uncheckpointed WAL frames (wal_autocheckpoint = 0) + all live rows.
                let walCanaryID = UUID()
                let walFiller = String(repeating: "\(canaryWAL)-", count: 120)
                try insertLegacyRow(
                    id: walCanaryID,
                    kind: .text,
                    copiedAt: 1_700_000_020,
                    searchText: walFiller,
                    payloadDict: ["text": walFiller]
                )
                try exec("DELETE FROM clips WHERE id = '\(walCanaryID.uuidString)';")

                let isoFormatter = ISO8601DateFormatter()

                // Plain text secret with sub-second copiedAt, favoriteOrder, copySequenceID, and tags.
                var secretTextPayload: [String: Any] = [
                    "text": secretPlainText,
                    "copyCount": 2,
                    "favoriteOrder": 3,
                    "copySequenceID": isoFormatter.string(from: sequenceID),
                    "copySequenceOrder": 1,
                ]
                if legacyVersion == 0 {
                    secretTextPayload["tags"] = ["LegacyTag", "OpsTag"]
                } else {
                    secretTextPayload["tags"] = [1, 2]
                    secretTextPayload["tagOrders"] = ["1": 5, "2": 2]
                }
                try insertLegacyRow(
                    id: secretTextID,
                    kind: .text,
                    copiedAt: subSecondCopiedAt,
                    favorite: true,
                    searchText: secretPlainText,
                    payloadDict: secretTextPayload
                )

                // Rich text with secrets in HTML and RTF while plain text is benign.
                var secretRichPayload: [String: Any] = [
                    "text": "Benign Rich Heading",
                    "hasFormatting": true,
                ]
                if legacyVersion < 3 {
                    secretRichPayload["html"] = secretHTML
                    secretRichPayload["rtfData"] = secretRTFData.base64EncodedString()
                }
                try insertLegacyRow(
                    id: secretRichID,
                    kind: .richText,
                    copiedAt: 1_700_000_200.250,
                    searchText: "Benign Rich Heading \(secretHTML)",
                    payloadDict: secretRichPayload,
                    columnHTML: legacyVersion >= 3 ? secretHTML : nil,
                    columnRTF: legacyVersion >= 3 ? secretRTFData : nil
                )

                // Image with QR secret and managed sensitive PNG on disk.
                try insertLegacyRow(
                    id: sensitiveImageID,
                    kind: .image,
                    copiedAt: 1_700_000_300.500,
                    searchText: "Scan Badge \(secretQRText)",
                    payloadDict: [
                        "text": "Scan Badge",
                        "qrCodeText": secretQRText,
                        "assetPath": sensitiveImagePath,
                    ]
                )

                // Link with secret OpenGraph preview + preview/favicon images + expiresAt.
                try insertLegacyRow(
                    id: sensitiveLinkID,
                    kind: .link,
                    copiedAt: 1_700_000_400.000,
                    searchText: "https://portal.example.com/overview \(secretOGTitle)",
                    payloadDict: [
                        "text": "https://portal.example.com/overview",
                        "expiresAt": isoFormatter.string(from: linkExpiresAt),
                        "linkPreviewDetails": [
                            "url": "https://portal.example.com/overview",
                            "title": secretOGTitle,
                            "description": "Private portal",
                            "imagePath": ogPreviewPath,
                            "faviconPath": ogFaviconPath,
                            "fetchedAt": isoFormatter.string(from: linkFetchedAt),
                        ],
                    ],
                    expiresAt: legacyVersion >= 4 ? linkExpiresAt.timeIntervalSince1970 : nil
                )

                // File item with secret filePath.
                try insertLegacyRow(
                    id: sensitiveFileID,
                    kind: .file,
                    copiedAt: 1_700_000_500.000,
                    searchText: secretFilePath,
                    payloadDict: [
                        "filePaths": [secretFilePath],
                    ]
                )

                // Non-sensitive PNG image that must stay plain .png on disk.
                try insertLegacyRow(
                    id: plainImageID,
                    kind: .image,
                    copiedAt: 1_700_000_600.000,
                    searchText: "Public Diagram Non-sensitive OCR",
                    payloadDict: [
                        "title": "Public Diagram",
                        "text": "Non-sensitive OCR",
                        "assetPath": plainImagePath,
                    ]
                )

                // Item with orphaned tagId 9999 (and trashed on v4).
                try insertLegacyRow(
                    id: orphanTagTrashedID,
                    kind: .text,
                    copiedAt: 1_700_000_700.000,
                    searchText: "Orphan tag item",
                    payloadDict: [
                        "text": "Orphan tag item",
                        "tags": [9999],
                    ],
                    deletedAt: legacyVersion >= 4 ? trashedDeletedAt.timeIntervalSince1970 : nil
                )

                // On v2+, verify legacy string tags do not re-trigger v0 tag creation.
                if legacyVersion >= 2 {
                    try insertLegacyRow(
                        id: v2UnmigratedStringTagID,
                        kind: .text,
                        copiedAt: 1_700_000_800.000,
                        searchText: "Legacy string tag on v2+",
                        payloadDict: [
                            "text": "Legacy string tag on v2+",
                            "tags": ["UnmigratedV2StringTag"],
                        ]
                    )
                }

                // Capture exact pre-close DB + uncheckpointed WAL bytes while the WAL handle is live.
                dbSnapshot = try Data(contentsOf: dbURL)
                walSnapshot = try Data(contentsOf: walURL)
            }

            // Restore exact DB + uncheckpointed WAL state after sqlite3_close's auto-checkpoint.
            try dbSnapshot.write(to: dbURL, options: .atomic)
            try walSnapshot.write(to: walURL, options: .atomic)
        }

        private static func allRegularFilesRecursively(in rootURL: URL) throws -> [URL] {
            let enumerator = try #require(
                FileManager.default.enumerator(
                    at: rootURL,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: []
                )
            )
            var urls: [URL] = []
            for case let fileURL as URL in enumerator {
                let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
                if values.isRegularFile == true {
                    urls.append(fileURL)
                }
            }
            return urls
        }

        private static func canaryBytePatterns(for canary: String) -> [(label: String, bytes: Data)] {
            var patterns: [(String, Data)] = [
                ("utf8", Data(canary.utf8)),
            ]
            if let utf16LE = canary.data(using: .utf16LittleEndian) {
                patterns.append(("utf16LE", utf16LE))
            }
            if let utf16BE = canary.data(using: .utf16BigEndian) {
                patterns.append(("utf16BE", utf16BE))
            }
            // Check all 3 Base64 byte-triplet alignments so Base64-encoded JSON/RTF blobs cannot hide canaries.
            let rawUTF8 = Data(canary.utf8)
            for padLen in 0..<3 {
                let padded = Data(repeating: 0x41, count: padLen) + rawUTF8
                let b64 = padded.base64EncodedString()
                let dropLeadingChars = padLen == 0 ? 0 : 4
                let usableChars = ((padded.count) / 3) * 4 - dropLeadingChars
                if usableChars >= 8 {
                    let start = b64.index(b64.startIndex, offsetBy: dropLeadingChars)
                    let end = b64.index(start, offsetBy: usableChars)
                    patterns.append(("base64-align\(padLen)", Data(b64[start..<end].utf8)))
                }
            }
            return patterns
        }

        nonisolated private static func hexString(_ data: Data) -> String {
            data.map { String(format: "%02X", $0) }.joined()
        }

        nonisolated private static func sqlHex(_ data: Data) -> String {
            "X'\(hexString(data))'"
        }

        private static func withDatabase<T>(at dbURL: URL, _ body: (OpaquePointer) throws -> T) throws -> T {
            var db: OpaquePointer?
            guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let db else {
                if let db { sqlite3_close(db) }
                throw HistoryStoreError.openFailed
            }
            defer { sqlite3_close(db) }
            return try body(db)
        }

        private static func executeSQL(at dbURL: URL, _ sql: String) throws {
            try withDatabase(at: dbURL) { db in
                guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                    throw TestSQLiteFixtureError.stepFailed(String(cString: sqlite3_errmsg(db)))
                }
            }
        }

        private static func queryText(at dbURL: URL, _ sql: String) throws -> String? {
            try withDatabase(at: dbURL) { db in
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
                    throw TestSQLiteFixtureError.prepareFailed(String(cString: sqlite3_errmsg(db)))
                }
                defer { sqlite3_finalize(statement) }
                guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else {
                    return nil
                }
                return String(cString: text)
            }
        }

        private static func queryInt(at dbURL: URL, _ sql: String) throws -> Int? {
            try queryText(at: dbURL, sql).flatMap { Int($0) }
        }

        private static func inspectDatabaseState(
            at dbURL: URL
        ) throws -> (schemaVersion: Int32, hasFTSTable: Bool, hasPayloadColumn: Bool) {
            let version = try queryText(at: dbURL, "PRAGMA user_version;").flatMap { Int32($0) } ?? -1
            let ftsTableCount = try queryInt(
                at: dbURL,
                "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'clips_fts';"
            ) ?? 0
            let payloadColCount = try queryInt(
                at: dbURL,
                "SELECT count(*) FROM pragma_table_info('clips') WHERE name = 'payload';"
            ) ?? 0
            return (version, ftsTableCount > 0, payloadColCount > 0)
        }

        private static func fetchItem(_ id: ClipboardItem.ID, from store: GRDBHistoryStore) throws -> ClipboardItem {
            try #require(try store.fetchAll().first { $0.id == id })
        }
    }

    @Suite
    struct ClipBookArchiveServiceTests {
        @Test
        func fullExportAndImportRoundTrip() throws {
            try TestSupport.withTemporaryDirectory { rootDir in
                let fileManager = FileManager.default
                let sourceSupportDir = rootDir.appendingPathComponent("SourceSupport", isDirectory: true)
                let targetSupportDir = rootDir.appendingPathComponent("TargetSupport", isDirectory: true)
                let archiveURL = rootDir.appendingPathComponent("Backup.clipbookarchive", isDirectory: true)
                try fileManager.createDirectory(at: sourceSupportDir, withIntermediateDirectories: true)
                try fileManager.createDirectory(at: targetSupportDir, withIntermediateDirectories: true)

                let sourceStore = GRDBHistoryStore(
                    directory: sourceSupportDir,
                    keyProvider: InMemoryDatabaseKeyProvider()
                )
                defer { sourceStore.close() }
                let designTag = try sourceStore.createTag(name: "Design", color: "#E91E63")
                let docsTag = try sourceStore.createTag(name: "Docs", color: "#2196F3")

                let sourceImagesDir = sourceSupportDir.appendingPathComponent("Images", isDirectory: true)
                let sourcePreviewsDir = sourceSupportDir.appendingPathComponent("LinkPreviews", isDirectory: true)
                try fileManager.createDirectory(at: sourceImagesDir, withIntermediateDirectories: true)
                try fileManager.createDirectory(at: sourcePreviewsDir, withIntermediateDirectories: true)

                let sourceImageURL = sourceImagesDir.appendingPathComponent("diagram.png")
                let sourcePreviewImageURL = sourcePreviewsDir.appendingPathComponent("og-image.png")
                let sourceFaviconURL = sourcePreviewsDir.appendingPathComponent("favicon.ico")
                let imageBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x10, 0x20, 0x30])
                let previewImageBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x40, 0x50, 0x60])
                let faviconBytes = Data([0x00, 0x00, 0x01, 0x00, 0x01, 0x00])
                try imageBytes.write(to: sourceImageURL)
                try previewImageBytes.write(to: sourcePreviewImageURL)
                try faviconBytes.write(to: sourceFaviconURL)

                let richItem = ClipboardItem.fixture(
                    kind: .richText,
                    title: "Formatted Spec",
                    text: "Bold & Italic Spec",
                    rtfData: Data(#"{\rtf1\ansi\b Bold & Italic Spec\b0}"#.utf8),
                    html: "<b>Bold &amp; Italic Spec</b>",
                    copiedAt: Date(timeIntervalSince1970: 1_700_001_000),
                    firstCopiedAt: Date(timeIntervalSince1970: 1_700_000_500),
                    isFavorite: true,
                    tags: [designTag.id, docsTag.id],
                    copyCount: 4,
                    favoriteOrder: 1,
                    sensitivity: .notSensitive
                )

                let imageItem = ClipboardItem.fixture(
                    kind: .image,
                    title: "Architecture Mockup",
                    text: "OCR Diagram Text",
                    qrCodeText: "https://example.com/mockup",
                    assetPath: sourceImageURL.path,
                    imageDigest: ContentDigest.sha256(imageBytes),
                    copiedAt: Date(timeIntervalSince1970: 1_700_001_010),
                    firstCopiedAt: Date(timeIntervalSince1970: 1_700_000_510),
                    tags: [designTag.id]
                )

                let linkItem = ClipboardItem.fixture(
                    kind: .link,
                    text: "https://example.com/docs#section-2",
                    copiedAt: Date(timeIntervalSince1970: 1_700_001_020),
                    firstCopiedAt: Date(timeIntervalSince1970: 1_700_000_520),
                    tags: [docsTag.id],
                    linkPreviewDetails: LinkPreviewDetails(
                        url: "https://example.com/docs#section-2",
                        title: "Section 2 — API Reference",
                        description: "Detailed documentation",
                        imagePath: sourcePreviewImageURL.path,
                        faviconPath: sourceFaviconURL.path,
                        fetchedAt: Date(timeIntervalSince1970: 1_700_001_000)
                    )
                )

                try sourceStore.upsert(richItem)
                try sourceStore.upsert(imageItem)
                try sourceStore.upsert(linkItem)

                let itemsForExport = try sourceStore.fetchAll().map { try sourceStore.loadingContent(of: $0, scope: .full) }
                let tagsForExport = try sourceStore.fetchTags()
                let sourceArchiveService = ClipBookArchiveService(
                    supportDirectory: sourceSupportDir
                )

                var exportProgressSteps: [ClipBookArchiveProgress] = []
                try sourceArchiveService.export(
                    items: itemsForExport,
                    tags: tagsForExport,
                    to: archiveURL,
                    progress: { exportProgressSteps.append($0) }
                )
                #expect(exportProgressSteps.first?.completedItemCount == 0)
                #expect(exportProgressSteps.last?.completedItemCount == 3)
                #expect(exportProgressSteps.last?.totalItemCount == 3)

                let targetStore = GRDBHistoryStore(
                    directory: targetSupportDir,
                    keyProvider: InMemoryDatabaseKeyProvider()
                )
                defer { targetStore.close() }
                let targetArchiveService = ClipBookArchiveService(
                    supportDirectory: targetSupportDir
                )

                var importProgressSteps: [ClipBookArchiveProgress] = []
                let importResult = try targetArchiveService.import(
                    from: archiveURL,
                    into: targetStore,
                    progress: { importProgressSteps.append($0) }
                )
                #expect(importResult.itemCount == 3)
                #expect(importResult.tagCount == 2)
                #expect(importProgressSteps.last?.completedItemCount == 3)

                let importedTags = try targetStore.fetchTags()
                #expect(Set(importedTags.map(\.name)) == Set(["Design", "Docs"]))

                let importedItems = try targetStore.fetchAll()
                #expect(importedItems.map(\.id) == [linkItem.id, imageItem.id, richItem.id])

                let importedByID = Dictionary(uniqueKeysWithValues: importedItems.map { ($0.id, $0) })

                let importedRich = try #require(importedByID[richItem.id])
                #expect(!importedRich.isContentLoaded)
                #expect(importedRich.isFavorite)
                #expect(importedRich.favoriteOrder == 1)
                #expect(importedRich.sensitivity == .notSensitive)
                let loadedRich = try targetStore.loadingContent(of: importedRich, scope: .full)
                #expect(loadedRich.text == "Bold & Italic Spec")
                #expect(loadedRich.html == "<b>Bold &amp; Italic Spec</b>")
                #expect(loadedRich.rtfData == Data(#"{\rtf1\ansi\b Bold & Italic Spec\b0}"#.utf8))

                let importedImage = try #require(importedByID[imageItem.id])
                #expect(!importedImage.isContentLoaded)
                #expect(importedImage.title == "Architecture Mockup")
                let loadedImage = try targetStore.loadingContent(of: importedImage, scope: .body)
                #expect(loadedImage.text == "OCR Diagram Text")
                #expect(loadedImage.qrCodeText == "https://example.com/mockup")
                #expect(importedImage.imageDigest == targetStore.computeImageDigest(forPNGData: imageBytes))
                let importedImagePath = try #require(importedImage.assetPath)
                #expect(try Data(contentsOf: URL(fileURLWithPath: importedImagePath)) == imageBytes)

                let importedLink = try #require(importedByID[linkItem.id])
                let preview = try #require(importedLink.linkPreviewDetails)
                #expect(preview.title == "Section 2 — API Reference")
                let previewImagePath = try #require(preview.imagePath)
                let faviconPath = try #require(preview.faviconPath)
                #expect(try Data(contentsOf: URL(fileURLWithPath: previewImagePath)) == previewImageBytes)
                #expect(try Data(contentsOf: URL(fileURLWithPath: faviconPath)) == faviconBytes)
            }
        }

        @Test
        func archivePathSecurityChecks() throws {
            try TestSupport.withTemporaryDirectory { rootDir in
                let fileManager = FileManager.default
                let (_, store, service) = try Self.makeImportTarget(in: rootDir)
                defer { store.close() }

                let secretOutsideFile = rootDir.appendingPathComponent("outside-secret.png")
                try Data("secret".utf8).write(to: secretOutsideFile)

                let invalidCases: [(name: String, assetPath: String, setup: (URL) throws -> Void)] = [
                    (
                        name: "dot-dot path traversal",
                        assetPath: "assets/images/../../../outside-secret.png",
                        setup: { _ in }
                    ),
                    (
                        name: "absolute path",
                        assetPath: secretOutsideFile.path,
                        setup: { _ in }
                    ),
                    (
                        name: "symlinked asset file",
                        assetPath: "assets/images/symlinked.png",
                        setup: { archiveDir in
                            let linkURL = archiveDir.appendingPathComponent("assets/images/symlinked.png")
                            try fileManager.createSymbolicLink(at: linkURL, withDestinationURL: secretOutsideFile)
                        }
                    ),
                    (
                        name: "symlinked parent directory",
                        assetPath: "assets/linked-dir/outside-secret.png",
                        setup: { archiveDir in
                            let linkedDirURL = archiveDir.appendingPathComponent("assets/linked-dir")
                            try fileManager.createSymbolicLink(at: linkedDirURL, withDestinationURL: rootDir)
                        }
                    ),
                    (
                        name: "directory instead of file",
                        assetPath: "assets/images/folder.png",
                        setup: { archiveDir in
                            let folderURL = archiveDir.appendingPathComponent("assets/images/folder.png")
                            try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
                            try Data("inner".utf8).write(to: folderURL.appendingPathComponent("inner.txt"))
                        }
                    ),
                    (
                        name: "dot-dot component inside the archive",
                        assetPath: "assets/images/../images/inner.png",
                        setup: { archiveDir in
                            try Data("inner".utf8).write(to: archiveDir.appendingPathComponent("assets/images/inner.png"))
                        }
                    )
                ]

                for (index, testCase) in invalidCases.enumerated() {
                    let badArchiveURL = rootDir.appendingPathComponent("Bad-\(index).clipbookarchive", isDirectory: true)
                    try Self.writeCustomArchive(
                        at: badArchiveURL,
                        items: [
                            (id: UUID(), kind: "image", text: nil, assetPath: testCase.assetPath)
                        ],
                        setupFiles: testCase.setup
                    )

                    let thrownError = #expect(throws: ClipBookArchiveError.self, Comment(rawValue: testCase.name)) {
                        _ = try service.import(from: badArchiveURL, into: store)
                    }
                    var isInvalidAssetPath = false
                    if case .invalidAssetPath? = thrownError {
                        isInvalidAssetPath = true
                    }
                    #expect(isInvalidAssetPath, Comment(rawValue: testCase.name))
                }
            }
        }

        @Test
        func archiveImportAcceptsDoubleDotInsideFileName() throws {
            try TestSupport.withTemporaryDirectory { rootDir in
                let (_, store, service) = try Self.makeImportTarget(in: rootDir)
                defer { store.close() }

                let itemID = UUID()
                let imageBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02])
                let archiveURL = rootDir.appendingPathComponent("Dots.clipbookarchive", isDirectory: true)
                try Self.writeCustomArchive(
                    at: archiveURL,
                    items: [(id: itemID, kind: "image", text: nil, assetPath: "assets/images/photo..png")],
                    setupFiles: { archiveDir in
                        try imageBytes.write(to: archiveDir.appendingPathComponent("assets/images/photo..png"))
                    }
                )

                let result = try service.import(from: archiveURL, into: store)
                #expect(result.itemIDs == [itemID])
                let imported = try #require(try store.fetchAll().first)
                let importedPath = try #require(imported.assetPath)
                #expect(try Data(contentsOf: URL(fileURLWithPath: importedPath)) == imageBytes)
            }
        }

        @Test
        func failedImportRemovesAssetFilesAlreadyCopied() throws {
            try TestSupport.withTemporaryDirectory { rootDir in
                let fileManager = FileManager.default
                let (supportDir, store, service) = try Self.makeImportTarget(in: rootDir)
                defer { store.close() }

                // The first item copies its image, the second one is invalid
                // (its asset is a directory), so the whole import rolls back.
                let archiveURL = rootDir.appendingPathComponent("Rollback.clipbookarchive", isDirectory: true)
                try Self.writeCustomArchive(
                    at: archiveURL,
                    items: [
                        (id: UUID(), kind: "image", text: nil, assetPath: "assets/images/first.png"),
                        (id: UUID(), kind: "image", text: nil, assetPath: "assets/images/folder.png")
                    ],
                    setupFiles: { archiveDir in
                        try Data([0x01, 0x02, 0x03]).write(to: archiveDir.appendingPathComponent("assets/images/first.png"))
                        try fileManager.createDirectory(
                            at: archiveDir.appendingPathComponent("assets/images/folder.png"),
                            withIntermediateDirectories: true
                        )
                    }
                )

                #expect(throws: ClipBookArchiveError.self) {
                    _ = try service.import(from: archiveURL, into: store)
                }

                #expect(try store.fetchAll().isEmpty)
                let imagesDirectory = supportDir.appendingPathComponent("Images", isDirectory: true)
                let leftovers = (try? fileManager.contentsOfDirectory(atPath: imagesDirectory.path)) ?? []
                #expect(leftovers.isEmpty)
            }
        }

        @Test(arguments: [
            (imagePath: "assets/link-previews/good.png", faviconPath: "assets/link-previews/../../../outside.png"),
            (imagePath: "assets/link-previews/../../../outside.png", faviconPath: "assets/link-previews/good.png"),
            (imagePath: "assets/link-previews/good.png", faviconPath: "assets/link-previews/folder.png")
        ])
        func linkPreviewPicturesAreCheckedLikeAssetsAndRolledBack(imagePath: String, faviconPath: String) throws {
            try TestSupport.withTemporaryDirectory { rootDir in
                let fileManager = FileManager.default
                let (supportDir, store, service) = try Self.makeImportTarget(in: rootDir)
                defer { store.close() }
                let itemID = UUID()
                let archiveURL = rootDir.appendingPathComponent("Previews.clipbookarchive", isDirectory: true)
                try Self.writeCustomArchive(
                    at: archiveURL,
                    items: [(id: itemID, kind: "link", text: "https://example.com/page", assetPath: nil)],
                    linkPreviews: [itemID: (imagePath: imagePath, faviconPath: faviconPath)],
                    setupFiles: { archiveDir in
                        try Data([0x01, 0x02, 0x03]).write(to: archiveDir.appendingPathComponent("assets/link-previews/good.png"))
                        try Data("secret".utf8).write(to: rootDir.appendingPathComponent("outside.png"))
                        try fileManager.createDirectory(
                            at: archiveDir.appendingPathComponent("assets/link-previews/folder.png"),
                            withIntermediateDirectories: true
                        )
                    }
                )

                let thrownError = #expect(throws: ClipBookArchiveError.self) {
                    _ = try service.import(from: archiveURL, into: store)
                }
                var isInvalidAssetPath = false
                if case .invalidAssetPath? = thrownError {
                    isInvalidAssetPath = true
                }
                #expect(isInvalidAssetPath)

                #expect(try store.fetchAll().isEmpty)
                let previewsDirectory = supportDir.appendingPathComponent("LinkPreviews", isDirectory: true)
                #expect(((try? fileManager.contentsOfDirectory(atPath: previewsDirectory.path)) ?? []).isEmpty)
            }
        }

        @Test
        func encryptedV2ArchiveRoundTripAndZeroCleartextScan() throws {
            try TestSupport.withTemporaryDirectory { rootDir in
                let fileManager = FileManager.default
                let sourceSupportDir = rootDir.appendingPathComponent("SourceSupport", isDirectory: true)
                let targetSupportDir = rootDir.appendingPathComponent("TargetSupport", isDirectory: true)
                let archiveURL = rootDir.appendingPathComponent("Backup.clipbookarchive", isDirectory: true)
                let sourceImagesDir = sourceSupportDir.appendingPathComponent("Images", isDirectory: true)
                let sourcePreviewsDir = sourceSupportDir.appendingPathComponent("LinkPreviews", isDirectory: true)
                try fileManager.createDirectory(at: sourceImagesDir, withIntermediateDirectories: true)
                try fileManager.createDirectory(at: sourcePreviewsDir, withIntermediateDirectories: true)
                try fileManager.createDirectory(at: targetSupportDir, withIntermediateDirectories: true)

                let sourceKeyProvider = InMemoryDatabaseKeyProvider()
                let targetKeyProvider = InMemoryDatabaseKeyProvider()
                let sourceStore = GRDBHistoryStore(directory: sourceSupportDir, keyProvider: sourceKeyProvider)
                defer { sourceStore.close() }

                let vaultTagAlpha = try sourceStore.createTag(name: "VaultTagAlpha", color: "#E91E63")
                let vaultTagBeta = try sourceStore.createTag(name: "VaultTagBeta", color: "#00BCD4")

                let plainImageBytes = try TestSupport.makePNGData(pixelWidth: 28, pixelHeight: 20, color: .systemGreen)
                let sensitiveImageBytes = try TestSupport.makePNGData(pixelWidth: 36, pixelHeight: 24, color: .systemOrange)
                let plainPreviewBytes = try TestSupport.makePNGData(pixelWidth: 20, pixelHeight: 16, color: .systemTeal)
                let sensitivePreviewBytes = try TestSupport.makePNGData(pixelWidth: 22, pixelHeight: 18, color: .systemPurple)
                let plainFaviconBytes = Data([
                    0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x10, 0x10,
                    0x00, 0x00, 0x01, 0x00, 0x20, 0x00, 0xAA, 0xBB
                ])
                let sensitiveFaviconBytes = Data([
                    0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x10, 0x10,
                    0x00, 0x00, 0x01, 0x00, 0x20, 0x00, 0xCC, 0xDD
                ])

                let plainImageID = UUID()
                let plainImageURL = try sourceStore.writeManagedAsset(
                    pngData: plainImageBytes,
                    role: .image,
                    clipID: plainImageID,
                    encrypted: false
                )

                let plainLinkID = UUID()
                let plainPreviewURL = try sourceStore.writeManagedAsset(
                    pngData: plainPreviewBytes,
                    role: .linkPreview,
                    clipID: plainLinkID,
                    encrypted: false
                )
                let plainFaviconURL = try sourceStore.writeManagedAsset(
                    pngData: plainFaviconBytes,
                    role: .linkFavicon,
                    clipID: plainLinkID,
                    encrypted: false,
                    preferredPlainExtension: "ico"
                )
                #expect(plainFaviconURL.pathExtension == "ico")

                let sensitiveImageID = UUID()
                let stagedPlainBeforeEncrypt = sourceImagesDir.appendingPathComponent("\(sensitiveImageID.uuidString).png")
                try sensitiveImageBytes.write(to: stagedPlainBeforeEncrypt)

                let sensitiveLinkID = UUID()
                let sensitivePreviewURL = try sourceStore.writeManagedAsset(
                    pngData: sensitivePreviewBytes,
                    role: .linkPreview,
                    clipID: sensitiveLinkID,
                    encrypted: true
                )
                let sensitiveFaviconURL = try sourceStore.writeManagedAsset(
                    pngData: sensitiveFaviconBytes,
                    role: .linkFavicon,
                    clipID: sensitiveLinkID,
                    encrypted: true
                )

                let secretOCRToken = ["gh", "p_", "V2ArchiveSensitiveOCRToken8877665544332211"].joined()
                let secretTextToken = ["sk", "-proj-", "V2ArchiveSecretBodyToken9988776655443322"].joined()
                let richBodyText = "FormattedArchiveBodyCanary2026"
                let richHTML = "<article><strong>FormattedArchiveBodyCanary2026</strong></article>"
                let richRTF = try TestSupport.makeRTFData(text: richBodyText)

                var richItem = ClipboardItem.fixture(
                    kind: .richText,
                    title: "RichSpecCanaryTitle",
                    text: richBodyText,
                    rtfData: richRTF,
                    html: richHTML,
                    copiedAt: Date(timeIntervalSince1970: 1_710_200_100),
                    firstCopiedAt: Date(timeIntervalSince1970: 1_710_200_000),
                    isFavorite: true,
                    tags: [vaultTagAlpha.id, vaultTagBeta.id],
                    copyCount: 3,
                    favoriteOrder: 4,
                    sensitivity: .notSensitive
                )
                richItem.tagOrders = [vaultTagAlpha.id: 2, vaultTagBeta.id: 7]

                let plainImageItem = ClipboardItem.fixture(
                    id: plainImageID,
                    kind: .image,
                    title: "PlainDiagramCanaryTitle",
                    text: "PlainDiagramOCRCanaryText",
                    qrCodeText: "https://plain-qr.example/diagram-canary",
                    assetPath: plainImageURL.path,
                    imageDigest: sourceStore.computeImageDigest(forPNGData: plainImageBytes),
                    copiedAt: Date(timeIntervalSince1970: 1_710_200_200),
                    firstCopiedAt: Date(timeIntervalSince1970: 1_710_200_010),
                    tags: [vaultTagAlpha.id]
                )

                let plainLinkItem = ClipboardItem.fixture(
                    id: plainLinkID,
                    kind: .link,
                    text: "https://public-docs.example/reference-canary",
                    copiedAt: Date(timeIntervalSince1970: 1_710_200_300),
                    firstCopiedAt: Date(timeIntervalSince1970: 1_710_200_020),
                    tags: [vaultTagBeta.id],
                    linkPreviewDetails: LinkPreviewDetails(
                        url: "https://public-docs.example/reference-canary",
                        title: "PublicReferencePreviewCanary",
                        description: "PublicPreviewDescriptionCanary",
                        imagePath: plainPreviewURL.path,
                        faviconPath: plainFaviconURL.path,
                        fetchedAt: Date(timeIntervalSince1970: 1_710_200_290)
                    )
                )

                var sensitiveImageItem = ClipboardItem.fixture(
                    id: sensitiveImageID,
                    kind: .image,
                    title: "SensitiveReceiptCanaryTitle",
                    text: "OCR Prefix \(secretOCRToken)",
                    qrCodeText: "otpauth://totp/VaultExample:alice?secret=JBSWY3DPEHPK3PXP",
                    assetPath: stagedPlainBeforeEncrypt.path,
                    copiedAt: Date(timeIntervalSince1970: 1_710_200_400),
                    firstCopiedAt: Date(timeIntervalSince1970: 1_710_200_030),
                    tags: [vaultTagAlpha.id]
                )
                sensitiveImageItem.tagOrders = [vaultTagAlpha.id: 1]

                let sensitiveLinkItem = ClipboardItem.fixture(
                    id: sensitiveLinkID,
                    kind: .link,
                    text: "https://internal-vault.example/admin-token-canary",
                    copiedAt: Date(timeIntervalSince1970: 1_710_200_500),
                    firstCopiedAt: Date(timeIntervalSince1970: 1_710_200_040),
                    linkPreviewDetails: LinkPreviewDetails(
                        url: "https://internal-vault.example/admin-token-canary",
                        title: "InternalAdminPreviewCanary",
                        description: "SensitiveLinkDescriptionCanary",
                        imagePath: sensitivePreviewURL.path,
                        faviconPath: sensitiveFaviconURL.path,
                        fetchedAt: Date(timeIntervalSince1970: 1_710_200_490)
                    ),
                    sensitivity: .sensitive
                )

                let secretTextItem = ClipboardItem.fixture(
                    kind: .text,
                    title: "ProdAPIKeyCanaryTitle",
                    text: "API credential \(secretTextToken)",
                    copiedAt: Date(timeIntervalSince1970: 1_710_200_600),
                    firstCopiedAt: Date(timeIntervalSince1970: 1_710_200_050),
                    isFavorite: true,
                    tags: [vaultTagBeta.id],
                    favoriteOrder: 1
                )

                #expect(SensitiveContent.shouldEncryptAtRest(sensitiveImageItem))
                #expect(SensitiveContent.shouldEncryptAtRest(sensitiveLinkItem))
                #expect(SensitiveContent.shouldEncryptAtRest(secretTextItem))

                _ = try sourceStore.saveAndReconcileItem(richItem, convertingExternalAssets: true)
                _ = try sourceStore.saveAndReconcileItem(plainImageItem, convertingExternalAssets: true)
                _ = try sourceStore.saveAndReconcileItem(plainLinkItem, convertingExternalAssets: true)
                let savedSensitiveImage = try sourceStore.saveAndReconcileItem(sensitiveImageItem, convertingExternalAssets: true)
                _ = try sourceStore.saveAndReconcileItem(sensitiveLinkItem, convertingExternalAssets: false)
                _ = try sourceStore.saveAndReconcileItem(secretTextItem, convertingExternalAssets: true)

                #expect(URL(fileURLWithPath: try #require(savedSensitiveImage.assetPath)).pathExtension == "enc")
                #expect(!fileManager.fileExists(atPath: stagedPlainBeforeEncrypt.path))

                let unloadedSourceItems = try sourceStore.fetchAll()
                #expect(unloadedSourceItems.count == 6)
                #expect(unloadedSourceItems.allSatisfy { !$0.isContentLoaded })

                // Production 600,000 PBKDF2 iterations with NFD passphrase -> NFC verification & import.
                let sourceArchiveService = ClipBookArchiveService(
                    supportDirectory: sourceSupportDir
                )
                #expect(sourceArchiveService.kdfIterations == 600_000)
                #expect(!sourceArchiveService.allowTestIterations)

                let nfdPassphrase = "caf\u{0065}\u{0301}-backup"
                let nfcPassphrase = "caf\u{00E9}-backup"
                #expect(Array(nfdPassphrase.utf8) != Array(nfcPassphrase.utf8))

                try sourceArchiveService.export(
                    items: unloadedSourceItems,
                    tags: try sourceStore.fetchTags(),
                    to: archiveURL,
                    passphrase: nfdPassphrase,
                    containerFormat: .directoryBundle,
                    loadItem: { item in
                        try sourceStore.loadingContent(of: item, scope: .full)
                    }
                )

                let inspection = try sourceArchiveService.inspect(at: archiveURL)
                #expect(inspection == ClipBookArchiveInspection(formatVersion: 3, isEncrypted: true))

                // Enumerate every file in Backup.clipbookarchive normalizing symlinked /var -> /private/var paths.
                let canonicalArchiveRoot = archiveURL.resolvingSymlinksInPath().standardizedFileURL
                let rootPrefix = canonicalArchiveRoot.path.hasSuffix("/")
                    ? canonicalArchiveRoot.path
                    : (canonicalArchiveRoot.path + "/")
                let enumerator = try #require(
                    fileManager.enumerator(
                        at: canonicalArchiveRoot,
                        includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                        options: []
                    )
                )
                var relativeRegularFiles: [String: URL] = [:]
                for case let entryURL as URL in enumerator {
                    let resolvedEntry = entryURL.resolvingSymlinksInPath().standardizedFileURL
                    #expect(resolvedEntry.path.hasPrefix(rootPrefix))
                    let relPath = String(resolvedEntry.path.dropFirst(rootPrefix.count))
                    let values = try resolvedEntry.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
                    if values.isRegularFile == true {
                        relativeRegularFiles[relPath] = resolvedEntry
                    }
                }

                let expectedEncryptedAssetPaths: Set<String> = [
                    "assets/images/\(plainImageID.uuidString).enc",
                    "assets/images/\(sensitiveImageID.uuidString).enc",
                    "assets/link-previews/\(plainLinkID.uuidString)-preview.enc",
                    "assets/link-previews/\(plainLinkID.uuidString)-favicon.enc",
                    "assets/link-previews/\(sensitiveLinkID.uuidString)-preview.enc",
                    "assets/link-previews/\(sensitiveLinkID.uuidString)-favicon.enc"
                ]
                let expectedAllFiles = Set(["manifest.json", "tags.json.enc", "history.json.enc"]).union(expectedEncryptedAssetPaths)
                #expect(Set(relativeRegularFiles.keys) == expectedAllFiles)

                let manifestBytes = try Data(contentsOf: try #require(relativeRegularFiles["manifest.json"]))
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let manifest = try decoder.decode(ClipBookArchiveManifest.self, from: manifestBytes)
                #expect(manifest.formatVersion == 3)
                #expect(manifest.encryption?.kdf == "PBKDF2-HMAC-SHA256")
                #expect(manifest.encryption?.algorithm == "AES-256-GCM")
                #expect(manifest.encryption?.iterations == 600_000)

                // Zero-cleartext scan across UTF-8, UTF-16LE, UTF-16BE, Base64 alignments, and PNG/ICO magic headers!
                let cleartextStrings = [
                    "VaultTagAlpha",
                    "VaultTagBeta",
                    richBodyText,
                    "RichSpecCanaryTitle",
                    "PlainDiagramCanaryTitle",
                    "PlainDiagramOCRCanaryText",
                    "https://plain-qr.example/diagram-canary",
                    "https://public-docs.example/reference-canary",
                    "PublicReferencePreviewCanary",
                    "PublicPreviewDescriptionCanary",
                    "SensitiveReceiptCanaryTitle",
                    secretOCRToken,
                    "otpauth://totp/VaultExample:alice",
                    "https://internal-vault.example/admin-token-canary",
                    "InternalAdminPreviewCanary",
                    "SensitiveLinkDescriptionCanary",
                    "ProdAPIKeyCanaryTitle",
                    secretTextToken
                ]
                var allForbiddenPatterns: [(label: String, bytes: Data)] = []
                for needle in cleartextStrings {
                    for encoded in Self.encodedPatterns(for: needle) {
                        allForbiddenPatterns.append(("\(needle)[\(encoded.label)]", encoded.bytes))
                    }
                }
                let pngMagic = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
                let icoMagic = Data([0x00, 0x00, 0x01, 0x00, 0x01, 0x00])

                for (relPath, fileURL) in relativeRegularFiles {
                    let rawData = try Data(contentsOf: fileURL)
                    for pattern in allForbiddenPatterns {
                        #expect(
                            rawData.range(of: pattern.bytes) == nil,
                            "Cleartext pattern \(pattern.label) leaked into \(relPath)"
                        )
                    }
                    if relPath != "manifest.json" {
                        #expect(relPath.hasSuffix(".enc"))
                        #expect(rawData.prefix(HistoryCrypto.archiveEntryMagicV3.count) == HistoryCrypto.archiveEntryMagicV3)
                        #expect(rawData.range(of: pngMagic) == nil, "PNG magic leaked into \(relPath)")
                        #expect(rawData.range(of: icoMagic) == nil, "ICO magic leaked into \(relPath)")
                    }
                }

                // Import into targetStore with a DISTINCT keyProvider using NFC passphrase!
                let targetStore = GRDBHistoryStore(directory: targetSupportDir, keyProvider: targetKeyProvider)
                defer { targetStore.close() }
                #expect(
                    sourceStore.computeImageDigest(forPNGData: plainImageBytes)
                        != targetStore.computeImageDigest(forPNGData: plainImageBytes)
                )

                let targetArchiveService = ClipBookArchiveService(
                    supportDirectory: targetSupportDir
                )
                try targetArchiveService.verifyPassphrase(nfcPassphrase, at: archiveURL)

                let importResult = try targetArchiveService.import(
                    from: archiveURL,
                    into: targetStore,
                    passphrase: nfcPassphrase
                )
                #expect(importResult.itemCount == 6)
                #expect(importResult.tagCount == 2)

                let importedTags = try targetStore.fetchTags()
                let tagIDByName = Dictionary(uniqueKeysWithValues: importedTags.map { ($0.name, $0.id) })
                let targetAlphaID = try #require(tagIDByName["VaultTagAlpha"])
                let targetBetaID = try #require(tagIDByName["VaultTagBeta"])

                let importedByID = Dictionary(uniqueKeysWithValues: try targetStore.fetchAll().map { ($0.id, $0) })
                let targetDBURL = targetSupportDir.appendingPathComponent("History.sqlite")

                // 1. Rich non-sensitive item: isEncrypted == 0, preserves tagOrders, favoriteOrder, HTML, and RTF.
                let importedRich = try targetStore.loadingContent(of: try #require(importedByID[richItem.id]), scope: .full)
                #expect(try Self.queryIsEncrypted(at: targetDBURL, clipID: richItem.id) == 0)
                #expect(importedRich.favoriteOrder == 4)
                #expect(importedRich.tagOrders == [targetAlphaID: 2, targetBetaID: 7])
                #expect(importedRich.html == richHTML)
                #expect(importedRich.rtfData == richRTF)

                // 2. Non-sensitive image & link-preview: sanitized .png / .ico extensions (NEVER .enc), isEncrypted == 0, keyed imageDigest.
                let importedPlainImage = try targetStore.loadingContent(of: try #require(importedByID[plainImageID]), scope: .body)
                #expect(try Self.queryIsEncrypted(at: targetDBURL, clipID: plainImageID) == 0)
                #expect(importedPlainImage.imageDigest == targetStore.computeImageDigest(forPNGData: plainImageBytes))
                #expect(importedPlainImage.imageDimensions?.width == 28)
                #expect(importedPlainImage.imageDimensions?.height == 20)
                let targetPlainImageURL = URL(fileURLWithPath: try #require(importedPlainImage.assetPath))
                #expect(targetPlainImageURL.pathExtension == "png")
                #expect(try Data(contentsOf: targetPlainImageURL) == plainImageBytes)

                let importedPlainLink = try #require(importedByID[plainLinkID])
                #expect(try Self.queryIsEncrypted(at: targetDBURL, clipID: plainLinkID) == 0)
                let targetPlainPreviewURL = URL(fileURLWithPath: try #require(importedPlainLink.linkPreviewDetails?.imagePath))
                let targetPlainFaviconURL = URL(fileURLWithPath: try #require(importedPlainLink.linkPreviewDetails?.faviconPath))
                #expect(targetPlainPreviewURL.pathExtension == "png")
                #expect(targetPlainFaviconURL.pathExtension == "ico")
                #expect(try Data(contentsOf: targetPlainPreviewURL) == plainPreviewBytes)
                #expect(try Data(contentsOf: targetPlainFaviconURL) == plainFaviconBytes)

                // 3. Sensitive image, sensitive link-preview, and secret text: .enc in TargetSupport, isEncrypted == 1, readable under targetStore's distinct key!
                let importedSensImage = try targetStore.loadingContent(of: try #require(importedByID[sensitiveImageID]), scope: .body)
                #expect(try Self.queryIsEncrypted(at: targetDBURL, clipID: sensitiveImageID) == 1)
                #expect(importedSensImage.tagOrders == [targetAlphaID: 1])
                #expect(importedSensImage.imageDigest == targetStore.computeImageDigest(forPNGData: sensitiveImageBytes))
                #expect(importedSensImage.text == "OCR Prefix \(secretOCRToken)")
                let targetSensImageURL = URL(fileURLWithPath: try #require(importedSensImage.assetPath))
                #expect(targetSensImageURL.pathExtension == "enc")
                #expect(try Data(contentsOf: targetSensImageURL).prefix(ImageAssetStore.encryptedMagic.count) == ImageAssetStore.encryptedMagic)
                #expect(
                    try ImageAssetStore.readAssetData(
                        at: targetSensImageURL,
                        role: .image,
                        ownerClipID: sensitiveImageID,
                        requiresEncryption: true
                    ) == sensitiveImageBytes
                )

                let importedSensLink = try #require(importedByID[sensitiveLinkID])
                #expect(try Self.queryIsEncrypted(at: targetDBURL, clipID: sensitiveLinkID) == 1)
                let targetSensPreviewURL = URL(fileURLWithPath: try #require(importedSensLink.linkPreviewDetails?.imagePath))
                let targetSensFaviconURL = URL(fileURLWithPath: try #require(importedSensLink.linkPreviewDetails?.faviconPath))
                #expect(targetSensPreviewURL.pathExtension == "enc")
                #expect(targetSensFaviconURL.pathExtension == "enc")
                #expect(
                    try ImageAssetStore.readAssetData(
                        at: targetSensPreviewURL,
                        role: .linkPreview,
                        ownerClipID: sensitiveLinkID,
                        requiresEncryption: true
                    ) == sensitivePreviewBytes
                )
                #expect(
                    try ImageAssetStore.readAssetData(
                        at: targetSensFaviconURL,
                        role: .linkFavicon,
                        ownerClipID: sensitiveLinkID,
                        requiresEncryption: true
                    ) == sensitiveFaviconBytes
                )

                let importedSecretText = try targetStore.loadingContent(of: try #require(importedByID[secretTextItem.id]), scope: .body)
                #expect(try Self.queryIsEncrypted(at: targetDBURL, clipID: secretTextItem.id) == 1)
                #expect(importedSecretText.favoriteOrder == 1)
                #expect(importedSecretText.text == "API credential \(secretTextToken)")
            }
        }

        @Test
        func encryptedV2TamperKDFBoundsSymlinkContainmentAndMidTransactionRollbackChecks() throws {
            try TestSupport.withTemporaryDirectory { rootDir in
                let fileManager = FileManager.default
                let passphrase = "test-v2-archive-passphrase"

                let sourceSupportDir = rootDir.appendingPathComponent("Source", isDirectory: true)
                try fileManager.createDirectory(at: sourceSupportDir, withIntermediateDirectories: true)
                let sourceStore = GRDBHistoryStore(directory: sourceSupportDir, keyProvider: InMemoryDatabaseKeyProvider())
                defer { sourceStore.close() }

                let tag = try sourceStore.createTag(name: "SecTag", color: "#FF5722")
                let samplePNG = try TestSupport.makePNGData(pixelWidth: 16, pixelHeight: 16, color: .systemRed)
                let clipID = UUID()
                let stagedImageURL = try sourceStore.writeManagedAsset(
                    pngData: samplePNG,
                    role: .image,
                    clipID: clipID,
                    encrypted: true
                )
                let seededItem = ClipboardItem.fixture(
                    id: clipID,
                    kind: .image,
                    title: "Protected Clip",
                    text: ["Authorization", ": Bearer ", "NEG_ARCHIVE_TOKEN_", "1122334455667788"].joined(),
                    assetPath: stagedImageURL.path,
                    copiedAt: Date(timeIntervalSince1970: 1_710_300_100),
                    tags: [tag.id],
                    sensitivity: .sensitive
                )
                _ = try sourceStore.saveAndReconcileItem(seededItem, convertingExternalAssets: false)

                let fastExportService = ClipBookArchiveService(
                    supportDirectory: sourceSupportDir,
                    kdfIterations: 1_000,
                    allowTestIterations: true
                )
                let baseArchiveURL = rootDir.appendingPathComponent("BaseV2.clipbookarchive", isDirectory: true)
                try fastExportService.export(
                    items: try sourceStore.fetchAll(),
                    tags: try sourceStore.fetchTags(),
                    to: baseArchiveURL,
                    passphrase: passphrase,
                    containerFormat: .directoryBundle,
                    loadItem: { try sourceStore.loadingContent(of: $0, scope: .full) }
                )

                // 1. KDF iteration bounds: allowTestIterations == false rejects 1,000 and 50,000,000 with .invalidKeyParameters!
                do {
                    let strictExportLow = ClipBookArchiveService(
                        supportDirectory: sourceSupportDir,
                        kdfIterations: 1_000,
                        allowTestIterations: false
                    )
                    #expect(throws: ClipBookArchiveError.invalidKeyParameters) {
                        try strictExportLow.export(
                            items: [],
                            tags: [],
                            to: rootDir.appendingPathComponent("StrictLow.clipbookarchive", isDirectory: true),
                            passphrase: passphrase,
                            containerFormat: .directoryBundle
                        )
                    }

                    let (strictDir, strictStore, _) = try Self.makeImportTarget(in: rootDir.appendingPathComponent("StrictTarget", isDirectory: true))
                    defer { strictStore.close() }
                    let strictImportService = ClipBookArchiveService(
                        supportDirectory: strictDir,
                        allowTestIterations: false
                    )
                    #expect(throws: ClipBookArchiveError.invalidKeyParameters) {
                        try strictImportService.verifyPassphrase(passphrase, at: baseArchiveURL)
                    }
                    #expect(throws: ClipBookArchiveError.invalidKeyParameters) {
                        _ = try strictImportService.import(from: baseArchiveURL, into: strictStore, passphrase: passphrase)
                    }

                    let hugeIterURL = rootDir.appendingPathComponent("HugeIter.clipbookarchive", isDirectory: true)
                    try fileManager.copyItem(at: baseArchiveURL, to: hugeIterURL)
                    let manifestFile = hugeIterURL.appendingPathComponent("manifest.json")
                    var manifestObj = try #require(
                        try JSONSerialization.jsonObject(with: Data(contentsOf: manifestFile)) as? [String: Any]
                    )
                    var encObj = try #require(manifestObj["encryption"] as? [String: Any])
                    encObj["iterations"] = 50_000_000
                    manifestObj["encryption"] = encObj
                    try JSONSerialization.data(withJSONObject: manifestObj, options: [.prettyPrinted, .sortedKeys])
                        .write(to: manifestFile)

                    #expect(throws: ClipBookArchiveError.invalidKeyParameters) {
                        try strictImportService.verifyPassphrase(passphrase, at: hugeIterURL)
                    }
                    #expect(throws: ClipBookArchiveError.invalidKeyParameters) {
                        _ = try strictImportService.import(from: hugeIterURL, into: strictStore, passphrase: passphrase)
                    }
                }

                // 2. Passphrase & missing manifest negative checks (0 rows & 0 files written on failure).
                do {
                    let (checkDir, checkStore, _) = try Self.makeImportTarget(in: rootDir.appendingPathComponent("PassphraseChecks", isDirectory: true))
                    defer { checkStore.close() }
                    let fastTargetService = ClipBookArchiveService(
                        supportDirectory: checkDir,
                        kdfIterations: 1_000,
                        allowTestIterations: true
                    )

                    #expect(throws: ClipBookArchiveError.emptyPassphrase) {
                        try fastExportService.export(
                            items: [],
                            tags: [],
                            to: rootDir.appendingPathComponent("EmptyPass.clipbookarchive", isDirectory: true),
                            passphrase: "",
                            containerFormat: .directoryBundle
                        )
                    }
                    #expect(throws: ClipBookArchiveError.emptyPassphrase) {
                        try fastTargetService.verifyPassphrase("", at: baseArchiveURL)
                    }
                    #expect(throws: ClipBookArchiveError.emptyPassphrase) {
                        _ = try fastTargetService.import(from: baseArchiveURL, into: checkStore, passphrase: "")
                    }
                    #expect(throws: ClipBookArchiveError.passphraseRequired) {
                        _ = try fastTargetService.import(from: baseArchiveURL, into: checkStore, passphrase: nil)
                    }
                    #expect(throws: ClipBookArchiveError.incorrectPassphrase) {
                        try fastTargetService.verifyPassphrase("wrong-passphrase", at: baseArchiveURL)
                    }
                    #expect(throws: ClipBookArchiveError.incorrectPassphrase) {
                        _ = try fastTargetService.import(from: baseArchiveURL, into: checkStore, passphrase: "wrong-passphrase")
                    }
                    #expect(try checkStore.fetchAll().isEmpty)
                    #expect(try checkStore.fetchTags().isEmpty)
                    #expect(((try? fileManager.contentsOfDirectory(atPath: checkDir.appendingPathComponent("Images").path)) ?? []).isEmpty)

                    let emptyFolderURL = rootDir.appendingPathComponent("EmptyFolder.clipbookarchive", isDirectory: true)
                    try fileManager.createDirectory(at: emptyFolderURL, withIntermediateDirectories: true)
                    #expect(throws: ClipBookArchiveError.missingFile("manifest.json")) {
                        _ = try fastTargetService.inspect(at: emptyFolderURL)
                    }
                    #expect(throws: ClipBookArchiveError.missingFile("manifest.json")) {
                        _ = try fastTargetService.import(from: emptyFolderURL, into: checkStore)
                    }
                }

                // 3. Manifest AAD tampering (exportedAt / appVersion), entry swapping, bit-flips & expectedAssets SHA-256 checks.
                do {
                    let (tamperDir, tamperStore, _) = try Self.makeImportTarget(in: rootDir.appendingPathComponent("TamperChecks", isDirectory: true))
                    defer { tamperStore.close() }
                    let tamperService = ClipBookArchiveService(
                        supportDirectory: tamperDir,
                        kdfIterations: 1_000,
                        allowTestIterations: true
                    )

                    let tamperMutations: [(label: String, mutate: (URL) throws -> Void)] = [
                        (
                            label: "edit exportedAt in manifest.json",
                            mutate: { copyURL in
                                let manifestFile = copyURL.appendingPathComponent("manifest.json")
                                var obj = try #require(
                                    try JSONSerialization.jsonObject(with: Data(contentsOf: manifestFile)) as? [String: Any]
                                )
                                obj["exportedAt"] = "2020-01-01T00:00:00Z"
                                try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
                                    .write(to: manifestFile)
                            }
                        ),
                        (
                            label: "edit appVersion in manifest.json",
                            mutate: { copyURL in
                                let manifestFile = copyURL.appendingPathComponent("manifest.json")
                                var obj = try #require(
                                    try JSONSerialization.jsonObject(with: Data(contentsOf: manifestFile)) as? [String: Any]
                                )
                                obj["appVersion"] = "99.99.99-tampered"
                                try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
                                    .write(to: manifestFile)
                            }
                        ),
                        (
                            label: "swap tags.json.enc and history.json.enc",
                            mutate: { copyURL in
                                let tagsEnc = copyURL.appendingPathComponent("tags.json.enc")
                                let histEnc = copyURL.appendingPathComponent("history.json.enc")
                                let tagsBytes = try Data(contentsOf: tagsEnc)
                                let histBytes = try Data(contentsOf: histEnc)
                                try histBytes.write(to: tagsEnc)
                                try tagsBytes.write(to: histEnc)
                            }
                        ),
                        (
                            label: "flip 1 bit in history.json.enc",
                            mutate: { copyURL in
                                let histEnc = copyURL.appendingPathComponent("history.json.enc")
                                var bytes = try Data(contentsOf: histEnc)
                                let idx = bytes.count - 1
                                bytes[idx] ^= 0x01
                                try bytes.write(to: histEnc)
                            }
                        ),
                        (
                            label: "delete assets/images/<id>.enc",
                            mutate: { copyURL in
                                try fileManager.removeItem(
                                    at: copyURL.appendingPathComponent("assets/images/\(clipID.uuidString).enc")
                                )
                            }
                        ),
                        (
                            label: "modify 1 byte of assets/images/<id>.enc",
                            mutate: { copyURL in
                                let assetFile = copyURL.appendingPathComponent("assets/images/\(clipID.uuidString).enc")
                                var bytes = try Data(contentsOf: assetFile)
                                bytes[bytes.count - 1] ^= 0x80
                                try bytes.write(to: assetFile)
                            }
                        )
                    ]

                    for (index, mutation) in tamperMutations.enumerated() {
                        let copyURL = rootDir.appendingPathComponent("Tamper-\(index).clipbookarchive", isDirectory: true)
                        try fileManager.copyItem(at: baseArchiveURL, to: copyURL)
                        try mutation.mutate(copyURL)

                        let err = #expect(throws: ClipBookArchiveError.self, Comment(rawValue: mutation.label)) {
                            _ = try tamperService.import(from: copyURL, into: tamperStore, passphrase: passphrase)
                        }
                        var isCorrupted = false
                        if case .corruptedEncryptedArchive? = err {
                            isCorrupted = true
                        }
                        #expect(isCorrupted, Comment(rawValue: mutation.label))
                        #expect(try tamperStore.fetchAll().isEmpty)
                    }
                }

                // 4. Mid-transaction pre-existing <id_1>.enc backup-and-restore rollback test (v2 GCM tag tamper + v1 ../escape.png)!
                do {
                    let rollbackTargetDir = rootDir.appendingPathComponent("RollbackLiveTarget", isDirectory: true)
                    try fileManager.createDirectory(at: rollbackTargetDir, withIntermediateDirectories: true)
                    let rollbackStore = GRDBHistoryStore(directory: rollbackTargetDir, keyProvider: InMemoryDatabaseKeyProvider())
                    defer { rollbackStore.close() }
                    let rollbackService = ClipBookArchiveService(
                        supportDirectory: rollbackTargetDir,
                        kdfIterations: 1_000,
                        allowTestIterations: true
                    )

                    let id1 = UUID()
                    let id2 = UUID()
                    let originalID1PNG = try TestSupport.makePNGData(pixelWidth: 18, pixelHeight: 18, color: .systemBlue)
                    let originalSecret = ["gh", "p_", "LIVE_ORIGINAL_TARGET_ASSET_998877665544"].joined()
                    let initialStageURL = try rollbackStore.writeManagedAsset(
                        pngData: originalID1PNG,
                        role: .image,
                        clipID: id1,
                        encrypted: true
                    )
                    let liveSeeded = try rollbackStore.saveAndReconcileItem(
                        ClipboardItem.fixture(
                            id: id1,
                            kind: .image,
                            title: "Live Original Title",
                            text: originalSecret,
                            assetPath: initialStageURL.path,
                            copiedAt: Date(timeIntervalSince1970: 1_710_310_000),
                            sensitivity: .sensitive
                        ),
                        convertingExternalAssets: false
                    )
                    let liveEncURL = URL(fileURLWithPath: try #require(liveSeeded.assetPath))
                    let originalEncOnDiskBytes = try Data(contentsOf: liveEncURL)

                    // Build a 2-item v2 archive where item 1 overwrites id1 inside performInTransaction and item 2 fails openArchiveEntry!
                    let stagingSourceDir = rootDir.appendingPathComponent("RollbackSource", isDirectory: true)
                    try fileManager.createDirectory(at: stagingSourceDir, withIntermediateDirectories: true)
                    let stagingSourceStore = GRDBHistoryStore(directory: stagingSourceDir, keyProvider: InMemoryDatabaseKeyProvider())
                    defer { stagingSourceStore.close() }

                    let replacementPNG1 = try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 24, color: .systemYellow)
                    let item2PNG = try TestSupport.makePNGData(pixelWidth: 20, pixelHeight: 20, color: .systemPink)
                    let srcURL1 = try stagingSourceStore.writeManagedAsset(pngData: replacementPNG1, role: .image, clipID: id1, encrypted: true)
                    let srcURL2 = try stagingSourceStore.writeManagedAsset(pngData: item2PNG, role: .image, clipID: id2, encrypted: false)

                    let overwriteItem1 = ClipboardItem.fixture(
                        id: id1,
                        kind: .image,
                        title: "Overwritten Title Should Roll Back",
                        text: ["sk", "-proj-", "OVERWRITTEN_SECRET_SHOULD_ROLL_BACK_123456"].joined(),
                        assetPath: srcURL1.path,
                        copiedAt: Date(timeIntervalSince1970: 1_710_310_500),
                        sensitivity: .sensitive
                    )
                    let secondItem2 = ClipboardItem.fixture(
                        id: id2,
                        kind: .image,
                        title: "Second Item",
                        text: "Benign second image",
                        assetPath: srcURL2.path,
                        copiedAt: Date(timeIntervalSince1970: 1_710_310_400)
                    )

                    let midFailV2URL = rootDir.appendingPathComponent("MidFailV2.clipbookarchive", isDirectory: true)
                    let stagingExportService = ClipBookArchiveService(
                        supportDirectory: stagingSourceDir,
                        kdfIterations: 1_000,
                        allowTestIterations: true
                    )
                    try stagingExportService.export(
                        items: [overwriteItem1, secondItem2],
                        tags: [],
                        to: midFailV2URL,
                        passphrase: passphrase,
                        containerFormat: .directoryBundle
                    )

                    // Corrupt item 2's CBARC02\0 GCM tag and plant its new SHA-256 in history.json.enc expectedAssets
                    // so pre-transaction inventory checks pass and failure happens AFTER item 1 overwrites id1!
                    let rawManifestBytes = try Data(contentsOf: midFailV2URL.appendingPathComponent("manifest.json"))
                    let decoder = JSONDecoder()
                    decoder.dateDecodingStrategy = .iso8601
                    let encoder = JSONEncoder()
                    encoder.dateEncodingStrategy = .iso8601
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

                    let v2Manifest = try decoder.decode(ClipBookArchiveManifest.self, from: rawManifestBytes)
                    let encMeta = try #require(v2Manifest.encryption)
                    let salt = try #require(Data(base64Encoded: encMeta.saltBase64))
                    let archiveKeys = try HistoryCrypto.deriveArchiveKeys(
                        passphrase: passphrase,
                        salt: salt,
                        iterations: encMeta.iterations,
                        archiveID: encMeta.archiveID,
                        allowTestIterations: true
                    )
                    let manifestDigest = Data(SHA256.hash(data: rawManifestBytes))

                    let item2RelPath = "assets/images/\(id2.uuidString).enc"
                    let item2EncFile = midFailV2URL.appendingPathComponent(item2RelPath)
                    var corruptedItem2Bytes = try Data(contentsOf: item2EncFile)
                    corruptedItem2Bytes[corruptedItem2Bytes.count - 1] ^= 0xFF
                    try corruptedItem2Bytes.write(to: item2EncFile)

                    let historyEncFile = midFailV2URL.appendingPathComponent("history.json.enc")
                    let openedHistoryBytes = try HistoryCrypto.openArchiveEntry(
                        Data(contentsOf: historyEncFile),
                        key: archiveKeys.aeadKey,
                        archiveID: encMeta.archiveID,
                        manifestDigest: manifestDigest,
                        relativePath: "history.json.enc"
                    )
                    var historyPayload = try decoder.decode(ClipBookEncryptedHistoryPayload.self, from: openedHistoryBytes)
                    #expect(historyPayload.items.map(\.id) == [id1, id2])
                    historyPayload.expectedAssets[item2RelPath] = ContentDigest.sha256(corruptedItem2Bytes)
                    let resealedHistory = try HistoryCrypto.sealArchiveEntry(
                        try encoder.encode(historyPayload),
                        key: archiveKeys.aeadKey,
                        archiveID: encMeta.archiveID,
                        manifestDigest: manifestDigest,
                        relativePath: "history.json.enc"
                    )
                    try resealedHistory.write(to: historyEncFile)

                    let v2Err = #expect(throws: ClipBookArchiveError.self) {
                        _ = try rollbackService.import(from: midFailV2URL, into: rollbackStore, passphrase: passphrase)
                    }
                    if case .corruptedEncryptedArchive? = v2Err {} else {
                        Issue.record("Expected .corruptedEncryptedArchive on mid-transaction v2 GCM failure, got \(String(describing: v2Err))")
                    }

                    // Verify live Images/<id1>.enc bytes AND SQLite row restored byte-for-byte!
                    #expect(try Data(contentsOf: liveEncURL) == originalEncOnDiskBytes)
                    #expect(!fileManager.fileExists(atPath: rollbackTargetDir.appendingPathComponent("Images/\(id2.uuidString).png").path))
                    #expect(!fileManager.fileExists(atPath: rollbackTargetDir.appendingPathComponent("Images/\(id2.uuidString).enc").path))
                    let supportEntriesAfterV2 = try fileManager.contentsOfDirectory(atPath: rollbackTargetDir.path)
                    #expect(!supportEntriesAfterV2.contains { $0.hasPrefix(".import-rollback-") })

                    let survivingAfterV2 = try rollbackStore.fetchAll()
                    #expect(survivingAfterV2.map(\.id) == [id1])
                    let hydratedAfterV2 = try rollbackStore.loadingContent(of: survivingAfterV2[0], scope: .body)
                    #expect(hydratedAfterV2.title == "Live Original Title")
                    #expect(hydratedAfterV2.text == originalSecret)
                    #expect(
                        try ImageAssetStore.readAssetData(
                            at: liveEncURL,
                            role: .image,
                            ownerClipID: id1,
                            requiresEncryption: true
                        ) == originalID1PNG
                    )

                    // Also test v1 mid-transaction rollback where item 1 overwrites id1 and item 2 has "../escape.png"!
                    let midFailV1URL = rootDir.appendingPathComponent("MidFailV1.clipbookarchive", isDirectory: true)
                    try Self.writeCustomArchive(
                        at: midFailV1URL,
                        items: [
                            (id: id1, kind: "image", text: overwriteItem1.text, assetPath: "assets/images/replacement.png"),
                            (id: id2, kind: "image", text: nil, assetPath: "../escape.png")
                        ],
                        setupFiles: { archiveDir in
                            try replacementPNG1.write(to: archiveDir.appendingPathComponent("assets/images/replacement.png"))
                        }
                    )
                    let v1Err = #expect(throws: ClipBookArchiveError.self) {
                        _ = try rollbackService.import(from: midFailV1URL, into: rollbackStore)
                    }
                    if case .invalidAssetPath? = v1Err {} else {
                        Issue.record("Expected .invalidAssetPath on v1 ../escape.png, got \(String(describing: v1Err))")
                    }

                    #expect(try Data(contentsOf: liveEncURL) == originalEncOnDiskBytes)
                    let survivingAfterV1 = try rollbackStore.fetchAll()
                    #expect(survivingAfterV1.map(\.id) == [id1])
                    #expect(try rollbackStore.loadingContent(of: survivingAfterV1[0], scope: .body).text == originalSecret)
                }

                // 5. Archive metadata/intermediate symlink rejection, export containment, cross-clip .enc AAD anti-transplant & atomic export!
                do {
                    let (symTargetDir, symTargetStore, symTargetService) = try Self.makeImportTarget(
                        in: rootDir.appendingPathComponent("SymTarget", isDirectory: true)
                    )
                    defer { symTargetStore.close() }
                    _ = symTargetDir

                    let outsideManifest = rootDir.appendingPathComponent("outside-manifest.json")
                    try Data(contentsOf: baseArchiveURL.appendingPathComponent("manifest.json")).write(to: outsideManifest)

                    // Symlinked manifest.json -> .invalidAssetPath
                    let symManifestArchive = rootDir.appendingPathComponent("SymManifest.clipbookarchive", isDirectory: true)
                    try fileManager.copyItem(at: baseArchiveURL, to: symManifestArchive)
                    try fileManager.removeItem(at: symManifestArchive.appendingPathComponent("manifest.json"))
                    try fileManager.createSymbolicLink(
                        at: symManifestArchive.appendingPathComponent("manifest.json"),
                        withDestinationURL: outsideManifest
                    )
                    #expect(throws: ClipBookArchiveError.invalidAssetPath("manifest.json")) {
                        _ = try symTargetService.inspect(at: symManifestArchive)
                    }
                    #expect(throws: ClipBookArchiveError.invalidAssetPath("manifest.json")) {
                        _ = try symTargetService.import(from: symManifestArchive, into: symTargetStore, passphrase: passphrase)
                    }

                    // Dangling symlink on tags.json -> .invalidAssetPath (checked before fileExists!)
                    let danglingTagsArchive = rootDir.appendingPathComponent("DanglingTags.clipbookarchive", isDirectory: true)
                    try Self.writeCustomArchive(at: danglingTagsArchive, items: [], setupFiles: { _ in })
                    try fileManager.removeItem(at: danglingTagsArchive.appendingPathComponent("tags.json"))
                    try fileManager.createSymbolicLink(
                        at: danglingTagsArchive.appendingPathComponent("tags.json"),
                        withDestinationURL: rootDir.appendingPathComponent("nonexistent-dangling-target.json")
                    )
                    #expect(throws: ClipBookArchiveError.invalidAssetPath("tags.json")) {
                        _ = try symTargetService.import(from: danglingTagsArchive, into: symTargetStore)
                    }

                    // Symlinked intermediate assets/images directory -> .invalidAssetPath
                    let symImagesDirArchive = rootDir.appendingPathComponent("SymImagesDir.clipbookarchive", isDirectory: true)
                    try fileManager.copyItem(at: baseArchiveURL, to: symImagesDirArchive)
                    let realOutsideImages = rootDir.appendingPathComponent("RealOutsideImages", isDirectory: true)
                    try fileManager.moveItem(
                        at: symImagesDirArchive.appendingPathComponent("assets/images"),
                        to: realOutsideImages
                    )
                    try fileManager.createSymbolicLink(
                        at: symImagesDirArchive.appendingPathComponent("assets/images"),
                        withDestinationURL: realOutsideImages
                    )
                    let fastSymTargetService = ClipBookArchiveService(
                        supportDirectory: symTargetDir,
                        kdfIterations: 1_000,
                        allowTestIterations: true
                    )
                    let symImagesErr = #expect(throws: ClipBookArchiveError.self) {
                        _ = try fastSymTargetService.import(from: symImagesDirArchive, into: symTargetStore, passphrase: passphrase)
                    }
                    if case .invalidAssetPath? = symImagesErr {} else {
                        Issue.record("Expected .invalidAssetPath on symlinked assets/images, got \(String(describing: symImagesErr))")
                    }

                    // Export source containment & cross-clip .enc AAD anti-transplant checks!
                    let exportGuardDir = rootDir.appendingPathComponent("ExportGuardSupport", isDirectory: true)
                    let exportGuardImages = exportGuardDir.appendingPathComponent("Images", isDirectory: true)
                    let exportGuardPreviews = exportGuardDir.appendingPathComponent("LinkPreviews", isDirectory: true)
                    try fileManager.createDirectory(at: exportGuardImages, withIntermediateDirectories: true)
                    try fileManager.createDirectory(at: exportGuardPreviews, withIntermediateDirectories: true)

                    let devKeyProvider = FileDatabaseKeyProvider(supportDirectory: exportGuardDir)
                    let exportGuardStore = GRDBHistoryStore(directory: exportGuardDir, keyProvider: devKeyProvider)
                    defer { exportGuardStore.close() }
                    let victimID = UUID()
                    let victimEncURL = try exportGuardStore.writeManagedAsset(
                        pngData: samplePNG,
                        role: .image,
                        clipID: victimID,
                        encrypted: true
                    )
                    let devKeyURL = exportGuardDir.appendingPathComponent(".devkey")
                    #expect(fileManager.fileExists(atPath: devKeyURL.path))

                    let outsidePNG = rootDir.appendingPathComponent("outside-user-photo.png")
                    try samplePNG.write(to: outsidePNG)
                    let symlinkInsideImages = exportGuardImages.appendingPathComponent("symlink-inside.png")
                    try fileManager.createSymbolicLink(at: symlinkInsideImages, withDestinationURL: outsidePNG)
                    let wrongSubdirPreview = exportGuardImages.appendingPathComponent("wrong-subdir.png")
                    try samplePNG.write(to: wrongSubdirPreview)

                    let exportGuardService = ClipBookArchiveService(
                        supportDirectory: exportGuardDir,
                        kdfIterations: 1_000,
                        allowTestIterations: true
                    )

                    let badExportItems: [(label: String, item: ClipboardItem)] = [
                        (
                            label: "assetPath outside supportDirectory/Images",
                            item: .fixture(kind: .image, assetPath: outsidePNG.path)
                        ),
                        (
                            label: "assetPath pointing to supportDirectory/.devkey",
                            item: .fixture(kind: .image, assetPath: devKeyURL.path)
                        ),
                        (
                            label: "assetPath pointing through symlink inside Images/",
                            item: .fixture(kind: .image, assetPath: symlinkInsideImages.path)
                        ),
                        (
                            label: "linkPreviewDetails.imagePath outside LinkPreviews/",
                            item: .fixture(
                                kind: .link,
                                text: "https://example.com",
                                linkPreviewDetails: LinkPreviewDetails(
                                    url: "https://example.com",
                                    title: "Bad Preview",
                                    description: nil,
                                    imagePath: wrongSubdirPreview.path,
                                    faviconPath: nil,
                                    fetchedAt: Date(timeIntervalSince1970: 1_710_300_000)
                                )
                            )
                        )
                    ]

                    for (idx, badCase) in badExportItems.enumerated() {
                        let outURL = rootDir.appendingPathComponent("BlockedExport-\(idx).clipbookarchive", isDirectory: true)
                        let err = #expect(throws: ClipBookArchiveError.self, Comment(rawValue: badCase.label)) {
                            try exportGuardService.export(items: [badCase.item], tags: [], to: outURL, containerFormat: .directoryBundle)
                        }
                        if case .invalidAssetPath? = err {} else {
                            Issue.record("Expected .invalidAssetPath for \(badCase.label), got \(String(describing: err))")
                        }
                        #expect(!fileManager.fileExists(atPath: outURL.path))
                    }

                    // Non-sensitive (isEncrypted == 0) item pointing at another clip's Images/<victimID>.enc fails assetAAD!
                    let attackerItem = ClipboardItem.fixture(
                        id: UUID(),
                        kind: .image,
                        text: "Benign attacker clip",
                        assetPath: victimEncURL.path,
                        sensitivity: .notSensitive
                    )
                    #expect(!SensitiveContent.shouldEncryptAtRest(attackerItem))
                    #expect(throws: HistoryStoreError.authenticationFailed) {
                        try exportGuardService.export(
                            items: [attackerItem],
                            tags: [],
                            to: rootDir.appendingPathComponent("TransplantPlain.clipbookarchive", isDirectory: true),
                            passphrase: nil,
                            containerFormat: .directoryBundle
                        )
                    }
                    #expect(throws: HistoryStoreError.authenticationFailed) {
                        try exportGuardService.export(
                            items: [attackerItem],
                            tags: [],
                            to: rootDir.appendingPathComponent("TransplantV2.clipbookarchive", isDirectory: true),
                            passphrase: passphrase,
                            containerFormat: .directoryBundle
                        )
                    }

                    // Failing export mid-flight (loadItem throwing) leaves an existing destination .clipbookarchive untouched!
                    let existingDestURL = rootDir.appendingPathComponent("ExistingIntact.clipbookarchive", isDirectory: true)
                    try fileManager.copyItem(at: baseArchiveURL, to: existingDestURL)
                    let preManifestBytes = try Data(contentsOf: existingDestURL.appendingPathComponent("manifest.json"))
                    let preHistoryEncBytes = try Data(contentsOf: existingDestURL.appendingPathComponent("history.json.enc"))

                    let unloadedFirst = ClipboardItem.fixture(kind: .text, text: "First Loaded Item")
                    var unloadedSecond = ClipboardItem.fixture(kind: .text, text: "Second Failing Item").unloadingContent()
                    unloadedSecond.title = "Unloaded Trigger"
                    #expect(!unloadedSecond.isContentLoaded)

                    #expect(throws: HistoryStoreError.authenticationFailed) {
                        try exportGuardService.export(
                            items: [unloadedFirst, unloadedSecond],
                            tags: [],
                            to: existingDestURL,
                            passphrase: passphrase,
                            containerFormat: .directoryBundle,
                            loadItem: { _ in
                                throw HistoryStoreError.authenticationFailed
                            }
                        )
                    }
                    #expect(try Data(contentsOf: existingDestURL.appendingPathComponent("manifest.json")) == preManifestBytes)
                    #expect(try Data(contentsOf: existingDestURL.appendingPathComponent("history.json.enc")) == preHistoryEncBytes)
                }
            }
        }

        @Test
        func plainAssetExtensionAllowlistRejectsExecutableHandlersAndArchiveImportSanitizesExtensions() throws {
            let pngBytes = try TestSupport.makePNGData(pixelWidth: 8, pixelHeight: 8)
            let arbitraryBytes = Data("<?xml version=\"1.0\"?><plist></plist>".utf8)

            for dangerous in ["terminal", "inetloc", "webloc", "command", "scpt", "pkg", "dmg", "svg", "enc", "app"] {
                #expect(ImageAssetStore.plainAssetExtension(preferred: dangerous, magicBytes: pngBytes) == "png")
                #expect(ImageAssetStore.plainAssetExtension(preferred: dangerous, magicBytes: arbitraryBytes) == "png")
            }
            for allowed in ["png", "JPG", "jpeg", "gif", "webp", "ico", "tif", "tiff", "bmp", "heic", "heif", "avif", "icns"] {
                #expect(ImageAssetStore.plainAssetExtension(preferred: allowed, magicBytes: arbitraryBytes) == allowed.lowercased())
            }

            try TestSupport.withTemporaryDirectory { rootDir in
                // Export a real v1 archive with an image item, then tamper its relativePath extension to .terminal
                // and replace the asset bytes with arbitrary XML plist bytes; import must sanitize to .png.
                let exportSupportDir = rootDir.appendingPathComponent("ExportSupport", isDirectory: true)
                let exportStore = GRDBHistoryStore(directory: exportSupportDir, keyProvider: InMemoryDatabaseKeyProvider())
                defer { exportStore.close() }
                let itemID = UUID()
                let plainImageURL = try exportStore.writeManagedAsset(pngData: pngBytes, role: .image, clipID: itemID, encrypted: false)
                let seededItem = ClipboardItem.fixture(
                    id: itemID,
                    kind: .image,
                    assetPath: plainImageURL.path,
                    byteSize: pngBytes.count
                )
                let exportService = ClipBookArchiveService(
                    supportDirectory: exportSupportDir,
                    kdfIterations: 1_000,
                    allowTestIterations: true
                )
                let craftedV1 = rootDir.appendingPathComponent("crafted-v1.clipbookarchive", isDirectory: true)
                try exportService.export(items: [seededItem], tags: [], to: craftedV1, containerFormat: .directoryBundle)

                let originalAssetURL = craftedV1.appendingPathComponent("assets/images/\(itemID.uuidString).png")
                let craftedAssetURL = craftedV1.appendingPathComponent("assets/images/\(itemID.uuidString).terminal")
                try FileManager.default.removeItem(at: originalAssetURL)
                try arbitraryBytes.write(to: craftedAssetURL)

                let historyURL = craftedV1.appendingPathComponent("history.json")
                let historyJSON = try String(contentsOf: historyURL, encoding: .utf8)
                    .replacingOccurrences(
                        of: "\(itemID.uuidString).png",
                        with: "\(itemID.uuidString).terminal"
                    )
                try Data(historyJSON.utf8).write(to: historyURL)

                let importSupportDir = rootDir.appendingPathComponent("ImportSupport", isDirectory: true)
                let store = GRDBHistoryStore(directory: importSupportDir, keyProvider: InMemoryDatabaseKeyProvider())
                defer { store.close() }
                let archiveService = ClipBookArchiveService(
                    supportDirectory: importSupportDir,
                    kdfIterations: 1_000,
                    allowTestIterations: true
                )
                _ = try archiveService.import(from: craftedV1, into: store)
                let imported = try #require(try store.fetchAll().first { $0.id == itemID })
                let importedAssetPath = try #require(imported.assetPath)
                #expect(URL(fileURLWithPath: importedAssetPath).pathExtension == "png")
                #expect(!importedAssetPath.hasSuffix(".terminal"))
            }
        }

        @Test
        func streamedV1AndCompactV2ArchivesRoundTripEmptyAndMultiItemHistories() throws {
            try TestSupport.withTemporaryDirectory { rootDir in
                let supportDir = rootDir.appendingPathComponent("Support", isDirectory: true)
                let service = ClipBookArchiveService(
                    supportDirectory: supportDir,
                    kdfIterations: 1_000,
                    allowTestIterations: true
                )

                // Empty v1 and v2 archives
                let emptyV1 = rootDir.appendingPathComponent("empty-v1.clipbookarchive", isDirectory: true)
                let emptyV2 = rootDir.appendingPathComponent("empty-v2.clipbookarchive", isDirectory: true)
                try service.export(items: [], tags: [], to: emptyV1, containerFormat: .directoryBundle)
                try service.export(items: [], tags: [], to: emptyV2, passphrase: "roundtrip-passphrase", containerFormat: .directoryBundle)

                let emptyV1Bytes = try Data(contentsOf: emptyV1.appendingPathComponent("history.json"))
                #expect(String(decoding: emptyV1Bytes, as: UTF8.self) == "[]")

                let target1 = GRDBHistoryStore(
                    directory: rootDir.appendingPathComponent("TargetEmpty1", isDirectory: true),
                    keyProvider: InMemoryDatabaseKeyProvider()
                )
                defer { target1.close() }
                #expect(try service.import(from: emptyV1, into: target1).itemCount == 0)
                #expect(try service.import(from: emptyV2, into: target1, passphrase: "roundtrip-passphrase").itemCount == 0)

                // Multi-item v1 and v2 round-trip
                let baseTime = Date(timeIntervalSince1970: 1_715_802_000)
                let first = ClipboardItem.fixture(kind: .text, text: "First streamed item", copiedAt: baseTime)
                let second = ClipboardItem.fixture(kind: .text, text: "Second streamed item", copiedAt: baseTime.addingTimeInterval(5))
                let multiV1 = rootDir.appendingPathComponent("multi-v1.clipbookarchive", isDirectory: true)
                let multiV2 = rootDir.appendingPathComponent("multi-v2.clipbookarchive", isDirectory: true)
                try service.export(items: [first, second], tags: [], to: multiV1, containerFormat: .directoryBundle)
                try service.export(items: [first, second], tags: [], to: multiV2, passphrase: "roundtrip-passphrase", containerFormat: .directoryBundle)

                let target2 = GRDBHistoryStore(
                    directory: rootDir.appendingPathComponent("TargetMulti1", isDirectory: true),
                    keyProvider: InMemoryDatabaseKeyProvider()
                )
                defer { target2.close() }
                #expect(try service.import(from: multiV1, into: target2).itemCount == 2)
                #expect(Set(try target2.fetchAll().map(\.id)) == [first.id, second.id])

                let target3 = GRDBHistoryStore(
                    directory: rootDir.appendingPathComponent("TargetMulti2", isDirectory: true),
                    keyProvider: InMemoryDatabaseKeyProvider()
                )
                defer { target3.close() }
                #expect(try service.import(from: multiV2, into: target3, passphrase: "roundtrip-passphrase").itemCount == 2)
                #expect(Set(try target3.fetchAll().map(\.id)) == [first.id, second.id])
            }
        }

        @Test
        @MainActor
        func fetchItemsExpiredByReturnsSortedPerKindMatchesAndRespectsProtection() throws {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                let now = Date(timeIntervalSince1970: 1_715_803_000)
                let day: TimeInterval = 24 * 60 * 60
                let tag = try store.createTag(name: "Protected", color: "#3B85ED")

                let expiredTextOld = ClipboardItem.fixture(kind: .text, text: "Old text", copiedAt: now.addingTimeInterval(-4 * day))
                let expiredLinkNewer = ClipboardItem.fixture(kind: .link, text: "https://example.com/old", copiedAt: now.addingTimeInterval(-2 * day))
                let freshText = ClipboardItem.fixture(kind: .text, text: "Fresh text", copiedAt: now.addingTimeInterval(-60))
                let favoriteExpired = ClipboardItem.fixture(kind: .text, text: "Fav old", copiedAt: now.addingTimeInterval(-5 * day), isFavorite: true)
                let taggedExpired = ClipboardItem.fixture(kind: .text, text: "Tagged old", copiedAt: now.addingTimeInterval(-4.5 * day), tags: [tag.id])

                for item in [expiredTextOld, expiredLinkNewer, freshText, favoriteExpired, taggedExpired] {
                    _ = try store.saveAndReconcileItem(item, convertingExternalAssets: true)
                }

                var protectedPrefs = AppPreferences()
                protectedPrefs.textRetentionDays = 1
                protectedPrefs.linkRetentionDays = 1
                protectedPrefs.keepFavoritesOnClearHistory = true
                let protectedPolicy = HistoryRetentionPolicy(
                    preferences: protectedPrefs,
                    kinds: [.text, .link],
                    now: now
                )
                let protectedExpired = try store.fetchItems(expiredBy: protectedPolicy)
                #expect(protectedExpired.map(\.id) == [expiredLinkNewer.id, expiredTextOld.id])

                var unprotectedPrefs = protectedPrefs
                unprotectedPrefs.keepFavoritesOnClearHistory = false
                let unprotectedPolicy = HistoryRetentionPolicy(
                    preferences: unprotectedPrefs,
                    kinds: [.text, .link],
                    now: now
                )
                let allExpired = try store.fetchItems(expiredBy: unprotectedPolicy)
                #expect(allExpired.map(\.id) == [expiredLinkNewer.id, expiredTextOld.id, taggedExpired.id, favoriteExpired.id])
            }
        }

        @Test
        func nonMutatingProbeWithUncheckpointedV5WALPreservesSourceFilesAndCleansProbeDir() throws {
            try TestSupport.withTemporaryDirectory { supportDir in
                let masterKey = SymmetricKey(size: .bits256)
                let seedStore = GRDBHistoryStore(
                    directory: supportDir,
                    keyProvider: InMemoryDatabaseKeyProvider(key: masterKey)
                )
                let item = ClipboardItem.fixture(kind: .text, text: "Uncheckpointed WAL item", copiedAt: Date(timeIntervalSince1970: 1_715_804_000))
                _ = try seedStore.saveAndReconcileItem(item, convertingExternalAssets: true)

                let dbURL = supportDir.appendingPathComponent("History.sqlite")
                let walURL = URL(fileURLWithPath: dbURL.path + "-wal")
                let preDBBytes = try Data(contentsOf: dbURL)
                let preWALBytes = try? Data(contentsOf: walURL)
                var preDBStat = stat()
                #expect(Darwin.lstat(dbURL.path, &preDBStat) == 0)

                // Exercise both APFS clone staging and copy+scrub fallback in an isolated probeBaseDirectory,
                // verifying exact user_version read, zero lingering probe directories, and untouched source files.
                let probeBaseDir = supportDir.appendingPathComponent("ProbeBase", isDirectory: true)
                for forceCopyFallback in [false, true] {
                    let userVersion = try GRDBHistoryStore.probeSchemaVersionForTesting(
                        at: dbURL,
                        probeBaseDirectory: probeBaseDir,
                        forceCopyFallback: forceCopyFallback
                    )
                    #expect(userVersion == GRDBHistoryStore.currentSchemaVersion)
                    let remainingProbeEntries = try FileManager.default.contentsOfDirectory(
                        at: probeBaseDir,
                        includingPropertiesForKeys: nil
                    )
                    #expect(remainingProbeEntries.isEmpty, "Probe directory must be cleaned up (forceCopyFallback=\(forceCopyFallback))")
                }

                // Probe with a locked provider while WAL is present: must fail closed without mutating History.sqlite or -wal.
                let lockedStore = GRDBHistoryStore(
                    directory: supportDir,
                    keyProvider: InMemoryDatabaseKeyProvider(key: nil, error: .encryptionKeyUnavailable(.interactionNotAllowed))
                )
                #expect(lockedStore.lockState == .locked(.interactionNotAllowed))
                lockedStore.close()

                var postDBStat = stat()
                #expect(Darwin.lstat(dbURL.path, &postDBStat) == 0)
                #expect(postDBStat.st_mtimespec.tv_sec == preDBStat.st_mtimespec.tv_sec)
                #expect(postDBStat.st_mtimespec.tv_nsec == preDBStat.st_mtimespec.tv_nsec)
                #expect(try Data(contentsOf: dbURL) == preDBBytes)
                #expect((try? Data(contentsOf: walURL)) == preWALBytes)

                seedStore.close()

                // Reopen with the real key and confirm the uncheckpointed item survived intact.
                let reopenedStore = GRDBHistoryStore(
                    directory: supportDir,
                    keyProvider: InMemoryDatabaseKeyProvider(key: masterKey)
                )
                defer { reopenedStore.close() }
                #expect(reopenedStore.lockState == .unlocked)
                #expect(try reopenedStore.fetchAll().map(\.id) == [item.id])
            }
        }

        private static func encodedPatterns(for needle: String) -> [(label: String, bytes: Data)] {
            var patterns: [(String, Data)] = [
                ("utf8", Data(needle.utf8))
            ]
            if let utf16LE = needle.data(using: .utf16LittleEndian) {
                patterns.append(("utf16LE", utf16LE))
            }
            if let utf16BE = needle.data(using: .utf16BigEndian) {
                patterns.append(("utf16BE", utf16BE))
            }
            let rawUTF8 = Data(needle.utf8)
            for padLen in 0..<3 {
                let padded = Data(repeating: 0x41, count: padLen) + rawUTF8
                let b64 = padded.base64EncodedString()
                let dropLeadingChars = padLen == 0 ? 0 : 4
                let usableChars = ((padded.count) / 3) * 4 - dropLeadingChars
                if usableChars >= 8 {
                    let start = b64.index(b64.startIndex, offsetBy: dropLeadingChars)
                    let end = b64.index(start, offsetBy: usableChars)
                    patterns.append(("base64-align\(padLen)", Data(b64[start..<end].utf8)))
                }
            }
            return patterns
        }

        private static func queryIsEncrypted(at dbURL: URL, clipID: UUID) throws -> Int? {
            var db: OpaquePointer?
            guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
                if let db { sqlite3_close(db) }
                throw HistoryStoreError.openFailed
            }
            defer { sqlite3_close(db) }
            let sql = "SELECT isEncrypted FROM clips WHERE id = '\(clipID.uuidString)' LIMIT 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TestSQLiteFixtureError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW else {
                return nil
            }
            return Int(sqlite3_column_int(stmt, 0))
        }

        /// An empty support directory under `rootDir` with a store and an archive service on it.
        private static func makeImportTarget(
            in rootDir: URL
        ) throws -> (supportDir: URL, store: GRDBHistoryStore, service: ClipBookArchiveService) {
            let supportDir = rootDir.appendingPathComponent("Support", isDirectory: true)
            try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
            return (
                supportDir,
                GRDBHistoryStore(directory: supportDir, keyProvider: InMemoryDatabaseKeyProvider()),
                ClipBookArchiveService(supportDirectory: supportDir)
            )
        }

        private static func writeCustomArchive(
            at archiveURL: URL,
            items: [(id: UUID, kind: String, text: String?, assetPath: String?)],
            linkPreviews: [UUID: (imagePath: String?, faviconPath: String?)] = [:],
            setupFiles: (URL) throws -> Void
        ) throws {
            let fileManager = FileManager.default
            let imagesDir = archiveURL.appendingPathComponent("assets/images", isDirectory: true)
            let linkPreviewsDir = archiveURL.appendingPathComponent("assets/link-previews", isDirectory: true)
            try fileManager.createDirectory(at: imagesDir, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: linkPreviewsDir, withIntermediateDirectories: true)

            let manifest: [String: Any] = [
                "formatVersion": 1,
                "appName": "ClipBook",
                "exportedAt": "2026-10-30T12:00:00Z"
            ]
            let history: [[String: Any]] = items.map { entry in
                var dict: [String: Any] = [
                    "id": entry.id.uuidString,
                    "kind": entry.kind,
                    "filePaths": [String](),
                    "copiedAt": "2026-10-30T12:00:00Z",
                    "firstCopiedAt": "2026-10-30T12:00:00Z",
                    "byteSize": 16,
                    "isFavorite": false,
                    "tagIDs": [String](),
                    "tagNames": [String](),
                    "copyCount": 1
                ]
                if let text = entry.text {
                    dict["text"] = text
                }
                if let assetPath = entry.assetPath {
                    dict["assetPath"] = assetPath
                }
                if let preview = linkPreviews[entry.id] {
                    var details: [String: Any] = ["url": "https://example.com/page", "fetchedAt": "2026-10-30T12:00:00Z"]
                    details["imagePath"] = preview.imagePath
                    details["faviconPath"] = preview.faviconPath
                    dict["linkPreviewDetails"] = details
                }
                return dict
            }

            try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted])
                .write(to: archiveURL.appendingPathComponent("manifest.json"))
            try Data("[]".utf8)
                .write(to: archiveURL.appendingPathComponent("tags.json"))
            try JSONSerialization.data(withJSONObject: history, options: [.prettyPrinted])
                .write(to: archiveURL.appendingPathComponent("history.json"))

            try setupFiles(archiveURL)
        }
    }
}

extension SQLiteHistoryStoreAndArchiveTests {
    @Suite
    struct RevisionStoreTests {
        nonisolated private final class CountingKeyProvider: DatabaseKeyProvider, Sendable {
            let key: SymmetricKey
            private let calls = OSAllocatedUnfairLock(initialState: 0)

            init(key: SymmetricKey = SymmetricKey(size: .bits256)) {
                self.key = key
            }

            var callCount: Int { calls.withLock { $0 } }

            func loadOrCreateMasterKey(canCreateNewKey: Bool) throws -> SymmetricKey {
                calls.withLock { $0 += 1 }
                return key
            }
        }

        static let revisionClipColumns = [
            "modifiedAt", "revisionCount", "hasSensitiveRevisions",
            "lastAction", "lastTransformRawValue", "confidentialContentKey",
        ]

        static func withDatabase<T>(at dbURL: URL, _ body: (OpaquePointer) throws -> T) throws -> T {
            var db: OpaquePointer?
            guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let db else {
                if let db { sqlite3_close(db) }
                throw HistoryStoreError.openFailed
            }
            defer { sqlite3_close(db) }
            sqlite3_busy_timeout(db, 5_000)
            return try body(db)
        }

        static func exec(at dbURL: URL, _ sql: String) throws {
            try withDatabase(at: dbURL) { db in
                guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                    throw TestSQLiteFixtureError.stepFailed(String(cString: sqlite3_errmsg(db)))
                }
            }
        }

        static func queryText(at dbURL: URL, _ sql: String) throws -> String? {
            try withDatabase(at: dbURL) { db in
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
                    throw TestSQLiteFixtureError.prepareFailed(String(cString: sqlite3_errmsg(db)))
                }
                defer { sqlite3_finalize(statement) }
                guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else {
                    return nil
                }
                return String(cString: text)
            }
        }

        static func queryInt(at dbURL: URL, _ sql: String) throws -> Int? {
            try queryText(at: dbURL, sql).flatMap { Int($0) }
        }

        /// Turns a store of the current layout into one of version 5.
        static func downgradeToV5(at dbURL: URL) throws {
            var sql = """
                PRAGMA journal_mode = DELETE;
                DROP TABLE IF EXISTS clip_revisions;
                DROP TABLE IF EXISTS clip_revision_blobs;
                """
            for column in revisionClipColumns {
                sql += "\nALTER TABLE clips DROP COLUMN \(column);"
            }
            sql += "\nPRAGMA user_version = 5;"
            try exec(at: dbURL, sql)
        }

        static func blobHash(_ number: Int) -> String {
            let digits = String(number, radix: 16)
            return "p:" + String(repeating: "0", count: 64 - digits.count) + digits
        }

        static func seedBlob(at dbURL: URL, hash: String) throws {
            try exec(at: dbURL, """
                INSERT INTO clip_revision_blobs (hash, compression, isEncrypted, rawByteLength, bytes)
                VALUES ('\(hash)', 0, 0, 3, X'010203');
                """)
        }

        static func seedRevision(
            at dbURL: URL,
            clipID: UUID,
            sequence: Int,
            textHash: String? = nil,
            htmlHash: String? = nil,
            rtfHash: String? = nil,
            isSensitive: Bool = false,
            isEncrypted: Bool = false,
            title: String? = nil,
            preview: String? = nil
        ) throws {
            func literal(_ value: String?) -> String {
                value.map { "'\($0)'" } ?? "NULL"
            }
            try exec(at: dbURL, """
                INSERT INTO clip_revisions (
                    clipId, sequence, action, createdAt, kind, title, byteSize, preview,
                    isSensitive, isEncrypted, textHash, htmlHash, rtfHash
                ) VALUES (
                    '\(clipID.uuidString)', \(sequence), 'edit', 1700000000, 'text', \(literal(title)), 10,
                    \(literal(preview)), \(isSensitive ? 1 : 0), \(isEncrypted ? 1 : 0),
                    \(literal(textHash)), \(literal(htmlHash)), \(literal(rtfHash))
                );
                """)
        }

        static func count(at dbURL: URL, _ table: String, where clause: String = "1") throws -> Int {
            try #require(try queryInt(at: dbURL, "SELECT count(*) FROM \(table) WHERE \(clause);"))
        }

        static func fileListing(in directory: URL) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        }

        // MARK: Schema

        @Test
        func freshStoreIsCurrentVersionWithRevisionTablesAndIndexes() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                try store.upsert(ClipboardItem.fixture(text: "fresh"))
                let dbURL = TestSupport.historyDatabaseURL(in: directory)

                #expect(GRDBHistoryStore.currentSchemaVersion == 6)
                #expect(try Self.queryInt(at: dbURL, "PRAGMA user_version;") == 6)
                #expect(try Self.count(at: dbURL, "sqlite_master", where: "type = 'table' AND name IN ('clip_revisions', 'clip_revision_blobs')") == 2)
                for index in [
                    "idx_clip_revisions_expiresAt", "idx_clip_revisions_sensitive",
                    "idx_clip_revisions_textHash", "idx_clip_revisions_htmlHash", "idx_clip_revisions_rtfHash",
                ] {
                    #expect(try Self.count(at: dbURL, "sqlite_master", where: "type = 'index' AND name = '\(index)'") == 1, "\(index)")
                }
                for column in Self.revisionClipColumns {
                    #expect(try Self.count(at: dbURL, "pragma_table_info('clips')", where: "name = '\(column)'") == 1, "\(column)")
                }
                #expect(try store.fetchAll().first?.modifiedAt == nil)
                #expect(try store.fetchAll().first?.revisionCount == nil)
            }
        }

        /// The columns of the table, in order, with their types, null constraints and defaults.
        static func columnDefinitions(at dbURL: URL, table: String) throws -> String? {
            try queryText(at: dbURL, """
                SELECT group_concat(definition, '|') FROM (
                    SELECT cid || ':' || name || ':' || type || ':' || "notnull" || ':' || ifnull(dflt_value, '~') || ':' || pk
                        AS definition
                    FROM pragma_table_info('\(table)') ORDER BY cid
                );
                """)
        }

        /// The statements that created the revision tables and every index, by name.
        static func revisionObjectStatements(at dbURL: URL) throws -> String? {
            try queryText(at: dbURL, """
                SELECT group_concat(statement, '|') FROM (
                    SELECT name || '=' || ifnull(sql, '') AS statement FROM sqlite_master
                    WHERE (type = 'table' AND name IN ('clip_revisions', 'clip_revision_blobs')) OR type = 'index'
                    ORDER BY name
                );
                """)
        }

        @Test
        func aFreshStoreAndAnInPlaceUpgradeFromV5DefineTheRevisionSchemaAlike() throws {
            try TestSupport.withTemporaryDirectory { root in
                let masterKey = SymmetricKey(size: .bits256)
                var definitions: [(clips: String?, revisions: String?, blobs: String?, statements: String?)] = []
                for name in ["Fresh", "Upgraded"] {
                    let directory = root.appendingPathComponent(name, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let dbURL = TestSupport.historyDatabaseURL(in: directory)
                    let seed = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                    try seed.upsert(ClipboardItem.fixture(text: "schema parity"))
                    seed.close()
                    if name == "Upgraded" {
                        try Self.downgradeToV5(at: dbURL)
                        let upgraded = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                        #expect(upgraded.lockState == .unlocked)
                        upgraded.close()
                    }
                    #expect(try Self.queryInt(at: dbURL, "PRAGMA user_version;") == 6)
                    definitions.append((
                        try Self.columnDefinitions(at: dbURL, table: "clips"),
                        try Self.columnDefinitions(at: dbURL, table: "clip_revisions"),
                        try Self.columnDefinitions(at: dbURL, table: "clip_revision_blobs"),
                        try Self.revisionObjectStatements(at: dbURL)
                    ))
                }
                let fresh = definitions[0]
                let upgraded = definitions[1]
                #expect(fresh.clips != nil)
                #expect(fresh.clips == upgraded.clips)
                #expect(fresh.revisions != nil)
                #expect(fresh.revisions == upgraded.revisions)
                #expect(fresh.blobs != nil)
                #expect(fresh.blobs == upgraded.blobs)
                #expect(fresh.statements != nil)
                #expect(fresh.statements == upgraded.statements)
            }
        }

        @Test
        func inPlaceUpgradeFromV5KeepsDataAndGivesSensitiveRowsAConfidentialKey() throws {
            try TestSupport.withTemporaryDirectory { directory in
                let masterKey = SymmetricKey(size: .bits256)
                let keys = ClipBookDerivedKeys(masterKey: masterKey)
                let plainID = UUID()
                let secretID = UUID()
                let secretText = ["sk", "-proj-", "UPGRADE_CANARY_", "1234567890abcdef"].joined()
                let dbURL = TestSupport.historyDatabaseURL(in: directory)

                do {
                    let seed = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                    try seed.upsert(ClipboardItem.fixture(id: plainID, text: "plain upgrade body", copiedAt: Date(timeIntervalSince1970: 1_700_000_100)))
                    try seed.upsert(ClipboardItem.fixture(
                        id: secretID, text: secretText, copiedAt: Date(timeIntervalSince1970: 1_700_000_200), sensitivity: .sensitive
                    ))
                    seed.close()
                }
                let seededKeyHex = try #require(try Self.queryText(
                    at: dbURL, "SELECT hex(confidentialContentKey) FROM clips WHERE id = '\(secretID.uuidString)';"
                ))
                #expect(seededKeyHex.count == 64)
                #expect(try Self.queryInt(at: dbURL, "SELECT confidentialContentKey IS NULL FROM clips WHERE id = '\(plainID.uuidString)';") == 1)

                try Self.downgradeToV5(at: dbURL)
                #expect(try Self.queryInt(at: dbURL, "PRAGMA user_version;") == 5)
                #expect(try Self.count(at: dbURL, "pragma_table_info('clips')", where: "name = 'confidentialContentKey'") == 0)
                #expect(try Self.count(at: dbURL, "sqlite_master", where: "name LIKE 'clip_revision%'") == 0)

                for _ in 0..<2 {
                    let store = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                    defer { store.close() }
                    #expect(store.lockState == .unlocked)
                    let items = try store.fetchAll()
                    #expect(items.map(\.id) == [secretID, plainID])
                    let texts = try items.map { try store.loadingContent(of: $0, scope: .body).text }
                    #expect(texts == [secretText, "plain upgrade body"])
                    #expect(items.allSatisfy { $0.revisionCount == nil && $0.modifiedAt == nil })

                    #expect(try Self.queryInt(at: dbURL, "PRAGMA user_version;") == 6)
                    #expect(try Self.count(at: dbURL, "sqlite_master", where: "name IN ('clip_revisions', 'clip_revision_blobs')") == 2)
                    #expect(
                        try Self.queryText(at: dbURL, "SELECT hex(confidentialContentKey) FROM clips WHERE id = '\(secretID.uuidString)';")
                            == seededKeyHex
                    )
                    #expect(try Self.queryInt(at: dbURL, "SELECT confidentialContentKey IS NULL FROM clips WHERE id = '\(plainID.uuidString)';") == 1)
                }
                _ = keys
            }
        }

        @Test
        func upgradeFromV5BacksFillSensitiveRowWithHTMLAndRTFFromItsFullBody() throws {
            try TestSupport.withTemporaryDirectory { directory in
                let masterKey = SymmetricKey(size: .bits256)
                let keys = ClipBookDerivedKeys(masterKey: masterKey)
                let clipID = UUID()
                let text = ["sk", "-proj-", "FORMATTED_CANARY_", "abcdef1234567890"].joined()
                let html = "<p><b>\(text)</b></p>"
                let rtf = Data("{\\rtf1\\ansi \(text)}".utf8)
                let dbURL = TestSupport.historyDatabaseURL(in: directory)

                do {
                    let seed = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                    try seed.upsert(ClipboardItem.fixture(
                        id: clipID, kind: .richText, text: text, rtfData: rtf, html: html, sensitivity: .sensitive
                    ))
                    seed.close()
                }
                let expected = HistoryCrypto.confidentialContentKey(
                    kind: .richText, text: text, html: html, rtfData: rtf, keys: keys
                )
                let expectedHex = expected.map { String(format: "%02X", $0) }.joined()
                #expect(try Self.queryText(at: dbURL, "SELECT hex(confidentialContentKey) FROM clips WHERE id = '\(clipID.uuidString)';") == expectedHex)

                try Self.downgradeToV5(at: dbURL)

                let store = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                defer { store.close() }
                #expect(store.lockState == .unlocked)
                let storedHex = try Self.queryText(at: dbURL, "SELECT hex(confidentialContentKey) FROM clips WHERE id = '\(clipID.uuidString)';")
                #expect(storedHex != nil, "The backfill left the key NULL for a sensitive row with HTML and RTF")
                #expect(storedHex == expectedHex)
            }
        }

        // MARK: Crash promotion and fail-closed probe

        @Test
        func migratingFilePromotionHandlesCompletedV5AndV6Databases() throws {
            for startsAtV5 in [true, false] {
                try TestSupport.withTemporaryDirectory { root in
                    let seedDirectory = root.appendingPathComponent("Seed", isDirectory: true)
                    let directory = root.appendingPathComponent("Live", isDirectory: true)
                    try FileManager.default.createDirectory(at: seedDirectory, withIntermediateDirectories: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let masterKey = SymmetricKey(size: .bits256)
                    let clipID = UUID()
                    let secretID = UUID()
                    let seed = GRDBHistoryStore(directory: seedDirectory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                    try seed.upsert(ClipboardItem.fixture(id: clipID, text: "promoted body"))
                    try seed.upsert(ClipboardItem.fixture(id: secretID, text: "promoted secret", sensitivity: .sensitive))
                    seed.close()

                    let seedURL = TestSupport.historyDatabaseURL(in: seedDirectory)
                    try Self.exec(at: seedURL, "PRAGMA journal_mode = DELETE;")
                    if startsAtV5 {
                        try Self.downgradeToV5(at: seedURL)
                    }
                    let migratingURL = directory.appendingPathComponent("History.v5.migrating.sqlite")
                    let liveURL = TestSupport.historyDatabaseURL(in: directory)
                    try FileManager.default.copyItem(at: seedURL, to: migratingURL)
                    #expect(try Self.queryInt(at: migratingURL, "PRAGMA user_version;") == (startsAtV5 ? 5 : 6))

                    let store = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                    defer { store.close() }
                    #expect(store.lockState == .unlocked)
                    #expect(FileManager.default.fileExists(atPath: liveURL.path))
                    #expect(!FileManager.default.fileExists(atPath: migratingURL.path))
                    #expect(Set(try store.fetchAll().map(\.id)) == [clipID, secretID])
                    #expect(try Self.queryInt(at: liveURL, "PRAGMA user_version;") == 6)
                    #expect(try Self.count(at: liveURL, "sqlite_master", where: "name IN ('clip_revisions', 'clip_revision_blobs')") == 2)
                    #expect(try Self.count(at: liveURL, "clips", where: "confidentialContentKey IS NOT NULL") == 1)
                }
            }
        }

        @Test
        func versionSevenStoreFailsClosedWithoutTouchingFilesOrKeys() throws {
            try TestSupport.withTemporaryDirectory { directory in
                let masterKey = SymmetricKey(size: .bits256)
                let seed = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                try seed.upsert(ClipboardItem.fixture(text: "future store"))
                seed.close()

                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                try Self.exec(at: dbURL, "PRAGMA journal_mode = DELETE; PRAGMA user_version = 7;")
                let bytesBefore = try Data(contentsOf: dbURL)
                let listingBefore = try Self.fileListing(in: directory)

                let provider = CountingKeyProvider(key: masterKey)
                let store = GRDBHistoryStore(directory: directory, keyProvider: provider)
                defer { store.close() }
                #expect(!store.isOpen)
                do {
                    _ = try store.fetchAll()
                    Issue.record("A version 7 store must not open")
                } catch HistoryStoreError.migrationFailed(let message) {
                    #expect(message.contains("7"))
                }
                #expect(provider.callCount == 0)
                #expect(try Data(contentsOf: dbURL) == bytesBefore)
                #expect(try Self.fileListing(in: directory) == listingBefore)
                #expect(try Self.queryInt(at: dbURL, "PRAGMA user_version;") == 7)
            }
        }

        // MARK: Query plans

        @Test
        func listAndSearchQueriesNeverTouchRevisionTablesWhileRevisionReadsUseTheSequenceIndex() throws {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                try store.upsert(ClipboardItem.fixture(text: "plan"))

                let fetchAllPlan = try store.explainQueryPlanForTesting(
                    "\(GRDBHistoryStore.clipBatchSelectClause) \(GRDBHistoryStore.activeItemsWhereAndOrderSQL)"
                ).joined(separator: "\n")
                #expect(fetchAllPlan.contains("idx_clips_active_copiedAt"), "\(fetchAllPlan)")
                #expect(!fetchAllPlan.contains("TEMP B-TREE"), "\(fetchAllPlan)")
                let searchPlan = try store.explainQueryPlanForTesting("""
                    SELECT c.id, c.kind, c.isEncrypted, c.sourceAppName, c.title, c.filePathsData, c.linkPreviewData,
                           cc.text, cc.qrCodeText
                    FROM clips c
                    LEFT JOIN clip_contents cc ON cc.clipId = c.id
                    WHERE c.id IN ('\(UUID().uuidString)', '\(UUID().uuidString)') AND c.deletedAt IS NULL
                    """).joined(separator: "\n")
                for plan in [fetchAllPlan, searchPlan] {
                    #expect(!plan.contains("clip_revisions"))
                    #expect(!plan.contains("clip_revision_blobs"))
                    #expect(plan.contains("clips"))
                }

                let revisionPlan = try store.explainQueryPlanForTesting("""
                    SELECT sequence, action, transformRawValue, createdAt, kind, title, byteSize, preview,
                           isSensitive, sensitivity, isEncrypted, expiresAt, confidentialContentKey
                    FROM clip_revisions
                    WHERE clipId = '\(UUID().uuidString)'
                    ORDER BY sequence DESC
                    """).joined(separator: "\n")
                #expect(revisionPlan.contains("sqlite_autoindex_clip_revisions_1"))
                #expect(!revisionPlan.contains("TEMP B-TREE"))
            }
        }

        // MARK: Column preservation

        @Test
        func revisionColumnsSurviveUpsertSaveAndReconcileAndSetSensitivity() throws {
            try TestSupport.withTemporaryDirectory { directory in
                let masterKey = SymmetricKey(size: .bits256)
                let keys = ClipBookDerivedKeys(masterKey: masterKey)
                let store = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                defer { store.close() }
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = ClipboardItem.fixture(text: "keep my columns")
                let untouched = ClipboardItem.fixture(text: "no key yet")
                try store.upsert(item)
                try store.upsert(untouched)

                let seededKey = "AABBCCDDEEFF00112233445566778899AABBCCDDEEFF00112233445566778899"
                try Self.exec(at: dbURL, """
                    UPDATE clips SET modifiedAt = 1700000500, revisionCount = 2, hasSensitiveRevisions = 1,
                        lastAction = 'transform', lastTransformRawValue = 'upperCase',
                        confidentialContentKey = X'\(seededKey)'
                    WHERE id = '\(item.id.uuidString)';
                    """)

                func assertSeeded(_ step: String) throws {
                    let id = item.id.uuidString
                    #expect(try Self.queryInt(at: dbURL, "SELECT CAST(modifiedAt AS INTEGER) FROM clips WHERE id = '\(id)';") == 1_700_000_500, "\(step)")
                    #expect(try Self.queryInt(at: dbURL, "SELECT revisionCount FROM clips WHERE id = '\(id)';") == 2, "\(step)")
                    #expect(try Self.queryInt(at: dbURL, "SELECT hasSensitiveRevisions FROM clips WHERE id = '\(id)';") == 1, "\(step)")
                    #expect(try Self.queryText(at: dbURL, "SELECT lastAction FROM clips WHERE id = '\(id)';") == "transform", "\(step)")
                    #expect(try Self.queryText(at: dbURL, "SELECT lastTransformRawValue FROM clips WHERE id = '\(id)';") == "upperCase", "\(step)")
                }
                func keyHex(_ id: UUID) throws -> String? {
                    try Self.queryText(at: dbURL, "SELECT hex(confidentialContentKey) FROM clips WHERE id = '\(id.uuidString)';")
                }

                var retitled = item
                retitled.title = "Retitled once"
                try store.upsert(retitled)
                try assertSeeded("upsert")

                #expect(try keyHex(item.id) == seededKey)
                let header = try #require(try store.fetchAll().first { $0.id == item.id })
                #expect(header.revisionCount == 2)
                #expect(header.hasSensitiveRevisions == true)
                #expect(header.modifiedAt == Date(timeIntervalSince1970: 1_700_000_500))

                retitled.title = "Retitled twice"
                let reconciled = try store.saveAndReconcileItem(retitled, convertingExternalAssets: false)
                try assertSeeded("saveAndReconcileItem")

                #expect(try keyHex(item.id) == seededKey)
                #expect(reconciled.revisionCount == 2)
                #expect(reconciled.hasSensitiveRevisions == true)
                #expect(reconciled.modifiedAt == Date(timeIntervalSince1970: 1_700_000_500))

                let marked = try #require(try store.setSensitivity(.sensitive, for: item.id))
                try assertSeeded("setSensitivity(.sensitive)")
                #expect(marked.revisionCount == 2)
                let expectedKey = HistoryCrypto.confidentialContentKey(kind: .text, text: "keep my columns", html: nil, rtfData: nil, keys: keys)
                #expect(expectedKey.count == 32)
                #expect(try keyHex(item.id) == expectedKey.map { String(format: "%02X", $0) }.joined())
                _ = try store.setSensitivity(.notSensitive, for: item.id)
                try assertSeeded("setSensitivity(.notSensitive)")
                #expect(try Self.queryInt(at: dbURL, "SELECT confidentialContentKey IS NULL FROM clips WHERE id = '\(item.id.uuidString)';") == 1)

                // A row with no key gets one when it becomes sensitive.
                #expect(try Self.queryInt(at: dbURL, "SELECT confidentialContentKey IS NULL FROM clips WHERE id = '\(untouched.id.uuidString)';") == 1)
                _ = try store.setSensitivity(.sensitive, for: untouched.id)
                #expect(try Self.queryInt(at: dbURL, "SELECT length(confidentialContentKey) FROM clips WHERE id = '\(untouched.id.uuidString)';") == 32)
            }
        }

        @Test
        func capturingTrashedContentKeepsItsRevisionsBlobsAndHeaderColumns() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let trashed = ClipboardItem.fixture(text: "revive me")
                let other = ClipboardItem.fixture(text: "another clip")
                try store.upsert(trashed)
                try store.upsert(other)
                try store.moveToTrash(ids: [trashed.id], at: Date(timeIntervalSince1970: 1_700_000_300))

                let revivedHash = Self.blobHash(1)
                let sharedHash = Self.blobHash(2)
                try Self.seedBlob(at: dbURL, hash: revivedHash)
                try Self.seedBlob(at: dbURL, hash: sharedHash)
                try Self.seedRevision(at: dbURL, clipID: trashed.id, sequence: 0, textHash: revivedHash)
                try Self.seedRevision(at: dbURL, clipID: trashed.id, sequence: 1, textHash: sharedHash)
                try Self.seedRevision(at: dbURL, clipID: other.id, sequence: 0, textHash: sharedHash)
                try Self.exec(at: dbURL, """
                    UPDATE clips SET modifiedAt = 1700000500, revisionCount = 2, hasSensitiveRevisions = 1,
                        lastAction = 'edit', lastTransformRawValue = 'x', confidentialContentKey = X'AA'
                    WHERE id = '\(trashed.id.uuidString)';
                    """)

                let revived = try store.capture(ClipboardItem.fixture(text: "revive me"), updatesCopySequence: false)
                #expect(revived.id == trashed.id)
                #expect(revived.deletedAt == nil)
                #expect(revived.modifiedAt == Date(timeIntervalSince1970: 1_700_000_500))
                #expect(revived.revisionCount == 2)
                #expect(revived.hasSensitiveRevisions == true)

                let id = trashed.id.uuidString
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "clipId = '\(id)'") == 2)
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "clipId = '\(other.id.uuidString)'") == 1)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash = '\(revivedHash)'") == 1)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash = '\(sharedHash)'") == 1)
                #expect(try Self.count(at: dbURL, "clips", where: "id = '\(id)' AND modifiedAt = 1700000500 AND revisionCount = 2 AND hasSensitiveRevisions = 1 AND lastAction = 'edit' AND lastTransformRawValue = 'x' AND confidentialContentKey = X'AA'") == 1)
            }
        }

        @Test
        func capturingTrashedContentThatBecomesSensitiveSealsTheRevisionsItKeeps() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let trashed = ClipboardItem.fixture(text: "revive me original")
                try store.upsert(trashed)
                try Self.mutate(store, trashed.id) { $0.text = "revive me sealed" }
                try store.moveToTrash(ids: [trashed.id], at: Date(timeIntervalSince1970: 1_700_000_300))
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "clipId = '\(trashed.id.uuidString)' AND isEncrypted = 0") == 1)

                var sensitiveCopy = ClipboardItem.fixture(text: "revive me sealed")
                sensitiveCopy.sensitivity = .sensitive
                let revived = try store.capture(sensitiveCopy, updatesCopySequence: false)

                #expect(revived.id == trashed.id)
                #expect(revived.deletedAt == nil)
                #expect(revived.revisionCount == 1)
                #expect(revived.hasSensitiveRevisions == true)
                let id = trashed.id.uuidString
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "clipId = '\(id)' AND isEncrypted = 1 AND isSensitive = 1") == 1)
                #expect(try Self.count(at: dbURL, "clips", where: "id = '\(id)' AND length(confidentialContentKey) = 32") == 1)
            }
        }

        // MARK: Blob garbage collection

        @Test
        func deletingClipsCollectsOnlyBlobsNoRevisionStillReferences() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let first = ClipboardItem.fixture(text: "gc first")
                let second = ClipboardItem.fixture(text: "gc second")
                try store.upsert(first)
                try store.upsert(second)
                let (onlyFirst, shared, onlySecond, orphan) = (Self.blobHash(10), Self.blobHash(11), Self.blobHash(12), Self.blobHash(13))
                for hash in [onlyFirst, shared, onlySecond, orphan] {
                    try Self.seedBlob(at: dbURL, hash: hash)
                }
                try Self.seedRevision(at: dbURL, clipID: first.id, sequence: 0, textHash: shared)
                try Self.seedRevision(at: dbURL, clipID: first.id, sequence: 1, htmlHash: onlyFirst, rtfHash: shared)
                try Self.seedRevision(at: dbURL, clipID: second.id, sequence: 0, textHash: shared)
                try Self.seedRevision(at: dbURL, clipID: second.id, sequence: 1, textHash: onlySecond)

                func blobs() throws -> Set<String> {
                    var result: Set<String> = []
                    for number in 10...13 {
                        let hash = Self.blobHash(number)
                        if try Self.count(at: dbURL, "clip_revision_blobs", where: "hash = '\(hash)'") == 1 {
                            result.insert(hash)
                        }
                    }
                    return result
                }

                try store.delete(first.id)
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "clipId = '\(first.id.uuidString)'") == 0)
                // Only the deleted clip's own blobs are candidates, so the orphan stays for the open-time sweep.
                #expect(try blobs() == [shared, onlySecond, orphan])

                try store.delete(ids: [second.id])
                #expect(try blobs() == [orphan])

                try store.clear()
                #expect(try Self.count(at: dbURL, "clip_revision_blobs") == 0)
                #expect(try Self.count(at: dbURL, "clip_revisions") == 0)
            }
        }

        @Test
        func clearKeepingFavoritesCollectsEveryUnreferencedBlobAndKeepsKeptRevisions() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let favorite = ClipboardItem.fixture(text: "kept favorite", isFavorite: true)
                let plain = ClipboardItem.fixture(text: "plain loser")
                try store.upsert(favorite)
                try store.upsert(plain)
                let (kept, lost, orphan) = (Self.blobHash(20), Self.blobHash(21), Self.blobHash(22))
                for hash in [kept, lost, orphan] {
                    try Self.seedBlob(at: dbURL, hash: hash)
                }
                try Self.seedRevision(at: dbURL, clipID: favorite.id, sequence: 0, textHash: kept)
                try Self.seedRevision(at: dbURL, clipID: plain.id, sequence: 0, textHash: lost)

                try store.clear(keepingFavoritesAndTaggedItems: true)
                #expect(try store.fetchAll().map(\.id) == [favorite.id])
                #expect(try Self.count(at: dbURL, "clip_revisions") == 1)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash = '\(kept)'") == 1)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash IN ('\(lost)', '\(orphan)')") == 0)
            }
        }

        @Test
        func openingTheStoreSweepsOrphanBlobsAndRecomputesRevisionHeaders() throws {
            try TestSupport.withTemporaryDirectory { directory in
                let masterKey = SymmetricKey(size: .bits256)
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let mixed = ClipboardItem.fixture(text: "mixed revisions")
                let sealedOnly = ClipboardItem.fixture(text: "sealed revision")
                let clean = ClipboardItem.fixture(text: "clean revisions")
                let none = ClipboardItem.fixture(text: "no revisions")
                do {
                    let seed = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                    for item in [mixed, sealedOnly, clean, none] {
                        try seed.upsert(item)
                    }
                    seed.close()
                }
                let referenced = Self.blobHash(30)
                let orphan = Self.blobHash(31)
                try Self.seedBlob(at: dbURL, hash: referenced)
                try Self.seedBlob(at: dbURL, hash: orphan)
                try Self.seedRevision(at: dbURL, clipID: mixed.id, sequence: 0, textHash: referenced)
                try Self.seedRevision(at: dbURL, clipID: mixed.id, sequence: 1, isSensitive: true)
                try Self.seedRevision(at: dbURL, clipID: sealedOnly.id, sequence: 0, isEncrypted: true)
                try Self.seedRevision(at: dbURL, clipID: clean.id, sequence: 0)
                try Self.seedRevision(at: dbURL, clipID: clean.id, sequence: 1)
                try Self.seedRevision(at: dbURL, clipID: clean.id, sequence: 2)
                try Self.exec(at: dbURL, """
                    UPDATE clips SET revisionCount = 9, hasSensitiveRevisions = 0 WHERE id = '\(mixed.id.uuidString)';
                    UPDATE clips SET revisionCount = 1, hasSensitiveRevisions = 0 WHERE id = '\(sealedOnly.id.uuidString)';
                    UPDATE clips SET revisionCount = 3, hasSensitiveRevisions = 1 WHERE id = '\(clean.id.uuidString)';
                    UPDATE clips SET revisionCount = 4, hasSensitiveRevisions = 1 WHERE id = '\(none.id.uuidString)';
                    """)

                let store = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                defer { store.close() }
                #expect(store.lockState == .unlocked)

                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash = '\(referenced)'") == 1)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash = '\(orphan)'") == 0)

                func header(_ item: ClipboardItem) throws -> (Int?, Bool?) {
                    let loaded = try #require(try store.fetchAll().first { $0.id == item.id })
                    return (loaded.revisionCount, loaded.hasSensitiveRevisions)
                }
                #expect(try header(mixed) == (2, true))
                #expect(try header(sealedOnly) == (1, true))
                #expect(try header(clean) == (3, nil))
                #expect(try header(none) == (nil, nil))
                #expect(try Self.queryInt(at: dbURL, "SELECT revisionCount FROM clips WHERE id = '\(none.id.uuidString)';") == 0)
                #expect(try Self.queryInt(at: dbURL, "SELECT hasSensitiveRevisions FROM clips WHERE id = '\(clean.id.uuidString)';") == 0)
            }
        }

        // MARK: Capture matching and revision reads

        @Test
        func captureMatchesActiveThenKeptThenFavoriteThenNewestDuplicate() throws {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                let tag = try store.createTag(name: "Keep", color: "#3B85ED")
                let older = Date(timeIntervalSince1970: 1_700_000_000)
                let newer = Date(timeIntervalSince1970: 1_700_000_900)

                // A favorite beats a newer plain duplicate.
                let favorite = ClipboardItem.fixture(text: "dup favorite", copiedAt: older, isFavorite: true)
                let newerPlain = ClipboardItem.fixture(text: "dup favorite", copiedAt: newer)
                try store.upsert(favorite)
                try store.upsert(newerPlain)
                #expect(try store.capture(ClipboardItem.fixture(text: "dup favorite"), updatesCopySequence: false).id == favorite.id)

                // A tagged item beats a newer plain duplicate.
                let tagged = ClipboardItem.fixture(text: "dup tagged", copiedAt: older, tags: [tag.id])
                let plain = ClipboardItem.fixture(text: "dup tagged", copiedAt: newer)
                try store.upsert(tagged)
                try store.upsert(plain)
                #expect(try store.capture(ClipboardItem.fixture(text: "dup tagged"), updatesCopySequence: false).id == tagged.id)

                // A favorite beats a tagged duplicate.
                let taggedOnly = ClipboardItem.fixture(text: "dup both", copiedAt: newer, tags: [tag.id])
                let favoriteOnly = ClipboardItem.fixture(text: "dup both", copiedAt: older, isFavorite: true)
                try store.upsert(taggedOnly)
                try store.upsert(favoriteOnly)
                #expect(try store.capture(ClipboardItem.fixture(text: "dup both"), updatesCopySequence: false).id == favoriteOnly.id)

                // An active duplicate beats a trashed kept one.
                let trashedFavorite = ClipboardItem.fixture(text: "dup trashed", copiedAt: newer, isFavorite: true)
                let activePlain = ClipboardItem.fixture(text: "dup trashed", copiedAt: older)
                try store.upsert(trashedFavorite)
                try store.upsert(activePlain)
                try store.moveToTrash(ids: [trashedFavorite.id], at: Date(timeIntervalSince1970: 1_700_001_000))
                #expect(try store.capture(ClipboardItem.fixture(text: "dup trashed"), updatesCopySequence: false).id == activePlain.id)

                // Equal rank falls back to the newest copy.
                let oldPlain = ClipboardItem.fixture(text: "dup plain", copiedAt: older)
                let newPlain = ClipboardItem.fixture(text: "dup plain", copiedAt: newer)
                try store.upsert(oldPlain)
                try store.upsert(newPlain)
                #expect(try store.capture(ClipboardItem.fixture(text: "dup plain"), updatesCopySequence: false).id == newPlain.id)
            }
        }

        @Test
        func fetchRevisionsOrdersLatestFirstAndMasksSealedRows() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = ClipboardItem.fixture(text: "revisions")
                try store.upsert(item)
                try Self.seedRevision(at: dbURL, clipID: item.id, sequence: 0, title: "Plain title", preview: "Plain preview")
                try Self.seedRevision(at: dbURL, clipID: item.id, sequence: 1, isEncrypted: true, title: "sealed title junk", preview: "sealed preview junk")
                try Self.seedRevision(at: dbURL, clipID: item.id, sequence: 2, isSensitive: true, title: "flagged title", preview: "flagged preview")

                let revisions = try store.fetchRevisions(for: item.id)
                #expect(revisions.map(\.sequence) == [2, 1, 0])

                let sealed = try #require(revisions.first { $0.sequence == 1 })
                #expect(sealed.isSensitive)
                #expect(sealed.title == nil)
                #expect(sealed.preview == nil)

                let flagged = try #require(revisions.first { $0.sequence == 2 })
                #expect(flagged.isSensitive)
                #expect(flagged.title == nil)
                #expect(flagged.preview == nil)

                let original = try #require(revisions.first { $0.sequence == 0 })
                #expect(original.isOriginal)
                #expect(!original.isSensitive)
                #expect(original.title == "Plain title")
                #expect(original.preview == "Plain preview")

                #expect(try store.fetchRevisions(for: UUID()).isEmpty)
            }
        }

        @Test
        func fetchActiveItemHeaderReturnsHeadersOfActiveItemsOnly() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let active = ClipboardItem.fixture(text: "active header")
                let trashed = ClipboardItem.fixture(text: "trashed header")
                try store.upsert(active)
                try store.upsert(trashed)
                try store.moveToTrash(ids: [trashed.id], at: Date(timeIntervalSince1970: 1_700_000_300))
                try Self.exec(at: dbURL, "UPDATE clips SET revisionCount = 3 WHERE id = '\(active.id.uuidString)';")

                let header = try #require(try store.fetchActiveItemHeader(id: active.id))
                #expect(header.id == active.id)
                #expect(header.revisionCount == 3)
                #expect(!header.isContentLoaded)
                #expect(try store.fetchActiveItemHeader(id: trashed.id) == nil)
                #expect(try store.fetchActiveItemHeader(id: UUID()) == nil)
            }
        }

        // MARK: Tracked mutation and revert

        static let tick = Date(timeIntervalSince1970: 1_700_000_900)

        @discardableResult
        static func mutate(
            _ store: GRDBHistoryStore,
            _ id: UUID,
            action: ClipboardModificationAction = .edit,
            limit: RevisionHistoryLimit = .unlimited,
            _ change: (inout ClipboardItem) -> Void
        ) throws -> ClipMutationOutcome {
            try #require(try store.applyTrackedMutation(
                to: id,
                action: action,
                transformRawValue: nil,
                limit: limit,
                modifiedAt: tick,
                convertingExternalAssets: false,
                marksConfidentialContent: false,
                mutating: change
            ))
        }

        static func revisionSequences(at dbURL: URL, _ id: UUID) throws -> [Int] {
            let text = try queryText(
                at: dbURL,
                "SELECT group_concat(sequence) FROM (SELECT sequence FROM clip_revisions WHERE clipId = '\(id.uuidString)' ORDER BY sequence);"
            )
            return (text ?? "").split(separator: ",").compactMap { Int($0) }
        }

        @Test
        func redactedSecretRevisionIsSealedAndLeavesNoCanaryInTheDatabaseFiles() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let textCanary = ["sk", "-proj-", "REVCANARY_TEXT_", "0123456789abcdef"].joined()
                let titleCanary = ["TITLE", "_REVCANARY_", "9876543210zyxwvu"].joined()
                let htmlCanary = ["https://leak.example/", "REVCANARY_HREF_", "5566778899aabbcc"].joined()
                let item = ClipboardItem.fixture(
                    kind: .richText,
                    title: titleCanary,
                    text: "token \(textCanary)",
                    html: "<a href=\"\(htmlCanary)\">link</a>"
                )
                try store.upsert(item)

                try Self.mutate(store, item.id) {
                    $0.title = nil
                    $0.text = "REDACTED"
                    $0.setFormatting(html: nil, rtfData: nil)
                }

                #expect(try Self.count(at: dbURL, "clip_revisions", where: "sequence = 0 AND isEncrypted = 1 AND isSensitive = 1 AND integrity IS NOT NULL") == 1)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash LIKE 'e:%' AND isEncrypted = 1") >= 2)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash NOT LIKE 'e:%'") == 0)

                try TestSupport.expectNoPlaintext([textCanary, titleCanary, htmlCanary], inDatabaseAt: directory)

                let bundle = try #require(try store.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                let original = try #require(bundle.revisions.first)
                #expect(original.summary.isSensitive)
                #expect(original.text == "token \(textCanary)")
                #expect(original.html == "<a href=\"\(htmlCanary)\">link</a>")
                #expect(original.summary.title == titleCanary)
            }
        }

        @Test
        func tamperedSealedRevisionRowsAreLeftOutOfExportsAndRefusedByRevert() throws {
            func seeded(_ store: GRDBHistoryStore, _ text: String) throws -> UUID {
                let item = ClipboardItem.fixture(text: text, sensitivity: .sensitive)
                try store.upsert(item)
                try Self.mutate(store, item.id) { $0.text = "after \(text)" }
                return item.id
            }
            let bodyA = ["sk", "-proj-", "TAMPER_A_", "0123456789abcdef"].joined()
            let bodyB = ["sk", "-proj-", "TAMPER_B_", "fedcba9876543210"].joined()

            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let id = try seeded(store, bodyA)
                #expect(try store.fetchExportableItemBundle(id: id, includesRevisions: true)?.revisions.count == 1)

                // (a) an oversized hash is refused without trapping.
                try Self.exec(at: dbURL, "UPDATE clip_revisions SET textHash = '\(String(repeating: "a", count: 300))' WHERE clipId = '\(id.uuidString)';")
                // An export leaves out a revision that cannot be read, and still loads the item.
                let damaged = try #require(try store.fetchExportableItemBundle(id: id, includesRevisions: true))
                #expect(damaged.revisions.isEmpty)
                #expect(damaged.item.id == id)
                #expect(throws: HistoryStoreError.authenticationFailed) {
                    _ = try store.revert(clipID: id, toSequence: 0, convertingExternalAssets: false)
                }
            }

            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let id = try seeded(store, bodyA)
                // (b) a sealed row cannot be turned into a plain one.
                try Self.exec(at: dbURL, "UPDATE clip_revisions SET isSensitive = 0 WHERE clipId = '\(id.uuidString)';")
                let downgraded = try #require(try store.fetchExportableItemBundle(id: id, includesRevisions: true))
                #expect(downgraded.revisions.isEmpty)
                #expect(throws: HistoryStoreError.authenticationFailed) {
                    _ = try store.revert(clipID: id, toSequence: 0, convertingExternalAssets: false)
                }
            }

            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let idA = try seeded(store, bodyA)
                let idB = try seeded(store, bodyB)
                // (c) a blob name moved from one clip to another does not verify.
                try Self.exec(at: dbURL, """
                    UPDATE clip_revisions SET textHash = (SELECT textHash FROM clip_revisions WHERE clipId = '\(idA.uuidString)')
                    WHERE clipId = '\(idB.uuidString)';
                    """)
                #expect(throws: HistoryStoreError.authenticationFailed) {
                    _ = try store.revert(clipID: idB, toSequence: 0, convertingExternalAssets: false)
                }
                #expect(try store.revert(clipID: idA, toSequence: 0, convertingExternalAssets: false) != nil)
            }

            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let id = try seeded(store, bodyA)
                // (c) the sensitivity of a sealed row is bound to it.
                try Self.exec(at: dbURL, "UPDATE clip_revisions SET sensitivity = 'notSensitive' WHERE clipId = '\(id.uuidString)';")
                #expect(throws: HistoryStoreError.authenticationFailed) {
                    _ = try store.revert(clipID: id, toSequence: 0, convertingExternalAssets: false)
                }
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "clipId = '\(id.uuidString)'") == 1)
            }
        }

        @Test
        func anExportBundleLeavesOutOnlyTheRevisionThatCannotBeRead() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = try Self.seedRevised(store, text: "base", mutations: 3)
                try Self.exec(at: dbURL, """
                    UPDATE clip_revisions SET textHash = '\(String(repeating: "a", count: 300))'
                    WHERE clipId = '\(item.id.uuidString)' AND sequence = 1;
                    """)
                let bundle = try #require(try store.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                #expect(bundle.revisions.map(\.summary.sequence) == [0, 2])
                #expect(bundle.revisions.map(\.text) == ["base", "base v2"])
            }
        }

        @Test
        func revertingRichTextRestoresBodyFormattingAndKeepsTagsFavoriteAndPlace() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let tag = try store.createTag(name: "Work", color: "#3B85ED")
                let html = "<p>Rich <b>body</b></p>"
                let rtf = Data("{\\rtf1\\ansi Rich body}".utf8)
                var item = ClipboardItem.fixture(
                    kind: .richText, text: "Rich body", rtfData: rtf, html: html, isFavorite: true, tags: [tag.id]
                )
                item.tagOrders = [tag.id: 4]
                item.favoriteOrder = 2
                try store.upsert(item)

                let outcome = try Self.mutate(store, item.id, action: .transform) {
                    $0.text = "RICH BODY"
                    $0.setFormatting(html: "<p>RICH</p>", rtfData: nil)
                }
                guard case .updated(let update) = outcome else {
                    Issue.record("Expected an updated outcome")
                    return
                }
                let updatedItem = update.item
                #expect(update.recordedSequence == 0)
                #expect(!update.previousItem.isContentLoaded)
                #expect(updatedItem.modifiedAt == Date(timeIntervalSince1970: 1_700_000_900))
                #expect(updatedItem.revisionCount == 1)
                #expect(updatedItem.hasSensitiveRevisions == nil)
                #expect(try Self.queryText(at: dbURL, "SELECT lastAction FROM clips WHERE id = '\(item.id.uuidString)';") == "transform")

                let reverted = try #require(try store.revert(clipID: item.id, toSequence: 0, convertingExternalAssets: false))
                #expect(reverted.item.modifiedAt == nil)
                #expect(reverted.item.revisionCount == nil)
                #expect(reverted.poppedRevisions.count == 1)
                #expect(try #require(reverted.preRevertSnapshot).decodedSnapshot().text == "RICH BODY")

                let header = try #require(try store.fetchAll().first { $0.id == item.id })
                #expect(!header.isContentLoaded)
                #expect(header.tagOrders == [tag.id: 4])
                #expect(header.favoriteOrder == 2)
                #expect(header.isFavorite)
                #expect(header.deletedAt == nil)
                let full = try store.loadingContent(of: header, scope: .full)
                #expect(full.text == "Rich body")
                #expect(full.html == html)
                #expect(full.rtfData == rtf)

                #expect(try Self.count(at: dbURL, "clip_revisions") == 0)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs") == 0)
                #expect(try Self.count(at: dbURL, "clips", where: "id = '\(item.id.uuidString)' AND modifiedAt IS NULL AND lastAction IS NULL AND revisionCount = 0") == 1)
            }
        }

        @Test
        func revertingALinkChangedToTextDoesNotBringBackStaleLinkPreview() throws {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                let details = LinkPreviewDetails(
                    url: "https://example.com/page", title: "Example", description: "A page",
                    imagePath: nil, faviconPath: nil, fetchedAt: Date(timeIntervalSince1970: 1_700_000_000)
                )
                let item = ClipboardItem.fixture(kind: .link, text: "https://example.com/page", linkPreviewDetails: details)
                try store.upsert(item)

                let outcome = try Self.mutate(store, item.id) {
                    $0.kind = .text
                    $0.text = "plain words now"
                }
                guard case .updated(let update) = outcome else {
                    Issue.record("Expected an updated outcome")
                    return
                }
                let updatedItem = update.item
                #expect(updatedItem.kind == .text)

                let reverted = try #require(try store.revert(clipID: item.id, toSequence: 0, convertingExternalAssets: false))
                #expect(reverted.item.kind == .link)
                #expect(reverted.item.linkPreviewDetails == nil)
                let full = try store.loadingContent(of: try #require(try store.fetchAll().first { $0.id == item.id }), scope: .full)
                #expect(full.kind == .link)
                #expect(full.text == "https://example.com/page")
                #expect(full.linkPreviewDetails == nil)
            }
        }

        @Test
        func renamingAnImageKeepsItsRecognizedTextQRTextAndAsset() throws {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                let png = try TestSupport.makePNGData(pixelWidth: 8, pixelHeight: 8, color: .systemTeal)
                let id = UUID()
                let assetURL = try store.writeManagedAsset(pngData: png, role: .image, clipID: id, encrypted: false)
                let item = ClipboardItem.fixture(
                    id: id, kind: .image, title: "Before", text: "Recognized words", qrCodeText: "QR payload",
                    assetPath: assetURL.path, imageDigest: store.computeImageDigest(forPNGData: png)
                )
                try store.upsert(item)

                let outcome = try Self.mutate(store, id, action: .rename) { $0.title = "After" }
                guard case .updated(let update) = outcome else {
                    Issue.record("Expected an updated outcome")
                    return
                }
                let snapshot = update.previousSnapshot
                #expect(snapshot.summary.title == "Before")
                #expect(snapshot.summary.preview == nil)
                #expect(try snapshot.decodedSnapshot().text == nil)

                func assertIntact(_ step: String) throws {
                    let header = try #require(try store.fetchAll().first { $0.id == id })
                    let full = try store.loadingContent(of: header, scope: .full)
                    #expect(full.text == "Recognized words", "\(step)")
                    #expect(full.qrCodeText == "QR payload", "\(step)")
                    #expect(full.assetPath == assetURL.path, "\(step)")
                    #expect(FileManager.default.fileExists(atPath: assetURL.path), "\(step)")
                }
                try assertIntact("rename")
                #expect(try store.fetchAll().first?.title == "After")

                let reverted = try #require(try store.revert(clipID: id, toSequence: 0, convertingExternalAssets: false))
                #expect(reverted.item.title == "Before")
                try assertIntact("revert")
            }
        }

        @Test
        func originalStaysPinnedAcrossMoreMutationsThanTheLimitKeeps() throws {
            let cases: [(RevisionHistoryLimit, Int, [Int])] = [
                (.originalOnly, 4, [0]),
                (.revisions(5), 9, [0, 4, 5, 6, 7, 8]),
                (.unlimited, 12, Array(0...11)),
                (.off, 3, []),
            ]
            for (limit, mutations, expectedSequences) in cases {
                try TestSupport.withTemporaryHistoryStore { store, directory in
                    let dbURL = TestSupport.historyDatabaseURL(in: directory)
                    let item = ClipboardItem.fixture(text: "original text")
                    try store.upsert(item)
                    for step in 1...mutations {
                        try Self.mutate(store, item.id, limit: limit) { $0.text = "version \(step)" }
                    }
                    #expect(try Self.revisionSequences(at: dbURL, item.id) == expectedSequences, "\(limit)")
                    let bundle = try #require(try store.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                    #expect(bundle.revisions.map(\.summary.sequence) == expectedSequences, "\(limit)")
                    if limit.isTrackingEnabled {
                        #expect(bundle.revisions.first?.text == "original text", "\(limit)")
                        #expect(bundle.revisions.first?.summary.isOriginal == true)
                    }
                    #expect(bundle.item.text == "version \(mutations)")
                    #expect(bundle.item.modifiedAt != nil, "\(limit)")
                    #expect(bundle.item.revisionCount == (expectedSequences.isEmpty ? nil : expectedSequences.count), "\(limit)")
                    #expect(try Self.count(at: dbURL, "clip_revision_blobs") == expectedSequences.count, "\(limit)")
                }
            }
        }

        @Test
        func unchangedMutationWritesNothing() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = ClipboardItem.fixture(title: "Same", text: "same body")
                try store.upsert(item)
                let outcome = try Self.mutate(store, item.id) { $0.text = "same body" }
                guard case .unchanged(let unchanged) = outcome else {
                    Issue.record("Expected an unchanged outcome")
                    return
                }
                #expect(unchanged.id == item.id)
                #expect(unchanged.modifiedAt == nil)
                #expect(try Self.count(at: dbURL, "clip_revisions") == 0)
                #expect(try Self.count(at: dbURL, "clips", where: "modifiedAt IS NULL AND lastAction IS NULL AND revisionCount = 0") == 1)
                #expect(try store.applyTrackedMutation(
                    to: UUID(), action: .edit, transformRawValue: nil, limit: .unlimited, modifiedAt: Self.tick
                ) { $0.text = "x" } == nil)
            }
        }

        @Test
        func aChangeFromABodyAboveTheRevisionLimitIsMadeWithoutBeingRecorded() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let huge = String(repeating: "a", count: RevisionBlobCodec.defaultMaxOutputBytes + 1)
                let item = ClipboardItem.fixture(text: huge)
                try store.upsert(item)
                let outcome = try Self.mutate(store, item.id) { $0.text = "small end" }
                guard case .updatedWithoutRecord(let previous, let updated) = outcome else {
                    Issue.record("Expected updatedWithoutRecord")
                    return
                }
                #expect(!previous.isContentLoaded)
                #expect(updated.revisionCount == nil)
                #expect(try Self.count(at: dbURL, "clip_revisions") == 0)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs") == 0)
                let header = try #require(try store.fetchAll().first { $0.id == item.id })
                #expect(try store.loadingContent(of: header, scope: .body).text == "small end")
            }
        }

        @Test
        func aChangeToABodyAboveTheRevisionLimitIsRecordedAndCannotBeRedone() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = ClipboardItem.fixture(text: "small start")
                try store.upsert(item)
                let huge = String(repeating: "a", count: RevisionBlobCodec.defaultMaxOutputBytes + 1)
                let outcome = try Self.mutate(store, item.id) { $0.text = huge }
                guard case .updated(let update) = outcome else {
                    Issue.record("Expected updated")
                    return
                }
                #expect(update.postPayload == nil)
                #expect(update.recordedSequence == 0)
                #expect(try Self.revisionSequences(at: dbURL, item.id) == [0])

                let restored = try #require(try store.restoreMutationState(
                    Self.undoRequest(of: update), convertingExternalAssets: false
                ))
                #expect(try store.loadingContent(of: restored, scope: .body).text == "small start")
                #expect(try Self.revisionSequences(at: dbURL, item.id).isEmpty)
            }
        }

        @Test
        func theStoreReportsABodyTooLargeToRecordFromItsStoredSize() throws {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                let cap = RevisionBlobCodec.defaultMaxOutputBytes
                let small = ClipboardItem.fixture(text: "small body")
                let atCap = ClipboardItem.fixture(text: String(repeating: "a", count: cap))
                let overCap = ClipboardItem.fixture(text: String(repeating: "b", count: cap + 1))
                let sealedOverCap = ClipboardItem.fixture(
                    text: String(repeating: "c", count: cap + 1), sensitivity: .sensitive
                )
                let overCapFormatting = ClipboardItem.fixture(
                    kind: .richText, text: "short", rtfData: Data(count: cap + 1), html: "<b>short</b>"
                )
                for item in [small, atCap, overCap, sealedOverCap, overCapFormatting] {
                    try store.upsert(item)
                }

                #expect(try !store.holdsBodyTooLargeToRecord(for: small.id))
                #expect(try !store.holdsBodyTooLargeToRecord(for: atCap.id))
                #expect(try store.holdsBodyTooLargeToRecord(for: overCap.id))
                #expect(try store.holdsBodyTooLargeToRecord(for: sealedOverCap.id))
                #expect(try store.holdsBodyTooLargeToRecord(for: overCapFormatting.id))
                #expect(try !store.holdsBodyTooLargeToRecord(for: UUID()))
            }
        }

        @Test
        func sealedMergeRevisionsAreStoredRawWhileOtherSealedRevisionsAreCompressed() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let secret = ["sk", "-proj-", "MERGE_BLOB_", "0123456789abcdef"].joined()
                let item = ClipboardItem.fixture(
                    text: String(repeating: "\(secret) padding padding ", count: 40), sensitivity: .sensitive
                )
                try store.upsert(item)
                try Self.mutate(store, item.id, action: .copyAndMerge) {
                    $0.text = String(repeating: "\(secret) merged merged ", count: 40)
                }
                try Self.mutate(store, item.id, action: .edit) {
                    $0.text = String(repeating: "\(secret) edited edited ", count: 40)
                }
                func compression(_ sequence: Int) throws -> Int? {
                    try Self.queryInt(at: dbURL, """
                        SELECT compression FROM clip_revision_blobs
                        WHERE hash = (SELECT textHash FROM clip_revisions WHERE clipId = '\(item.id.uuidString)' AND sequence = \(sequence));
                        """)
                }
                #expect(try compression(0) == 1)
                #expect(try compression(1) == 0)
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "sequence = 1 AND action = 'copyAndMerge'") == 1)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash LIKE 'e:%'") == 2)
                let bundle = try #require(try store.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                #expect(bundle.revisions[1].text == String(repeating: "\(secret) merged merged ", count: 40))
            }
        }

        @Test
        func plainRevisionBlobsAreCompressedAndSharedAcrossClipsAndAHealedBlobIsRewritten() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let html = String(repeating: "<p class=\"row\">shared formatting body</p>\n", count: 800)
                #expect(html.utf8.count >= 32 * 1024)
                func clip(_ text: String) throws -> ClipboardItem {
                    let item = ClipboardItem.fixture(kind: .richText, text: text, html: html)
                    try store.upsert(item)
                    return item
                }
                let first = try clip("first clip")
                let second = try clip("second clip")
                for item in [first, second] {
                    try Self.mutate(store, item.id) { $0.text = "changed \(item.text ?? "")" }
                }

                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash LIKE 'p:%' AND length(hash) = 66") == 3)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash LIKE 'e:%'") == 0)
                let htmlHash = try #require(try Self.queryText(at: dbURL, "SELECT htmlHash FROM clip_revisions WHERE clipId = '\(first.id.uuidString)';"))
                #expect(try Self.queryText(at: dbURL, "SELECT htmlHash FROM clip_revisions WHERE clipId = '\(second.id.uuidString)';") == htmlHash)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash = '\(htmlHash)' AND compression = 1 AND length(bytes) < rawByteLength") == 1)

                try store.delete(first.id)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash = '\(htmlHash)'") == 1)

                try Self.exec(at: dbURL, "UPDATE clip_revision_blobs SET bytes = X'0001' WHERE hash = '\(htmlHash)';")
                let third = try clip("third clip")
                try Self.mutate(store, third.id) { $0.text = "changed third" }
                let bundle = try #require(try store.fetchExportableItemBundle(id: second.id, includesRevisions: true))
                #expect(bundle.revisions.first?.html == html)
                #expect(try #require(try store.fetchExportableItemBundle(id: third.id, includesRevisions: true)).revisions.first?.html == html)

                try store.delete(second.id)
                try store.delete(third.id)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs") == 0)
            }
        }

        @Test
        func restoreMutationStateKeepsLiveTagOrdersAndIgnoresMissingOrTrashedItems() throws {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                let tag = try store.createTag(name: "Live", color: "#3B85ED")
                var item = ClipboardItem.fixture(text: "undo me", tags: [tag.id])
                item.tagOrders = [tag.id: 7]
                try store.upsert(item)
                let outcome = try Self.mutate(store, item.id) { $0.text = "mutated" }
                guard case .updated(let update) = outcome else {
                    Issue.record("Expected an updated outcome")
                    return
                }
                let previousSnapshot = update.previousSnapshot

                var live = try #require(try store.fetchActiveItemHeader(id: item.id))
                live.tagOrders = [tag.id: 9]
                try store.upsert(live)

                func request(
                    _ id: UUID,
                    expecting expected: ClipboardItem,
                    restoring: Bool = true,
                    target: EncodedRevisionSnapshot? = previousSnapshot
                ) -> ClipboardRevisionRestoreRequest {
                    ClipboardRevisionRestoreRequest(
                        clipID: id, expectedState: ClipboardRevisionExpectedState(of: expected),
                        restoresBodyAndFormatting: restoring, target: target,
                        linkPreviewDetails: nil, targetCopyMetadata: nil, modifiedAt: nil,
                        lastAction: nil, lastTransformRawValue: nil, insertingRevisions: [], deletingSequences: [0]
                    )
                }
                let restored = try #require(try store.restoreMutationState(
                    request(item.id, expecting: update.item), convertingExternalAssets: false
                ))
                #expect(restored.tagOrders == [tag.id: 9])
                #expect(restored.modifiedAt == nil)
                #expect(try store.loadingContent(of: restored, scope: .body).text == "undo me")

                #expect(throws: RevisionBlobCodecError.corruptedData) {
                    _ = try store.restoreMutationState(
                        request(item.id, expecting: restored, target: nil), convertingExternalAssets: false
                    )
                }
                #expect(try store.restoreMutationState(
                    request(item.id, expecting: restored, restoring: false, target: nil), convertingExternalAssets: false
                ) != nil)

                #expect(try store.restoreMutationState(request(UUID(), expecting: restored), convertingExternalAssets: false) == nil)
                try store.moveToTrash(ids: [item.id], at: Date(timeIntervalSince1970: 1_700_001_000))
                #expect(try store.restoreMutationState(request(item.id, expecting: restored), convertingExternalAssets: false) == nil)
                #expect(try store.revert(clipID: item.id, toSequence: 0, convertingExternalAssets: false) == nil)
                #expect(try store.applyTrackedMutation(
                    to: item.id, action: .edit, transformRawValue: nil, limit: .unlimited, modifiedAt: Self.tick
                ) { $0.text = "no" } == nil)
            }
        }

        @Test
        func exportableBundleIsNilForTrashedOrExpiringItems() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let live = ClipboardItem.fixture(text: "exportable")
                let trashed = ClipboardItem.fixture(text: "trashed")
                let expiring = ClipboardItem.fixture(text: "expiring")
                for item in [live, trashed, expiring] {
                    try store.upsert(item)
                }
                try store.moveToTrash(ids: [trashed.id], at: Date(timeIntervalSince1970: 1_700_000_300))
                try Self.exec(at: dbURL, "UPDATE clips SET expiresAt = 4102444800 WHERE id = '\(expiring.id.uuidString)';")

                let bundle = try #require(try store.fetchExportableItemBundle(id: live.id, includesRevisions: false))
                #expect(bundle.item.id == live.id)
                #expect(bundle.revisions.isEmpty)
                #expect(try store.fetchExportableItemBundle(id: trashed.id, includesRevisions: true) == nil)
                #expect(try store.fetchExportableItemBundle(id: expiring.id, includesRevisions: false) == nil)
                #expect(try store.fetchExportableItemBundle(id: UUID(), includesRevisions: false) == nil)
            }
        }

        // MARK: Hardened revert, sealing and open-time sweep

        @Test
        func revertingPastAnUnreadableLaterRevisionDeletesItAndStillNeedsTheTargetToVerify() throws {
            let corruptHash = String(repeating: "a", count: 300)

            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = try Self.seedRevised(store, text: "base", mutations: 4)
                #expect(try Self.revisionSequences(at: dbURL, item.id) == [0, 1, 2, 3])
                try Self.exec(at: dbURL, """
                    UPDATE clip_revisions SET textHash = '\(corruptHash)'
                    WHERE clipId = '\(item.id.uuidString)' AND sequence IN (2, 3);
                    """)

                let result = try #require(try store.revert(clipID: item.id, toSequence: 1, convertingExternalAssets: false))

                #expect(try store.loadingContent(of: result.item, scope: .body).text == "base v1")
                #expect(result.poppedRevisions.count == 1)
                #expect(try result.poppedRevisions[0].decodedSnapshot().text == "base v1")
                let preRevert = try #require(result.preRevertSnapshot)
                #expect(try preRevert.decodedSnapshot().text == "base v4")
                #expect(try Self.revisionSequences(at: dbURL, item.id) == [0])
                #expect(try Self.queryInt(at: dbURL, "SELECT revisionCount FROM clips WHERE id = '\(item.id.uuidString)';") == 1)
            }

            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = try Self.seedRevised(store, text: "base", mutations: 3)
                try Self.exec(at: dbURL, """
                    UPDATE clip_revisions SET textHash = '\(corruptHash)'
                    WHERE clipId = '\(item.id.uuidString)' AND sequence = 1;
                    """)

                #expect(throws: HistoryStoreError.authenticationFailed) {
                    _ = try store.revert(clipID: item.id, toSequence: 1, convertingExternalAssets: false)
                }
                #expect(try Self.revisionSequences(at: dbURL, item.id) == [0, 1, 2])
                let header = try #require(try store.fetchAll().first { $0.id == item.id })
                #expect(try store.loadingContent(of: header, scope: .body).text == "base v3")
            }
        }

        @Test
        func revertingAnItemWhoseBodyIsTooLargeToKeepStillRevertsAndReturnsNoSnapshot() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = ClipboardItem.fixture(text: "small start")
                try store.upsert(item)
                try Self.mutate(store, item.id) { $0.text = "small middle" }
                let huge = String(repeating: "a", count: RevisionBlobCodec.defaultMaxOutputBytes + 1)
                try Self.mutate(store, item.id) { $0.text = huge }
                #expect(try Self.revisionSequences(at: dbURL, item.id) == [0, 1])

                let result = try #require(try store.revert(clipID: item.id, toSequence: 0, convertingExternalAssets: false))

                #expect(result.preRevertSnapshot == nil)
                #expect(result.poppedRevisions.isEmpty)
                #expect(try store.loadingContent(of: result.item, scope: .body).text == "small start")
                #expect(try Self.revisionSequences(at: dbURL, item.id).isEmpty)
                #expect(result.item.revisionCount == nil)
            }
        }

        @Test
        func markingAnItemSensitiveStampsRevisionsThatWereAlreadySealedSoARevertKeepsItSensitive() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let secret = ["sk", "-proj-", "STAMP_CANARY_", "0123456789abcdef"].joined()
                // The item says nothing about its sensitivity, so a revision that
                // holds the secret is sealed without being stamped as sensitive.
                let item = ClipboardItem.fixture(text: secret)
                try store.upsert(item)
                try Self.mutate(store, item.id) { $0.text = "clean one" }
                try Self.mutate(store, item.id) { $0.text = "clean two" }
                let idClause = "clipId = '\(item.id.uuidString)'"
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "\(idClause) AND sequence = 0 AND isEncrypted = 1") == 1)
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "\(idClause) AND isEncrypted = 1 AND (sensitivity IS NULL OR sensitivity != 'sensitive')") == 1)

                _ = try #require(try store.setSensitivity(.sensitive, for: item.id))

                #expect(try Self.count(at: dbURL, "clip_revisions", where: idClause) == 2)
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "\(idClause) AND isEncrypted = 1 AND isSensitive = 1 AND sensitivity = 'sensitive' AND integrity IS NOT NULL") == 2)
                // The seal covers what a revision says, so each one still verifies.
                let bundle = try #require(try store.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                #expect(bundle.revisions.map(\.text) == [secret, "clean one"])
                #expect(bundle.revisions.allSatisfy { $0.summary.sensitivity == .sensitive })

                let toOne = try #require(try store.revert(clipID: item.id, toSequence: 1, convertingExternalAssets: false))
                #expect(toOne.item.sensitivity == .sensitive)
                let toOriginal = try #require(try store.revert(clipID: item.id, toSequence: 0, convertingExternalAssets: false))
                #expect(toOriginal.item.sensitivity == .sensitive)
                #expect(try store.loadingContent(of: toOriginal.item, scope: .body).text == secret)
            }
        }

        @Test
        func openingTheStoreSealsPlainRevisionsOfSensitiveClipsAndRepairsTheirConfidentialKey() throws {
            try TestSupport.withTemporaryDirectory { directory in
                let masterKey = SymmetricKey(size: .bits256)
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let textCanary = "SWEEPCANARY_TEXT_0123456789abcdef"
                let titleCanary = "SWEEPCANARY_TITLE_fedcba9876543210"
                let marked = ClipboardItem.fixture(title: titleCanary, text: textCanary)
                let bystander = ClipboardItem.fixture(text: "bystander body")
                do {
                    let seed = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                    try seed.upsert(marked)
                    try seed.upsert(bystander)
                    try Self.mutate(seed, marked.id) {
                        $0.title = nil
                        $0.text = "changed away"
                    }
                    try Self.mutate(seed, bystander.id) { $0.text = "bystander changed" }
                    seed.close()
                }
                // A build that does not know about revisions marks the item sensitive and leaves its revisions as they are.
                try Self.exec(at: dbURL, "UPDATE clips SET sensitivity = 'sensitive' WHERE id = '\(marked.id.uuidString)';")
                let markedClause = "clipId = '\(marked.id.uuidString)'"
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "\(markedClause) AND isEncrypted = 0") == 1)
                #expect(try Self.queryInt(at: dbURL, "SELECT confidentialContentKey IS NULL FROM clips WHERE id = '\(marked.id.uuidString)';") == 1)

                let store = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                defer { store.close() }
                #expect(store.lockState == .unlocked)

                #expect(try Self.count(at: dbURL, "clip_revisions", where: "\(markedClause) AND isEncrypted = 0") == 0)
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "\(markedClause) AND isEncrypted = 1 AND isSensitive = 1 AND sensitivity = 'sensitive' AND integrity IS NOT NULL") == 1)
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "clipId = '\(bystander.id.uuidString)' AND isEncrypted = 0") == 1)
                #expect(try Self.queryInt(at: dbURL, "SELECT length(confidentialContentKey) FROM clips WHERE id = '\(marked.id.uuidString)';") == 32)
                #expect(try Self.queryInt(at: dbURL, "SELECT confidentialContentKey IS NULL FROM clips WHERE id = '\(bystander.id.uuidString)';") == 1)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash LIKE 'p:%'") == 1)

                store.flushPendingFreePageRelease()
                try TestSupport.expectNoPlaintext([textCanary, titleCanary], inDatabaseAt: directory)
                let bundle = try #require(try store.fetchExportableItemBundle(id: marked.id, includesRevisions: true))
                #expect(bundle.revisions.first?.text == textCanary)
                #expect(bundle.revisions.first?.summary.title == titleCanary)
            }
        }

        @Test
        func openingTheStoreMarksSealedRevisionsOfSensitiveClipsAsSensitiveWhenTheyDoNotSayTheyAre() throws {
            try TestSupport.withTemporaryDirectory { directory in
                let masterKey = SymmetricKey(size: .bits256)
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let secret = ["sk", "-proj-", "SWEEPSTAMP_", "0123456789abcdef"].joined()
                // The item says nothing about its sensitivity, so the revision
                // that holds the secret is sealed without being marked sensitive.
                let item = ClipboardItem.fixture(text: secret)
                do {
                    let seed = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                    try seed.upsert(item)
                    try Self.mutate(seed, item.id) { $0.text = "clean" }
                    seed.close()
                }
                let idClause = "clipId = '\(item.id.uuidString)'"
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "\(idClause) AND isEncrypted = 1 AND sensitivity IS NULL") == 1)
                try Self.exec(at: dbURL, "UPDATE clips SET sensitivity = 'sensitive' WHERE id = '\(item.id.uuidString)';")

                let store = GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider(key: masterKey))
                defer { store.close() }
                #expect(store.lockState == .unlocked)

                #expect(try Self.count(at: dbURL, "clip_revisions", where: "\(idClause) AND isEncrypted = 1 AND isSensitive = 1 AND sensitivity = 'sensitive' AND integrity IS NOT NULL") == 1)
                let bundle = try #require(try store.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                #expect(bundle.revisions.first?.text == secret)
                #expect(bundle.revisions.first?.summary.sensitivity == .sensitive)
            }
        }

        @Test
        func evictingRevisionsLeavesOutAnUnsealedRevisionWhoseBlobNoLongerMatchesItsName() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = try Self.seedRevised(store, text: "evict", mutations: 3)
                #expect(try Self.revisionSequences(at: dbURL, item.id) == [0, 1, 2])
                // The blob keeps its length and its name but not its bytes.
                try Self.exec(at: dbURL, """
                    UPDATE clip_revision_blobs SET bytes = zeroblob(length(bytes))
                    WHERE hash = (SELECT textHash FROM clip_revisions WHERE clipId = '\(item.id.uuidString)' AND sequence = 1);
                    """)

                let outcome = try Self.mutate(store, item.id, limit: .originalOnly) { $0.text = "evict v4" }

                guard case .updated(let update) = outcome else {
                    Issue.record("Expected an updated outcome")
                    return
                }
                #expect(update.evictedRevisions.map(\.summary.sequence) == [2])
                #expect(try update.evictedRevisions.map { try $0.decodedSnapshot().text } == ["evict v2"])
                #expect(try Self.revisionSequences(at: dbURL, item.id) == [0])
            }
        }

        @Test
        func restoringAStateWithTheSameBodyKeepsTheSensitivityAndTheEarlierExpiryTheItemHasNow() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                var item = ClipboardItem.fixture(text: "same body")
                item.expiresAt = Date(timeIntervalSince1970: 4_000_000_000)
                try store.upsert(item)
                let outcome = try Self.mutate(store, item.id, action: .rename) { $0.title = "Renamed" }
                guard case .updated(let update) = outcome else {
                    Issue.record("Expected an updated outcome")
                    return
                }
                #expect(update.previousSnapshot.summary.sensitivity == nil)
                #expect(update.previousSnapshot.summary.expiresAt == Date(timeIntervalSince1970: 4_000_000_000))

                _ = try #require(try store.setSensitivity(.sensitive, for: item.id))
                try Self.exec(at: dbURL, "UPDATE clips SET expiresAt = 3900000000 WHERE id = '\(item.id.uuidString)';")

                let restored = try #require(try store.restoreMutationState(
                    Self.undoRequest(of: update), convertingExternalAssets: false
                ))
                #expect(restored.title == update.previousItem.title)
                #expect(restored.sensitivity == .sensitive)
                #expect(restored.expiresAt == Date(timeIntervalSince1970: 3_900_000_000))
            }
        }

        @Test
        func restoringAStateWithADifferentBodyTakesItsSensitivityAndExpiry() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                var item = ClipboardItem.fixture(text: "before")
                item.expiresAt = Date(timeIntervalSince1970: 4_000_000_000)
                try store.upsert(item)
                let outcome = try Self.mutate(store, item.id) { $0.text = "after" }
                guard case .updated(let update) = outcome else {
                    Issue.record("Expected an updated outcome")
                    return
                }

                _ = try #require(try store.setSensitivity(.sensitive, for: item.id))
                try Self.exec(at: dbURL, "UPDATE clips SET expiresAt = 3900000000 WHERE id = '\(item.id.uuidString)';")

                let restored = try #require(try store.restoreMutationState(
                    Self.undoRequest(of: update), convertingExternalAssets: false
                ))
                #expect(try store.loadingContent(of: restored, scope: .body).text == "before")
                #expect(restored.sensitivity == nil)
                #expect(restored.expiresAt == Date(timeIntervalSince1970: 4_000_000_000))
            }
        }

        @Test
        func restoreMutationStateLeavesAnItemThatChangedSinceTheStepWasRecorded() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = ClipboardItem.fixture(text: "before")
                try store.upsert(item)
                let outcome = try Self.mutate(store, item.id) { $0.text = "after" }
                guard case .updated(let update) = outcome else {
                    Issue.record("Expected an updated outcome")
                    return
                }
                try Self.mutate(store, item.id, action: .copyAndMerge) { $0.text = "after merged" }

                #expect(try store.restoreMutationState(Self.undoRequest(of: update), convertingExternalAssets: false) == nil)
                let live = try #require(try store.fetchActiveItemHeader(id: item.id))
                #expect(try store.loadingContent(of: live, scope: .body).text == "after merged")
                #expect(try Self.revisionSequences(at: dbURL, item.id) == [0, 1])
            }
        }

        /// The request that undoes the change.
        static func undoRequest(of update: TrackedMutationUpdate) -> ClipboardRevisionRestoreRequest {
            ClipboardRevisionRestoreRequest(
                clipID: update.item.id,
                expectedState: ClipboardRevisionExpectedState(of: update.item),
                restoresBodyAndFormatting: true,
                target: update.previousSnapshot,
                linkPreviewDetails: nil,
                targetCopyMetadata: nil,
                modifiedAt: nil,
                lastAction: nil,
                lastTransformRawValue: nil,
                insertingRevisions: update.evictedRevisions,
                deletingSequences: update.recordedSequence.map { [$0] } ?? []
            )
        }

        // MARK: Sensitivity, clearing, pruning and expiry

        /// Stores an item and changes its text `mutations` times, so it holds
        /// `mutations` revisions, the original among them.
        @discardableResult
        static func seedRevised(
            _ store: GRDBHistoryStore,
            text: String = "start",
            kind: ClipboardKind = .text,
            html: String? = nil,
            sensitivity: ItemSensitivity? = nil,
            mutations: Int
        ) throws -> ClipboardItem {
            let item = ClipboardItem.fixture(kind: kind, text: text, html: html, sensitivity: sensitivity)
            try store.upsert(item)
            for step in 1...max(mutations, 1) where mutations > 0 {
                try mutate(store, item.id) { $0.text = "\(text) v\(step)" }
            }
            return item
        }

        @Test
        func markingAnItemSensitiveSealsItsPlainRevisionsAndScrubsEarlierPlaintext() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let textCanary = "PLAINCANARY_TEXT_0123456789abcdef"
                let titleCanary = "PLAINCANARY_TITLE_fedcba9876543210"
                let htmlCanary = "PLAINCANARY_HTML_aabbccddeeff0011"
                let item = ClipboardItem.fixture(
                    kind: .richText, title: titleCanary, text: textCanary, html: "<p>\(htmlCanary)</p>"
                )
                try store.upsert(item)
                try Self.mutate(store, item.id) {
                    $0.title = nil
                    $0.text = "changed"
                    $0.setFormatting(html: nil, rtfData: nil)
                }
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "isEncrypted = 0 AND isSensitive = 0 AND integrity IS NULL") == 1)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash LIKE 'p:%'") == 2)

                _ = try #require(try store.setSensitivity(.sensitive, for: item.id))
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "sequence = 0 AND isEncrypted = 1 AND isSensitive = 1 AND integrity IS NOT NULL AND sensitivity = 'sensitive'") == 1)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash LIKE 'e:%' AND isEncrypted = 1") == 2)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash LIKE 'p:%'") == 0)
                #expect(try Self.queryInt(at: dbURL, "SELECT hasSensitiveRevisions FROM clips WHERE id = '\(item.id.uuidString)';") == 1)

                store.flushPendingFreePageRelease()
                try TestSupport.expectNoPlaintext([textCanary, titleCanary, htmlCanary], inDatabaseAt: directory)

                let bundle = try #require(try store.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                #expect(bundle.revisions.first?.text == textCanary)
                #expect(bundle.revisions.first?.html == "<p>\(htmlCanary)</p>")
                #expect(bundle.revisions.first?.summary.title == titleCanary)
                #expect(bundle.revisions.first?.summary.confidentialContentKey?.count == 32)
            }
        }

        @Test
        func sealingRevisionsPromotesTheEarliestSurvivorWhenTheOriginalIsUnreadable() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = try Self.seedRevised(store, text: "seal me", mutations: 3)
                #expect(try Self.revisionSequences(at: dbURL, item.id) == [0, 1, 2])
                try Self.exec(at: dbURL, """
                    UPDATE clip_revision_blobs SET bytes = X'00'
                    WHERE hash = (SELECT textHash FROM clip_revisions WHERE sequence = 0);
                    """)

                _ = try #require(try store.setSensitivity(.sensitive, for: item.id))

                #expect(try Self.revisionSequences(at: dbURL, item.id) == [0, 2])
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "sequence = 0 AND action IS NULL AND transformRawValue IS NULL") == 1)
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "isEncrypted = 1 AND isSensitive = 1 AND integrity IS NOT NULL") == 2)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash LIKE 'p:%'") == 0)
                #expect(try Self.queryInt(at: dbURL, "SELECT revisionCount FROM clips WHERE id = '\(item.id.uuidString)';") == 2)
                let bundle = try #require(try store.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                #expect(bundle.revisions.map(\.text) == ["seal me v1", "seal me v2"])
                #expect(bundle.revisions.map(\.summary.sequence) == [0, 2])
            }
        }

        @Test
        func clearRevisionsRefusesSensitiveHydrationAndDeletesDamagedRowsOtherwise() throws {
            let secret = ["sk", "-proj-", "CLEAR_SECRET_", "0123456789abcdef"].joined()

            // Hydrating a sensitive revision needs confirmation, and nothing is deleted.
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = try Self.seedRevised(store, text: secret, sensitivity: .sensitive, mutations: 2)
                #expect(throws: HistoryStoreError.requiresSensitiveConfirmation) {
                    _ = try store.clearRevisions(for: item.id, hydratingSnapshots: true)
                }
                #expect(try Self.count(at: dbURL, "clip_revisions") == 2)
                #expect(try Self.queryInt(at: dbURL, "SELECT revisionCount FROM clips WHERE id = '\(item.id.uuidString)';") == 2)

                // Without hydration, damaged sealed rows are deleted and nothing is opened.
                try Self.exec(at: dbURL, "UPDATE clip_revisions SET integrity = X'0102030405', textHash = '\(String(repeating: "b", count: 300))';")
                let result = try #require(try store.clearRevisions(for: item.id, hydratingSnapshots: false))
                #expect(result.clearedRevisions.isEmpty)
                #expect(result.previousItem.revisionCount == 2)
                #expect(result.item.revisionCount == nil)
                #expect(result.item.modifiedAt == nil)
                #expect(try Self.count(at: dbURL, "clip_revisions") == 0)
                #expect(try Self.count(at: dbURL, "clips", where: "modifiedAt IS NULL AND lastAction IS NULL AND hasSensitiveRevisions = 0") == 1)
                #expect(try store.clearRevisions(for: UUID(), hydratingSnapshots: false) == nil)
            }

            // Hydrating plain revisions skips damaged ones and still deletes them.
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = try Self.seedRevised(store, text: "plain clear", mutations: 3)
                let damaged = "p:" + String(repeating: "0", count: 64)
                try Self.exec(at: dbURL, "UPDATE clip_revisions SET textHash = '\(damaged)' WHERE sequence = 1;")
                let result = try #require(try store.clearRevisions(for: item.id, hydratingSnapshots: true))
                #expect(result.clearedRevisions.count == 2)
                #expect(try result.clearedRevisions.map { try $0.decodedSnapshot().text } == ["plain clear", "plain clear v2"])
                #expect(try Self.count(at: dbURL, "clip_revisions") == 0)
            }
        }

        @Test
        func pruningKeepsTheOriginalForEveryLimitButOff() throws {
            for (limit, expected) in [
                (RevisionHistoryLimit.originalOnly, [0]),
                (.revisions(2), [0, 4, 5]),
            ] {
                try TestSupport.withTemporaryHistoryStore { store, directory in
                    let dbURL = TestSupport.historyDatabaseURL(in: directory)
                    let item = try Self.seedRevised(store, mutations: 6)
                    #expect(try Self.revisionSequences(at: dbURL, item.id) == [0, 1, 2, 3, 4, 5])
                    let headers = try store.pruneRevisions(to: limit)
                    #expect(headers.map(\.id) == [item.id], "\(limit)")
                    #expect(headers.first?.revisionCount == expected.count, "\(limit)")
                    #expect(headers.first?.modifiedAt != nil, "\(limit)")
                    #expect(try Self.revisionSequences(at: dbURL, item.id) == expected, "\(limit)")
                    #expect(try Self.count(at: dbURL, "clip_revision_blobs") == expected.count, "\(limit)")
                    #expect(try store.pruneRevisions(to: limit).isEmpty, "\(limit)")
                }
            }

            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = try Self.seedRevised(store, mutations: 3)
                #expect(try store.pruneRevisions(to: .unlimited).isEmpty)
                let headers = try store.pruneRevisions(to: .off)
                #expect(headers.map(\.id) == [item.id])
                #expect(headers.first?.revisionCount == nil)
                #expect(headers.first?.modifiedAt != nil)
                #expect(try Self.count(at: dbURL, "clip_revisions") == 0)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs") == 0)
                #expect(try Self.queryText(at: dbURL, "SELECT lastAction FROM clips WHERE id = '\(item.id.uuidString)';") == "edit")
            }
        }

        @Test
        func revisionLimitQueriesReportWhatIsStored() throws {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                for limit in [RevisionHistoryLimit.off, .originalOnly, .revisions(5), .unlimited] {
                    #expect(try !store.hasRevisionsExceeding(limit: limit), "\(limit)")
                }
                #expect(try store.maxStoredIntermediateRevisions() == 0)

                try Self.seedRevised(store, text: "a", mutations: 6)
                try Self.seedRevised(store, text: "b", mutations: 2)
                #expect(try store.maxStoredIntermediateRevisions() == 5)
                #expect(try store.hasRevisionsExceeding(limit: .off))
                #expect(try store.hasRevisionsExceeding(limit: .originalOnly))
                #expect(try store.hasRevisionsExceeding(limit: .revisions(4)))
                #expect(try !store.hasRevisionsExceeding(limit: .revisions(5)))
                #expect(try !store.hasRevisionsExceeding(limit: .unlimited))
                #expect(try !store.hasAnySensitiveRevisions())
            }
        }

        @Test
        func purgingSensitiveRevisionsBatchesPastFiveHundredIDsAndPromotesTheOldestSurvivor() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let first = try Self.seedRevised(store, text: "first", mutations: 3)
                let second = try Self.seedRevised(store, text: "second", mutations: 3)
                let bystander = try Self.seedRevised(store, text: "bystander", mutations: 3)
                try Self.exec(at: dbURL, "UPDATE clip_revisions SET isSensitive = 1 WHERE sequence IN (0, 1);")
                try Self.exec(at: dbURL, "UPDATE clips SET hasSensitiveRevisions = 1;")
                #expect(try store.hasAnySensitiveRevisions())

                var ids: Set<UUID> = [first.id, second.id]
                while ids.count < 1_200 {
                    ids.insert(UUID())
                }
                let headers = try store.purgeSensitiveRevisions(for: ids)
                #expect(Set(headers.map(\.id)) == [first.id, second.id])
                for item in [first, second] {
                    #expect(try Self.revisionSequences(at: dbURL, item.id) == [0])
                    #expect(try Self.queryText(at: dbURL, "SELECT action FROM clip_revisions WHERE clipId = '\(item.id.uuidString)';") == nil)
                    #expect(try Self.queryInt(at: dbURL, "SELECT hasSensitiveRevisions FROM clips WHERE id = '\(item.id.uuidString)';") == 0)
                    #expect(try Self.queryInt(at: dbURL, "SELECT revisionCount FROM clips WHERE id = '\(item.id.uuidString)';") == 1)
                    let bundle = try #require(try store.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                    #expect(bundle.revisions.first?.text == "\(item.text ?? "") v2")
                }
                #expect(try Self.revisionSequences(at: dbURL, bystander.id) == [0, 1, 2])
                #expect(try Self.count(at: dbURL, "clip_revision_blobs") == 5)

                #expect(try store.purgeSensitiveRevisions(for: []).isEmpty)
                let everyone = try store.purgeSensitiveRevisions(for: nil)
                #expect(everyone.map(\.id) == [bystander.id])
                #expect(try Self.revisionSequences(at: dbURL, bystander.id) == [0])
                #expect(try Self.count(at: dbURL, "clip_revision_blobs") == 3)
                #expect(try !store.hasAnySensitiveRevisions())
            }
        }

        @Test
        func sharedPlainBlobsAreReclaimedOnceEveryClipHoldingThemIsDeleted() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let html = String(repeating: "<p class=\"row\">reclaimed formatting body</p>\n", count: 800)
                let first = try Self.seedRevised(store, text: "one", kind: .richText, html: html, mutations: 1)
                let second = try Self.seedRevised(store, text: "two", kind: .richText, html: html, mutations: 1)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash LIKE 'p:%' AND compression = 1") == 1)

                try store.delete(first.id)
                try store.delete(second.id)
                store.flushPendingFreePageRelease()
                #expect(try Self.count(at: dbURL, "clip_revision_blobs") == 0)
                #expect(try Self.queryInt(at: dbURL, "PRAGMA freelist_count;") == 0)
            }
        }

        @Test
        func revisionExpiriesDriveTheNextExpiryAndCanBeCleared() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = try Self.seedRevised(store, mutations: 3)
                let other = try Self.seedRevised(store, text: "other", mutations: 2)
                #expect(try store.nextExpiryDate() == nil)

                try Self.exec(at: dbURL, """
                    UPDATE clips SET expiresAt = 5000 WHERE id = '\(other.id.uuidString)';
                    UPDATE clip_revisions SET expiresAt = 3000 WHERE clipId = '\(item.id.uuidString)' AND sequence = 1;
                    UPDATE clip_revisions SET expiresAt = 4000 WHERE clipId = '\(item.id.uuidString)' AND sequence = 2;
                    """)
                #expect(try store.nextExpiryDate() == Date(timeIntervalSince1970: 3000))

                let headers = try store.clearRevisionExpiries(for: [item.id, UUID(), other.id])
                #expect(headers.map(\.id) == [item.id])
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "expiresAt IS NOT NULL") == 0)
                #expect(try store.nextExpiryDate() == Date(timeIntervalSince1970: 5000))
                #expect(try store.clearRevisionExpiries(for: [item.id]).isEmpty)
                #expect(try store.clearRevisionExpiries(for: []).isEmpty)
            }
        }

        @Test
        func purgingExpiredRevisionsKeepsTheClipPromotesTheOriginalAndClearsTheSensitiveFlag() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = try Self.seedRevised(store, text: "expiring", mutations: 3)
                let id = item.id.uuidString
                try Self.exec(at: dbURL, """
                    UPDATE clip_revisions SET isSensitive = 1, expiresAt = 100 WHERE clipId = '\(id)' AND sequence = 0;
                    UPDATE clip_revisions SET expiresAt = 150 WHERE clipId = '\(id)' AND sequence = 1;
                    UPDATE clips SET hasSensitiveRevisions = 1 WHERE id = '\(id)';
                    """)

                #expect(try store.purgeExpiredRevisions(by: Date(timeIntervalSince1970: 50)).isEmpty)
                #expect(try Self.revisionSequences(at: dbURL, item.id) == [0, 1, 2])

                let headers = try store.purgeExpiredRevisions(by: Date(timeIntervalSince1970: 200))
                #expect(headers.map(\.id) == [item.id])
                #expect(headers.first?.revisionCount == 1)
                #expect(headers.first?.hasSensitiveRevisions == nil)
                #expect(headers.first?.modifiedAt != nil)
                #expect(try Self.revisionSequences(at: dbURL, item.id) == [0])
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "sequence = 0 AND action IS NULL AND isSensitive = 0") == 1)
                #expect(try store.fetchAll().map(\.id) == [item.id])
                #expect(try store.fetchExportableItemBundle(id: item.id, includesRevisions: true)?.revisions.first?.text == "expiring v2")

                try Self.exec(at: dbURL, "UPDATE clip_revisions SET expiresAt = 10;")
                let last = try store.purgeExpiredRevisions(by: Date(timeIntervalSince1970: 20))
                #expect(last.first?.revisionCount == nil)
                #expect(last.first?.modifiedAt == nil)
                #expect(try store.fetchAll().map(\.id) == [item.id])
            }
        }

        @Test
        func replacingRevisionsResequencesDenselySealsSensitiveSnapshotsAndWorksOnTrashedClips() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let item = try Self.seedRevised(store, text: "replace me", mutations: 2)
                try store.moveToTrash(ids: [item.id], at: Date(timeIntervalSince1970: 1_700_000_300))
                let oldHash = try #require(try Self.queryText(at: dbURL, "SELECT textHash FROM clip_revisions WHERE sequence = 0;"))

                func snapshot(_ sequence: Int, text: String, sensitivity: ItemSensitivity?) -> ClipboardRevisionSnapshot {
                    ClipboardRevisionSnapshot(
                        summary: ClipboardRevisionSummary(
                            sequence: sequence, action: sequence == 0 ? .rename : .transform, transformRawValue: "upperCase",
                            createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(sequence)), kind: .text,
                            title: "Title \(sequence)", byteSize: text.utf8.count, preview: text, isSensitive: false,
                            sensitivity: sensitivity, expiresAt: nil
                        ),
                        text: text, html: nil, rtfData: nil
                    )
                }
                let secret = ["sk", "-proj-", "REPLACE_SECRET_", "0123456789abcdef"].joined()
                let replaced = try #require(try store.replaceRevisions(
                    [snapshot(3, text: "imported original", sensitivity: nil),
                     snapshot(7, text: secret, sensitivity: .sensitive),
                     snapshot(9, text: "imported latest", sensitivity: nil)],
                    for: item.id,
                    modifiedAt: Date(timeIntervalSince1970: 1_700_000_500.7),
                    lastAction: .transform,
                    lastTransformRawValue: "upperCase"
                ))
                #expect(replaced.id == item.id)
                #expect(replaced.deletedAt != nil)
                #expect(replaced.revisionCount == 3)
                #expect(replaced.hasSensitiveRevisions == true)
                #expect(replaced.modifiedAt == Date(timeIntervalSince1970: 1_700_000_500))

                #expect(try Self.revisionSequences(at: dbURL, item.id) == [0, 1, 2])
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "sequence = 0 AND action IS NULL AND transformRawValue IS NULL") == 1)
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "sequence = 1 AND isSensitive = 1 AND isEncrypted = 1 AND integrity IS NOT NULL AND confidentialContentKey IS NOT NULL") == 1)
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "sequence = 2 AND action = 'transform' AND isEncrypted = 0") == 1)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash = '\(oldHash)'") == 0)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs") == 3)
                #expect(try Self.queryText(at: dbURL, "SELECT lastAction FROM clips WHERE id = '\(item.id.uuidString)';") == "transform")

                let summaries = try store.fetchRevisions(for: item.id)
                #expect(summaries.map(\.sequence) == [2, 1, 0])
                #expect(summaries[1].title == nil)
                #expect(summaries[2].title == "Title 3")
                #expect(try store.replaceRevisions([], for: UUID(), modifiedAt: nil, lastAction: nil, lastTransformRawValue: nil) == nil)
            }
        }

        @Test
        func replacingTheRevisionsOfASensitiveItemSealsEveryRevisionItInserts() throws {
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let dbURL = TestSupport.historyDatabaseURL(in: directory)
                let textCanary = "IMPORTCANARY_TEXT_0123456789abcdef"
                let titleCanary = "IMPORTCANARY_TITLE_fedcba9876543210"
                let item = ClipboardItem.fixture(text: "owner body", sensitivity: .sensitive)
                try store.upsert(item)

                func plainSnapshot(_ sequence: Int) -> ClipboardRevisionSnapshot {
                    let text = "\(textCanary) \(sequence)"
                    return ClipboardRevisionSnapshot(
                        summary: ClipboardRevisionSummary(
                            sequence: sequence, action: nil, transformRawValue: nil,
                            createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(sequence)), kind: .text,
                            title: titleCanary, byteSize: text.utf8.count, preview: text, isSensitive: false,
                            sensitivity: nil, expiresAt: nil
                        ),
                        text: text, html: nil, rtfData: nil
                    )
                }
                _ = try #require(try store.replaceRevisions(
                    (0..<3).map(plainSnapshot),
                    for: item.id,
                    modifiedAt: Date(timeIntervalSince1970: 1_700_000_500),
                    lastAction: .edit,
                    lastTransformRawValue: nil
                ))

                let idClause = "clipId = '\(item.id.uuidString)'"
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "\(idClause) AND isEncrypted = 1 AND isSensitive = 1 AND sensitivity = 'sensitive' AND integrity IS NOT NULL AND confidentialContentKey IS NOT NULL") == 3)
                #expect(try Self.count(at: dbURL, "clip_revisions", where: "\(idClause) AND isEncrypted = 0") == 0)
                #expect(try Self.count(at: dbURL, "clip_revision_blobs", where: "hash LIKE 'p:%'") == 0)
                #expect(try Self.queryInt(at: dbURL, "SELECT hasSensitiveRevisions FROM clips WHERE id = '\(item.id.uuidString)';") == 1)

                store.flushPendingFreePageRelease()
                try TestSupport.expectNoPlaintext([textCanary, titleCanary], inDatabaseAt: directory)
                let bundle = try #require(try store.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                #expect(bundle.revisions.map(\.text) == (0..<3).map { "\(textCanary) \($0)" })
                #expect(bundle.revisions.allSatisfy { $0.summary.title == titleCanary })
            }
        }

        @Test
        func markingNotSensitiveKeepsTheExpiryUnlessTheConfidentialPayloadWasReplaced() throws {
            let secret = "private words one"
            func expiresAt(_ store: GRDBHistoryStore, _ directory: URL, _ id: UUID) throws -> Int? {
                try Self.queryInt(
                    at: TestSupport.historyDatabaseURL(in: directory),
                    "SELECT CAST(expiresAt AS INTEGER) FROM clips WHERE id = '\(id.uuidString)';"
                )
            }
            func prepared(_ store: GRDBHistoryStore, _ directory: URL) throws -> UUID {
                let item = ClipboardItem.fixture(text: secret, sensitivity: .sensitive)
                try store.upsert(item)
                try Self.exec(at: TestSupport.historyDatabaseURL(in: directory), "UPDATE clips SET expiresAt = 4000000000 WHERE id = '\(item.id.uuidString)';")
                return item.id
            }

            // Unmodified.
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let id = try prepared(store, directory)
                _ = try store.setSensitivity(.notSensitive, for: id)
                #expect(try expiresAt(store, directory, id) == 4_000_000_000)
            }

            // Changed away and back to the same payload.
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let id = try prepared(store, directory)
                try Self.mutate(store, id) { $0.text = "x" }
                try Self.mutate(store, id) { $0.text = secret }
                _ = try store.setSensitivity(.notSensitive, for: id)
                #expect(try expiresAt(store, directory, id) == 4_000_000_000)
            }

            // Redacted with a single edit.
            try TestSupport.withTemporaryHistoryStore { store, directory in
                let id = try prepared(store, directory)
                try Self.mutate(store, id) { $0.text = "REDACTED" }
                #expect(try expiresAt(store, directory, id) == 4_000_000_000)
                _ = try store.setSensitivity(.notSensitive, for: id)
                #expect(try expiresAt(store, directory, id) == nil)
            }
        }
    }
}

extension SQLiteHistoryStoreAndArchiveTests {
    @Suite
    struct CompressedArchiveTests {
        typealias Revisions = SQLiteHistoryStoreAndArchiveTests.RevisionStoreTests

        // MARK: Helpers

        static let fileManager = FileManager.default
        let fileManager = FileManager.default
        static let testIterations = 1_000

        static func makeStore(_ directory: URL) -> GRDBHistoryStore {
            GRDBHistoryStore(directory: directory, keyProvider: InMemoryDatabaseKeyProvider())
        }

        static func makeService(_ directory: URL) -> ClipBookArchiveService {
            ClipBookArchiveService(supportDirectory: directory, kdfIterations: testIterations, allowTestIterations: true)
        }

        /// A new folder named `name` in `workspace`, for a store or an archive service to use.
        static func makeSupportDirectory(in workspace: URL, named name: String) throws -> URL {
            let directory = workspace.appendingPathComponent(name, isDirectory: true)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
        }

        static func permissions(of url: URL) throws -> Int {
            var info = stat()
            guard Darwin.lstat(url.path, &info) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return Int(info.st_mode & 0o7777)
        }

        static func isDirectory(_ url: URL) -> Bool {
            var isDirectory: ObjCBool = false
            return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
        }

        static func totalRegularFileBytes(under url: URL) -> Int {
            guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else {
                return 0
            }
            var total = 0
            for case let fileURL as URL in enumerator {
                let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                if values?.isRegularFile == true {
                    total += values?.fileSize ?? 0
                }
            }
            return total
        }

        /// Extracts a single-file archive with the system tool into a fresh folder.
        static func extract(_ archive: URL, into destination: URL) throws {
            try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/aa")
            process.arguments = ["extract", "-i", archive.path, "-d", destination.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0, "aa extract failed")
        }

        static func listDirectory(_ url: URL) throws -> [String] {
            try fileManager.contentsOfDirectory(atPath: url.path).sorted()
        }

        // MARK: Crafted single-file archives

        struct CraftedEntry {
            var path: String
            var type: ArchiveHeader.EntryType
            var data: Data?
            var linkTarget: String?

            init(path: String, type: ArchiveHeader.EntryType = .regularFile, data: Data? = nil, linkTarget: String? = nil) {
                self.path = path
                self.type = type
                self.data = data
                self.linkTarget = linkTarget
            }
        }

        static func writeCrafted(_ entry: CraftedEntry, to stream: ArchiveStream) throws {
            let header = ArchiveHeader()
            header.append(.string(key: ArchiveHeader.FieldKey("PAT"), value: entry.path))
            header.append(.uint(key: ArchiveHeader.FieldKey("TYP"), value: UInt64(entry.type.rawValue)))
            header.append(.uint(key: ArchiveHeader.FieldKey("MOD"), value: 0o600))
            if let linkTarget = entry.linkTarget {
                header.append(.string(key: ArchiveHeader.FieldKey("LNK"), value: linkTarget))
            }
            if let data = entry.data {
                header.append(.blob(key: ArchiveHeader.FieldKey("DAT"), size: UInt64(data.count)))
            }
            try stream.writeHeader(header)
            if let data = entry.data {
                try data.withUnsafeBytes { try stream.writeBlob(key: ArchiveHeader.FieldKey("DAT"), from: $0) }
            }
        }

        static func craftArchive(at url: URL, _ body: (ArchiveStream) throws -> Void) throws {
            let descriptor = try FileDescriptor.open(
                FilePath(url.path),
                .readWrite,
                options: [.create, .truncate],
                permissions: FilePermissions(rawValue: 0o600)
            )
            defer { try? descriptor.close() }
            try ArchiveByteStream.withFileStream(fd: descriptor, automaticClose: false) { fileStream in
                try ArchiveByteStream.withCompressionStream(using: .lzfse, writingTo: fileStream, blockSize: 65_536, threadCount: 1) { compressed in
                    try ArchiveStream.withEncodeStream(writingTo: compressed, threadCount: 1) { encoded in
                        try body(encoded)
                    }
                }
            }
        }

        /// The manifest, tags and history of a valid unencrypted archive holding one item.
        static func validBaseEntries(in workspace: URL) throws -> [CraftedEntry] {
            let supportDirectory = try Self.makeSupportDirectory(in: workspace, named: "BaseSupport")
            let store = makeStore(supportDirectory)
            defer { store.close() }
            let item = ClipboardItem.fixture(text: "crafted base item")
            try store.upsert(item)
            let folder = workspace.appendingPathComponent("BaseFolder.clipbookarchive", isDirectory: true)
            try makeService(supportDirectory).export(
                items: try store.fetchAll(),
                tags: [],
                to: folder,
                containerFormat: .directoryBundle
            )
            return try ["manifest.json", "tags.json", "history.json"].map {
                CraftedEntry(path: $0, data: try Data(contentsOf: folder.appendingPathComponent($0)))
            }
        }

        /// Imports a crafted archive into an empty store and returns what was thrown and what was left behind.
        static func importCrafted(
            in workspace: URL,
            name: String,
            appending extra: (ArchiveStream) throws -> Void
        ) throws -> (error: Error?, itemCount: Int) {
            let base = try validBaseEntries(in: workspace.appendingPathComponent("Base-\(name)", isDirectory: true))
            let archiveURL = workspace.appendingPathComponent("\(name).clipbookarchive")
            try craftArchive(at: archiveURL) { stream in
                for entry in base { try writeCrafted(entry, to: stream) }
                try extra(stream)
            }
            let supportDirectory = workspace.appendingPathComponent("ImportSupport-\(name)", isDirectory: true)
            try fileManager.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
            let store = makeStore(supportDirectory)
            defer { store.close() }
            var thrown: Error?
            do {
                _ = try makeService(supportDirectory).import(from: archiveURL, into: store)
            } catch {
                thrown = error
            }
            return (thrown, try store.fetchAll().count)
        }

        // MARK: Revision caps on export and import

        static func revisionSnapshot(
            _ sequence: Int,
            text: String?,
            title: String? = nil,
            kind: ClipboardKind = .text
        ) -> ClipboardRevisionSnapshot {
            ClipboardRevisionSnapshot(
                summary: ClipboardRevisionSummary(
                    sequence: sequence,
                    action: sequence == 0 ? nil : .edit,
                    transformRawValue: nil,
                    createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(sequence)),
                    kind: kind,
                    title: title,
                    byteSize: text?.utf8.count ?? 0,
                    preview: nil,
                    isSensitive: false,
                    sensitivity: nil,
                    expiresAt: nil
                ),
                text: text,
                html: nil,
                rtfData: nil
            )
        }

        static func exportBundle(_ revisions: [ClipboardRevisionSnapshot]) -> ExportableItemBundle {
            ExportableItemBundle(
                item: ClipboardItem.fixture(text: "current body"),
                revisions: revisions,
                lastAction: .edit,
                lastTransformRawValue: nil
            )
        }

        @Test
        func anExportLeavesOutRevisionsOverTheSizeCapAndNumbersTheRestAgainFromTheOriginal() {
            let oversized = String(repeating: "b", count: ClipBookArchiveService.maxRevisionPayloadBytes)
            var budget = ClipBookArchiveService.RevisionExportBudget()

            // A revision over the cap goes, and the others keep their order.
            let middleDropped = ClipBookArchiveService.exportedRevisions(
                of: Self.exportBundle([
                    Self.revisionSnapshot(0, text: "zero"),
                    Self.revisionSnapshot(1, text: oversized, title: "t"),
                    Self.revisionSnapshot(2, text: "two"),
                ]),
                isEncrypted: false,
                budget: &budget
            )
            #expect(middleDropped?.map(\.text) == ["zero", "two"])
            #expect(middleDropped?.map(\.sequence) == [0, 1])
            #expect(middleDropped?.first?.action == nil)
            #expect(budget.revisionCount == 2)

            // The size of one revision counts its title, text, formatting and RTF together.
            let withinCap = ClipBookArchiveService.exportedRevisions(
                of: Self.exportBundle([Self.revisionSnapshot(0, text: oversized)]),
                isEncrypted: false,
                budget: &budget
            )
            #expect(withinCap?.count == 1)

            // When the original is the one over the cap, the next revision takes its place.
            var freshBudget = ClipBookArchiveService.RevisionExportBudget()
            let originalDropped = ClipBookArchiveService.exportedRevisions(
                of: Self.exportBundle([
                    Self.revisionSnapshot(0, text: oversized, title: "t"),
                    Self.revisionSnapshot(1, text: "one"),
                ]),
                isEncrypted: false,
                budget: &freshBudget
            )
            #expect(originalDropped?.map(\.text) == ["one"])
            #expect(originalDropped?.map(\.sequence) == [0])
            #expect(originalDropped?.first?.action == nil)
        }

        @Test
        func anExportKeepsTheOriginalAndTheNewestRevisionsWithinThePerItemAndTotalCaps() {
            let perItem = ClipBookArchiveService.maxRevisionsPerItem
            let revisions = (0..<(perItem + 100)).map { Self.revisionSnapshot($0, text: "r\($0)") }
            var budget = ClipBookArchiveService.RevisionExportBudget()
            let capped = ClipBookArchiveService.exportedRevisions(of: Self.exportBundle(revisions), isEncrypted: false, budget: &budget)
            #expect(capped?.count == perItem)
            #expect(capped?.map(\.sequence) == Array(0..<perItem))
            #expect(capped?.first?.text == "r0")
            #expect(capped?[1].text == "r101")
            #expect(capped?.last?.text == "r\(perItem + 99)")
            #expect(budget.revisionCount == perItem)

            // What earlier items took comes off what is left for the archive.
            var nearlyFull = ClipBookArchiveService.RevisionExportBudget(
                revisionCount: ClipBookArchiveService.maxTotalRevisions - 3,
                payloadBytes: 0
            )
            let tenRevisions = (0..<10).map { Self.revisionSnapshot($0, text: "t\($0)") }
            let squeezed = ClipBookArchiveService.exportedRevisions(of: Self.exportBundle(tenRevisions), isEncrypted: false, budget: &nearlyFull)
            #expect(squeezed?.map(\.text) == ["t0", "t8", "t9"])
            #expect(nearlyFull.revisionCount == ClipBookArchiveService.maxTotalRevisions)

            // An item that does not even fit its original leaves no revisions.
            let beforeFull = nearlyFull
            let none = ClipBookArchiveService.exportedRevisions(of: Self.exportBundle(tenRevisions), isEncrypted: false, budget: &nearlyFull)
            #expect(none == nil)
            #expect(nearlyFull.revisionCount == beforeFull.revisionCount)
            #expect(nearlyFull.payloadBytes == beforeFull.payloadBytes)
        }

        @Test
        func anExportStaysWithinTheCapOnTheBytesOfAllRevisionsAndKeepsTheOriginalIfItFits() {
            let tenBytes = (0..<5).map { Self.revisionSnapshot($0, text: String(repeating: "\($0)", count: 10)) }
            var budget = ClipBookArchiveService.RevisionExportBudget(
                revisionCount: 0,
                payloadBytes: ClipBookArchiveService.maxExportedTotalRevisionBytes - 25
            )
            let trimmed = ClipBookArchiveService.exportedRevisions(of: Self.exportBundle(tenBytes), isEncrypted: false, budget: &budget)
            #expect(trimmed?.map(\.text) == [String(repeating: "0", count: 10), String(repeating: "4", count: 10)])
            #expect(budget.payloadBytes == ClipBookArchiveService.maxExportedTotalRevisionBytes - 5)

            var tooSmall = ClipBookArchiveService.RevisionExportBudget(
                revisionCount: 0,
                payloadBytes: ClipBookArchiveService.maxExportedTotalRevisionBytes - 5
            )
            #expect(ClipBookArchiveService.exportedRevisions(of: Self.exportBundle(tenBytes), isEncrypted: false, budget: &tooSmall) == nil)
            #expect(tooSmall.revisionCount == 0)
        }

        @Test(arguments: [false, true])
        func anItemWithMoreRevisionsThanAnImportTakesIsExportedTrimmedAndTheArchiveImportsAgain(encrypted: Bool) throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let sourceSupport = try Self.makeSupportDirectory(in: workspace, named: "Source")
                let source = Self.makeStore(sourceSupport)
                defer { source.close() }
                let item = ClipboardItem.fixture(text: "current body")
                try source.upsert(item)
                let perItem = ClipBookArchiveService.maxRevisionsPerItem
                let revisionCount = perItem + 100
                _ = try source.replaceRevisions(
                    (0..<revisionCount).map { Self.revisionSnapshot($0, text: "r\($0)") },
                    for: item.id,
                    modifiedAt: Date(timeIntervalSince1970: 1_700_001_000),
                    lastAction: .edit,
                    lastTransformRawValue: nil
                )
                #expect(try source.fetchRevisions(for: item.id).count == revisionCount)

                let archiveURL = workspace.appendingPathComponent("Capped.clipbookarchive")
                _ = try Self.makeService(sourceSupport).export(
                    itemIDs: [item.id],
                    tags: [],
                    to: archiveURL,
                    passphrase: encrypted ? "capped-archive-passphrase" : nil,
                    includesRevisionHistory: true,
                    loadBundle: { try source.fetchExportableItemBundle(id: $0, includesRevisions: true) }
                )

                let destSupport = try Self.makeSupportDirectory(in: workspace, named: "Dest")
                let dest = Self.makeStore(destSupport)
                defer { dest.close() }
                let result = try Self.makeService(destSupport).import(
                    from: archiveURL,
                    into: dest,
                    passphrase: encrypted ? "capped-archive-passphrase" : nil
                )
                #expect(result.itemIDs == [item.id])
                let bundle = try #require(try dest.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                #expect(bundle.revisions.count == perItem)
                #expect(bundle.revisions.first?.text == "r0")
                #expect(bundle.revisions.first?.summary.isOriginal == true)
                #expect(bundle.revisions.last?.text == "r\(revisionCount - 1)")
            }
        }

        @Test(arguments: [false, true])
        func anExportDropsOldRevisionsToKeepItsHistoryWithinTheEncodedSizeBudget(encrypted: Bool) throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let sourceSupport = try Self.makeSupportDirectory(in: workspace, named: "Source")
                let source = Self.makeStore(sourceSupport)
                defer { source.close() }
                let item = ClipboardItem.fixture(text: "current body")
                try source.upsert(item)
                // Newlines are escaped in JSON, so each revision encodes to about twice its raw size.
                _ = try source.replaceRevisions(
                    (0..<10).map { Self.revisionSnapshot($0, text: String(repeating: "\($0)\n", count: 500)) },
                    for: item.id,
                    modifiedAt: Date(timeIntervalSince1970: 1_700_001_000),
                    lastAction: .edit,
                    lastTransformRawValue: nil
                )
                let archiveURL = workspace.appendingPathComponent("Budget.clipbookarchive")
                let passphrase = encrypted ? "budget-archive-passphrase" : nil
                _ = try ClipBookArchiveService(
                    supportDirectory: sourceSupport,
                    kdfIterations: Self.testIterations,
                    allowTestIterations: true,
                    historyItemsByteBudget: 8_000
                ).export(
                    itemIDs: [item.id],
                    tags: [],
                    to: archiveURL,
                    passphrase: passphrase,
                    includesRevisionHistory: true,
                    loadBundle: { try source.fetchExportableItemBundle(id: $0, includesRevisions: true) }
                )

                let destSupport = try Self.makeSupportDirectory(in: workspace, named: "Dest")
                let dest = Self.makeStore(destSupport)
                defer { dest.close() }
                let result = try Self.makeService(destSupport).import(from: archiveURL, into: dest, passphrase: passphrase)
                #expect(result.itemIDs == [item.id])
                let revisions = try #require(try dest.fetchExportableItemBundle(id: item.id, includesRevisions: true)).revisions
                #expect(revisions.count >= 2 && revisions.count < 10)
                #expect(revisions.first?.text == String(repeating: "0\n", count: 500))
                #expect(revisions.first?.summary.isOriginal == true)
                #expect(revisions.last?.text == String(repeating: "9\n", count: 500))
                #expect(revisions.map(\.summary.sequence) == Array(0..<revisions.count))
            }
        }

        @Test
        func anExportFailsOnlyWhenAnItemWithoutRevisionsExceedsTheEncodedSizeBudget() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let sourceSupport = try Self.makeSupportDirectory(in: workspace, named: "Source")
                let source = Self.makeStore(sourceSupport)
                defer { source.close() }
                let item = ClipboardItem.fixture(text: "current body")
                try source.upsert(item)
                _ = try source.replaceRevisions(
                    [Self.revisionSnapshot(0, text: String(repeating: "x", count: 5_000))],
                    for: item.id,
                    modifiedAt: Date(timeIntervalSince1970: 1_700_001_000),
                    lastAction: .edit,
                    lastTransformRawValue: nil
                )
                func export(budget: UInt64, named name: String) throws -> URL {
                    let url = workspace.appendingPathComponent("\(name).clipbookarchive", isDirectory: true)
                    _ = try ClipBookArchiveService(
                        supportDirectory: sourceSupport,
                        kdfIterations: Self.testIterations,
                        allowTestIterations: true,
                        historyItemsByteBudget: budget
                    ).export(
                        itemIDs: [item.id],
                        tags: [],
                        to: url,
                        includesRevisionHistory: true,
                        containerFormat: .directoryBundle,
                        loadBundle: { try source.fetchExportableItemBundle(id: $0, includesRevisions: true) }
                    )
                    return url
                }

                // Not even the original fits, so the item goes without its history.
                let bare = try export(budget: 2_000, named: "Bare")
                let json = try String(contentsOf: bare.appendingPathComponent("history.json"), encoding: .utf8)
                #expect(json.contains("current body"))
                #expect(!json.contains("revisions") && !json.contains("modifiedAt") && !json.contains("lastAction"))

                #expect(throws: ClipBookArchiveError.archiveLimitExceeded) {
                    _ = try export(budget: 50, named: "Tiny")
                }
                #expect(!Self.fileManager.fileExists(atPath: workspace.appendingPathComponent("Tiny.clipbookarchive").path))
            }
        }

        @Test
        func anExportWhoseHistoryLeavesNoRoomForALaterItemIsMadeAgainWithoutHistory() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let sourceSupport = try Self.makeSupportDirectory(in: workspace, named: "Source")
                let source = Self.makeStore(sourceSupport)
                defer { source.close() }
                let first = ClipboardItem.fixture(text: "first body")
                let second = ClipboardItem.fixture(text: "second body")
                try source.upsert(first)
                try source.upsert(second)
                _ = try source.replaceRevisions(
                    [Self.revisionSnapshot(0, text: "first original"), Self.revisionSnapshot(1, text: "first edit")],
                    for: first.id,
                    modifiedAt: Date(timeIntervalSince1970: 1_700_001_000),
                    lastAction: .edit,
                    lastTransformRawValue: nil
                )
                func export(budget: UInt64, history: Bool, named name: String) throws -> String {
                    let url = workspace.appendingPathComponent("\(name).clipbookarchive", isDirectory: true)
                    try ClipBookArchiveService(
                        supportDirectory: sourceSupport,
                        kdfIterations: Self.testIterations,
                        allowTestIterations: true,
                        historyItemsByteBudget: budget
                    ).export(
                        itemIDs: [first.id, second.id],
                        tags: [],
                        to: url,
                        includesRevisionHistory: history,
                        containerFormat: .directoryBundle,
                        loadBundle: { try source.fetchExportableItemBundle(id: $0, includesRevisions: true) }
                    )
                    return try String(contentsOf: url.appendingPathComponent("history.json"), encoding: .utf8)
                }

                // The two items without history, between the brackets of the array.
                let itemsBytes = UInt64(try export(budget: .max, history: false, named: "Plain").utf8.count - 2)
                // The first item's original would take the room the second item needs.
                let json = try export(budget: itemsBytes + 10, history: true, named: "Retried")
                #expect(json.contains("first body") && json.contains("second body"))
                #expect(!json.contains("revisions") && !json.contains("first original"))
            }
        }

        static func archiveItem(revisionTexts: [String]) -> ClipBookArchiveItem {
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            return ClipBookArchiveItem(
                id: UUID(), kind: ClipboardKind.text.rawValue, title: nil, text: "current body",
                qrCodeText: nil, rtfBase64: nil, html: nil, assetPath: nil, filePaths: [],
                sourceAppName: nil, sourceBundleIdentifier: nil, copiedAt: date, firstCopiedAt: date,
                byteSize: 12, isFavorite: false, tagIDs: [], tagNames: [], copyCount: 1,
                linkPreviewDetails: nil, copySequenceID: nil, copySequenceOrder: nil,
                favoriteOrder: nil, tagOrders: nil, sensitivity: nil,
                modifiedAt: date, lastAction: ClipboardModificationAction.edit.rawValue, lastTransformRawValue: nil,
                revisions: revisionTexts.enumerated().map { index, text in
                    ClipBookArchiveRevision(
                        sequence: index, action: index == 0 ? nil : ClipboardModificationAction.edit.rawValue,
                        transformRawValue: nil, createdAt: date, kind: ClipboardKind.text.rawValue,
                        title: nil, text: text, rtfBase64: nil, html: nil, sensitivity: nil
                    )
                }
            )
        }

        @Test
        func fittingAnItemKeepsTheOriginalAndTheNewestRevisionsThatFitTheBytesLeft() throws {
            let encoder = ClipBookArchiveService.makeEncoder()
            let texts = (0..<6).map { String(repeating: "\($0)", count: 200) }
            let item = Self.archiveItem(revisionTexts: texts)
            let encoded = try encoder.encode(item)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601

            // An item that fits is written as it is.
            #expect(try ClipBookArchiveService.fitEncodedItem(
                item, encoded: encoded, encoder: encoder, remainingBytes: UInt64(encoded.count)
            ) == encoded)

            var bare = item
            bare.revisions = nil
            let bareBytes = try encoder.encode(bare).count
            let revisions = try #require(item.revisions)
            // The original carries no action, so it encodes shorter than the revisions after it.
            let originalBytes = try encoder.encode(revisions[0]).count
            let laterBytes = try encoder.encode(revisions[5]).count
            func fitted(_ remaining: Int) throws -> (data: Data, item: ClipBookArchiveItem) {
                let data = try ClipBookArchiveService.fitEncodedItem(
                    item, encoded: encoded, encoder: encoder, remainingBytes: UInt64(remaining)
                )
                #expect(data.count <= remaining)
                return (data, try decoder.decode(ClipBookArchiveItem.self, from: data))
            }

            // Room for the original and two more: the two newest are kept, numbered again.
            let three = try fitted(bareBytes + 16 + originalBytes + (laterBytes + 1) * 2)
            #expect(three.item.revisions?.map(\.text) == [texts[0], texts[4], texts[5]])
            #expect(three.item.revisions?.map(\.sequence) == [0, 1, 2])
            #expect(three.item.revisions?.first?.action == nil)
            #expect(three.item.modifiedAt != nil)

            // Room for the original alone.
            let original = try fitted(bareBytes + 16 + originalBytes)
            #expect(original.item.revisions?.map(\.text) == [texts[0]])
            #expect(original.item.lastAction == ClipboardModificationAction.edit.rawValue)

            // No room for the array: the item goes without its history.
            let none = try fitted(bareBytes + 15)
            #expect(none.item.revisions == nil)
            #expect(none.item.modifiedAt == nil && none.item.lastAction == nil)

            #expect(throws: ClipBookArchiveError.archiveLimitExceeded) {
                _ = try ClipBookArchiveService.fitEncodedItem(
                    item, encoded: encoded, encoder: encoder, remainingBytes: UInt64(bareBytes - 1)
                )
            }
        }

        @Test
        func anArchiveExportedWithAnUnreadableRevisionImportsTheRest() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let sourceSupport = try Self.makeSupportDirectory(in: workspace, named: "Source")
                let source = Self.makeStore(sourceSupport)
                defer { source.close() }
                let item = ClipboardItem.fixture(text: "current body")
                try source.upsert(item)
                _ = try source.replaceRevisions(
                    [Self.revisionSnapshot(0, text: "zero"), Self.revisionSnapshot(1, text: "one"), Self.revisionSnapshot(2, text: "two")],
                    for: item.id,
                    modifiedAt: Date(timeIntervalSince1970: 1_700_001_000),
                    lastAction: .edit,
                    lastTransformRawValue: nil
                )
                try Revisions.exec(
                    at: TestSupport.historyDatabaseURL(in: sourceSupport),
                    "UPDATE clip_revisions SET textHash = '\(String(repeating: "a", count: 300))' WHERE clipId = '\(item.id.uuidString)' AND sequence = 1;"
                )
                let archiveURL = workspace.appendingPathComponent("Skip.clipbookarchive")
                _ = try Self.makeService(sourceSupport).export(
                    itemIDs: [item.id],
                    tags: [],
                    to: archiveURL,
                    includesRevisionHistory: true,
                    loadBundle: { try source.fetchExportableItemBundle(id: $0, includesRevisions: true) }
                )

                let destSupport = try Self.makeSupportDirectory(in: workspace, named: "Dest")
                let dest = Self.makeStore(destSupport)
                defer { dest.close() }
                let result = try Self.makeService(destSupport).import(from: archiveURL, into: dest)
                #expect(result.itemIDs == [item.id])
                let revisions = try #require(try dest.fetchExportableItemBundle(id: item.id, includesRevisions: true)).revisions
                #expect(revisions.map(\.text) == ["zero", "two"])
                #expect(revisions.map(\.summary.sequence) == [0, 1])
            }
        }

        /// Exports a folder archive of one item with two revisions, lets `edit`
        /// rewrite the history file, and imports the result into an empty store.
        static func importRewrittenRevisionArchive(
            in workspace: URL,
            name: String,
            edit: (inout [[String: Any]]) -> Void
        ) throws -> (error: Error?, itemCount: Int, revisionRows: Int) {
            let sourceSupport = try makeSupportDirectory(in: workspace, named: "Source-\(name)")
            let source = makeStore(sourceSupport)
            defer { source.close() }
            let item = ClipboardItem.fixture(text: "owner body")
            try source.upsert(item)
            _ = try source.replaceRevisions(
                [revisionSnapshot(0, text: "zero"), revisionSnapshot(1, text: "one")],
                for: item.id,
                modifiedAt: Date(timeIntervalSince1970: 1_700_001_000),
                lastAction: .edit,
                lastTransformRawValue: nil
            )
            let folder = workspace.appendingPathComponent("\(name).clipbookarchive", isDirectory: true)
            try makeService(sourceSupport).export(
                itemIDs: [item.id],
                tags: [],
                to: folder,
                includesRevisionHistory: true,
                containerFormat: .directoryBundle,
                loadBundle: { try source.fetchExportableItemBundle(id: $0, includesRevisions: true) }
            )
            let historyURL = folder.appendingPathComponent("history.json")
            var items = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: historyURL)) as? [[String: Any]])
            edit(&items)
            try JSONSerialization.data(withJSONObject: items).write(to: historyURL)

            let destSupport = try makeSupportDirectory(in: workspace, named: "Dest-\(name)")
            let dest = makeStore(destSupport)
            defer { dest.close() }
            var thrown: Error?
            do {
                _ = try makeService(destSupport).import(from: folder, into: dest)
            } catch {
                thrown = error
            }
            let rows = try Revisions.count(at: TestSupport.historyDatabaseURL(in: destSupport), "clip_revisions")
            return (thrown, try dest.fetchAll().count, rows)
        }

        @Test(arguments: [
            "tooManyRevisionsOnOneItem", "tooManyRevisionsInTotal", "revisionOverTheSizeCap",
            "sequenceGap", "sequenceStartsAboveZero", "unknownRevisionKind", "invalidRTFBase64",
            "imageOwnerWithTextRevision", "textOwnerWithImageRevision", "fileOwnerWithHTMLRevision",
        ])
        func anImportRefusesRevisionsOutsideTheCapsAndLeavesNothingBehind(scenario: String) throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let outcome = try Self.importRewrittenRevisionArchive(in: workspace, name: scenario) { items in
                    var revisions = items[0]["revisions"] as? [[String: Any]] ?? []
                    func setRevisions(_ newRevisions: [[String: Any]]) {
                        items[0]["revisions"] = newRevisions
                    }
                    switch scenario {
                    case "tooManyRevisionsOnOneItem":
                        setRevisions((0...ClipBookArchiveService.maxRevisionsPerItem).map { index in
                            var revision = revisions[0]
                            revision["sequence"] = index
                            return revision
                        })
                    case "tooManyRevisionsInTotal":
                        // Every item is within the per-item cap, and together they are over the total cap.
                        let perItem = ClipBookArchiveService.maxRevisionsPerItem
                        let template = items[0]
                        let itemCount = ClipBookArchiveService.maxTotalRevisions / perItem + 1
                        items = (0..<itemCount).map { _ in
                            var copy = template
                            copy["id"] = UUID().uuidString
                            copy["revisions"] = (0..<perItem).map { index in
                                var revision = revisions[0]
                                revision["sequence"] = index
                                return revision
                            }
                            return copy
                        }
                    case "revisionOverTheSizeCap":
                        revisions[1]["text"] = String(repeating: "c", count: ClipBookArchiveService.maxRevisionPayloadBytes)
                        revisions[1]["title"] = "t"
                        setRevisions(revisions)
                    case "sequenceGap":
                        revisions[1]["sequence"] = 2
                        setRevisions(revisions)
                    case "sequenceStartsAboveZero":
                        revisions[0]["sequence"] = 1
                        revisions[1]["sequence"] = 2
                        setRevisions(revisions)
                    case "unknownRevisionKind":
                        revisions[1]["kind"] = "hologram"
                        setRevisions(revisions)
                    case "invalidRTFBase64":
                        revisions[1]["rtfBase64"] = "%%% not base64 %%%"
                        setRevisions(revisions)
                    case "imageOwnerWithTextRevision":
                        // The original has no body; the next revision still carries text.
                        items[0]["kind"] = "image"
                        revisions[0]["kind"] = "image"
                        revisions[1]["kind"] = "image"
                        revisions[0].removeValue(forKey: "text")
                        setRevisions(revisions)
                    case "textOwnerWithImageRevision":
                        revisions[1]["kind"] = "image"
                        revisions[1].removeValue(forKey: "text")
                        setRevisions(revisions)
                    case "fileOwnerWithHTMLRevision":
                        items[0]["kind"] = "file"
                        for index in revisions.indices {
                            revisions[index]["kind"] = "file"
                            revisions[index].removeValue(forKey: "text")
                            revisions[index]["html"] = "<p>body</p>"
                        }
                        setRevisions(revisions)
                    default:
                        Issue.record("Unknown scenario \(scenario)")
                    }
                }

                let expected: ClipBookArchiveError =
                    ["tooManyRevisionsOnOneItem", "tooManyRevisionsInTotal", "revisionOverTheSizeCap"].contains(scenario)
                    ? .archiveLimitExceeded
                    : .corruptedArchive
                #expect(outcome.error as? ClipBookArchiveError == expected, "\(scenario) threw \(String(describing: outcome.error))")
                #expect(outcome.itemCount == 0, "\(scenario)")
                #expect(outcome.revisionRows == 0, "\(scenario)")
            }
        }

        // MARK: Encrypted archive versions

        @Test
        func encryptedExportsWriteFormatVersionThreeAndAVersionTwoArchiveStillImports() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let sourceSupport = try Self.makeSupportDirectory(in: workspace, named: "Source")
                let source = Self.makeStore(sourceSupport)
                defer { source.close() }
                let item = ClipboardItem.fixture(text: "version two body")
                try source.upsert(item)
                try Revisions.mutate(source, item.id) { $0.text = "version two edited" }
                let passphrase = "legacy-version-two-passphrase"
                let folder = workspace.appendingPathComponent("VersionTwo.clipbookarchive", isDirectory: true)
                let service = Self.makeService(sourceSupport)
                try service.export(
                    itemIDs: [item.id],
                    tags: [],
                    to: folder,
                    passphrase: passphrase,
                    includesRevisionHistory: true,
                    containerFormat: .directoryBundle,
                    loadBundle: { try source.fetchExportableItemBundle(id: $0, includesRevisions: true) }
                )

                // What an export writes now.
                let manifestURL = folder.appendingPathComponent("manifest.json")
                let manifestBytes = try Data(contentsOf: manifestURL)
                var manifest = try ClipBookArchiveService.makeDecoder().decode(ClipBookArchiveManifest.self, from: manifestBytes)
                #expect(manifest.formatVersion == 3)
                #expect(ClipBookArchiveService.encryptedFormatVersion == 3)
                #expect(try service.inspect(at: folder) == ClipBookArchiveInspection(formatVersion: 3, isEncrypted: true))
                let encryption = try #require(manifest.encryption)
                let keys = try HistoryCrypto.deriveArchiveKeys(
                    passphrase: passphrase,
                    salt: try #require(Data(base64Encoded: encryption.saltBase64)),
                    iterations: encryption.iterations,
                    archiveID: encryption.archiveID,
                    allowTestIterations: true
                )
                let rootPath = folder.resolvingSymlinksInPath().path
                var entries: [(relativePath: String, plaintext: Data)] = []
                for case let fileURL as URL in try #require(fileManager.enumerator(at: folder, includingPropertiesForKeys: nil)) where fileURL.pathExtension == "enc" {
                    let relativePath = String(fileURL.resolvingSymlinksInPath().path.dropFirst(rootPath.count + 1))
                    let sealed = try Data(contentsOf: fileURL)
                    #expect(sealed.prefix(8) == HistoryCrypto.archiveEntryMagicV3, "\(relativePath)")
                    entries.append((relativePath, try HistoryCrypto.openArchiveEntry(
                        sealed,
                        key: keys.aeadKey,
                        archiveID: encryption.archiveID,
                        manifestDigest: Data(SHA256.hash(data: manifestBytes)),
                        relativePath: relativePath
                    )))
                }
                #expect(entries.contains { $0.relativePath == "history.json.enc" })

                // Turn it into what builds before this one wrote: version 2, with every entry in the earlier layout.
                manifest.formatVersion = 2
                let legacyManifestBytes = try ClipBookArchiveService.makeEncoder().encode(manifest)
                try legacyManifestBytes.write(to: manifestURL)
                for entry in entries {
                    try HistoryCrypto.sealLegacyArchiveEntry(
                        entry.plaintext,
                        key: keys.aeadKey,
                        archiveID: encryption.archiveID,
                        manifestDigest: Data(SHA256.hash(data: legacyManifestBytes)),
                        relativePath: entry.relativePath
                    ).write(to: folder.appendingPathComponent(entry.relativePath))
                }
                for entry in entries {
                    #expect(try Data(contentsOf: folder.appendingPathComponent(entry.relativePath)).prefix(8) == HistoryCrypto.archiveEntryMagic)
                }

                #expect(try service.inspect(at: folder) == ClipBookArchiveInspection(formatVersion: 2, isEncrypted: true))
                try service.verifyPassphrase(passphrase, at: folder)
                #expect(throws: ClipBookArchiveError.incorrectPassphrase) {
                    try service.verifyPassphrase("not the passphrase", at: folder)
                }

                let destSupport = try Self.makeSupportDirectory(in: workspace, named: "Dest")
                let dest = Self.makeStore(destSupport)
                defer { dest.close() }
                let result = try Self.makeService(destSupport).import(from: folder, into: dest, passphrase: passphrase)
                #expect(result.itemIDs == [item.id])
                let bundle = try #require(try dest.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                #expect(bundle.item.text == "version two edited")
                #expect(bundle.revisions.map(\.text) == ["version two body"])
            }
        }

        // MARK: Container layout

        @Test(arguments: [false, true])
        func singleFileExportIsPrivateCompactAndSmallerThanTheFolderForm(encrypted: Bool) throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let supportDirectory = try Self.makeSupportDirectory(in: workspace, named: "Support")
                let store = Self.makeStore(supportDirectory)
                defer { store.close() }
                let body = String(repeating: "compressible clipboard text ", count: 6_000)
                for index in 0..<3 {
                    try store.upsert(ClipboardItem.fixture(text: "\(index) \(body)", copiedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index))))
                }
                let service = Self.makeService(supportDirectory)
                let passphrase: String? = encrypted ? "compressed-passphrase" : nil

                let singleURL = workspace.appendingPathComponent("Single.clipbookarchive")
                let folderURL = workspace.appendingPathComponent("Folder.clipbookarchive", isDirectory: true)
                let loadItem: (ClipboardItem) throws -> ClipboardItem = { try store.loadingContent(of: $0, scope: .full) }
                let singleResult = try service.export(
                    items: try store.fetchAll(),
                    tags: [],
                    to: singleURL,
                    passphrase: passphrase,
                    loadItem: loadItem
                )
                let folderResult = try service.export(
                    items: try store.fetchAll(),
                    tags: [],
                    to: folderURL,
                    passphrase: passphrase,
                    containerFormat: .directoryBundle,
                    loadItem: loadItem
                )
                #expect(singleResult.itemCount == 3)
                #expect(folderResult.itemCount == 3)

                #expect(!Self.isDirectory(singleURL))
                #expect(try Self.permissions(of: singleURL) == 0o600)
                let singleBytes = try Data(contentsOf: singleURL)
                #expect(singleBytes.prefix(4) == Data("pbze".utf8))
                #expect(Self.isDirectory(folderURL))
                #expect(try Self.permissions(of: folderURL) == 0o700)
                let folderBytes = Self.totalRegularFileBytes(under: folderURL)
                let plaintextBytes = try store.fetchAll().reduce(0) { $0 + (try store.loadingContent(of: $1, scope: .full).text?.utf8.count ?? 0) }
                #expect(plaintextBytes > 400_000)
                // Both layouts compress the compressible payload well below its raw size.
                #expect(singleBytes.count < plaintextBytes / 4)
                if encrypted {
                    #expect(folderBytes < plaintextBytes / 4)
                    // Entries are compressed before they are sealed, so the packed file is the folder's size plus framing.
                    #expect(singleBytes.count <= folderBytes + 2_048)
                }

                #expect(try service.inspect(at: singleURL) == ClipBookArchiveInspection(formatVersion: encrypted ? 3 : 1, isEncrypted: encrypted))
                #expect(try service.inspect(at: folderURL) == ClipBookArchiveInspection(formatVersion: encrypted ? 3 : 1, isEncrypted: encrypted))

                let extracted = workspace.appendingPathComponent("Extracted", isDirectory: true)
                try Self.extract(singleURL, into: extracted)
                let manifestText = try String(contentsOf: extracted.appendingPathComponent("manifest.json"), encoding: .utf8)
                #expect(!manifestText.contains("\n"))
                let historyName = encrypted ? "history.json.enc" : "history.json"
                #expect(fileManager.fileExists(atPath: extracted.appendingPathComponent(historyName).path))
                if !encrypted {
                    let historyText = try String(contentsOf: extracted.appendingPathComponent("history.json"), encoding: .utf8)
                    #expect(!historyText.contains("\n"))
                    #expect(!historyText.contains("  \""))
                }
                for entry in try Self.listDirectory(extracted) {
                    let mode = try Self.permissions(of: extracted.appendingPathComponent(entry))
                    #expect(mode & 0o077 == 0, "\(entry) is readable by others")
                }

                for (label, url) in [("single", singleURL), ("folder", folderURL)] {
                    let destSupport = workspace.appendingPathComponent("Dest-\(label)", isDirectory: true)
                    try fileManager.createDirectory(at: destSupport, withIntermediateDirectories: true)
                    let destStore = Self.makeStore(destSupport)
                    defer { destStore.close() }
                    let result = try Self.makeService(destSupport).import(from: url, into: destStore, passphrase: passphrase)
                    #expect(result.itemCount == 3, "\(label) import")
                    #expect(Set(try destStore.fetchAll().compactMap(\.text)) == Set(try store.fetchAll().compactMap(\.text)))
                }
            }
        }

        @Test
        func exportPassingTheFolderOrFileLayoutReplacesTheOtherAndLeavesNoStagingSiblings() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let supportDirectory = try Self.makeSupportDirectory(in: workspace, named: "Support")
                let store = Self.makeStore(supportDirectory)
                defer { store.close() }
                try store.upsert(ClipboardItem.fixture(text: "layout switch"))
                let service = Self.makeService(supportDirectory)
                let outputDirectory = try Self.makeSupportDirectory(in: workspace, named: "Out")
                let target = outputDirectory.appendingPathComponent("Archive.clipbookarchive")

                try service.export(items: try store.fetchAll(), tags: [], to: target, containerFormat: .directoryBundle)
                #expect(Self.isDirectory(target))
                try service.export(items: try store.fetchAll(), tags: [], to: target)
                #expect(!Self.isDirectory(target))
                #expect(try Self.permissions(of: target) == 0o600)
                try service.export(items: try store.fetchAll(), tags: [], to: target, containerFormat: .directoryBundle)
                #expect(Self.isDirectory(target))
                #expect(try Self.permissions(of: target) == 0o700)
                try service.export(items: try store.fetchAll(), tags: [], to: target)
                #expect(!Self.isDirectory(target))

                #expect(try Self.listDirectory(outputDirectory) == ["Archive.clipbookarchive"])
                #expect(try Self.listDirectory(supportDirectory).filter { $0.hasPrefix(".export-staging-") }.isEmpty)
                let destSupport = try Self.makeSupportDirectory(in: workspace, named: "Dest")
                let destStore = Self.makeStore(destSupport)
                defer { destStore.close() }
                #expect(try Self.makeService(destSupport).import(from: target, into: destStore).itemCount == 1)
            }
        }

        @Test(arguments: [true, false])
        func replacingAnArchiveTargetAcrossTypesWorksWithAndWithoutRenameSwap(allowsRenameSwap: Bool) throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let parent = workspace.appendingPathComponent("Parent", isDirectory: true)
                let stagingParent = workspace.appendingPathComponent("Staging", isDirectory: true)
                try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
                try fileManager.createDirectory(at: stagingParent, withIntermediateDirectories: true)

                func makeFile(at url: URL, contents: String, mode: Int) throws {
                    try Data(contents.utf8).write(to: url)
                    try fileManager.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
                }
                func makeFolder(at url: URL, contents: String, mode: Int) throws {
                    try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
                    try Data(contents.utf8).write(to: url.appendingPathComponent("inner.txt"))
                    try fileManager.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
                }

                // file -> folder
                let destinationA = parent.appendingPathComponent("A.clipbookarchive")
                try makeFile(at: destinationA, contents: "old file", mode: 0o644)
                let stagedFolder = stagingParent.appendingPathComponent("A-staged", isDirectory: true)
                try makeFolder(at: stagedFolder, contents: "new folder", mode: 0o700)
                try ClipBookArchiveService.replaceArchiveTarget(at: destinationA, with: stagedFolder, allowsRenameSwap: allowsRenameSwap)
                #expect(Self.isDirectory(destinationA))
                #expect(try String(contentsOf: destinationA.appendingPathComponent("inner.txt"), encoding: .utf8) == "new folder")
                #expect(try Self.permissions(of: destinationA) == 0o700)
                #expect(!fileManager.fileExists(atPath: stagedFolder.path))

                // folder -> file
                let destinationB = parent.appendingPathComponent("B.clipbookarchive", isDirectory: true)
                try makeFolder(at: destinationB, contents: "old folder", mode: 0o755)
                let stagedFile = stagingParent.appendingPathComponent("B-staged")
                try makeFile(at: stagedFile, contents: "new file", mode: 0o600)
                try ClipBookArchiveService.replaceArchiveTarget(at: destinationB, with: stagedFile, allowsRenameSwap: allowsRenameSwap)
                #expect(!Self.isDirectory(destinationB))
                #expect(try String(contentsOf: destinationB, encoding: .utf8) == "new file")
                #expect(try Self.permissions(of: destinationB) == 0o600)
                #expect(!fileManager.fileExists(atPath: stagedFile.path))

                // file -> file
                let destinationC = parent.appendingPathComponent("C.clipbookarchive")
                try makeFile(at: destinationC, contents: "old", mode: 0o644)
                let stagedC = stagingParent.appendingPathComponent("C-staged")
                try makeFile(at: stagedC, contents: "new", mode: 0o600)
                try ClipBookArchiveService.replaceArchiveTarget(at: destinationC, with: stagedC, allowsRenameSwap: allowsRenameSwap)
                #expect(try String(contentsOf: destinationC, encoding: .utf8) == "new")
                #expect(try Self.permissions(of: destinationC) == 0o600)

                // folder -> folder
                let destinationD = parent.appendingPathComponent("D.clipbookarchive", isDirectory: true)
                try makeFolder(at: destinationD, contents: "old", mode: 0o755)
                let stagedD = stagingParent.appendingPathComponent("D-staged", isDirectory: true)
                try makeFolder(at: stagedD, contents: "new", mode: 0o700)
                try ClipBookArchiveService.replaceArchiveTarget(at: destinationD, with: stagedD, allowsRenameSwap: allowsRenameSwap)
                #expect(try String(contentsOf: destinationD.appendingPathComponent("inner.txt"), encoding: .utf8) == "new")
                #expect(try Self.permissions(of: destinationD) == 0o700)

                // nothing else is left next to the targets or in the staging folder
                #expect(try Self.listDirectory(parent) == ["A.clipbookarchive", "B.clipbookarchive", "C.clipbookarchive", "D.clipbookarchive"])
                #expect(try Self.listDirectory(stagingParent).isEmpty)
            }
        }

        @Test(arguments: [true, false])
        func replacingASymbolicLinkDestinationIsRefusedAndLeavesTheLinkTargetUntouched(allowsRenameSwap: Bool) throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let outside = workspace.appendingPathComponent("outside.txt")
                try Data("outside".utf8).write(to: outside)
                let link = workspace.appendingPathComponent("Link.clipbookarchive")
                try fileManager.createSymbolicLink(at: link, withDestinationURL: outside)
                let staged = workspace.appendingPathComponent("staged")
                try Data("staged".utf8).write(to: staged)

                #expect(throws: ClipBookArchiveError.invalidAssetPath("Link.clipbookarchive")) {
                    try ClipBookArchiveService.replaceArchiveTarget(at: link, with: staged, allowsRenameSwap: allowsRenameSwap)
                }
                #expect(try String(contentsOf: outside, encoding: .utf8) == "outside")
                #expect((try? fileManager.destinationOfSymbolicLink(atPath: link.path)) == outside.path)
                #expect(fileManager.fileExists(atPath: staged.path))

                // An export through the service is refused the same way.
                let supportDirectory = try Self.makeSupportDirectory(in: workspace, named: "Support")
                let store = Self.makeStore(supportDirectory)
                defer { store.close() }
                try store.upsert(ClipboardItem.fixture(text: "link export"))
                let service = Self.makeService(supportDirectory)
                for format in [ClipBookArchiveContainerFormat.compressedSingleFile, .directoryBundle] {
                    #expect(throws: ClipBookArchiveError.invalidAssetPath("Link.clipbookarchive")) {
                        try service.export(items: try store.fetchAll(), tags: [], to: link, containerFormat: format)
                    }
                    #expect(try String(contentsOf: outside, encoding: .utf8) == "outside")
                }
                #expect(try Self.listDirectory(workspace).filter { $0.contains(".tmp-") || $0.contains(".backup-") }.isEmpty)
            }
        }

        // MARK: Revision history privacy

        struct PrivacyMatrix {
            var text: ClipboardItem
            var html: ClipboardItem
            var image: ClipboardItem
            var link: ClipboardItem
            var plain: ClipboardItem
            var secret: String

            var sensitiveItems: [ClipboardItem] { [text, html, image, link] }
            var allIDs: [UUID] { [text.id, html.id, image.id, link.id, plain.id] }
        }

        static let secretToken = ["sk-", "proj-", "RevisionMatrix", "9f8e7d6c5b4a3210ZYXW"].joined()
        static let htmlSecret = ["<a href=\"https://u", ":", "pass12345", "@example.com\">link</a>"].joined()
        static let imageTitleCanary = "Internal Key Backup"
        static let linkTitleCanary = "Internal Status"

        static func seedPrivacyMatrix(_ store: GRDBHistoryStore, supportDirectory: URL) throws -> PrivacyMatrix {
            let imagesDirectory = supportDirectory.appendingPathComponent("Images", isDirectory: true)
            try fileManager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)

            // A text secret that was redacted and marked not sensitive.
            let text = ClipboardItem.fixture(text: secretToken)
            try store.upsert(text)
            try Revisions.mutate(store, text.id) { $0.text = "redacted first" }
            try Revisions.mutate(store, text.id) { $0.text = "redacted second" }
            _ = try store.setSensitivity(.notSensitive, for: text.id)

            // A secret that lives only in the HTML.
            let html = ClipboardItem.fixture(kind: .richText, text: "link", html: htmlSecret)
            try store.upsert(html)
            try Revisions.mutate(store, html.id) {
                $0.setFormatting(html: nil, rtfData: nil)
                $0.text = "link edited"
            }
            try Revisions.mutate(store, html.id) { $0.text = "link edited again" }

            // A renamed image whose OCR text holds the secret.
            let imageID = UUID()
            let imageURL = imagesDirectory.appendingPathComponent("\(imageID.uuidString).png")
            try TestSupport.makePNGData(pixelWidth: 16, pixelHeight: 16, color: .systemOrange).write(to: imageURL)
            let image = ClipboardItem.fixture(
                id: imageID,
                kind: .image,
                title: imageTitleCanary,
                text: "key \(secretToken)",
                assetPath: imageURL.path
            )
            _ = try store.saveAndReconcileItem(image, convertingExternalAssets: true)
            try Revisions.mutate(store, imageID) { $0.title = "Renamed" }
            try Revisions.mutate(store, imageID) { $0.title = "Renamed again" }

            // A starred link whose preview description holds the secret.
            let link = ClipboardItem.fixture(
                kind: .link,
                title: linkTitleCanary,
                text: "https://example.com/status",
                isFavorite: true,
                linkPreviewDetails: LinkPreviewDetails(
                    url: "https://example.com/status",
                    title: "Status",
                    description: "token \(secretToken)",
                    imagePath: nil,
                    faviconPath: nil,
                    fetchedAt: Date(timeIntervalSince1970: 1_700_000_100)
                )
            )
            try store.upsert(link)
            try Revisions.mutate(store, link.id) { $0.title = "https://example.com" }
            try Revisions.mutate(store, link.id) { $0.title = "https://example.com/final" }

            // An ordinary rich-text item with plain revisions.
            let plain = ClipboardItem.fixture(kind: .richText, text: "one", html: "<b>one</b>")
            try store.upsert(plain)
            try Revisions.mutate(store, plain.id) {
                $0.text = "two"
                $0.setFormatting(html: "<b>two</b>", rtfData: nil)
            }
            try Revisions.mutate(store, plain.id) {
                $0.text = "three"
                $0.setFormatting(html: "<b>three</b>", rtfData: nil)
            }
            return PrivacyMatrix(text: text, html: html, image: image, link: link, plain: plain, secret: secretToken)
        }

        /// The revision entries of every item in a plain history file, as one string.
        static func revisionJSON(inHistoryAt url: URL) throws -> String {
            let items = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
            var pieces: [String] = []
            for item in items {
                guard let revisions = item["revisions"] else { continue }
                let data = try JSONSerialization.data(withJSONObject: revisions, options: [.sortedKeys, .withoutEscapingSlashes])
                pieces.append(String(decoding: data, as: UTF8.self))
            }
            return pieces.joined(separator: "\n")
        }

        static func exportWithRevisions(
            _ store: GRDBHistoryStore,
            ids: [UUID],
            service: ClipBookArchiveService,
            to url: URL,
            passphrase: String?,
            containerFormat: ClipBookArchiveContainerFormat = .compressedSingleFile
        ) throws -> ClipBookArchiveExportResult {
            try service.export(
                itemIDs: ids,
                tags: [],
                to: url,
                passphrase: passphrase,
                includesRevisionHistory: true,
                containerFormat: containerFormat,
                loadBundle: { try store.fetchExportableItemBundle(id: $0, includesRevisions: true) }
            )
        }

        @Test
        func revisionHistoryPrivacyMatrixStripsSensitiveRevisionsFromPlainArchivesAndKeepsThemSealedInEncryptedOnes() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let sourceSupport = try Self.makeSupportDirectory(in: workspace, named: "Source")
                let source = Self.makeStore(sourceSupport)
                defer { source.close() }
                let matrix = try Self.seedPrivacyMatrix(source, supportDirectory: sourceSupport)
                let service = Self.makeService(sourceSupport)

                // The source holds a sensitive original for every secret-bearing item and none for the plain one.
                for item in matrix.sensitiveItems {
                    let revisions = try #require(try source.fetchExportableItemBundle(id: item.id, includesRevisions: true)).revisions
                    #expect(revisions.first?.summary.isSensitive == true, "item \(item.kind) original should be sensitive")
                }
                let plainSource = try #require(try source.fetchExportableItemBundle(id: matrix.plain.id, includesRevisions: true))
                #expect(plainSource.revisions.count == 2)
                #expect(plainSource.revisions.allSatisfy { !$0.summary.isSensitive })

                // Plain (v1) archive: the sensitive revisions are left out.
                let v1URL = workspace.appendingPathComponent("V1.clipbookarchive", isDirectory: true)
                let v1Result = try Self.exportWithRevisions(source, ids: matrix.allIDs, service: service, to: v1URL, passphrase: nil, containerFormat: .directoryBundle)
                #expect(v1Result.itemCount == 5)
                let v1History = try String(contentsOf: v1URL.appendingPathComponent("history.json"), encoding: .utf8)
                #expect(!v1History.contains("\"isSensitive\""))
                let v1Revisions = try Self.revisionJSON(inHistoryAt: v1URL.appendingPathComponent("history.json"))
                for canary in [matrix.secret, Self.imageTitleCanary, Self.linkTitleCanary, "pass12345"] {
                    #expect(!v1Revisions.contains(canary), "\(canary) leaked into v1 revisions")
                }
                #expect(v1Revisions.contains("<b>one<\\/b>") || v1Revisions.contains("<b>one</b>"))
                #expect(v1Revisions.contains("redacted first"))

                let v1Support = try Self.makeSupportDirectory(in: workspace, named: "V1Dest")
                let v1Dest = Self.makeStore(v1Support)
                defer { v1Dest.close() }
                #expect(try Self.makeService(v1Support).import(from: v1URL, into: v1Dest).itemCount == 5)
                for item in matrix.sensitiveItems {
                    let bundle = try #require(try v1Dest.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                    #expect(bundle.revisions.allSatisfy { !$0.summary.isSensitive })
                    #expect(bundle.revisions.allSatisfy { $0.summary.title != Self.imageTitleCanary && $0.summary.title != Self.linkTitleCanary })
                    #expect(bundle.revisions.allSatisfy { !($0.text ?? "").contains(matrix.secret) && !($0.html ?? "").contains("pass12345") })
                }
                let v1Text = try #require(try v1Dest.fetchExportableItemBundle(id: matrix.text.id, includesRevisions: true))
                #expect(v1Text.revisions.map(\.text) == ["redacted first"])
                let v1Plain = try #require(try v1Dest.fetchExportableItemBundle(id: matrix.plain.id, includesRevisions: true))
                #expect(v1Plain.revisions.map(\.text) == ["one", "two"])
                #expect(v1Plain.revisions.map(\.html) == ["<b>one</b>", "<b>two</b>"])
                #expect(v1Plain.revisions.allSatisfy { $0.summary.kind == .richText })
                #expect(try v1Dest.fetchAll().allSatisfy { !$0.holdsSensitiveRevisionContent })

                // Encrypted (v2) archive: every revision round-trips, sealed.
                let passphrase = "revision-privacy-passphrase"
                let v2URL = workspace.appendingPathComponent("V2.clipbookarchive")
                let v2Result = try Self.exportWithRevisions(source, ids: matrix.allIDs, service: service, to: v2URL, passphrase: passphrase)
                #expect(v2Result.itemCount == 5)
                let v2Bytes = try Data(contentsOf: v2URL)
                for canary in [matrix.secret, Self.imageTitleCanary, Self.linkTitleCanary, "pass12345"] {
                    #expect(v2Bytes.range(of: Data(canary.utf8)) == nil, "\(canary) is cleartext in the v2 archive")
                }

                let v2Support = try Self.makeSupportDirectory(in: workspace, named: "V2Dest")
                let v2Dest = Self.makeStore(v2Support)
                defer { v2Dest.close() }
                #expect(try Self.makeService(v2Support).import(from: v2URL, into: v2Dest, passphrase: passphrase).itemCount == 5)

                let sourceCounts = try Dictionary(uniqueKeysWithValues: matrix.allIDs.map {
                    ($0, try #require(try source.fetchExportableItemBundle(id: $0, includesRevisions: true)).revisions.count)
                })
                for id in matrix.allIDs {
                    let bundle = try #require(try v2Dest.fetchExportableItemBundle(id: id, includesRevisions: true))
                    #expect(bundle.revisions.count == sourceCounts[id], "revision count for \(id)")
                }
                let importedByID = Dictionary(uniqueKeysWithValues: try v2Dest.fetchAll().map { ($0.id, $0) })
                for item in matrix.sensitiveItems {
                    let bundle = try #require(try v2Dest.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                    #expect(bundle.revisions.first?.summary.isSensitive == true)
                    #expect(importedByID[item.id]?.holdsSensitiveRevisionContent == true)
                }
                #expect(importedByID[matrix.plain.id]?.holdsSensitiveRevisionContent != true)
                let v2Text = try #require(try v2Dest.fetchExportableItemBundle(id: matrix.text.id, includesRevisions: true))
                #expect(v2Text.revisions.first?.text == matrix.secret)
                #expect(v2Text.revisions.dropFirst().allSatisfy { $0.summary.sensitivity == .notSensitive || !$0.summary.isSensitive })
                let v2Image = try #require(try v2Dest.fetchExportableItemBundle(id: matrix.image.id, includesRevisions: true))
                #expect(v2Image.revisions.first?.summary.title == Self.imageTitleCanary)
                let v2Link = try #require(try v2Dest.fetchExportableItemBundle(id: matrix.link.id, includesRevisions: true))
                #expect(v2Link.revisions.first?.summary.title == Self.linkTitleCanary)

                let dbURL = TestSupport.historyDatabaseURL(in: v2Support)
                var sensitivePattern: [String: [Bool]] = [:]
                for (label, id) in [("text", matrix.text.id), ("html", matrix.html.id), ("image", matrix.image.id), ("link", matrix.link.id), ("plain", matrix.plain.id)] {
                    sensitivePattern[label] = try #require(try v2Dest.fetchExportableItemBundle(id: id, includesRevisions: true)).revisions.map(\.summary.isSensitive)
                }
                let sourcePattern = try Dictionary(uniqueKeysWithValues: [("text", matrix.text.id), ("html", matrix.html.id), ("image", matrix.image.id), ("link", matrix.link.id), ("plain", matrix.plain.id)].map {
                    ($0.0, try #require(try source.fetchExportableItemBundle(id: $0.1, includesRevisions: true)).revisions.map(\.summary.isSensitive))
                })
                #expect(sensitivePattern == sourcePattern)
                let sealedSensitiveRows = try Revisions.count(at: dbURL, "clip_revisions", where: "isSensitive = 1 AND isEncrypted = 1")
                #expect(sealedSensitiveRows == sourcePattern.values.reduce(0) { $0 + $1.filter { $0 }.count })
                #expect(try Revisions.count(at: dbURL, "clip_revisions", where: "isSensitive = 1 AND isEncrypted = 0") == 0)
                v2Dest.flushPendingFreePageRelease()
                try TestSupport.expectNoPlaintext([Self.imageTitleCanary, Self.linkTitleCanary, matrix.secret, "pass12345"], inDatabaseAt: v2Support)

                // Exporting the imported history without a passphrase strips the sensitive revisions again.
                let reexportURL = workspace.appendingPathComponent("Reexport.clipbookarchive", isDirectory: true)
                try Self.exportWithRevisions(v2Dest, ids: matrix.allIDs, service: Self.makeService(v2Support), to: reexportURL, passphrase: nil, containerFormat: .directoryBundle)
                let reexported = try String(contentsOf: reexportURL.appendingPathComponent("history.json"), encoding: .utf8)
                #expect(!reexported.contains("\"isSensitive\""))
                let reexportedRevisions = try Self.revisionJSON(inHistoryAt: reexportURL.appendingPathComponent("history.json"))
                for canary in [matrix.secret, Self.imageTitleCanary, Self.linkTitleCanary, "pass12345"] {
                    #expect(!reexportedRevisions.contains(canary), "\(canary) leaked into the re-export")
                }
                #expect(reexportedRevisions.contains("<b>one<\\/b>") || reexportedRevisions.contains("<b>one</b>"))
            }
        }

        @Test
        func droppingSensitiveRevisionsOnImportLeavesNoRowsAndNoBytesInTheDatabase() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let sourceSupport = try Self.makeSupportDirectory(in: workspace, named: "Source")
                let source = Self.makeStore(sourceSupport)
                defer { source.close() }
                let secret = Self.secretToken
                let item = ClipboardItem.fixture(text: secret)
                try source.upsert(item)
                try Revisions.mutate(source, item.id) { $0.text = "scrubbed" }
                _ = try source.setSensitivity(.notSensitive, for: item.id)
                let sourceBundle = try #require(try source.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                #expect(sourceBundle.revisions.count == 1)
                #expect(sourceBundle.revisions[0].summary.isSensitive)

                let passphrase = "drop-sensitive-passphrase"
                let archiveURL = workspace.appendingPathComponent("Sensitive.clipbookarchive")
                try Self.exportWithRevisions(source, ids: [item.id], service: Self.makeService(sourceSupport), to: archiveURL, passphrase: passphrase)

                let destSupport = try Self.makeSupportDirectory(in: workspace, named: "Dest")
                let dest = Self.makeStore(destSupport)
                defer { dest.close() }
                let result = try Self.makeService(destSupport).import(
                    from: archiveURL,
                    into: dest,
                    passphrase: passphrase,
                    dropsSensitiveRevisions: true
                )
                #expect(result.itemCount == 1)
                let imported = try #require(try dest.fetchAll().first)
                #expect(try dest.loadingContent(of: imported, scope: .full).text == "scrubbed")
                #expect(imported.holdsSensitiveRevisionContent == false)
                let dbURL = TestSupport.historyDatabaseURL(in: destSupport)
                #expect(try Revisions.count(at: dbURL, "clip_revisions") == 0)
                #expect(try Revisions.count(at: dbURL, "clip_revision_blobs") == 0)
                dest.flushPendingFreePageRelease()
                try TestSupport.expectNoPlaintext([secret], inDatabaseAt: destSupport)

                // Without the flag the same archive keeps the sealed revision.
                let keepSupport = try Self.makeSupportDirectory(in: workspace, named: "Keep")
                let keep = Self.makeStore(keepSupport)
                defer { keep.close() }
                _ = try Self.makeService(keepSupport).import(from: archiveURL, into: keep, passphrase: passphrase)
                #expect(try Revisions.count(at: TestSupport.historyDatabaseURL(in: keepSupport), "clip_revisions") == 1)
            }
        }

        @Test
        func importingAnArchiveWithoutHistoryKeepsTheRevisionsOfTheMatchingLocalItem() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let support = try Self.makeSupportDirectory(in: workspace, named: "Local")
                let store = Self.makeStore(support)
                defer { store.close() }
                let item = ClipboardItem.fixture(text: "plain start")
                try store.upsert(item)

                // The default export carries no revisions.
                let archiveURL = workspace.appendingPathComponent("Plain.clipbookarchive")
                _ = try Self.makeService(support).export(
                    itemIDs: [item.id],
                    tags: [],
                    to: archiveURL,
                    loadBundle: { try store.fetchExportableItemBundle(id: $0, includesRevisions: false) }
                )

                // The item is modified afterwards, and one of its revisions is sealed.
                try Revisions.mutate(store, item.id) { $0.text = Self.secretToken }
                try Revisions.mutate(store, item.id) { $0.text = "plain end" }
                let dbURL = TestSupport.historyDatabaseURL(in: support)
                let revisionRowsBefore = try Revisions.count(at: dbURL, "clip_revisions")
                let sealedRowsBefore = try Revisions.count(at: dbURL, "clip_revisions", where: "isEncrypted = 1")
                let headerBefore = try #require(try store.fetchActiveItemHeader(id: item.id))
                #expect(revisionRowsBefore == 2)
                #expect(sealedRowsBefore == 1)

                _ = try Self.makeService(support).import(from: archiveURL, into: store)

                #expect(try Revisions.count(at: dbURL, "clip_revisions") == revisionRowsBefore)
                #expect(try Revisions.count(at: dbURL, "clip_revisions", where: "isEncrypted = 1") == sealedRowsBefore)
                let headerAfter = try #require(try store.fetchActiveItemHeader(id: item.id))
                #expect(headerAfter.modifiedAt == headerBefore.modifiedAt)
                #expect(headerAfter.revisionCount == headerBefore.revisionCount)
                #expect(headerAfter.hasSensitiveRevisions == headerBefore.hasSensitiveRevisions)
                #expect(try store.fetchRevisions(for: item.id).map(\.sequence) == [1, 0])
            }
        }

        @Test
        func importingASensitiveItemWithoutHistorySealsTheRevisionsTheLocalItemKeeps() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let canary = "plain-revision-canary-7731"
                let id = UUID()

                let sourceSupport = try Self.makeSupportDirectory(in: workspace, named: "Source")
                let source = Self.makeStore(sourceSupport)
                defer { source.close() }
                try source.upsert(ClipboardItem.fixture(id: id, text: "imported body", sensitivity: .sensitive))
                let archiveURL = workspace.appendingPathComponent("Sensitive.clipbookarchive")
                _ = try Self.makeService(sourceSupport).export(
                    itemIDs: [id],
                    tags: [],
                    to: archiveURL,
                    loadBundle: { try source.fetchExportableItemBundle(id: $0, includesRevisions: false) }
                )

                let support = try Self.makeSupportDirectory(in: workspace, named: "Local")
                let store = Self.makeStore(support)
                defer { store.close() }
                try store.upsert(ClipboardItem.fixture(id: id, text: "local start"))
                try Revisions.mutate(store, id) { $0.text = "\(canary) middle" }
                try Revisions.mutate(store, id) { $0.text = "local end" }
                let dbURL = TestSupport.historyDatabaseURL(in: support)
                #expect(try Revisions.count(at: dbURL, "clip_revisions", where: "isEncrypted = 0") == 2)

                _ = try Self.makeService(support).import(from: archiveURL, into: store)

                #expect(try Revisions.count(at: dbURL, "clip_revisions") == 2)
                #expect(try Revisions.count(at: dbURL, "clip_revisions", where: "isEncrypted = 0") == 0)
                let header = try #require(try store.fetchActiveItemHeader(id: id))
                #expect(header.hasSensitiveRevisions == true)
                store.flushPendingFreePageRelease()
                try TestSupport.expectNoPlaintext([canary], inDatabaseAt: support)
            }
        }

        /// Exports a plain archive of an item with `archivedText`, then changes the
        /// item in a store of its own to "B" and "C", and returns the store, the
        /// item and the archive.
        private static func makeModifiedLocalItem(
            in workspace: URL,
            archivedText: String
        ) throws -> (support: URL, store: GRDBHistoryStore, id: UUID, archive: URL) {
            let support = try makeSupportDirectory(in: workspace, named: "Local")
            let store = makeStore(support)
            let item = ClipboardItem.fixture(text: "A")
            try store.upsert(item)
            let archiveURL = workspace.appendingPathComponent("Plain.clipbookarchive")
            var archived = item
            archived.text = archivedText
            let archiveSource = makeStore(try makeSupportDirectory(in: workspace, named: "Archive"))
            defer { archiveSource.close() }
            try archiveSource.upsert(archived)
            _ = try makeService(support).export(
                itemIDs: [item.id],
                tags: [],
                to: archiveURL,
                loadBundle: { try archiveSource.fetchExportableItemBundle(id: $0, includesRevisions: false) }
            )
            try Revisions.mutate(store, item.id) { $0.text = "B" }
            try Revisions.mutate(store, item.id) { $0.text = "C" }
            return (support, store, item.id, archiveURL)
        }

        @Test
        func importingAnArchiveWithoutHistorySavesTheContentItReplacesAsARevision() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let local = try Self.makeModifiedLocalItem(in: workspace, archivedText: "A")
                defer { local.store.close() }
                #expect(try local.store.fetchRevisions(for: local.id).map(\.sequence) == [1, 0])

                _ = try Self.makeService(local.support).import(
                    from: local.archive, into: local.store, revisionLimit: .unlimited
                )

                let header = try #require(try local.store.fetchActiveItemHeader(id: local.id))
                #expect(try local.store.loadingContent(of: header, scope: .body).text == "A")
                #expect(header.revisionCount == 3)
                #expect(header.modifiedAt != nil)
                let revisions = try local.store.fetchRevisions(for: local.id)
                #expect(revisions.map(\.sequence) == [2, 1, 0])
                #expect(revisions.first?.action == .edit)

                // Revert Last Change brings back the content the import replaced.
                let reverted = try #require(try local.store.revert(
                    clipID: local.id, toSequence: 2, convertingExternalAssets: false
                ))
                #expect(try local.store.loadingContent(of: reverted.item, scope: .body).text == "C")
            }
        }

        @Test
        func importingAnArchiveWithTheSameContentSavesNoRevision() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let local = try Self.makeModifiedLocalItem(in: workspace, archivedText: "C")
                defer { local.store.close() }
                let modifiedAtBefore = try #require(try local.store.fetchActiveItemHeader(id: local.id)).modifiedAt

                _ = try Self.makeService(local.support).import(
                    from: local.archive, into: local.store, revisionLimit: .unlimited
                )

                #expect(try local.store.fetchRevisions(for: local.id).map(\.sequence) == [1, 0])
                #expect(try #require(try local.store.fetchActiveItemHeader(id: local.id)).modifiedAt == modifiedAtBefore)
            }
        }

        @Test
        func importingWithTheHistoryOffSavesNoRevisionOfTheContentItReplaces() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let local = try Self.makeModifiedLocalItem(in: workspace, archivedText: "A")
                defer { local.store.close() }
                let modifiedAtBefore = try #require(try local.store.fetchActiveItemHeader(id: local.id)).modifiedAt

                _ = try Self.makeService(local.support).import(
                    from: local.archive, into: local.store, revisionLimit: .off
                )

                let header = try #require(try local.store.fetchActiveItemHeader(id: local.id))
                #expect(try local.store.loadingContent(of: header, scope: .body).text == "A")
                #expect(header.modifiedAt == modifiedAtBefore)
                #expect(try local.store.fetchRevisions(for: local.id).map(\.sequence) == [1, 0])
            }
        }

        @Test
        func importingAnArchiveWithHistoryReplacesTheRevisionsOfTheMatchingLocalItem() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let support = try Self.makeSupportDirectory(in: workspace, named: "Local")
                let store = Self.makeStore(support)
                defer { store.close() }
                let item = ClipboardItem.fixture(text: "archived start")
                try store.upsert(item)
                try Revisions.mutate(store, item.id) { $0.text = "archived middle" }
                try Revisions.mutate(store, item.id) { $0.text = "archived end" }
                let archiveURL = workspace.appendingPathComponent("History.clipbookarchive")
                _ = try Self.exportWithRevisions(
                    store, ids: [item.id], service: Self.makeService(support), to: archiveURL, passphrase: nil
                )
                let archivedRevisions = try #require(try store.fetchExportableItemBundle(id: item.id, includesRevisions: true)).revisions

                // The local item now has a different history.
                _ = try store.replaceRevisions(
                    [Self.revisionSnapshot(0, text: "local only")],
                    for: item.id,
                    modifiedAt: Date(timeIntervalSince1970: 1_700_002_000),
                    lastAction: .edit,
                    lastTransformRawValue: nil
                )
                #expect(try store.fetchRevisions(for: item.id).count == 1)

                _ = try Self.makeService(support).import(from: archiveURL, into: store)

                let imported = try #require(try store.fetchExportableItemBundle(id: item.id, includesRevisions: true)).revisions
                #expect(imported.map(\.text) == archivedRevisions.map(\.text))
                #expect(imported.count == archivedRevisions.count)
                #expect(!imported.contains { $0.text == "local only" })
            }
        }

        // MARK: Malicious and damaged archives

        @Test
        func emptyAndNonArchiveFilesAreCorruptedNotMissing() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let supportDirectory = try Self.makeSupportDirectory(in: workspace, named: "Support")
                let store = Self.makeStore(supportDirectory)
                defer { store.close() }
                let service = Self.makeService(supportDirectory)

                let payloads: [(String, Data)] = [
                    ("empty", Data()),
                    ("gzip", Data([0x1F, 0x8B, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03, 0x4B, 0x4C])),
                    ("xz", Data([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00, 0x00, 0x04, 0xE6, 0xD6, 0xB4, 0x46])),
                    ("garbage", Data((0..<256).map { UInt8(($0 * 37 + 11) & 0xFF) })),
                    ("text", Data("not an archive at all".utf8)),
                ]
                for (name, bytes) in payloads {
                    let url = workspace.appendingPathComponent("\(name).clipbookarchive")
                    try bytes.write(to: url)
                    #expect(throws: ClipBookArchiveError.corruptedArchive, "\(name) import") {
                        try service.import(from: url, into: store)
                    }
                    #expect(throws: ClipBookArchiveError.corruptedArchive, "\(name) inspect") {
                        try service.inspect(at: url)
                    }
                }
                #expect(try store.fetchAll().isEmpty)

                // A truncated real archive is damaged, not absent.
                let realURL = workspace.appendingPathComponent("Real.clipbookarchive")
                try store.upsert(ClipboardItem.fixture(text: "truncate me " + String(repeating: "x", count: 4_000)))
                try service.export(items: try store.fetchAll(), tags: [], to: realURL)
                let realBytes = try Data(contentsOf: realURL)
                let truncatedURL = workspace.appendingPathComponent("Truncated.clipbookarchive")
                try realBytes.prefix(realBytes.count / 2).write(to: truncatedURL)
                let destSupport = try Self.makeSupportDirectory(in: workspace, named: "Dest")
                let dest = Self.makeStore(destSupport)
                defer { dest.close() }
                var thrown: Error?
                do { _ = try Self.makeService(destSupport).import(from: truncatedURL, into: dest) } catch { thrown = error }
                #expect(thrown != nil)
                #expect(try dest.fetchAll().isEmpty)

                // A path that does not exist is the missing-file case.
                let missing = workspace.appendingPathComponent("Nope.clipbookarchive")
                #expect(throws: ClipBookArchiveError.missingFile("Nope.clipbookarchive")) {
                    try service.import(from: missing, into: store)
                }
            }
        }

        @Test
        func archivesWithMoreThanTheHeaderCapAreRefused() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let outcome = try Self.importCrafted(in: workspace, name: "ManyHeaders") { stream in
                    for _ in 0..<(ClipBookArchiveService.maxArchiveHeaderCount + 1) {
                        let header = ArchiveHeader()
                        header.append(.string(key: ArchiveHeader.FieldKey("PAT"), value: "."))
                        header.append(.uint(key: ArchiveHeader.FieldKey("TYP"), value: UInt64(ArchiveHeader.EntryType.directory.rawValue)))
                        try stream.writeHeader(header)
                    }
                }
                #expect(outcome.error as? ClipBookArchiveError == .archiveLimitExceeded)
                #expect(outcome.itemCount == 0)
            }
        }

        @Test
        func caseCollisionsSymlinksLinksAndPipesAreRejectedAsInvalidAssetPaths() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let cases: [(String, [CraftedEntry])] = [
                    ("caseCollision", [
                        CraftedEntry(path: "assets/images/Photo.png", data: Data("a".utf8)),
                        CraftedEntry(path: "assets/images/photo.png", data: Data("b".utf8)),
                    ]),
                    ("symlinkEntry", [
                        CraftedEntry(path: "assets/images/link.png", type: .link, linkTarget: "/etc/hosts"),
                    ]),
                    ("regularFileWithLinkField", [
                        CraftedEntry(path: "assets/images/sneaky.png", data: Data("x".utf8), linkTarget: "/etc/hosts"),
                    ]),
                    ("fifo", [
                        CraftedEntry(path: "assets/images/pipe.png", type: .fifo),
                    ]),
                    ("dotPath", [
                        CraftedEntry(path: ".", data: Data("x".utf8)),
                    ]),
                ]
                for (name, entries) in cases {
                    let outcome = try Self.importCrafted(in: workspace, name: name) { stream in
                        for entry in entries { try Self.writeCrafted(entry, to: stream) }
                    }
                    let error = outcome.error as? ClipBookArchiveError
                    if case .invalidAssetPath = error {
                        // expected
                    } else {
                        Issue.record("\(name) threw \(String(describing: outcome.error))")
                    }
                    #expect(outcome.itemCount == 0, "\(name) imported items")
                }
            }
        }

        @Test(arguments: ["../escape.txt", "/absolute.txt", "a//b.txt", "assets/../../escape.txt"])
        func pathsThatEscapeOrAreMalformedAreRejectedByTheDecoder(path: String) throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let outcome = try Self.importCrafted(in: workspace, name: "path") { stream in
                    try Self.writeCrafted(CraftedEntry(path: path, data: Data("escape".utf8)), to: stream)
                }
                #expect(outcome.error as? ClipBookArchiveError == .corruptedArchive, "\(path)")
                #expect(outcome.itemCount == 0)
                let escaped = workspace.appendingPathComponent("escape.txt")
                #expect(!fileManager.fileExists(atPath: escaped.path))
                #expect(!fileManager.fileExists(atPath: "/absolute.txt"))
            }
        }

        // MARK: Staging sweep

        @Test
        func launchSweepRemovesLeftoverStagingFoldersButNotLinksOrFiles() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let supportDirectory = try Self.makeSupportDirectory(in: workspace, named: "Support")
                let outside = try Self.makeSupportDirectory(in: workspace, named: "Outside")
                let sentinel = outside.appendingPathComponent("sentinel.txt")
                try Data("keep me".utf8).write(to: sentinel)

                func plantFolders() throws -> [String] {
                    var names: [String] = []
                    for prefix in [".export-staging-", ".import-extract-", ".import-rollback-"] {
                        let folder = supportDirectory.appendingPathComponent("\(prefix)\(UUID().uuidString)", isDirectory: true)
                        try fileManager.createDirectory(at: folder.appendingPathComponent("nested", isDirectory: true), withIntermediateDirectories: true)
                        try Data("leftover".utf8).write(to: folder.appendingPathComponent("nested/history.json"))
                        names.append(folder.lastPathComponent)
                    }
                    return names
                }

                let linkName = ".export-staging-link"
                try fileManager.createSymbolicLink(at: supportDirectory.appendingPathComponent(linkName), withDestinationURL: outside)
                let fileName = ".import-extract-file"
                try Data("plain file".utf8).write(to: supportDirectory.appendingPathComponent(fileName))
                let bystander = supportDirectory.appendingPathComponent("Images", isDirectory: true)
                try fileManager.createDirectory(at: bystander, withIntermediateDirectories: true)
                let unrelated = supportDirectory.appendingPathComponent(".other-staging-keep", isDirectory: true)
                try fileManager.createDirectory(at: unrelated, withIntermediateDirectories: true)

                // Called directly.
                let planted = try plantFolders()
                ClipBookArchiveService.sweepLeftoverStagingDirectories(in: supportDirectory)
                for name in planted {
                    #expect(!fileManager.fileExists(atPath: supportDirectory.appendingPathComponent(name).path), "\(name) survived the sweep")
                }
                #expect((try? fileManager.destinationOfSymbolicLink(atPath: supportDirectory.appendingPathComponent(linkName).path)) == outside.path)
                #expect(fileManager.fileExists(atPath: sentinel.path))
                #expect(fileManager.fileExists(atPath: supportDirectory.appendingPathComponent(fileName).path))
                #expect(fileManager.fileExists(atPath: bystander.path))
                #expect(fileManager.fileExists(atPath: unrelated.path))

                // Opening the store runs the same sweep.
                let plantedAtOpen = try plantFolders()
                let store = Self.makeStore(supportDirectory)
                defer { store.close() }
                _ = try store.fetchAll()
                for name in plantedAtOpen {
                    #expect(!fileManager.fileExists(atPath: supportDirectory.appendingPathComponent(name).path), "\(name) survived the store opening")
                }
                #expect((try? fileManager.destinationOfSymbolicLink(atPath: supportDirectory.appendingPathComponent(linkName).path)) == outside.path)
                #expect(fileManager.fileExists(atPath: sentinel.path))
                #expect(fileManager.fileExists(atPath: supportDirectory.appendingPathComponent(fileName).path))
                #expect(fileManager.fileExists(atPath: unrelated.path))
            }
        }

        // MARK: Framed archive entries

        struct EntryKit {
            var key = SymmetricKey(size: .bits256)
            var archiveID = UUID()
            var manifestDigest = Data(SHA256.hash(data: Data("manifest".utf8)))
            var path = "history.json.enc"

            func seal(_ plaintext: Data) throws -> Data {
                try HistoryCrypto.sealArchiveEntry(plaintext, key: key, archiveID: archiveID, manifestDigest: manifestDigest, relativePath: path)
            }

            func sealLegacy(_ plaintext: Data) throws -> Data {
                try HistoryCrypto.sealLegacyArchiveEntry(plaintext, key: key, archiveID: archiveID, manifestDigest: manifestDigest, relativePath: path)
            }

            func open(_ blob: Data, maxOutputBytes: Int = HistoryCrypto.maxArchiveEntryPlaintextBytes, willProduceOutput: ((Int) throws -> Void)? = nil) throws -> Data {
                try HistoryCrypto.openArchiveEntry(
                    blob,
                    key: key,
                    archiveID: archiveID,
                    manifestDigest: manifestDigest,
                    relativePath: path,
                    maxOutputBytes: maxOutputBytes,
                    willProduceOutput: willProduceOutput
                )
            }

            /// Seals a hand-built frame under the framed layout.
            func sealFrame(tag: UInt8, declaredLength: UInt64, payload: Data) throws -> Data {
                var frame = Data([tag])
                withUnsafeBytes(of: declaredLength.bigEndian) { frame.append(contentsOf: $0) }
                frame.append(payload)
                return try sealRawFrame(frame)
            }

            func sealRawFrame(_ frame: Data) throws -> Data {
                let aad = try HistoryCrypto.archiveEntryAAD(
                    archiveID: archiveID,
                    manifestDigest: manifestDigest,
                    relativePath: path,
                    entryEncoding: HistoryCrypto.archiveEntryEncodingFramed
                )
                let box = try AES.GCM.seal(frame, using: key, authenticating: aad)
                return HistoryCrypto.archiveEntryMagicV3 + (try #require(box.combined))
            }

            func relabeled(_ blob: Data, from: Data, to: Data) -> Data {
                to + blob.dropFirst(from.count)
            }
        }

        @Test
        func framedEntriesRoundTripEmptyTinyCompressibleAndIncompressiblePayloads() throws {
            let kit = EntryKit()
            var generator = SystemRandomNumberGenerator()
            let random = Data((0..<100_000).map { _ in UInt8.random(in: 0...255, using: &generator) })
            let compressible = Data(String(repeating: "abcdefgh", count: 20_000).utf8)
            let payloads: [(String, Data)] = [
                ("empty", Data()),
                ("oneByte", Data([0x41])),
                ("belowCompressionThreshold", Data("short text".utf8)),
                ("compressible", compressible),
                ("incompressible", random),
            ]
            for (label, plaintext) in payloads {
                let sealed = try kit.seal(plaintext)
                #expect(sealed.prefix(HistoryCrypto.archiveEntryMagicV3.count) == HistoryCrypto.archiveEntryMagicV3, "\(label)")
                #expect(try kit.open(sealed) == plaintext, "\(label)")
                // The sealed form is the magic, a 12-byte nonce, the 9-byte frame header, the payload and a 16-byte tag.
                let overhead = HistoryCrypto.archiveEntryMagicV3.count + 12 + HistoryCrypto.archiveEntryFrameHeaderLength + 16
                if label == "compressible" {
                    #expect(sealed.count < plaintext.count / 20, "compressible entry was not compressed")
                } else {
                    #expect(sealed.count == overhead + plaintext.count, "\(label) should be stored raw")
                }
            }
        }

        @Test
        func entryRelabeledUnderTheOtherLayoutsMagicFailsAuthentication() throws {
            let kit = EntryKit()
            let plaintext = Data(String(repeating: "relabel me ", count: 500).utf8)
            let framed = try kit.seal(plaintext)
            let legacy = try kit.sealLegacy(plaintext)
            #expect(legacy.prefix(HistoryCrypto.archiveEntryMagic.count) == HistoryCrypto.archiveEntryMagic)

            let framedAsLegacy = kit.relabeled(framed, from: HistoryCrypto.archiveEntryMagicV3, to: HistoryCrypto.archiveEntryMagic)
            let legacyAsFramed = kit.relabeled(legacy, from: HistoryCrypto.archiveEntryMagic, to: HistoryCrypto.archiveEntryMagicV3)
            #expect(throws: HistoryStoreError.authenticationFailed) { try kit.open(framedAsLegacy) }
            #expect(throws: HistoryStoreError.authenticationFailed) { try kit.open(legacyAsFramed) }

            // Entries are also bound to their path, and unrelabeled ones still open.
            #expect(try kit.open(framed) == plaintext)
            #expect(try kit.open(legacy) == plaintext)
            var elsewhere = kit
            elsewhere.path = "tags.json.enc"
            #expect(throws: HistoryStoreError.authenticationFailed) { try elsewhere.open(framed) }
        }

        @Test
        func legacyEntriesSealedWithTheOlderLayoutStillOpenIncludingEmptyOnes() throws {
            let kit = EntryKit()
            for plaintext in [Data(), Data([0x01]), Data(String(repeating: "legacy ", count: 1_000).utf8)] {
                let legacy = try kit.sealLegacy(plaintext)
                #expect(legacy.count == HistoryCrypto.archiveEntryMagic.count + 12 + plaintext.count + 16)
                #expect(try kit.open(legacy) == plaintext)
            }
        }

        @Test
        func framesWithAnUnknownTagOrTooFewBytesAreRejected() throws {
            let kit = EntryKit()
            let compressed = try RevisionBlobCodec.encodeBody(Data(String(repeating: "z", count: 4_000).utf8)).bytes
            #expect(throws: HistoryStoreError.authenticationFailed) {
                try kit.open(try kit.sealFrame(tag: 2, declaredLength: 3, payload: Data("abc".utf8)))
            }
            #expect(throws: HistoryStoreError.authenticationFailed) {
                try kit.open(try kit.sealFrame(tag: 0xFF, declaredLength: 4_000, payload: compressed))
            }
            for short in [Data(), Data([0]), Data([0, 0, 0, 0, 0, 0, 0, 0])] {
                #expect(throws: HistoryStoreError.authenticationFailed) {
                    try kit.open(try kit.sealRawFrame(short))
                }
            }
            // A length that does not match the payload is refused as well.
            #expect(throws: HistoryStoreError.authenticationFailed) {
                try kit.open(try kit.sealFrame(tag: 0, declaredLength: 50, payload: Data("abc".utf8)))
            }
            #expect(throws: HistoryStoreError.authenticationFailed) {
                try kit.open(try kit.sealFrame(tag: 1, declaredLength: 10, payload: Data([0x62, 0x76, 0x78, 0x2D])))
            }
        }

        @Test
        func aDeclaredLengthOverTheCapOrABombPastItsDeclaredLengthFailsBeforeItIsKept() throws {
            let kit = EntryKit()

            // Declared over the cap: refused from the frame header alone.
            let overCap = UInt64(HistoryCrypto.maxArchiveEntryPlaintextBytes) + 1
            let overCapEntry = try kit.sealFrame(tag: 0, declaredLength: overCap, payload: Data("tiny".utf8))
            #expect(throws: RevisionBlobCodecError.outputLimitExceeded) { try kit.open(overCapEntry) }
            let hugeEntry = try kit.sealFrame(tag: 1, declaredLength: UInt64.max, payload: Data("tiny".utf8))
            #expect(throws: RevisionBlobCodecError.outputLimitExceeded) { try kit.open(hugeEntry) }

            // A caller's tighter cap applies to the declared length too.
            let honest = try kit.seal(Data(String(repeating: "q", count: 20_000).utf8))
            #expect(throws: RevisionBlobCodecError.outputLimitExceeded) { try kit.open(honest, maxOutputBytes: 1_000) }

            // A payload that expands past what the frame declares is stopped before the excess is added.
            let bomb = try RevisionBlobCodec.encodeBody(Data(repeating: 0, count: 8 * 1024 * 1024))
            #expect(bomb.compression == .lzfse)
            #expect(bomb.bytes.count < 200_000)
            let bombEntry = try kit.sealFrame(tag: UInt8(bomb.compression.rawValue), declaredLength: 4_096, payload: bomb.bytes)
            var largestOutput = 0
            #expect(throws: HistoryStoreError.authenticationFailed) {
                try kit.open(bombEntry) { size in largestOutput = max(largestOutput, size) }
            }
            #expect(largestOutput <= 4_096)

            // A bomb under a lower declared length is refused the same way when it understates by a little.
            let nearMiss = try kit.sealFrame(tag: UInt8(bomb.compression.rawValue), declaredLength: UInt64(8 * 1024 * 1024 - 1), payload: bomb.bytes)
            #expect(throws: HistoryStoreError.authenticationFailed) { try kit.open(nearMiss) }
        }

        // MARK: Legacy and tampered encrypted archives

        struct EncryptedFolder {
            var url: URL
            var passphrase: String
            var archiveID: UUID
            var manifestDigest: Data
            var key: SymmetricKey

            func rewriteEntry(_ relativePath: String, _ transform: (Data) throws -> Data) throws {
                let fileURL = url.appendingPathComponent(relativePath)
                let opened = try HistoryCrypto.openArchiveEntry(
                    Data(contentsOf: fileURL),
                    key: key,
                    archiveID: archiveID,
                    manifestDigest: manifestDigest,
                    relativePath: relativePath
                )
                try transform(opened).write(to: fileURL)
            }

            func sealed(_ plaintext: Data, at relativePath: String, legacy: Bool) throws -> Data {
                legacy
                    ? try HistoryCrypto.sealLegacyArchiveEntry(plaintext, key: key, archiveID: archiveID, manifestDigest: manifestDigest, relativePath: relativePath)
                    : try HistoryCrypto.sealArchiveEntry(plaintext, key: key, archiveID: archiveID, manifestDigest: manifestDigest, relativePath: relativePath)
            }
        }

        static func exportEncryptedFolder(
            in workspace: URL,
            name: String,
            store: GRDBHistoryStore,
            service: ClipBookArchiveService
        ) throws -> EncryptedFolder {
            let passphrase = "framed-archive-passphrase"
            let url = workspace.appendingPathComponent("\(name).clipbookarchive", isDirectory: true)
            try service.export(
                items: try store.fetchAll(),
                tags: try store.fetchTags(),
                to: url,
                passphrase: passphrase,
                containerFormat: .directoryBundle,
                loadItem: { try store.loadingContent(of: $0, scope: .full) }
            )
            let manifestBytes = try Data(contentsOf: url.appendingPathComponent("manifest.json"))
            let manifest = try ClipBookArchiveService.makeDecoder().decode(ClipBookArchiveManifest.self, from: manifestBytes)
            let encryption = try #require(manifest.encryption)
            let keys = try HistoryCrypto.deriveArchiveKeys(
                passphrase: passphrase,
                salt: try #require(Data(base64Encoded: encryption.saltBase64)),
                iterations: encryption.iterations,
                archiveID: encryption.archiveID,
                allowTestIterations: true
            )
            return EncryptedFolder(
                url: url,
                passphrase: passphrase,
                archiveID: encryption.archiveID,
                manifestDigest: Data(SHA256.hash(data: manifestBytes)),
                key: keys.aeadKey
            )
        }

        static func seedTextAndImage(_ store: GRDBHistoryStore, supportDirectory: URL) throws -> (text: ClipboardItem, imageID: UUID, png: Data) {
            let imagesDirectory = supportDirectory.appendingPathComponent("Images", isDirectory: true)
            try fileManager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
            let tag = try store.createTag(name: "FramedTag", color: "#336699")
            let text = ClipboardItem.fixture(text: String(repeating: "framed archive text ", count: 400), tags: [tag.id])
            try store.upsert(text)
            let imageID = UUID()
            let png = try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 24, color: .systemTeal)
            let imageURL = imagesDirectory.appendingPathComponent("\(imageID.uuidString).png")
            try png.write(to: imageURL)
            _ = try store.saveAndReconcileItem(
                ClipboardItem.fixture(id: imageID, kind: .image, text: nil, assetPath: imageURL.path, sensitivity: .sensitive),
                convertingExternalAssets: true
            )
            return (text, imageID, png)
        }

        @Test
        func aFramedFolderArchiveImportsWithItsEncryptedImageReadableLocally() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let sourceSupport = try Self.makeSupportDirectory(in: workspace, named: "Source")
                let source = Self.makeStore(sourceSupport)
                defer { source.close() }
                let seeded = try Self.seedTextAndImage(source, supportDirectory: sourceSupport)
                let folder = try Self.exportEncryptedFolder(in: workspace, name: "Framed", store: source, service: Self.makeService(sourceSupport))

                let destSupport = try Self.makeSupportDirectory(in: workspace, named: "Dest")
                let dest = Self.makeStore(destSupport)
                defer { dest.close() }
                let result = try Self.makeService(destSupport).import(from: folder.url, into: dest, passphrase: folder.passphrase)
                #expect(result.itemCount == 2)
                let importedImage = try #require(try dest.fetchAll().first { $0.id == seeded.imageID })
                let imagePath = try #require(importedImage.assetPath)
                #expect(URL(fileURLWithPath: imagePath).pathExtension == "enc")
                #expect(try ImageAssetStore.readAssetData(at: URL(fileURLWithPath: imagePath), role: .image, ownerClipID: seeded.imageID, requiresEncryption: true) == seeded.png)
            }
        }

        @Test
        func aFolderArchiveSealedEntirelyInTheLegacyLayoutStillImports() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let sourceSupport = try Self.makeSupportDirectory(in: workspace, named: "Source")
                let source = Self.makeStore(sourceSupport)
                defer { source.close() }
                let seeded = try Self.seedTextAndImage(source, supportDirectory: sourceSupport)
                let folder = try Self.exportEncryptedFolder(in: workspace, name: "Legacy", store: source, service: Self.makeService(sourceSupport))

                // Every sealed entry written now uses the framed layout.
                var encryptedPaths: [String] = []
                for case let fileURL as URL in try #require(fileManager.enumerator(at: folder.url, includingPropertiesForKeys: nil)) where fileURL.pathExtension == "enc" {
                    let relative = String(fileURL.resolvingSymlinksInPath().path.dropFirst(folder.url.resolvingSymlinksInPath().path.count + 1))
                    encryptedPaths.append(relative)
                    #expect(try Data(contentsOf: fileURL).prefix(8) == HistoryCrypto.archiveEntryMagicV3)
                }
                #expect(encryptedPaths.contains("history.json.enc"))
                #expect(encryptedPaths.contains { $0.hasPrefix("assets/images/") })

                // Rewrite each entry in the layout older archives use, then the history that lists the assets' digests.
                var digests: [String: String] = [:]
                for relative in encryptedPaths where relative != "history.json.enc" {
                    try folder.rewriteEntry(relative) { plaintext in
                        try folder.sealed(plaintext, at: relative, legacy: true)
                    }
                    if relative.hasPrefix("assets/") {
                        digests[relative] = ContentDigest.sha256(try Data(contentsOf: folder.url.appendingPathComponent(relative)))
                    }
                }
                // rewriteEntry opens the old bytes as framed entries and stores whatever the closure returns.
                try folder.rewriteEntry("history.json.enc") { plaintext in
                    var payload = try ClipBookArchiveService.makeDecoder().decode(ClipBookEncryptedHistoryPayload.self, from: plaintext)
                    for (relative, digest) in digests {
                        payload.expectedAssets[relative] = digest
                    }
                    return try folder.sealed(ClipBookArchiveService.makeEncoder().encode(payload), at: "history.json.enc", legacy: true)
                }
                for relative in encryptedPaths {
                    let bytes = try Data(contentsOf: folder.url.appendingPathComponent(relative))
                    #expect(bytes.prefix(8) == HistoryCrypto.archiveEntryMagic, "\(relative) should be a legacy entry")
                }

                let destSupport = try Self.makeSupportDirectory(in: workspace, named: "Dest")
                let dest = Self.makeStore(destSupport)
                defer { dest.close() }
                let result = try Self.makeService(destSupport).import(from: folder.url, into: dest, passphrase: folder.passphrase)
                #expect(result.itemCount == 2)
                #expect(result.tagCount == 1)
                let importedText = try #require(try dest.fetchAll().first { $0.id == seeded.text.id })
                #expect(try dest.loadingContent(of: importedText, scope: .full).text == seeded.text.text)
                let importedImage = try #require(try dest.fetchAll().first { $0.id == seeded.imageID })
                let imagePath = try #require(importedImage.assetPath)
                #expect(URL(fileURLWithPath: imagePath).pathExtension == "enc")
                #expect(try ImageAssetStore.readAssetData(at: URL(fileURLWithPath: imagePath), role: .image, ownerClipID: seeded.imageID, requiresEncryption: true) == seeded.png)
            }
        }

        @Test
        func importRefusesEntriesThatDeclareMoreThanTheCapOrExpandPastTheirDeclaredLength() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let sourceSupport = try Self.makeSupportDirectory(in: workspace, named: "Source")
                let source = Self.makeStore(sourceSupport)
                defer { source.close() }
                try source.upsert(ClipboardItem.fixture(text: "tamper target"))
                let service = Self.makeService(sourceSupport)

                func forgedImport(name: String, tag: UInt8, declaredLength: UInt64, payload: Data) throws -> Error? {
                    let folder = try Self.exportEncryptedFolder(in: workspace, name: name, store: source, service: service)
                    var kit = EntryKit()
                    kit.key = folder.key
                    kit.archiveID = folder.archiveID
                    kit.manifestDigest = folder.manifestDigest
                    kit.path = "history.json.enc"
                    try kit.sealFrame(tag: tag, declaredLength: declaredLength, payload: payload)
                        .write(to: folder.url.appendingPathComponent("history.json.enc"))

                    let destSupport = workspace.appendingPathComponent("Dest-\(name)", isDirectory: true)
                    try fileManager.createDirectory(at: destSupport, withIntermediateDirectories: true)
                    let dest = Self.makeStore(destSupport)
                    defer { dest.close() }
                    var thrown: Error?
                    do {
                        _ = try Self.makeService(destSupport).import(from: folder.url, into: dest, passphrase: folder.passphrase)
                    } catch {
                        thrown = error
                    }
                    #expect(try dest.fetchAll().isEmpty, "\(name) imported items")
                    return thrown
                }

                let overCap = try forgedImport(
                    name: "OverCap",
                    tag: 0,
                    declaredLength: UInt64(HistoryCrypto.maxArchiveEntryPlaintextBytes) + 1,
                    payload: Data("[]".utf8)
                )
                #expect(overCap as? ClipBookArchiveError == .archiveLimitExceeded)

                let bomb = try RevisionBlobCodec.encodeBody(Data(repeating: 0x20, count: 4 * 1024 * 1024))
                let expanded = try forgedImport(
                    name: "Bomb",
                    tag: UInt8(bomb.compression.rawValue),
                    declaredLength: 1_024,
                    payload: bomb.bytes
                )
                if case .corruptedEncryptedArchive("history.json.enc")? = expanded as? ClipBookArchiveError {
                } else {
                    Issue.record("bomb import threw \(String(describing: expanded))")
                }

                let unknownTag = try forgedImport(name: "UnknownTag", tag: 9, declaredLength: 2, payload: Data("[]".utf8))
                if case .corruptedEncryptedArchive("history.json.enc")? = unknownTag as? ClipBookArchiveError {
                } else {
                    Issue.record("unknown tag import threw \(String(describing: unknownTag))")
                }
            }
        }
    }
}

extension HistoryCrypto {
    /// Seals an entry in the layout older archives use, which holds the
    /// plaintext as it is, so tests can build legacy archives to import.
    static func sealLegacyArchiveEntry(
        _ plaintext: Data,
        key: SymmetricKey,
        archiveID: UUID,
        manifestDigest: Data,
        relativePath: String
    ) throws -> Data {
        try sealArchiveEntryBytes(
            plaintext,
            magic: archiveEntryMagic,
            entryEncoding: archiveEntryEncodingLegacy,
            key: key,
            archiveID: archiveID,
            manifestDigest: manifestDigest,
            relativePath: relativePath
        )
    }
}
