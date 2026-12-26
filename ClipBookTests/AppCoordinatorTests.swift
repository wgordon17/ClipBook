@testable import ClipBook
import AppKit
import Combine
import CryptoKit
import Darwin
import Foundation
import os
import Testing

@Suite
enum AppCoordinatorTests {
    @Suite
    struct RebootTests {
        private static let bootTime: TimeInterval = 1_800_000_000

        @Test
        func firstLaunchIsNotAReboot() {
            #expect(!AppCoordinator.isReboot(previousBootTime: nil, currentBootTime: Self.bootTime))
        }

        /// `previousOffset` is the stored boot time relative to the current one.
        /// A stored time ahead of the current one, such as `Date() - systemUptime`
        /// (which runs ahead of the real boot time by the time spent asleep) or a
        /// clock adjustment, never looks like a reboot.
        @Test(arguments: [
            (previousOffset: 86_400.0, isReboot: false),
            (previousOffset: 3_600.0, isReboot: false),
            (previousOffset: 1.0, isReboot: false),
            (previousOffset: 0.0, isReboot: false),
            (previousOffset: -59.0, isReboot: false),
            (previousOffset: -60.0, isReboot: false),
            (previousOffset: -61.0, isReboot: true),
            (previousOffset: -3_600.0, isReboot: true)
        ])
        func onlyALaterBootTimeIsAReboot(previousOffset: Double, isReboot: Bool) {
            #expect(
                AppCoordinator.isReboot(previousBootTime: Self.bootTime + previousOffset, currentBootTime: Self.bootTime)
                    == isReboot
            )
        }

        @Test
        @MainActor
        func systemBootTimeIsAfterTheEpochAndBeforeNow() {
            // Not compared with `now - systemUptime`: the wall clock drifts from the
            // uptime clock while the Mac is awake, so the gap depends on the host.
            let boot = AppCoordinator.systemBootTime()
            #expect(boot.timeIntervalSince1970 > 0)
            #expect(boot < Date())
        }

        @Test
        @MainActor
        func clearHistoryAfterRebootUsesInjectedDefaultsWithoutTouchingStandardDefaults() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            let standardKernelBefore = UserDefaults.standard.object(forKey: PreferencesStore.kernelBootTimeKey) as? Double
            let standardLegacyBefore = UserDefaults.standard.object(forKey: PreferencesStore.legacyUptimeBootTimeKey) as? Double

            #expect(harness.preferencesStore.lastKnownKernelBootTime() == nil)
            harness.model.preferences.clearHistoryOnReboot = true
            let item = ClipboardItem.fixture(text: "First launch clip")
            try harness.seedHistory([item])

            harness.coordinator.clearHistoryAfterRebootIfNeeded(
                kernelBootTime: 1_700_000_000,
                uptimeRelativeBootTime: 1_700_000_120
            )

            #expect((UserDefaults.standard.object(forKey: PreferencesStore.kernelBootTimeKey) as? Double) == standardKernelBefore)
            #expect((UserDefaults.standard.object(forKey: PreferencesStore.legacyUptimeBootTimeKey) as? Double) == standardLegacyBefore)
            #expect(harness.preferencesStore.lastKnownKernelBootTime() == 1_700_000_000)
            #expect(harness.preferencesStore.userDefaults.object(forKey: PreferencesStore.kernelBootTimeKey) as? Double == 1_700_000_000)
            #expect(harness.preferencesStore.userDefaults.object(forKey: PreferencesStore.legacyUptimeBootTimeKey) as? Double == 1_700_000_120)
            #expect(harness.model.items.map(\.id) == [item.id])
        }

        @Test
        @MainActor
        func sleepDriftKeepsLegacyBootTimeWarmWithoutClearingHistory() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.preferences.clearHistoryOnReboot = true
            let item = ClipboardItem.fixture(text: "Survives sleep")
            try harness.seedHistory([item])

            harness.coordinator.clearHistoryAfterRebootIfNeeded(
                kernelBootTime: 1_700_000_000,
                uptimeRelativeBootTime: 1_700_000_000
            )
            harness.coordinator.clearHistoryAfterRebootIfNeeded(
                kernelBootTime: 1_700_000_000,
                uptimeRelativeBootTime: 1_700_007_200
            )

            #expect(harness.model.items.map(\.id) == [item.id])
            #expect(harness.preferencesStore.userDefaults.object(forKey: PreferencesStore.kernelBootTimeKey) as? Double == 1_700_000_000)
            let legacyBootTime = try #require(
                harness.preferencesStore.userDefaults.object(forKey: PreferencesStore.legacyUptimeBootTimeKey) as? Double
            )
            #expect(legacyBootTime == 1_700_007_200)
            #expect(abs(legacyBootTime - 1_700_007_200) <= 60)
        }

        @Test
        @MainActor
        func advancingKernelBootTimePastThresholdClearsNonFavoritedHistoryWhenEnabled() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.preferences.clearHistoryOnReboot = true
            harness.model.preferences.keepFavoritesOnClearHistory = true
            let favorite = ClipboardItem.fixture(text: "Pinned", isFavorite: true)
            let regular = ClipboardItem.fixture(text: "Ephemeral")
            try harness.seedHistory([favorite, regular])

            harness.coordinator.clearHistoryAfterRebootIfNeeded(
                kernelBootTime: 1_700_000_000,
                uptimeRelativeBootTime: 1_700_007_200
            )
            #expect(harness.model.items.count == 2)

            harness.coordinator.clearHistoryAfterRebootIfNeeded(
                kernelBootTime: 1_700_020_000,
                uptimeRelativeBootTime: 1_700_020_000
            )

            #expect(harness.model.items.map(\.id) == [favorite.id])
            #expect(harness.preferencesStore.lastKnownKernelBootTime() == 1_700_020_000)
            #expect(harness.preferencesStore.userDefaults.object(forKey: PreferencesStore.legacyUptimeBootTimeKey) as? Double == 1_700_020_000)
        }

        /// The first launch after updating from a build that stored only the
        /// uptime estimate: a restart since then clears the history.
        @Test
        @MainActor
        func firstLaunchAfterUpdateDetectsARebootFromTheLegacyBootTime() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.preferences.clearHistoryOnReboot = true
            let item = ClipboardItem.fixture(text: "From before the restart")
            try harness.seedHistory([item])
            // Written by the earlier build: the boot time plus two hours of sleep.
            harness.preferencesStore.userDefaults.set(1_700_007_200.0, forKey: PreferencesStore.legacyUptimeBootTimeKey)
            #expect(harness.preferencesStore.lastKnownKernelBootTime() == nil)

            harness.coordinator.clearHistoryAfterRebootIfNeeded(
                kernelBootTime: 1_700_100_000,
                uptimeRelativeBootTime: 1_700_100_000
            )

            #expect(harness.model.items.isEmpty)
            #expect(harness.preferencesStore.lastKnownKernelBootTime() == 1_700_100_000)
        }

        /// The legacy estimate runs ahead of the real boot time by the time spent
        /// asleep, so sleep without a restart does not look like a reboot.
        @Test
        @MainActor
        func firstLaunchAfterUpdateIgnoresSleepInTheLegacyBootTime() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.preferences.clearHistoryOnReboot = true
            let item = ClipboardItem.fixture(text: "Survives the update")
            try harness.seedHistory([item])
            harness.preferencesStore.userDefaults.set(1_700_007_200.0, forKey: PreferencesStore.legacyUptimeBootTimeKey)

            harness.coordinator.clearHistoryAfterRebootIfNeeded(
                kernelBootTime: 1_700_000_000,
                uptimeRelativeBootTime: 1_700_010_800
            )

            #expect(harness.model.items.map(\.id) == [item.id])
            #expect(harness.preferencesStore.lastKnownKernelBootTime() == 1_700_000_000)
        }

        /// While the Mac is awake the wall clock drifts from the uptime clock, so the
        /// legacy estimate can fall more than the reboot threshold before
        /// `kern.boottime`. The current estimate carries the drift accumulated since
        /// boot, which changes slowly, so without a restart it is still not a reboot.
        @Test
        @MainActor
        func firstLaunchAfterUpdateIgnoresDriftInTheLegacyBootTime() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.preferences.clearHistoryOnReboot = true
            let item = ClipboardItem.fixture(text: "Survives the update")
            try harness.seedHistory([item])
            // Written by the earlier build after its clock drifted 120 s from uptime.
            harness.preferencesStore.userDefaults.set(1_699_999_880.0, forKey: PreferencesStore.legacyUptimeBootTimeKey)

            harness.coordinator.clearHistoryAfterRebootIfNeeded(
                kernelBootTime: 1_700_000_000,
                uptimeRelativeBootTime: 1_699_999_885
            )

            #expect(harness.model.items.map(\.id) == [item.id])
            #expect(harness.preferencesStore.lastKnownKernelBootTime() == 1_700_000_000)
        }

        /// A legacy estimate that drifted before a restart is still a reboot: the new
        /// boot is later than it on both clocks.
        @Test
        @MainActor
        func firstLaunchAfterUpdateDetectsARebootFromADriftedLegacyBootTime() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.preferences.clearHistoryOnReboot = true
            let item = ClipboardItem.fixture(text: "From before the restart")
            try harness.seedHistory([item])
            harness.preferencesStore.userDefaults.set(1_699_999_880.0, forKey: PreferencesStore.legacyUptimeBootTimeKey)

            harness.coordinator.clearHistoryAfterRebootIfNeeded(
                kernelBootTime: 1_700_100_000,
                uptimeRelativeBootTime: 1_700_100_000
            )

            #expect(harness.model.items.isEmpty)
            #expect(harness.preferencesStore.lastKnownKernelBootTime() == 1_700_100_000)
        }
    }

    @Suite
    struct PasteNextTests {
        @Test
        @MainActor
        func skipsPinnedFavoritesUnlessFavoritesFilterIsActive() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            let favorite = ClipboardItem.fixture(text: "Favorite", isFavorite: true)
            let first = ClipboardItem.fixture(text: "First")
            let second = ClipboardItem.fixture(text: "Second")
            let items = [favorite, first, second]

            harness.model.preferences.pinFavoritesToTop = true
            #expect(harness.coordinator.historyItemsForPasteNext(in: items).map(\.id) == [first.id, second.id])

            harness.model.selectedHistoryFilterContentTypes = [.favorites]
            #expect(harness.coordinator.historyItemsForPasteNext(in: items).map(\.id) == items.map(\.id))

            harness.model.selectedHistoryFilterContentTypes = []
            harness.model.preferences.pinFavoritesToTop = false
            #expect(harness.coordinator.historyItemsForPasteNext(in: items).map(\.id) == items.map(\.id))
        }

        @Test
        @MainActor
        func fallsBackToAllItemsWhenOnlyFavoritesExist() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            let favorites = [
                ClipboardItem.fixture(text: "Favorite A", isFavorite: true),
                ClipboardItem.fixture(text: "Favorite B", isFavorite: true)
            ]
            harness.model.preferences.pinFavoritesToTop = true

            #expect(harness.coordinator.historyItemsForPasteNext(in: favorites).map(\.id) == favorites.map(\.id))
            #expect(harness.coordinator.historyItemsForPasteNext(in: []).isEmpty)
        }

        @Test
        @MainActor
        func followsTheSelectedItemOnlyWhenTheHistorySelectionIsLastSelected() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
            let favorite = ClipboardItem.fixture(text: "Fav1", copiedAt: baseDate.addingTimeInterval(300), isFavorite: true)
            let newer = ClipboardItem.fixture(text: "NonFav1", copiedAt: baseDate.addingTimeInterval(200))
            let older = ClipboardItem.fixture(text: "NonFav2", copiedAt: baseDate.addingTimeInterval(100))
            try harness.seedHistory([favorite, newer, older])
            harness.model.preferences.pinFavoritesToTop = true
            harness.coordinator.resetPasteNextPointer()

            func nextPasteItem() -> ClipboardItem? {
                let candidates = harness.coordinator.historyItemsForPasteNext(in: harness.model.filteredHistoryItems)
                return harness.coordinator.historyItemForPasteNext(in: candidates)
            }

            #expect(
                harness.coordinator.historyItemsForPasteNext(in: harness.model.filteredHistoryItems).map(\.id)
                    == [newer.id, older.id]
            )

            for selection in [HistorySelectionPreference.firstItem, .latestNonFavorite] {
                harness.model.forkPreferences.historySelection = selection.rawValue
                harness.model.selectedItemID = older.id
                #expect(nextPasteItem()?.id == newer.id, "selection=\(selection.rawValue)")
            }

            harness.model.forkPreferences.historySelection = HistorySelectionPreference.lastSelected.rawValue
            harness.model.selectedItemID = older.id
            #expect(nextPasteItem()?.id == older.id)

            harness.model.selectedItemID = favorite.id
            #expect(nextPasteItem()?.id == newer.id)

            harness.model.selectedItemID = nil
            #expect(nextPasteItem()?.id == newer.id)
        }
    }

    @Suite
    struct AppDelegateTests {
        @Test
        @MainActor
        func aTestRunUsesStorageOfItsOwnAndRemovesItWhenTheProcessTerminates() throws {
            let delegate = AppDelegate()
            let directory = try #require(delegate.scratchStorageForTests.directory)
            let suiteName = try #require(delegate.scratchStorageForTests.suiteName)
            #expect(suiteName.hasPrefix("com.ikryanov.clipbook.apptests."))
            #expect(directory.standardizedFileURL.path.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path))
            #expect(directory.standardizedFileURL != AppDirectories.applicationSupport(fileManager: .default).standardizedFileURL)

            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defaults.set("kept until termination", forKey: "probe")
            #expect(defaults.string(forKey: "probe") == "kept until termination")

            // Removing the storage and stopping the coordinator are alternatives in `applicationWillTerminate`,
            // so the removal below also shows that the coordinator was not stopped.
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))

            #expect(!FileManager.default.fileExists(atPath: directory.path))
            #expect(UserDefaults(suiteName: suiteName)?.string(forKey: "probe") == nil)
        }
    }
}

// Saving applies appearance and language, which are process-wide; coordinator mutations,
// drag staging, thumbnail caching, SVG rendering, and modal alerts also touch process-global state.
extension SharedProcessStateTests {
    @Suite(.serialized)
    struct HistoryMutationTests {
        private static let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        /// A text item copied `offset` seconds after `baseDate`.
        private static func textItem(_ text: String, at offset: TimeInterval, sensitivity: ItemSensitivity? = nil) -> ClipboardItem {
            .fixture(kind: .text, text: text, copiedAt: baseDate.addingTimeInterval(offset), sensitivity: sensitivity)
        }

        @Test
        @MainActor
        func mergingTextThatIsALinkJoinsTheExistingLinkItem() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let url = "https://example.com/docs"
            let existingLink = ClipboardItem.fixture(
                kind: .link,
                text: url,
                copiedAt: Self.baseDate.addingTimeInterval(10),
                firstCopiedAt: Self.baseDate
            )
            let part1 = Self.textItem(url, at: 30)
            let part2 = Self.textItem("   ", at: 20)
            try harness.seedHistory([Self.textItem("Unrelated clip", at: 40), part1, part2, existingLink])

            harness.coordinator.merge([part1, part2])

            let merged = try #require(harness.model.items.first)
            #expect(merged.kind == .link)
            #expect(!merged.isContentLoaded)
            #expect(merged.storedContentKey != nil)
            // The list holds what the store holds, so the older link item with the same
            // content, which the merge did not delete, stays in it.
            let storedIDs = Set(try harness.historyStore.fetchAll().map(\.id))
            #expect(Set(harness.model.items.map(\.id)) == storedIDs)
            #expect(harness.model.items.filter { $0.kind == .link && $0.hasSameContent(as: merged) }.count == 2)
        }

        @Test
        @MainActor
        func mergingAHexColorWithBlankTextYieldsAColorItem() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let part1 = Self.textItem("#ff0000", at: 50)
            let part2 = Self.textItem("   ", at: 45)
            try harness.seedHistory([part1, part2])

            harness.coordinator.merge([part1, part2])

            #expect(harness.model.items.first?.kind == .color)
        }

        @Test
        @MainActor
        func splitClassifiesLinesAndPlacesAtTop() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let multiLineItem = Self.textItem("alpha\nbeta\nhttps://example.com", at: 200)
            try harness.seedHistory([multiLineItem])

            harness.coordinator.split(multiLineItem)

            let items = harness.model.items
            #expect(items.count == 4)
            #expect(items.allSatisfy { !$0.isContentLoaded })
            #expect(items[0].previewText == "alpha")
            #expect(items[1].previewText == "beta")
            #expect(items[2].kind == .link)
            #expect(items[2].previewText == "https://example.com")
            #expect(try harness.historyStore.loadingContent(of: items[0], scope: .body).text == "alpha")
        }

        @Test
        @MainActor
        func transformingFormattedTextAppliesEachTransformAndDropsTheFormatting() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let formatted = ClipboardItem.fixture(
                kind: .richText,
                text: "  Hello World  ",
                rtfData: Data("{\\rtf1\\ansi bold}".utf8),
                html: "<b>Hello World</b>",
                copiedAt: Self.baseDate.addingTimeInterval(200)
            )
            try harness.seedHistory([formatted])
            #expect(try #require(harness.currentItem(formatted.id)).hasFormatting)

            harness.coordinator.transform(try #require(harness.currentItem(formatted.id)), using: .trimSurroundingWhitespaces)
            harness.coordinator.transform(try #require(harness.currentItem(formatted.id)), using: .upperCase)

            let transformed = try #require(harness.currentItem(formatted.id))
            #expect(!transformed.isContentLoaded)
            #expect(transformed.previewText == "HELLO WORLD")
            #expect(try harness.historyStore.loadingContent(of: transformed, scope: .body).text == "HELLO WORLD")
            #expect(transformed.kind == .text)
            #expect(!transformed.hasFormatting)
        }

        @Test
        @MainActor
        func editingContentReclassifiesTheItem() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem("HELLO WORLD", at: 200)
            try harness.seedHistory([item])

            harness.coordinator.editContent(item, text: "user@example.com")

            #expect(harness.currentItem(item.id)?.kind == .email)
        }

        @Test
        @MainActor
        func editingContentToBlankTrashesTheItemAndUndoRestoresIt() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem("Soon blank", at: 200)
            try harness.seedHistory([item])

            harness.coordinator.editContent(item, text: "   \n  ")
            #expect(harness.currentItem(item.id) == nil)
            #expect(try harness.trashedIDs() == [item.id])

            harness.coordinator.undoHistoryChange()
            #expect(harness.currentItem(item.id) != nil)
            #expect(try harness.trashedIDs().isEmpty)
        }

        @Test
        @MainActor
        func sensitiveItemsAreDeletedPermanentlyInsteadOfTrashed() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let secretToken = ["sk", "-proj-", String(repeating: "aB3dE5fG", count: 4)].joined()
            let autoDetectedSecret = Self.textItem("API Key: \(secretToken)", at: 200)
            let markedSensitive = Self.textItem("Marked sensitive manually", at: 300, sensitivity: .sensitive)
            let normal = Self.textItem("Normal note", at: 100)
            try harness.seedHistory([normal, autoDetectedSecret, markedSensitive])

            harness.coordinator.delete([autoDetectedSecret, markedSensitive])

            #expect(harness.model.items.map(\.id) == [normal.id])
            #expect(try harness.trashedIDs().isEmpty)
        }

        @Test
        @MainActor
        func deletingMovesAnItemToTheTrashAndUndoAndRedoMoveItBack() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem("Normal note to trash", at: 100)
            try harness.seedHistory([item])

            harness.coordinator.delete(item)
            #expect(harness.currentItem(item.id) == nil)
            #expect(try harness.trashedIDs() == [item.id])

            harness.coordinator.undoHistoryChange()
            #expect(harness.currentItem(item.id) != nil)
            #expect(try harness.trashedIDs().isEmpty)

            harness.coordinator.redoHistoryChange()
            #expect(harness.currentItem(item.id) == nil)
            #expect(try harness.trashedIDs() == [item.id])
        }
    }

    @Suite(.serialized)
    struct ZeroPlaintextAndSecurityCoordinatorTests {
        private static func makeSecretToken(tag: String) -> String {
            ["sk", "-proj-", tag, "-", String(repeating: "z8N4vR2k", count: 4)].joined()
        }

        private static func makeWiFiQRSecret(passwordTag: String) -> String {
            ["WIFI:S:Corp", passwordTag, ";T:WPA;P:secr3t-", passwordTag, "-2026;;"].joined()
        }

        private static func databaseDiskBytes(in supportDirectory: URL) -> Data {
            var combined = Data()
            for name in ["History.sqlite", "History.sqlite-wal"] {
                let url = supportDirectory.appendingPathComponent(name, isDirectory: false)
                if let fileData = try? Data(contentsOf: url) {
                    combined.append(fileData)
                }
            }
            return combined
        }

        nonisolated private final class OCRGate: @unchecked Sendable {
            private let lock = NSLock()
            private var shouldSuspend = false
            private var nextResult = RecognizedImageContent.empty
            private var enteredSemaphore = DispatchSemaphore(value: 0)
            private var resumeSemaphore = DispatchSemaphore(value: 0)

            func armSuspended(returning content: RecognizedImageContent) {
                lock.withLock {
                    shouldSuspend = true
                    nextResult = content
                    enteredSemaphore = DispatchSemaphore(value: 0)
                    resumeSemaphore = DispatchSemaphore(value: 0)
                }
            }

            func setImmediate(returning content: RecognizedImageContent) {
                lock.withLock {
                    shouldSuspend = false
                    nextResult = content
                }
            }

            func waitForEntry(timeout: DispatchTimeInterval = .seconds(5)) -> Bool {
                let sem = lock.withLock { enteredSemaphore }
                return sem.wait(timeout: .now() + timeout) == .success
            }

            func resume(returning overrideContent: RecognizedImageContent? = nil) {
                let sem: DispatchSemaphore = lock.withLock {
                    if let overrideContent {
                        nextResult = overrideContent
                    }
                    shouldSuspend = false
                    return resumeSemaphore
                }
                sem.signal()
            }

            func run() -> RecognizedImageContent {
                let (suspend, entered, resume): (Bool, DispatchSemaphore, DispatchSemaphore) = lock.withLock {
                    (shouldSuspend, enteredSemaphore, resumeSemaphore)
                }
                if suspend {
                    entered.signal()
                    _ = resume.wait(timeout: .now() + .seconds(15))
                }
                return lock.withLock { nextResult }
            }
        }

        @MainActor
        private static func makeCustomHarness(
            supportDirectory: URL? = nil,
            keyProvider: any DatabaseKeyProvider = InMemoryDatabaseKeyProvider(),
            probeStoreBeforeInit: Bool = false,
            now: @escaping @Sendable () -> Date = { Date() },
            recognizeImageData: @escaping @Sendable (Data) -> RecognizedImageContent = { _ in .empty },
            recognizeImageFile: @escaping @Sendable (URL) -> RecognizedImageContent = { _ in .empty },
            configureInitialPreferences: ((inout AppPreferences) -> Void)? = nil
        ) throws -> TestCoordinatorHarness {
            try TestSupport.makeTestCoordinator(
                supportDirectory: supportDirectory,
                keyProvider: keyProvider,
                probeStoreBeforeInit: probeStoreBeforeInit,
                now: now,
                recognizeImageData: recognizeImageData,
                recognizeImageFile: recognizeImageFile,
                bindsMonitorDelegate: true,
                configureInitialPreferences: configureInitialPreferences
            )
        }

        @Test
        @MainActor
        func zeroPlaintextScreenshotLifecycleStagesEncryptedAndEnforcesAllPostOCROutcomes() async throws {
            defer { ImageDragFiles.removeAll() }

            let imageGate = OCRGate()
            let fileGate = OCRGate()
            let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_710_000_000))
            let harness = try Self.makeCustomHarness(
                now: { clock.withLock { $0 } },
                recognizeImageData: { _ in imageGate.run() },
                recognizeImageFile: { _ in fileGate.run() }
            )
            defer { harness.cleanup() }

            let imagesDir = harness.supportDirectory.appendingPathComponent("Images", isDirectory: true)
            let pngMagic = Data([0x89, 0x50, 0x4E, 0x47])

            // Outcome (a): Empty OCR demotes Images/<id>.enc -> Images/<id>.png and scrubs .enc.
            let pngA = try TestSupport.makePNGData(pixelWidth: 20, pixelHeight: 16, color: .systemRed)
            imageGate.armSuspended(returning: .empty)
            harness.pasteboard.clearContents()
            harness.pasteboard.setData(pngA, forType: .png)
            await harness.clipboardMonitor.pollAndWaitForDelivery()

            let itemA = try #require(harness.model.items.first)
            let enteredInFlightA = await Task.detached { imageGate.waitForEntry() }.value
            #expect(enteredInFlightA)
            #expect(harness.clipboardMonitor.isImageRecognitionPending(for: itemA.id))

            let inFlightEntriesA = try FileManager.default.contentsOfDirectory(atPath: imagesDir.path)
            #expect(inFlightEntriesA == ["\(itemA.id.uuidString).enc"])
            #expect(inFlightEntriesA.allSatisfy { !$0.hasSuffix(".png") })
            let stagedEncURLA = imagesDir.appendingPathComponent("\(itemA.id.uuidString).enc")
            let stagedRawA = try Data(contentsOf: stagedEncURLA)
            #expect(stagedRawA.starts(with: ImageAssetStore.encryptedMagic))
            #expect(stagedRawA.firstRange(of: pngMagic) == nil)

            imageGate.resume()
            let demotedA = await TestSupport.waitUntil {
                !harness.clipboardMonitor.isImageRecognitionPending(for: itemA.id)
                    && harness.currentItem(itemA.id)?.assetPath?.hasSuffix(".png") == true
            }
            #expect(demotedA)
            #expect(!FileManager.default.fileExists(atPath: stagedEncURLA.path))
            let demotedPathA = try #require(harness.currentItem(itemA.id)?.assetPath)
            #expect(try Data(contentsOf: URL(fileURLWithPath: demotedPathA)) == pngA)

            // Outcome (b): Benign OCR demotes Images/<id>.enc -> Images/<id>.png.
            clock.withLock { $0 = $0.addingTimeInterval(10) }
            let pngB = try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 16, color: .systemGreen)
            imageGate.setImmediate(returning: RecognizedImageContent(text: "Benign quarterly chart", qrCodeText: nil))
            harness.pasteboard.clearContents()
            harness.pasteboard.setData(pngB, forType: .png)
            await harness.clipboardMonitor.pollAndWaitForDelivery()

            let itemB = try #require(harness.model.items.first)
            let demotedB = await TestSupport.waitUntil {
                harness.currentItem(itemB.id)?.assetPath?.hasSuffix(".png") == true
                    && harness.currentItem(itemB.id)?.previewText == "Benign quarterly chart"
            }
            #expect(demotedB)
            #expect(try harness.historyStore.loadingContent(of: try #require(harness.currentItem(itemB.id)), scope: .body).text == "Benign quarterly chart")
            #expect(!FileManager.default.fileExists(atPath: imagesDir.appendingPathComponent("\(itemB.id.uuidString).enc").path))

            // Outcome (c1): Active .image secret OCR/QR with sensitiveContentLifetime == .dontSave purges SQLite/WAL/.enc and scrubs ImageDragFiles.
            harness.model.preferences.sensitiveContentLifetime = ContentLifetime.dontSave
            harness.clipboardMonitor.updatePreferences(harness.model.preferences)
            clock.withLock { $0 = $0.addingTimeInterval(10) }

            let secretC1 = Self.makeSecretToken(tag: "ocr-c1")
            let qrSecretC1 = Self.makeWiFiQRSecret(passwordTag: "c1wifi")
            #expect(SensitiveContent.shouldEncryptAtRest(.fixture(kind: .image, text: secretC1)))
            #expect(SensitiveContent.shouldEncryptAtRest(.fixture(kind: .image, text: nil, qrCodeText: qrSecretC1)))

            let pngC1 = try TestSupport.makePNGData(pixelWidth: 28, pixelHeight: 18, color: .systemOrange)
            imageGate.armSuspended(returning: RecognizedImageContent(text: "Bearer \(secretC1)", qrCodeText: qrSecretC1))
            harness.pasteboard.clearContents()
            harness.pasteboard.setData(pngC1, forType: .png)
            await harness.clipboardMonitor.pollAndWaitForDelivery()

            let itemC1 = try #require(harness.model.items.first)
            #expect(await Task.detached { imageGate.waitForEntry() }.value)
            let encURLC1 = imagesDir.appendingPathComponent("\(itemC1.id.uuidString).enc")
            #expect(FileManager.default.fileExists(atPath: encURLC1.path))

            // Simulate user dragging the pre-OCR image to create a named temp file before OCR finishes.
            let preOCRDragURL = try #require(
                ImageDragFiles.makeCopy(
                    of: encURLC1,
                    named: ".env-keys.png",
                    ownerClipID: itemC1.id,
                    requiresEncryption: false
                )
            )
            let preOCRDragFD = Darwin.open(preOCRDragURL.path, O_RDONLY)
            #expect(preOCRDragFD >= 0)
            defer {
                if preOCRDragFD >= 0 { Darwin.close(preOCRDragFD) }
            }

            imageGate.resume()
            let purgedC1 = await TestSupport.waitUntil {
                harness.currentItem(itemC1.id) == nil
                    && !FileManager.default.fileExists(atPath: encURLC1.path)
            }
            #expect(purgedC1)
            #expect(try !harness.historyStore.fetchAll().contains { $0.id == itemC1.id })
            #expect(!FileManager.default.fileExists(atPath: preOCRDragURL.path), "didRecognize purge must scrub ImageDragFiles")
            var dragZeroBuf = [UInt8](repeating: 0xFF, count: 16)
            #expect(Darwin.pread(preOCRDragFD, &dragZeroBuf, dragZeroBuf.count, 0) == dragZeroBuf.count)
            #expect(dragZeroBuf.allSatisfy { $0 == 0 })

            harness.historyStore.flushPendingFreePageRelease()
            let diskC1 = Self.databaseDiskBytes(in: harness.supportDirectory)
            #expect(diskC1.firstRange(of: Data(secretC1.utf8)) == nil)
            #expect(diskC1.firstRange(of: Data(qrSecretC1.utf8)) == nil)
            #expect(diskC1.firstRange(of: Data(encURLC1.path.utf8)) == nil)

            // Outcome (c2): Moved to Trash while model.isShowingTrash == false during in-flight OCR + .dontSave.
            clock.withLock { $0 = $0.addingTimeInterval(10) }
            let secretC2 = Self.makeSecretToken(tag: "ocr-trash-c2")
            let pngC2 = try TestSupport.makePNGData(pixelWidth: 30, pixelHeight: 20, color: .systemPurple)
            imageGate.armSuspended(returning: RecognizedImageContent(text: "Secret \(secretC2)", qrCodeText: nil))
            harness.pasteboard.clearContents()
            harness.pasteboard.setData(pngC2, forType: .png)
            await harness.clipboardMonitor.pollAndWaitForDelivery()

            let itemC2 = try #require(harness.model.items.first)
            #expect(await Task.detached { imageGate.waitForEntry() }.value)
            let encURLC2 = imagesDir.appendingPathComponent("\(itemC2.id.uuidString).enc")

            // Move itemC2 to Trash before OCR completes while model.isShowingTrash == false.
            #expect(!harness.model.isShowingTrash)
            harness.coordinator.delete(itemC2)
            #expect(harness.currentItem(itemC2.id) == nil)
            #expect(try harness.trashedIDs().contains(itemC2.id))
            #expect(FileManager.default.fileExists(atPath: encURLC2.path))

            imageGate.resume()
            let purgedTrashedC2 = await TestSupport.waitUntil {
                ((try? harness.trashedIDs()) ?? [itemC2.id]).contains(itemC2.id) == false
                    && !FileManager.default.fileExists(atPath: encURLC2.path)
            }
            #expect(purgedTrashedC2)
            harness.historyStore.flushPendingFreePageRelease()
            let diskC2 = Self.databaseDiskBytes(in: harness.supportDirectory)
            #expect(diskC2.firstRange(of: Data(secretC2.utf8)) == nil)
            #expect(diskC2.firstRange(of: Data(encURLC2.path.utf8)) == nil)

            // Outcome (c3): Image .file clip with secret OCR/QR and sensitiveContentLifetime == .dontSave.
            try await TestSupport.withTemporaryDirectory { externalDir in
                let externalImageURL = externalDir.appendingPathComponent("scan-invoice-c3.png")
                try TestSupport.makePNGData(pixelWidth: 32, pixelHeight: 32, color: .systemTeal).write(to: externalImageURL)

                // Warm ImageAssetThumbnailLoader.shared for the external file path so didRecognize must evict it.
                var warmedExternal = false
                if ImageAssetThumbnailLoader.shared.thumbnail(
                    for: externalImageURL,
                    maximumPixelSize: 128,
                    completion: { _ in warmedExternal = true }
                ) != nil {
                    warmedExternal = true
                }
                #expect(await TestSupport.waitUntil { warmedExternal })

                let secretC3 = Self.makeSecretToken(tag: "file-ocr-c3")
                fileGate.armSuspended(returning: RecognizedImageContent(text: nil, qrCodeText: "otpauth://totp/Corp?secret=\(secretC3)"))
                clock.withLock { $0 = $0.addingTimeInterval(10) }
                harness.pasteboard.clearContents()
                #expect(harness.pasteboard.writeObjects([externalImageURL as NSURL]))
                await harness.clipboardMonitor.pollAndWaitForDelivery()

                let fileItemC3 = try #require(harness.model.items.first)
                #expect(fileItemC3.kind == .file)
                #expect(await Task.detached { fileGate.waitForEntry() }.value)

                fileGate.resume()
                let purgedFileC3 = await TestSupport.waitUntil {
                    harness.currentItem(fileItemC3.id) == nil
                }
                #expect(purgedFileC3)
                #expect(FileManager.default.fileExists(atPath: externalImageURL.path), "User's external image file must never be deleted")
                #expect(
                    ImageAssetThumbnailLoader.shared.thumbnail(
                        for: externalImageURL,
                        maximumPixelSize: 128,
                        completion: { _ in }
                    ) == nil,
                    "Purged .file clip must evict its external path from ImageAssetThumbnailLoader.shared"
                )
                harness.historyStore.flushPendingFreePageRelease()
                let diskC3 = Self.databaseDiskBytes(in: harness.supportDirectory)
                #expect(diskC3.firstRange(of: Data(secretC3.utf8)) == nil)
                #expect(diskC3.firstRange(of: Data("scan-invoice-c3.png".utf8)) == nil)
            }

            // Outcome (d): Secret OCR/QR with sensitiveContentLifetime == 60 on both .image and image .file.
            harness.model.preferences.sensitiveContentLifetime = 60
            harness.clipboardMonitor.updatePreferences(harness.model.preferences)
            let copiedAtD = Date(timeIntervalSince1970: 2_000_000_000)
            clock.withLock { $0 = copiedAtD }

            let secretDImage = Self.makeSecretToken(tag: "ocr-d-img")
            let pngD = try TestSupport.makePNGData(pixelWidth: 26, pixelHeight: 26, color: .systemYellow)
            imageGate.setImmediate(returning: RecognizedImageContent(text: "Key \(secretDImage)", qrCodeText: nil))
            harness.pasteboard.clearContents()
            harness.pasteboard.setData(pngD, forType: .png)
            await harness.clipboardMonitor.pollAndWaitForDelivery()

            let itemD = try #require(harness.model.items.first)
            let finalizedD = await TestSupport.waitUntil {
                harness.currentItem(itemD.id)?.expiresAt == copiedAtD.addingTimeInterval(60)
            }
            #expect(finalizedD)
            let storedD = try #require(harness.currentItem(itemD.id))
            #expect(storedD.assetPath?.hasSuffix("\(itemD.id.uuidString).enc") == true)
            #expect(!FileManager.default.fileExists(atPath: imagesDir.appendingPathComponent("\(itemD.id.uuidString).png").path))

            harness.historyStore.flushPendingFreePageRelease()
            let diskDImage = Self.databaseDiskBytes(in: harness.supportDirectory)
            #expect(diskDImage.firstRange(of: Data(secretDImage.utf8)) == nil)
            #expect(diskDImage.firstRange(of: Data("\(itemD.id.uuidString).enc".utf8)) == nil)

            try await TestSupport.withTemporaryDirectory { externalDir in
                let externalFileD = externalDir.appendingPathComponent("secret-badge-d.png")
                try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 24, color: .systemPink).write(to: externalFileD)

                let secretDFile = Self.makeSecretToken(tag: "ocr-d-file")
                fileGate.armSuspended(returning: RecognizedImageContent(text: "Token \(secretDFile)", qrCodeText: nil))
                let copiedFileAtD = copiedAtD.addingTimeInterval(5)
                clock.withLock { $0 = copiedFileAtD }
                harness.pasteboard.clearContents()
                #expect(harness.pasteboard.writeObjects([externalFileD as NSURL]))
                await harness.clipboardMonitor.pollAndWaitForDelivery()

                let fileItemD = try #require(harness.model.items.first)
                #expect(fileItemD.kind == .file)
                #expect(await Task.detached { fileGate.waitForEntry() }.value)

                // Warm both FilePreviewCache and ImageAssetThumbnailLoader.shared before delivering didRecognize.
                let filePreviewsDir = harness.supportDirectory.appendingPathComponent("FilePreviews", isDirectory: true)
                var warmedFilePreviewImage: NSImage?
                _ = harness.coordinator.filePreviewCache.image(
                    forFileAt: externalFileD.path,
                    targetSize: CGSize(width: 48, height: 48)
                ) { generated in
                    warmedFilePreviewImage = generated
                }
                #expect(await TestSupport.waitUntil { warmedFilePreviewImage != nil })
                let warmedPreviewEntries = (try? FileManager.default.contentsOfDirectory(at: filePreviewsDir, includingPropertiesForKeys: nil)) ?? []
                #expect(warmedPreviewEntries.count == 2)
                let cachedPreviewPNG = try #require(warmedPreviewEntries.first { $0.pathExtension == "png" })
                let cachedPreviewFD = Darwin.open(cachedPreviewPNG.path, O_RDONLY)
                #expect(cachedPreviewFD >= 0)
                defer {
                    if cachedPreviewFD >= 0 { Darwin.close(cachedPreviewFD) }
                }
                let cachedPreviewBeforeOCR = harness.coordinator.filePreviewCache.image(
                    forFileAt: externalFileD.path,
                    targetSize: CGSize(width: 48, height: 48),
                    completion: { _ in }
                )
                #expect(cachedPreviewBeforeOCR === warmedFilePreviewImage)

                var warmedThumbD: NSImage?
                if let immediate = ImageAssetThumbnailLoader.shared.thumbnail(
                    for: externalFileD,
                    maximumPixelSize: 128,
                    completion: { img in warmedThumbD = img }
                ) {
                    warmedThumbD = immediate
                }
                #expect(await TestSupport.waitUntil { warmedThumbD != nil })
                #expect(
                    ImageAssetThumbnailLoader.shared.thumbnail(
                        for: externalFileD,
                        maximumPixelSize: 128,
                        completion: { _ in }
                    ) != nil
                )

                fileGate.resume()
                let finalizedFileD = await TestSupport.waitUntil {
                    harness.currentItem(fileItemD.id)?.expiresAt == copiedFileAtD.addingTimeInterval(60)
                }
                #expect(finalizedFileD)
                #expect(harness.currentItem(fileItemD.id) != nil)

                let postOCRPreviewEntries = (try? FileManager.default.contentsOfDirectory(at: filePreviewsDir, includingPropertiesForKeys: nil)) ?? []
                #expect(postOCRPreviewEntries.isEmpty, "Non-purged .file OCR encryption upgrade must evict FilePreviewCache files")
                var scrubbedPreviewBytes = [UInt8](repeating: 0xFF, count: 16)
                let readPreviewBytes = Darwin.pread(cachedPreviewFD, &scrubbedPreviewBytes, scrubbedPreviewBytes.count, 0)
                #expect(readPreviewBytes == scrubbedPreviewBytes.count)
                #expect(scrubbedPreviewBytes.allSatisfy { $0 == 0 })

                let cachedPreviewAfterOCR = harness.coordinator.filePreviewCache.image(
                    forFileAt: externalFileD.path,
                    targetSize: CGSize(width: 48, height: 48),
                    completion: { _ in }
                )
                #expect(cachedPreviewAfterOCR !== warmedFilePreviewImage)
                harness.coordinator.filePreviewCache.removePreviews(forFilePaths: [externalFileD.path])

                #expect(
                    ImageAssetThumbnailLoader.shared.thumbnail(
                        for: externalFileD,
                        maximumPixelSize: 128,
                        completion: { _ in }
                    ) == nil,
                    "Non-purged .file OCR encryption upgrade must evict external path from ImageAssetThumbnailLoader.shared"
                )
                ImageAssetThumbnailLoader.shared.removeThumbnails(forPath: externalFileD.path)

                harness.historyStore.flushPendingFreePageRelease()
                let diskDFile = Self.databaseDiskBytes(in: harness.supportDirectory)
                #expect(diskDFile.firstRange(of: Data(secretDFile.utf8)) == nil)
                #expect(diskDFile.firstRange(of: Data("secret-badge-d.png".utf8)) == nil)
            }

            // Concealed image with confidentialContentLifetime == .keep and empty OCR stays kept and .enc.
            harness.model.preferences.confidentialContentLifetime = ContentLifetime.keep
            harness.model.preferences.sensitiveContentLifetime = ContentLifetime.dontSave
            harness.clipboardMonitor.updatePreferences(harness.model.preferences)
            clock.withLock { $0 = $0.addingTimeInterval(10) }

            let pngConcealedKeep = try TestSupport.makePNGData(pixelWidth: 22, pixelHeight: 22, color: .systemIndigo)
            imageGate.armSuspended(returning: .empty)
            harness.pasteboard.clearContents()
            harness.pasteboard.setData(pngConcealedKeep, forType: .png)
            harness.pasteboard.setData(Data(), forType: PasteboardReader.concealedType)
            await harness.clipboardMonitor.pollAndWaitForDelivery()

            let concealedItem = try #require(harness.model.items.first)
            #expect(await Task.detached { imageGate.waitForEntry() }.value)
            imageGate.resume()
            let concealedSettled = await TestSupport.waitUntil {
                !harness.clipboardMonitor.isImageRecognitionPending(for: concealedItem.id)
            }
            #expect(concealedSettled)
            let updatedConcealed = try #require(harness.currentItem(concealedItem.id))
            #expect(updatedConcealed.sensitivity == .sensitive)
            #expect(updatedConcealed.assetPath?.hasSuffix("\(concealedItem.id.uuidString).enc") == true)
            #expect(!FileManager.default.fileExists(atPath: imagesDir.appendingPathComponent("\(concealedItem.id.uuidString).png").path))
        }

        @Test
        @MainActor
        func recopyRenameFragmentEditAndSetSensitiveConvertAssetsScrubDraggedImagesAndReconcileExpiry() async throws {
            defer { ImageDragFiles.removeAll() }

            let harness = try Self.makeCustomHarness(configureInitialPreferences: { prefs in
                prefs.confidentialContentLifetime = 300
                prefs.sensitiveContentLifetime = 60
            })
            defer { harness.cleanup() }

            let pngData = try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 24, color: .systemBlue)
            let secretToken = Self.makeSecretToken(tag: "convert")

            // 1. Seed a plain .image and a plain .link with .png preview + favicon, then re-copy both with ConcealedType -> converts .png to .enc!
            let recopyImageID = UUID()
            let plainImageURL = try harness.historyStore.writeManagedAsset(
                pngData: pngData,
                role: .image,
                clipID: recopyImageID,
                encrypted: false
            )
            let plainImageClip = ClipboardItem.fixture(
                id: recopyImageID,
                kind: .image,
                text: "Benign screenshot",
                assetPath: plainImageURL.path,
                imageDigest: harness.historyStore.computeImageDigest(forPNGData: pngData)
            )

            let recopyLinkID = UUID()
            let linkURLText = "https://docs.example.com/welcome"
            let plainLinkPreviewURL = try harness.historyStore.writeManagedAsset(
                pngData: pngData,
                role: .linkPreview,
                clipID: recopyLinkID,
                encrypted: false
            )
            let plainLinkFaviconURL = try harness.historyStore.writeManagedAsset(
                pngData: pngData,
                role: .linkFavicon,
                clipID: recopyLinkID,
                encrypted: false
            )
            var plainLinkClip = ClipboardItem.fixture(
                id: recopyLinkID,
                kind: .link,
                text: linkURLText
            )
            plainLinkClip.linkPreviewDetails = LinkPreviewDetails(
                url: ClipboardItem.normalizedLinkContentKey(for: try #require(URL(string: linkURLText))),
                title: "Welcome",
                description: "Public docs",
                imagePath: plainLinkPreviewURL.path,
                faviconPath: plainLinkFaviconURL.path,
                fetchedAt: Date()
            )
            try harness.seedHistory([plainImageClip, plainLinkClip])
            #expect(FileManager.default.fileExists(atPath: plainImageURL.path))
            #expect(FileManager.default.fileExists(atPath: plainLinkPreviewURL.path))
            #expect(FileManager.default.fileExists(atPath: plainLinkFaviconURL.path))

            // Stage a dragged file for plainImageClip before concealed re-copy upgrades it to encrypted.
            let recopyDragURL = try #require(
                ImageDragFiles.makeCopy(
                    of: plainImageURL,
                    named: ".recopy-drag.png",
                    ownerClipID: recopyImageID,
                    requiresEncryption: false
                )
            )
            #expect(FileManager.default.fileExists(atPath: recopyDragURL.path))

            harness.pasteboard.clearContents()
            harness.pasteboard.setData(pngData, forType: .png)
            harness.pasteboard.setData(Data(), forType: PasteboardReader.concealedType)
            await harness.clipboardMonitor.pollAndWaitForDelivery()

            let upgradedImage = try #require(harness.currentItem(recopyImageID))
            #expect(upgradedImage.sensitivity == .sensitive)
            #expect(upgradedImage.assetPath?.hasSuffix(".enc") == true)
            #expect(!FileManager.default.fileExists(atPath: plainImageURL.path))
            #expect(!FileManager.default.fileExists(atPath: recopyDragURL.path), "0 -> 1 concealed image re-copy must scrub ImageDragFiles")

            harness.pasteboard.clearContents()
            harness.pasteboard.setString(linkURLText, forType: .string)
            harness.pasteboard.setData(Data(), forType: PasteboardReader.concealedType)
            await harness.clipboardMonitor.pollAndWaitForDelivery()

            let upgradedLink = try #require(harness.currentItem(recopyLinkID))
            #expect(upgradedLink.sensitivity == .sensitive)
            #expect(upgradedLink.linkPreviewDetails?.imagePath?.hasSuffix(".enc") == true)
            #expect(upgradedLink.linkPreviewDetails?.faviconPath?.hasSuffix(".enc") == true)
            #expect(!FileManager.default.fileExists(atPath: plainLinkPreviewURL.path))
            #expect(!FileManager.default.fileExists(atPath: plainLinkFaviconURL.path))

            // 2. Renaming a plain .image with a secret title converts .png -> .enc via saveAndReconcileItem and scrubs ImageDragFiles!
            let renameImageID = UUID()
            let renamePngData = try TestSupport.makePNGData(pixelWidth: 18, pixelHeight: 18, color: .systemCyan)
            let renamePlainURL = try harness.historyStore.writeManagedAsset(
                pngData: renamePngData,
                role: .image,
                clipID: renameImageID,
                encrypted: false
            )
            let renameImageItem = ClipboardItem.fixture(
                id: renameImageID,
                kind: .image,
                text: nil,
                assetPath: renamePlainURL.path,
                imageDigest: harness.historyStore.computeImageDigest(forPNGData: renamePngData)
            )
            try harness.historyStore.saveAndReconcileItem(renameImageItem, convertingExternalAssets: true)
            harness.coordinator.loadHistory(sweepsCaches: false)

            let renameDragURL = try #require(
                ImageDragFiles.makeCopy(
                    of: renamePlainURL,
                    named: ".env-keys.png",
                    ownerClipID: renameImageID,
                    requiresEncryption: false
                )
            )
            let renameDragFD = Darwin.open(renameDragURL.path, O_RDONLY)
            #expect(renameDragFD >= 0)
            defer {
                if renameDragFD >= 0 { Darwin.close(renameDragFD) }
            }

            harness.coordinator.rename(
                try #require(harness.currentItem(renameImageID)),
                title: "Prod token \(secretToken)"
            )
            let renamedImage = try #require(harness.currentItem(renameImageID))
            #expect(SensitiveContent.shouldEncryptAtRest(renamedImage))
            #expect(renamedImage.assetPath?.hasSuffix(".enc") == true)
            #expect(!FileManager.default.fileExists(atPath: renamePlainURL.path))
            #expect(!FileManager.default.fileExists(atPath: renameDragURL.path))
            var renameDragZeros = [UInt8](repeating: 0xFF, count: 16)
            #expect(Darwin.pread(renameDragFD, &renameDragZeros, renameDragZeros.count, 0) == renameDragZeros.count)
            #expect(renameDragZeros.allSatisfy { $0 == 0 })

            // 3. #fragment-editing a plain .link with a secret converts its .png preview/favicon to .enc via saveAndReconcileItem!
            let fragmentLinkID = UUID()
            let fragPrevURL = try harness.historyStore.writeManagedAsset(
                pngData: pngData,
                role: .linkPreview,
                clipID: fragmentLinkID,
                encrypted: false
            )
            let fragFavURL = try harness.historyStore.writeManagedAsset(
                pngData: pngData,
                role: .linkFavicon,
                clipID: fragmentLinkID,
                encrypted: false
            )
            var fragmentLink = ClipboardItem.fixture(
                id: fragmentLinkID,
                kind: .link,
                text: "https://oauth.example.com/callback"
            )
            fragmentLink.linkPreviewDetails = LinkPreviewDetails(
                url: "https://oauth.example.com/callback",
                title: "OAuth Callback",
                description: "Redirect",
                imagePath: fragPrevURL.path,
                faviconPath: fragFavURL.path,
                fetchedAt: Date()
            )
            try harness.historyStore.saveAndReconcileItem(fragmentLink, convertingExternalAssets: true)
            harness.coordinator.loadHistory(sweepsCaches: false)

            harness.coordinator.editContent(
                try #require(harness.currentItem(fragmentLinkID)),
                text: "https://oauth.example.com/callback#access_token=\(secretToken)"
            )
            let editedFragmentLink = try #require(harness.currentItem(fragmentLinkID))
            #expect(SensitiveContent.shouldEncryptAtRest(editedFragmentLink))
            #expect(editedFragmentLink.linkPreviewDetails?.imagePath?.hasSuffix(".enc") == true)
            #expect(editedFragmentLink.linkPreviewDetails?.faviconPath?.hasSuffix(".enc") == true)
            #expect(!FileManager.default.fileExists(atPath: fragPrevURL.path))
            #expect(!FileManager.default.fileExists(atPath: fragFavURL.path))

            // 4. setSensitive(true) converts .png -> .enc and scrubs ImageDragFiles; setSensitive(false) clears sensitiveContentLifetime expiry while preserving confidentialContentLifetime expiry!
            let toggleImageID = UUID()
            let togglePlainURL = try harness.historyStore.writeManagedAsset(
                pngData: pngData,
                role: .image,
                clipID: toggleImageID,
                encrypted: false
            )
            let toggleImage = ClipboardItem.fixture(
                id: toggleImageID,
                kind: .image,
                text: nil,
                assetPath: togglePlainURL.path,
                imageDigest: harness.historyStore.computeImageDigest(forPNGData: pngData)
            )
            let autoSecretExpiry = Date().addingTimeInterval(3_600)
            var autoSecretClip = ClipboardItem.fixture(
                kind: .text,
                text: "Auto secret \(secretToken)",
                sensitivity: nil
            )
            autoSecretClip.expiresAt = autoSecretExpiry

            let concealedExpiry = Date().addingTimeInterval(7_200)
            var concealedClip = ClipboardItem.fixture(
                kind: .text,
                text: "Concealed password",
                sensitivity: .sensitive
            )
            concealedClip.expiresAt = concealedExpiry
            try harness.historyStore.saveAndReconcileItem(toggleImage, convertingExternalAssets: true)
            try harness.historyStore.saveAndReconcileItem(autoSecretClip, convertingExternalAssets: true)
            try harness.historyStore.saveAndReconcileItem(concealedClip, convertingExternalAssets: true)
            harness.coordinator.loadHistory(sweepsCaches: false)

            let toggleDragURL = try #require(
                ImageDragFiles.makeCopy(
                    of: togglePlainURL,
                    named: ".sensitive-toggle.png",
                    ownerClipID: toggleImageID,
                    requiresEncryption: false
                )
            )
            let toggleDragFD = Darwin.open(toggleDragURL.path, O_RDONLY)
            #expect(toggleDragFD >= 0)
            defer {
                if toggleDragFD >= 0 { Darwin.close(toggleDragFD) }
            }

            harness.coordinator.setSensitive(true, for: try #require(harness.currentItem(toggleImageID)))
            let markedSensitiveImg = try #require(harness.currentItem(toggleImageID))
            #expect(markedSensitiveImg.sensitivity == .sensitive)
            #expect(markedSensitiveImg.assetPath?.hasSuffix(".enc") == true)
            #expect(!FileManager.default.fileExists(atPath: toggleDragURL.path))
            var toggleDragZeros = [UInt8](repeating: 0xFF, count: 16)
            #expect(Darwin.pread(toggleDragFD, &toggleDragZeros, toggleDragZeros.count, 0) == toggleDragZeros.count)
            #expect(toggleDragZeros.allSatisfy { $0 == 0 })

            harness.coordinator.setSensitive(false, for: try #require(harness.currentItem(autoSecretClip.id)))
            let clearedAuto = try #require(harness.currentItem(autoSecretClip.id))
            #expect(clearedAuto.sensitivity == .notSensitive)
            #expect(clearedAuto.expiresAt == nil, "setSensitive(false) must clear sensitiveContentLifetime-armed expiresAt when existing.sensitivity == nil")

            harness.coordinator.setSensitive(false, for: try #require(harness.currentItem(concealedClip.id)))
            let preservedConcealed = try #require(harness.currentItem(concealedClip.id))
            #expect(preservedConcealed.sensitivity == .notSensitive)
            #expect(
                abs((preservedConcealed.expiresAt?.timeIntervalSince1970 ?? 0) - concealedExpiry.timeIntervalSince1970) < 1,
                "setSensitive(false) must preserve confidentialContentLifetime-armed expiresAt when existing.sensitivity == .sensitive"
            )
        }

        @Test
        @MainActor
        func moveToTrashImmediateScrubConcealedExtractionOnboardingExportAndFileThumbnailEviction() async throws {
            defer { ImageDragFiles.removeAll() }

            let harness = try Self.makeCustomHarness()
            defer { harness.cleanup() }

            let secretToken = Self.makeSecretToken(tag: "trash-scrub")
            let pngData = try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 24, color: .systemRed)

            // 1. Disable "Mask sensitive content" (detectSensitiveContent = false) and verify moveToTrash/delete STILL bypasses Trash for all rest-encrypted secrets!
            harness.model.preferences.detectSensitiveContent = false
            harness.model.preferences.trashRetentionDays = 30

            let ocrImageID = UUID()
            let ocrEncURL = try harness.historyStore.writeManagedAsset(
                pngData: pngData,
                role: .image,
                clipID: ocrImageID,
                encrypted: true
            )
            let ocrSecretImage = ClipboardItem.fixture(
                id: ocrImageID,
                kind: .image,
                text: "OCR \(secretToken)",
                assetPath: ocrEncURL.path
            )
            let qrSecretFile = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                qrCodeText: Self.makeWiFiQRSecret(passwordTag: "trashqr"),
                filePaths: ["/tmp/nonexistent-qr-scan.png"]
            )
            let tailSecret220KB = ClipboardItem.fixture(
                kind: .text,
                text: String(repeating: "x", count: 220_000) + " " + secretToken
            )
            let htmlOnlySecret = ClipboardItem.fixture(
                kind: .richText,
                text: "Download Invoice",
                rtfData: try TestSupport.makeRTFData(text: "Download Invoice"),
                html: "<a href='https://billing.example.com?api_key=\(secretToken)'>Download Invoice</a>"
            )
            let unmaskedOverride = ClipboardItem.fixture(
                kind: .text,
                text: "Explicitly non-sensitive \(secretToken)",
                sensitivity: .notSensitive
            )
            #expect(SensitiveContent.shouldEncryptAtRest(ocrSecretImage))
            #expect(SensitiveContent.shouldEncryptAtRest(qrSecretFile))
            #expect(SensitiveContent.shouldEncryptAtRest(tailSecret220KB))
            #expect(SensitiveContent.shouldEncryptAtRest(htmlOnlySecret))
            #expect(!SensitiveContent.shouldEncryptAtRest(unmaskedOverride))

            try harness.seedHistory([ocrSecretImage, qrSecretFile, tailSecret220KB, htmlOnlySecret, unmaskedOverride])
            harness.coordinator.delete([ocrSecretImage, qrSecretFile, tailSecret220KB, htmlOnlySecret, unmaskedOverride])

            #expect(harness.model.items.isEmpty)
            #expect(try harness.trashedIDs() == [unmaskedOverride.id], "Only .notSensitive item may enter Trash; all rest-secret items must scrub immediately")
            #expect(!FileManager.default.fileExists(atPath: ocrEncURL.path))

            // 2. copyMerged and copyTextFromImage / copyTextFromQRCode propagate ConcealedType cleanly.
            let benignA = ClipboardItem.fixture(kind: .text, text: "Alpha line")
            let benignB = ClipboardItem.fixture(kind: .text, text: "Beta line")
            let sensitiveLine = ClipboardItem.fixture(kind: .text, text: "Concealed note", sensitivity: .sensitive)
            try harness.seedHistory([benignA, benignB, sensitiveLine])

            #expect(harness.coordinator.copyMerged([benignA, benignB]))
            #expect(!(harness.pasteboard.types ?? []).contains(PasteboardReader.concealedType))
            #expect(harness.pasteboard.string(forType: PasteboardMonitor.ghostType) == "1")

            #expect(harness.coordinator.copyMerged([benignA, sensitiveLine]))
            #expect((harness.pasteboard.types ?? []).contains(PasteboardReader.concealedType))
            #expect(harness.pasteboard.string(forType: PasteboardMonitor.ghostType) == "1")

            // Non-regex OCR & QR text on a .sensitive .image carries ConcealedType on copyTextFromImage / copyTextFromQRCode!
            let concealedImgID = UUID()
            let concealedImgURL = try harness.historyStore.writeManagedAsset(
                pngData: pngData,
                role: .image,
                clipID: concealedImgID,
                encrypted: true
            )
            let concealedOCRText = "Internal whiteboard PIN 9482"
            let concealedQRText = "BADGE-DOOR-CODE-7710"
            let concealedImgItem = ClipboardItem.fixture(
                id: concealedImgID,
                kind: .image,
                text: concealedOCRText,
                qrCodeText: concealedQRText,
                assetPath: concealedImgURL.path,
                sensitivity: .sensitive
            )
            try harness.seedHistory([concealedImgItem])

            let contentVC = HistoryContentViewController(model: harness.model, coordinator: harness.coordinator)
            defer { TestSupport.drainDelayedPerforms([contentVC] + contentVC.children) }
            let ocrMenuItem = NSMenuItem()
            ocrMenuItem.representedObject = concealedImgItem
            contentVC.copyTextFromImageMenuItem(ocrMenuItem)
            #expect(harness.pasteboard.string(forType: .string) == concealedOCRText)
            #expect((harness.pasteboard.types ?? []).contains(PasteboardReader.concealedType))
            #expect(harness.pasteboard.string(forType: PasteboardMonitor.ghostType) == nil)

            // With confidentialContentLifetime == .dontSave, PasteboardMonitor skips the extracted concealed OCR text!
            harness.model.preferences.confidentialContentLifetime = ContentLifetime.dontSave
            harness.clipboardMonitor.updatePreferences(harness.model.preferences)
            await harness.clipboardMonitor.pollAndWaitForDelivery()
            #expect(!harness.model.items.contains { $0.kind == .text && $0.previewText == concealedOCRText })

            // With confidentialContentLifetime == 120, copying QR text from the .sensitive image re-captures it with sensitivity == .sensitive, expiresAt, and isEncrypted == 1!
            harness.model.preferences.confidentialContentLifetime = 120
            harness.clipboardMonitor.updatePreferences(harness.model.preferences)
            let qrMenuItem = NSMenuItem()
            qrMenuItem.representedObject = concealedImgItem
            contentVC.copyTextFromQRCodeMenuItem(qrMenuItem)
            #expect(harness.pasteboard.string(forType: .string) == concealedQRText)
            #expect((harness.pasteboard.types ?? []).contains(PasteboardReader.concealedType))

            await harness.clipboardMonitor.pollAndWaitForDelivery()
            let recapturedQR = try #require(harness.model.items.first { $0.kind == .text && $0.previewText == concealedQRText })
            #expect(!recapturedQR.isContentLoaded)
            #expect(try harness.historyStore.loadingContent(of: recapturedQR, scope: .body).text == concealedQRText)
            #expect(recapturedQR.sensitivity == .sensitive)
            #expect(recapturedQR.expiresAt != nil)
            harness.historyStore.flushPendingFreePageRelease()
            let diskAfterQRRecapture = Self.databaseDiskBytes(in: harness.supportDirectory)
            #expect(diskAfterQRRecapture.firstRange(of: Data(concealedQRText.utf8)) == nil)

            // 3. OnboardingModel.receivePaste decodes .enc images, and saveImageAsFile / export readAssetData validates .enc.
            let onboarding = OnboardingModel(appModel: harness.model, coordinator: harness.coordinator)
            onboarding.goForward() // .copyItems
            onboarding.goForward() // .openHistory
            onboarding.goForward() // .pasteBack
            #expect(onboarding.step == .pasteBack)

            let onboardingWindow = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            onboardingWindow.isReleasedWhenClosed = false
            defer { onboardingWindow.orderOut(nil) }

            onboarding.receivePaste(of: concealedImgItem, in: onboardingWindow)
            #expect(onboarding.pastedImage != nil)

            let exportedData = try ImageAssetStore.readAssetData(
                at: concealedImgURL,
                role: .image,
                ownerClipID: concealedImgItem.id,
                requiresEncryption: SensitiveContent.shouldEncryptAtRest(concealedImgItem)
            )
            #expect(exportedData == pngData)

            // saveImageAsFile preflight rejects non-image and missing-file items cleanly without opening NSSavePanel.
            let missingImgItem = ClipboardItem.fixture(
                kind: .image,
                text: nil,
                assetPath: harness.supportDirectory.appendingPathComponent("Images/missing.enc").path,
                sensitivity: .sensitive
            )
            #expect(!harness.coordinator.saveImageAsFile(missingImgItem, presenting: onboardingWindow))
            #expect(harness.model.lastError != nil)

            // 4. External .file paths are evicted from ImageAssetThumbnailLoader.shared on setSensitive(true), delete (removeFilePreviewFiles), and clearHistory().
            try await TestSupport.withTemporaryDirectory { extDir in
                let extFile1 = extDir.appendingPathComponent("ext1.png")
                let extFile2 = extDir.appendingPathComponent("ext2.png")
                try pngData.write(to: extFile1)
                try pngData.write(to: extFile2)

                let fileClip1 = ClipboardItem.fixture(kind: .file, text: nil, filePaths: [extFile1.path])
                let fileClip2 = ClipboardItem.fixture(kind: .file, text: nil, filePaths: [extFile2.path])
                try harness.seedHistory([fileClip1, fileClip2])

                @MainActor
                func warmThumbnail(_ url: URL) async throws {
                    var ready = false
                    if ImageAssetThumbnailLoader.shared.thumbnail(for: url, maximumPixelSize: 128, completion: { _ in ready = true }) != nil {
                        ready = true
                    }
                    #expect(await TestSupport.waitUntil { ready })
                    #expect(ImageAssetThumbnailLoader.shared.thumbnail(for: url, maximumPixelSize: 128, completion: { _ in }) != nil)
                }

                try await warmThumbnail(extFile1)
                harness.coordinator.setSensitive(true, for: try #require(harness.currentItem(fileClip1.id)))
                #expect(ImageAssetThumbnailLoader.shared.thumbnail(for: extFile1, maximumPixelSize: 128, completion: { _ in }) == nil)

                try await warmThumbnail(extFile1)
                harness.coordinator.delete(try #require(harness.currentItem(fileClip1.id)))
                #expect(ImageAssetThumbnailLoader.shared.thumbnail(for: extFile1, maximumPixelSize: 128, completion: { _ in }) == nil)

                try await warmThumbnail(extFile2)
                harness.coordinator.clearHistory()
                #expect(ImageAssetThumbnailLoader.shared.thumbnail(for: extFile2, maximumPixelSize: 128, completion: { _ in }) == nil)
            }
        }

        @Test
        @MainActor
        func orphanSweepCancellationConcurrentStoreCloseAndLockedStoreLifecycleGuards() async throws {
            defer { ImageDragFiles.removeAll() }

            // Part A: Backdated orphaned .enc scrubbing + archive import orphan preservation + concurrent close().
            do {
                let supportDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ClipBookOrphanSweep-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: supportDir) }

                let masterKey = SymmetricKey(size: .bits256)
                let keyProvider = InMemoryDatabaseKeyProvider(key: masterKey)
                let harness = try Self.makeCustomHarness(supportDirectory: supportDir, keyProvider: keyProvider)
                defer { harness.cleanup() }

                let pngData = try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 24)
                let keptID = UUID()
                let keptEncURL = try harness.historyStore.writeManagedAsset(pngData: pngData, role: .image, clipID: keptID, encrypted: true)
                let keptClip = ClipboardItem.fixture(id: keptID, kind: .image, text: nil, assetPath: keptEncURL.path, sensitivity: .sensitive)
                try harness.seedHistory([keptClip])

                let orphanID = UUID()
                let orphanEncURL = try harness.historyStore.writeManagedAsset(pngData: pngData, role: .image, clipID: orphanID, encrypted: true)
                let freshOrphanID = UUID()
                let freshOrphanEncURL = try harness.historyStore.writeManagedAsset(pngData: pngData, role: .image, clipID: freshOrphanID, encrypted: true)

                // Warm thumbnail cache for orphanEncURL and backdate orphanEncURL by 20 minutes (>10m threshold).
                var orphanWarm = false
                if ImageAssetThumbnailLoader.shared.thumbnail(
                    for: orphanEncURL,
                    maximumPixelSize: 128,
                    assetContext: .init(role: .image, ownerClipID: orphanID, requiresEncryption: true),
                    completion: { _ in orphanWarm = true }
                ) != nil {
                    orphanWarm = true
                }
                #expect(await TestSupport.waitUntil { orphanWarm })

                let orphanFD = Darwin.open(orphanEncURL.path, O_RDONLY)
                #expect(orphanFD >= 0)
                defer {
                    if orphanFD >= 0 { Darwin.close(orphanFD) }
                }

                let orphanEncPath = orphanEncURL.path
                let twentyMinutesAgo = Date().addingTimeInterval(-20 * 60)
                try FileManager.default.setAttributes([.modificationDate: twentyMinutesAgo], ofItemAtPath: orphanEncPath)

                #expect(harness.coordinator.loadHistory(sweepsCaches: true))
                let swept = await TestSupport.waitUntil {
                    !FileManager.default.fileExists(atPath: orphanEncPath)
                }
                #expect(swept)
                #expect(FileManager.default.fileExists(atPath: keptEncURL.path))
                #expect(FileManager.default.fileExists(atPath: freshOrphanEncURL.path))

                var zeroedOrphan = [UInt8](repeating: 0xFF, count: 16)
                #expect(Darwin.pread(orphanFD, &zeroedOrphan, zeroedOrphan.count, 0) == zeroedOrphan.count)
                #expect(zeroedOrphan.allSatisfy { $0 == 0 }, "Orphaned .enc file must be zero-filled via ImageAssetStore.secureUnlink")
                #expect(
                    ImageAssetThumbnailLoader.shared.thumbnail(
                        for: orphanEncURL,
                        maximumPixelSize: 128,
                        assetContext: .init(role: .image, ownerClipID: orphanID, requiresEncryption: true),
                        completion: { _ in }
                    ) == nil
                )

                // Verify cancelOrphanedFileSweeps + v1 archive import preserves >10m-old imported assets!
                let archiveParent = supportDir.appendingPathComponent("ArchiveTemp", isDirectory: true)
                try FileManager.default.createDirectory(at: archiveParent, withIntermediateDirectories: true)
                do {
                    let archiveURL = archiveParent.appendingPathComponent("Export.clipbookarchive", isDirectory: true)
                    let importedID = UUID()
                    let exportDirImages = archiveParent.appendingPathComponent("SourceSupport/Images", isDirectory: true)
                    try FileManager.default.createDirectory(at: exportDirImages, withIntermediateDirectories: true)
                    let exportedSourcePNG = exportDirImages.appendingPathComponent("\(importedID.uuidString).png")
                    try pngData.write(to: exportedSourcePNG)
                    try FileManager.default.setAttributes([.modificationDate: twentyMinutesAgo], ofItemAtPath: exportedSourcePNG.path)

                    let sourceArchiveService = ClipBookArchiveService(
                        supportDirectory: archiveParent.appendingPathComponent("SourceSupport", isDirectory: true)
                    )
                    let archiveItem = ClipboardItem.fixture(
                        id: importedID,
                        kind: .image,
                        text: "Imported v1 screenshot",
                        assetPath: exportedSourcePNG.path
                    )
                    try sourceArchiveService.export(items: [archiveItem], tags: [], to: archiveURL, progress: { _ in })

                    // Trigger an orphan sweep and cancel it immediately before importing, matching archive import flow.
                    _ = harness.coordinator.loadHistory(sweepsCaches: true)
                    harness.coordinator.cancelOrphanedFileSweeps(waitUntilDone: true)
                    let targetArchiveService = ClipBookArchiveService(supportDirectory: supportDir)
                    _ = try targetArchiveService.import(from: archiveURL, into: harness.historyStore, progress: { _ in })
                    #expect(harness.coordinator.loadHistory(sweepsCaches: false))
                    let importedStored = try #require(harness.currentItem(importedID))
                    let importedAssetPath = try #require(importedStored.assetPath)
                    #expect(FileManager.default.fileExists(atPath: importedAssetPath))
                }
            }

            // Concurrent GRDBHistoryStore.close() while background readers run must drain cleanly without reopening SQLite!
            do {
                let closeDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ClipBookConcurrentClose-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: closeDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: closeDir) }

                let closeStore = GRDBHistoryStore(directory: closeDir, keyProvider: InMemoryDatabaseKeyProvider())
                var seededIDs: [UUID] = []
                try closeStore.performInTransaction {
                    for index in 0..<40 {
                        let item = ClipboardItem.fixture(kind: .text, text: "Concurrent row \(index)")
                        seededIDs.append(item.id)
                        try closeStore.upsert(item)
                    }
                }
                let idsSnapshot = seededIDs
                let readers = (0..<4).map { _ in
                    Task.detached {
                        for _ in 0..<25 {
                            _ = try? closeStore.fetchAll()
                            _ = try? closeStore.fetchSearchTexts(for: idsSnapshot, trashed: false, tagNamesByID: [:], isCancelled: { false })
                        }
                    }
                }
                try? await Task.sleep(for: .milliseconds(10))
                closeStore.close()
                for reader in readers {
                    await reader.value
                }
                // After close(), removing the directory leaves History.sqlite absent even if late calls arrive.
                try FileManager.default.removeItem(at: closeDir)
                _ = try? closeStore.fetchAll()
                #expect(!FileManager.default.fileExists(atPath: closeDir.appendingPathComponent("History.sqlite").path))
            }

            // Part B: StoreLockState != .unlocked skips reboot-clear, quit-clear, retention, expiry, and orphan GC until retryUnlockHistoryStore() succeeds!
            do {
                let lockedDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ClipBookLockedLifecycle-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: lockedDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: lockedDir) }

                let realMasterKey = SymmetricKey(size: .bits256)
                let seedKeyProvider = InMemoryDatabaseKeyProvider(key: realMasterKey)
                let pngData = try TestSupport.makePNGData(pixelWidth: 20, pixelHeight: 20)
                let survivingClip = ClipboardItem.fixture(
                    kind: .text,
                    text: "Must survive locked startup and quit",
                    copiedAt: Date().addingTimeInterval(-86_400 * 10)
                )
                var expiringClip = ClipboardItem.fixture(
                    kind: .text,
                    text: "Expired while locked"
                )
                expiringClip.expiresAt = Date().addingTimeInterval(-60)
                let backdatedOrphanID = UUID()
                var backdatedOrphanURL: URL!

                do {
                    let seedStore = GRDBHistoryStore(directory: lockedDir, keyProvider: seedKeyProvider)
                    defer { seedStore.close() }
                    try seedStore.saveAndReconcileItem(survivingClip, convertingExternalAssets: true)
                    try seedStore.saveAndReconcileItem(expiringClip, convertingExternalAssets: true)
                    backdatedOrphanURL = try seedStore.writeManagedAsset(
                        pngData: pngData,
                        role: .image,
                        clipID: backdatedOrphanID,
                        encrypted: true
                    )
                    try FileManager.default.setAttributes(
                        [.modificationDate: Date().addingTimeInterval(-20 * 60)],
                        ofItemAtPath: backdatedOrphanURL.path
                    )
                }

                // Open a coordinator whose keyProvider initially fails with interactionNotAllowed.
                let toggleableKeyProvider = InMemoryDatabaseKeyProvider(
                    key: nil,
                    error: .encryptionKeyUnavailable(.interactionNotAllowed)
                )
                let lockedHarness = try Self.makeCustomHarness(
                    supportDirectory: lockedDir,
                    keyProvider: toggleableKeyProvider,
                    configureInitialPreferences: { prefs in
                        prefs.clearHistoryOnReboot = true
                        prefs.clearHistoryOnQuit = true
                        prefs.textRetentionDays = 1 // 1-day retention would wipe 10-day-old survivingClip if run while locked!
                    }
                )
                defer { lockedHarness.cleanup() }

                // Seed a stale kernel boot time so a normal unlocked start() would treat this launch as a reboot and clear history!
                let priorBootTime = 1_600_000_000.0
                lockedHarness.preferencesStore.recordBootTimes(
                    kernelBootTime: priorBootTime,
                    uptimeRelativeBootTime: priorBootTime
                )

                lockedHarness.coordinator.start()
                #expect(lockedHarness.historyStore.lockState == .locked(.interactionNotAllowed))
                #expect(lockedHarness.clipboardMonitor.isPaused)
                #expect(lockedHarness.model.lastError != nil)
                #expect(lockedHarness.model.items.isEmpty)
                #expect(
                    lockedHarness.preferencesStore.lastKnownKernelBootTime() == priorBootTime,
                    "Locked start() must not overwrite lastKnownKernelBootTime before history can be cleared"
                )

                // Toggling pause while locked must keep clipboardMonitor paused.
                lockedHarness.coordinator.togglePaused()
                #expect(lockedHarness.clipboardMonitor.isPaused)
                lockedHarness.coordinator.togglePaused()
                #expect(lockedHarness.clipboardMonitor.isPaused)

                // Stopping while locked with clearHistoryOnQuit == true must NOT clear SQLite!
                lockedHarness.coordinator.stop()
                try? await Task.sleep(for: .milliseconds(80))
                #expect(FileManager.default.fileExists(atPath: backdatedOrphanURL.path), "Orphan GC must not run while locked")

                // Test keyMismatch transition too before providing the real key.
                toggleableKeyProvider.setError(nil)
                toggleableKeyProvider.setKey(SymmetricKey(size: .bits256))
                #expect(!lockedHarness.coordinator.retryUnlockHistoryStore())
                #expect(lockedHarness.historyStore.lockState == .keyMismatch)
                #expect(lockedHarness.clipboardMonitor.isPaused)
                #expect(lockedHarness.model.lastError != nil)

                // Turn off reboot/retention destructive flags so we verify all surviving rows were still intact on disk, then unlock!
                lockedHarness.model.preferences.clearHistoryOnReboot = false
                lockedHarness.model.preferences.textRetentionDays = AppPreferences.unlimitedRetentionDays
                toggleableKeyProvider.setKey(realMasterKey)
                #expect(lockedHarness.coordinator.retryUnlockHistoryStore())
                #expect(lockedHarness.historyStore.lockState == .unlocked)
                #expect(lockedHarness.model.lastError == nil)
                #expect(!lockedHarness.clipboardMonitor.isPaused)
                #expect(lockedHarness.model.items.map(\.id) == [survivingClip.id], "Surviving clip stays intact while expired clip is cleaned on unlock")

                let backdatedOrphanPath = backdatedOrphanURL.path
                let orphanCleanedAfterUnlock = await TestSupport.waitUntil {
                    !FileManager.default.fileExists(atPath: backdatedOrphanPath)
                }
                #expect(orphanCleanedAfterUnlock)

                // Verify Combine trash observer was bound only once across start() + retryUnlockHistoryStore().
                lockedHarness.coordinator.delete(survivingClip)
                lockedHarness.model.selectedHistoryFilterContentTypes = [.trash]
                #expect(lockedHarness.model.trashedItems.map(\.id) == [survivingClip.id])
            }
        }

        @Test
        @MainActor
        func storeLockStateInitRetryUnlockAndArchiveExportImportModesEndToEnd() async throws {
            let fileManager = FileManager.default
            let workspace = fileManager.temporaryDirectory
                .appendingPathComponent("ClipBookArchiveModes-\(UUID().uuidString)", isDirectory: true)
            try fileManager.createDirectory(at: workspace, withIntermediateDirectories: true)
            defer { try? fileManager.removeItem(at: workspace) }

            // Part 1: AppModel.storeLockState initialization, archive guard while locked/mismatched,
            // and retryUnlockHistoryStore() transitions (without calling start() or mutating global L10n!).
                do {
                    let lockedDir = workspace.appendingPathComponent("LockedStoreInit", isDirectory: true)
                    try fileManager.createDirectory(at: lockedDir, withIntermediateDirectories: true)

                    let masterKey = SymmetricKey(size: .bits256)
                    let seededItem = ClipboardItem.fixture(
                        kind: .text,
                        text: "Unlocked after retry item",
                        copiedAt: Date(timeIntervalSince1970: 1_710_500_100)
                    )
                    do {
                        let seedStore = GRDBHistoryStore(
                            directory: lockedDir,
                            keyProvider: InMemoryDatabaseKeyProvider(key: masterKey)
                        )
                        defer { seedStore.close() }
                        _ = try seedStore.saveAndReconcileItem(seededItem, convertingExternalAssets: true)
                    }

                    let toggleProvider = InMemoryDatabaseKeyProvider(
                        key: nil,
                        error: .encryptionKeyUnavailable(.interactionNotAllowed)
                    )
                    let lockedHarness = try Self.makeCustomHarness(
                        supportDirectory: lockedDir,
                        keyProvider: toggleProvider,
                        probeStoreBeforeInit: true
                    )
                    defer { lockedHarness.cleanup() }

                    // AppCoordinator.init initializes model.storeLockState directly from historyStore.lockState!
                    #expect(lockedHarness.model.storeLockState == .locked(.interactionNotAllowed))
                    let dummyArchiveURL = workspace.appendingPathComponent("ShouldNotStart.clipbookarchive", isDirectory: true)
                    #expect(
                        !lockedHarness.coordinator.beginExportHistoryArchive(
                            mode: .unencryptedIncludingSensitive,
                            destinationURL: dummyArchiveURL,
                            progress: { _ in },
                            completion: { _ in }
                        )
                    )
                    #expect(
                        !lockedHarness.coordinator.performImportHistoryArchive(
                            from: dummyArchiveURL,
                            passphrase: nil,
                            progress: { _ in },
                            completion: { _ in }
                        )
                    )

                    // Wrong key transitions model.storeLockState to .keyMismatch and keeps export/import blocked.
                    toggleProvider.setError(nil)
                    toggleProvider.setKey(SymmetricKey(size: .bits256))
                    #expect(!lockedHarness.coordinator.retryUnlockHistoryStore())
                    #expect(lockedHarness.model.storeLockState == .keyMismatch)
                    #expect(lockedHarness.model.lastError != nil)
                    #expect(lockedHarness.clipboardMonitor.isPaused)
                    #expect(
                        !lockedHarness.coordinator.beginExportHistoryArchive(
                            mode: .unencryptedIncludingSensitive,
                            destinationURL: dummyArchiveURL,
                            progress: { _ in },
                            completion: { _ in }
                        )
                    )

                    // Providing the matching master key unlocks the store, updates model.storeLockState, and loads history.
                    toggleProvider.setKey(masterKey)
                    #expect(lockedHarness.coordinator.retryUnlockHistoryStore())
                    #expect(lockedHarness.model.storeLockState == .unlocked)
                    #expect(lockedHarness.model.lastError == nil)
                    #expect(!lockedHarness.clipboardMonitor.isPaused)
                    #expect(lockedHarness.model.items.map(\.id) == [seededItem.id])
                }

                // Part 2: exportableHistoryContainsSensitiveItems(), all 3 ArchiveExportMode branches,
                // verifyArchivePassphrase (async throws), and performImportHistoryArchive end-to-end!
                let sourceDir = workspace.appendingPathComponent("ExportSource", isDirectory: true)
                let sourceHarness = try Self.makeCustomHarness(supportDirectory: sourceDir)
                defer { sourceHarness.cleanup() }

                #expect(sourceHarness.model.storeLockState == .unlocked)
                #expect(!sourceHarness.coordinator.exportableHistoryContainsSensitiveItems())

                let generalTag = try sourceHarness.historyStore.createTag(name: "GeneralExport", color: "#2196F3")
                let opsTag = try sourceHarness.historyStore.createTag(name: "OpsExport", color: "#E91E63")

                let plainTextItem = ClipboardItem.fixture(
                    kind: .text,
                    title: "Public Release Notes",
                    text: "PublicCoordPlainBody2026",
                    copiedAt: Date(timeIntervalSince1970: 1_710_500_200),
                    tags: [generalTag.id]
                )

                let plainImageBytes = try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 16, color: .systemGreen)
                let plainImageID = UUID()
                let plainImageURL = try sourceHarness.historyStore.writeManagedAsset(
                    pngData: plainImageBytes,
                    role: .image,
                    clipID: plainImageID,
                    encrypted: false
                )
                let plainImageItem = ClipboardItem.fixture(
                    id: plainImageID,
                    kind: .image,
                    title: "Public Diagram",
                    text: "PublicImageOCRText",
                    assetPath: plainImageURL.path,
                    imageDigest: sourceHarness.historyStore.computeImageDigest(forPNGData: plainImageBytes),
                    copiedAt: Date(timeIntervalSince1970: 1_710_500_300),
                    tags: [generalTag.id]
                )

                let secretToken = ["sk", "-proj-", "COORD_EXPORT_SECRET_TOKEN_1122334455667788"].joined()
                let overriddenNotSensitive = ClipboardItem.fixture(
                    kind: .text,
                    text: "Overridden \(secretToken)",
                    copiedAt: Date(timeIntervalSince1970: 1_710_500_350),
                    sensitivity: .notSensitive
                )
                var expiringSensitiveItem = ClipboardItem.fixture(
                    kind: .text,
                    text: "Ephemeral \(secretToken)",
                    copiedAt: Date(timeIntervalSince1970: 1_710_500_360)
                )
                expiringSensitiveItem.expiresAt = Date().addingTimeInterval(600)

                // Verify expiring sensitive items and .notSensitive overrides do NOT trigger sensitive export warning!
                try sourceHarness.seedHistory([plainTextItem, plainImageItem, overriddenNotSensitive, expiringSensitiveItem])
                #expect(!sourceHarness.coordinator.exportableHistoryContainsSensitiveItems())

                // Add persistent sensitive text and sensitive .enc image -> exportableHistoryContainsSensitiveItems() == true!
                let sensitiveTextItem = ClipboardItem.fixture(
                    kind: .text,
                    title: "Prod Credential",
                    text: "Credential \(secretToken)",
                    copiedAt: Date(timeIntervalSince1970: 1_710_500_400),
                    tags: [opsTag.id]
                )
                let sensitiveImageBytes = try TestSupport.makePNGData(pixelWidth: 28, pixelHeight: 20, color: .systemRed)
                let sensitiveImageID = UUID()
                let sensitiveImageURL = try sourceHarness.historyStore.writeManagedAsset(
                    pngData: sensitiveImageBytes,
                    role: .image,
                    clipID: sensitiveImageID,
                    encrypted: true
                )
                let sensitiveImageItem = ClipboardItem.fixture(
                    id: sensitiveImageID,
                    kind: .image,
                    title: "Secret Screenshot",
                    text: "SecretImageOCRMarker",
                    assetPath: sensitiveImageURL.path,
                    imageDigest: sourceHarness.historyStore.computeImageDigest(forPNGData: sensitiveImageBytes),
                    copiedAt: Date(timeIntervalSince1970: 1_710_500_500),
                    tags: [opsTag.id],
                    sensitivity: .sensitive
                )
                _ = try sourceHarness.historyStore.saveAndReconcileItem(sensitiveTextItem, convertingExternalAssets: true)
                _ = try sourceHarness.historyStore.saveAndReconcileItem(sensitiveImageItem, convertingExternalAssets: false)
                #expect(sourceHarness.coordinator.loadHistory(sweepsCaches: false))
                #expect(sourceHarness.model.items.count == 6)
                #expect(sourceHarness.model.items.allSatisfy { !$0.isContentLoaded })
                #expect(sourceHarness.coordinator.exportableHistoryContainsSensitiveItems())

                // Helper to await beginExportHistoryArchive cleanly on @MainActor.
                @MainActor
                func runExport(
                    mode: ArchiveExportMode,
                    to destinationURL: URL
                ) async throws -> (result: ClipBookArchiveExportResult, progress: [ClipBookArchiveProgress]) {
                    var recordedProgress: [ClipBookArchiveProgress] = []
                    let outcome: Result<ClipBookArchiveExportResult, Error> = await withCheckedContinuation { continuation in
                        let started = sourceHarness.coordinator.beginExportHistoryArchive(
                            mode: mode,
                            destinationURL: destinationURL,
                            progress: { step in
                                recordedProgress.append(step)
                            },
                            completion: { completionResult in
                                continuation.resume(returning: completionResult)
                            }
                        )
                        #expect(started)
                    }
                    return (try outcome.get(), recordedProgress)
                }

                // Mode A: .encrypted(passphrase:) exports formatVersion == 3 (5 non-expiring items, 2 tags).
                let nfdPassphrase = "caf\u{0065}\u{0301}-coord"
                let nfcPassphrase = "caf\u{00E9}-coord"
                let encryptedArchiveURL = workspace.appendingPathComponent("ModeEncrypted.clipbookarchive", isDirectory: true)
                let (encExportResult, encProgress) = try await runExport(
                    mode: .encrypted(passphrase: nfdPassphrase),
                    to: encryptedArchiveURL
                )
                #expect(encExportResult == ClipBookArchiveExportResult(url: encryptedArchiveURL, itemCount: 5, tagCount: 2))
                #expect(encProgress.last == ClipBookArchiveProgress(completedItemCount: 5, totalItemCount: 5))
                #expect(
                    try sourceHarness.coordinator.inspectArchive(at: encryptedArchiveURL)
                        == ClipBookArchiveInspection(formatVersion: 3, isEncrypted: true)
                )

                // verifyArchivePassphrase (async throws): NFC succeeds, wrong throws .incorrectPassphrase, empty throws .emptyPassphrase.
                sourceHarness.clipboardMonitor.isPaused = false
                try await sourceHarness.coordinator.verifyArchivePassphrase(nfcPassphrase, for: encryptedArchiveURL)
                #expect(!sourceHarness.clipboardMonitor.isPaused)
                await #expect(throws: ClipBookArchiveError.incorrectPassphrase) {
                    try await sourceHarness.coordinator.verifyArchivePassphrase("wrong-passphrase", for: encryptedArchiveURL)
                }
                await #expect(throws: ClipBookArchiveError.emptyPassphrase) {
                    try await sourceHarness.coordinator.verifyArchivePassphrase("", for: encryptedArchiveURL)
                }

                // Mode B: .unencryptedSkippingSensitive omits the 2 sensitive items + expiring item (exports 3 plain items, retains 2 tags).
                let skipArchiveURL = workspace.appendingPathComponent("ModeSkipSensitive.clipbookarchive", isDirectory: true)
                let (skipExportResult, skipProgress) = try await runExport(
                    mode: .unencryptedSkippingSensitive,
                    to: skipArchiveURL
                )
                #expect(skipExportResult == ClipBookArchiveExportResult(url: skipArchiveURL, itemCount: 3, tagCount: 2))
                #expect(skipProgress.last == ClipBookArchiveProgress(completedItemCount: 3, totalItemCount: 3))
                #expect(
                    try sourceHarness.coordinator.inspectArchive(at: skipArchiveURL)
                        == ClipBookArchiveInspection(formatVersion: 1, isEncrypted: false)
                )

                // The archive is one file, so it is unpacked to be read as a folder.
                func unpackedFolder(of archiveURL: URL, named name: String) throws -> URL {
                    let directory = workspace.appendingPathComponent("Unpacked-\(name)", isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/aa")
                    process.arguments = ["extract", "-i", archiveURL.path, "-d", directory.path]
                    try process.run()
                    process.waitUntilExit()
                    #expect(process.terminationStatus == 0)
                    return directory
                }
                let skipFolderURL = try unpackedFolder(of: skipArchiveURL, named: "skip")
                let skipHistoryText = try String(
                    contentsOf: skipFolderURL.appendingPathComponent("history.json"),
                    encoding: .utf8
                )
                #expect(!skipHistoryText.contains("Credential \(secretToken)"))
                #expect(!skipHistoryText.contains("SecretImageOCRMarker"))
                #expect(!skipHistoryText.contains("Ephemeral \(secretToken)"))
                #expect(skipHistoryText.contains("PublicCoordPlainBody2026"))

                // Mode C: .unencryptedIncludingSensitive exports all 5 non-expiring items as formatVersion == 1 (decrypting .enc image to .png).
                let includeArchiveURL = workspace.appendingPathComponent("ModeIncludeSensitive.clipbookarchive", isDirectory: true)
                let (inclExportResult, _) = try await runExport(
                    mode: .unencryptedIncludingSensitive,
                    to: includeArchiveURL
                )
                #expect(inclExportResult == ClipBookArchiveExportResult(url: includeArchiveURL, itemCount: 5, tagCount: 2))
                #expect(
                    try sourceHarness.coordinator.inspectArchive(at: includeArchiveURL)
                        == ClipBookArchiveInspection(formatVersion: 1, isEncrypted: false)
                )
                let includeFolderURL = try unpackedFolder(of: includeArchiveURL, named: "include")
                let inclHistoryText = try String(
                    contentsOf: includeFolderURL.appendingPathComponent("history.json"),
                    encoding: .utf8
                )
                #expect(inclHistoryText.contains("Credential \(secretToken)"))
                #expect(!inclHistoryText.contains("Ephemeral \(secretToken)"))
                let decryptedV1ImageURL = includeFolderURL
                    .appendingPathComponent("assets/images/\(sensitiveImageID.uuidString).png")
                #expect(try Data(contentsOf: decryptedV1ImageURL) == sensitiveImageBytes)

                // End-to-end performImportHistoryArchive into fresh destination coordinators!
                let destEncryptedHarness = try Self.makeCustomHarness(
                    supportDirectory: workspace.appendingPathComponent("ImportDestEncrypted", isDirectory: true)
                )
                defer { destEncryptedHarness.cleanup() }

                @MainActor
                func runImport(
                    into targetHarness: TestCoordinatorHarness,
                    from url: URL,
                    passphrase: String?
                ) async -> (outcome: Result<ClipBookArchiveImportResult, Error>, progress: [ClipBookArchiveProgress]) {
                    var steps: [ClipBookArchiveProgress] = []
                    let outcome: Result<ClipBookArchiveImportResult, Error> = await withCheckedContinuation { continuation in
                        let started = targetHarness.coordinator.performImportHistoryArchive(
                            from: url,
                            passphrase: passphrase,
                            progress: { step in
                                steps.append(step)
                            },
                            completion: { result in
                                continuation.resume(returning: result)
                            }
                        )
                        #expect(started)
                    }
                    return (outcome, steps)
                }

                // 1) Missing passphrase on v2 archive fails with .passphraseRequired and restores clipboardMonitor state.
                let (missingPassOutcome, _) = await runImport(
                    into: destEncryptedHarness,
                    from: encryptedArchiveURL,
                    passphrase: nil
                )
                #expect(throws: ClipBookArchiveError.passphraseRequired) {
                    _ = try missingPassOutcome.get()
                }
                #expect(destEncryptedHarness.model.items.isEmpty)
                #expect(!destEncryptedHarness.clipboardMonitor.isPaused)

                // 2) Wrong passphrase fails with .incorrectPassphrase.
                let (wrongPassOutcome, _) = await runImport(
                    into: destEncryptedHarness,
                    from: encryptedArchiveURL,
                    passphrase: "wrong"
                )
                #expect(throws: ClipBookArchiveError.incorrectPassphrase) {
                    _ = try wrongPassOutcome.get()
                }
                #expect(destEncryptedHarness.model.items.isEmpty)

                // 3) Valid NFC passphrase imports all 5 items & 2 tags, keeping headers unloaded and sensitive assets .enc!
                let (validV2Outcome, validV2Steps) = await runImport(
                    into: destEncryptedHarness,
                    from: encryptedArchiveURL,
                    passphrase: nfcPassphrase
                )
                let v2ImportResult = try validV2Outcome.get()
                #expect(v2ImportResult.itemCount == 5)
                #expect(v2ImportResult.tagCount == 2)
                #expect(validV2Steps.last == ClipBookArchiveProgress(completedItemCount: 5, totalItemCount: 5))
                #expect(destEncryptedHarness.model.items.count == 5)
                #expect(destEncryptedHarness.model.items.allSatisfy { !$0.isContentLoaded })
                #expect(destEncryptedHarness.model.tags.count == 2)
                #expect(!destEncryptedHarness.clipboardMonitor.isPaused)

                let destSensImg = try #require(destEncryptedHarness.currentItem(sensitiveImageID))
                let destSensImgURL = URL(fileURLWithPath: try #require(destSensImg.assetPath))
                #expect(destSensImgURL.pathExtension == "enc")
                #expect(
                    try ImageAssetStore.readAssetData(
                        at: destSensImgURL,
                        role: .image,
                        ownerClipID: sensitiveImageID,
                        requiresEncryption: true
                    ) == sensitiveImageBytes
                )
                let destPlainImg = try #require(destEncryptedHarness.currentItem(plainImageID))
                let destPlainImgURL = URL(fileURLWithPath: try #require(destPlainImg.assetPath))
                #expect(destPlainImgURL.pathExtension == "png")
                #expect(try Data(contentsOf: destPlainImgURL) == plainImageBytes)

                // 4) Unencrypted skip-sensitive v1 archive imports the 3 plain items & 2 tags cleanly.
                let destSkipHarness = try Self.makeCustomHarness(
                    supportDirectory: workspace.appendingPathComponent("ImportDestSkip", isDirectory: true)
                )
                defer { destSkipHarness.cleanup() }
                let (skipImportOutcome, _) = await runImport(
                    into: destSkipHarness,
                    from: skipArchiveURL,
                    passphrase: nil
                )
                let skipImportResult = try skipImportOutcome.get()
                #expect(skipImportResult.itemCount == 3)
                #expect(skipImportResult.tagCount == 2)
                #expect(
                    Set(destSkipHarness.model.items.map(\.id))
                        == Set([plainTextItem.id, plainImageID, overriddenNotSensitive.id])
                )
        }
    }

    @Suite(.serialized)
    struct LazyConsumerHydrationMatrixTests {
        private static let sentinel = "TAIL_SENTINEL_AT_40KB"

        private static func make40KBBody(prefix: String = "") -> String {
            let padCount = max(0, 40_020 - prefix.count - sentinel.count)
            return prefix + String(repeating: "a", count: padCount) + sentinel
        }

        @Test
        @MainActor
        func pasteCoordinatorActionsMergeSplitLifetimeAndBatchTagUpdatesUseMinimalContentScopes() async throws {
            let (harness, spyStore, pasteService) = try TestSupport.makeSpiedTestCoordinator()
            defer { harness.cleanup() }

            let baseTime = Date(timeIntervalSince1970: 1_710_100_000)
            let text40KB = Self.make40KBBody()
            #expect(text40KB.count == 40_020)

            let richText40KB = Self.make40KBBody(prefix: "RichHead ")
            let richRTF40KB = try TestSupport.makeRTFData(text: richText40KB)
            let richHTML40KB = "<div class='rich'>\(richText40KB)</div>"

            let longURLString = "https://example.com/resource?blob="
                + String(repeating: "q", count: 40_000)
                + "_"
                + Self.sentinel

            let ocrText40KB = Self.make40KBBody(prefix: "OCR ")
            let qrText40KB = "https://qr.example.com/v?" + String(repeating: "z", count: 12_000) + Self.sentinel

            let pngBytes = try TestSupport.makePNGData(pixelWidth: 32, pixelHeight: 24)
            let ocrImageID = UUID()
            let ocrImageURL = try spyStore.writeManagedAsset(pngData: pngBytes, role: .image, clipID: ocrImageID, encrypted: false)
            let plainImageID = UUID()
            let plainImageURL = try spyStore.writeManagedAsset(pngData: pngBytes, role: .image, clipID: plainImageID, encrypted: false)

            let sampleFileURL = harness.supportDirectory.appendingPathComponent("sample-doc.txt")
            try Data("file-bytes".utf8).write(to: sampleFileURL)

            let svgBody12KB = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"64\" height=\"64\"><!-- "
                + String(repeating: "s", count: 12_000)
                + " --><rect width=\"64\" height=\"64\" fill=\"#3366FF\"/></svg>"

            let seededText = ClipboardItem.fixture(
                kind: .text,
                text: text40KB,
                copiedAt: baseTime.addingTimeInterval(10)
            )
            let seededRich = ClipboardItem.fixture(
                kind: .richText,
                text: richText40KB,
                rtfData: richRTF40KB,
                html: richHTML40KB,
                copiedAt: baseTime.addingTimeInterval(20)
            )
            let seededHTMLOnlyRich = ClipboardItem.fixture(
                kind: .richText,
                text: "",
                rtfData: nil,
                html: "<p>HTMLOnly_\(Self.sentinel)</p>",
                copiedAt: baseTime.addingTimeInterval(25)
            )
            let seededLink = ClipboardItem.fixture(
                kind: .link,
                text: longURLString,
                copiedAt: baseTime.addingTimeInterval(30)
            )
            let seededOCRImage = ClipboardItem.fixture(
                id: ocrImageID,
                kind: .image,
                text: ocrText40KB,
                qrCodeText: qrText40KB,
                assetPath: ocrImageURL.path,
                copiedAt: baseTime.addingTimeInterval(40)
            )
            let seededPlainImage = ClipboardItem.fixture(
                id: plainImageID,
                kind: .image,
                text: nil,
                qrCodeText: nil,
                assetPath: plainImageURL.path,
                copiedAt: baseTime.addingTimeInterval(45)
            )
            let seededFile = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: [sampleFileURL.path],
                copiedAt: baseTime.addingTimeInterval(50)
            )
            let seededSVG = ClipboardItem.fixture(
                kind: .text,
                text: svgBody12KB,
                copiedAt: baseTime.addingTimeInterval(55)
            )

            try harness.seedHistory([
                seededText,
                seededRich,
                seededHTMLOnlyRich,
                seededLink,
                seededOCRImage,
                seededPlainImage,
                seededFile,
                seededSVG,
            ])

            // Every item in AppModel after loadHistory() is an unloaded header with empty searchText.
            #expect(harness.model.items.count == 8)
            #expect(harness.model.items.allSatisfy { !$0.isContentLoaded && !$0.isFormattingLoaded && $0.searchText.isEmpty })

            let textHeader = try #require(harness.currentItem(seededText.id))
            let richHeader = try #require(harness.currentItem(seededRich.id))
            let htmlOnlyHeader = try #require(harness.currentItem(seededHTMLOnlyRich.id))
            let linkHeader = try #require(harness.currentItem(seededLink.id))
            let ocrImageHeader = try #require(harness.currentItem(seededOCRImage.id))
            let plainImageHeader = try #require(harness.currentItem(seededPlainImage.id))
            let fileHeader = try #require(harness.currentItem(seededFile.id))
            let svgHeader = try #require(harness.currentItem(seededSVG.id))
            #expect(svgHeader.isSVGText)
            #expect(textHeader.characterCount == 40_020)
            #expect(!(textHeader.textPreview?.contains(Self.sentinel) ?? true))
            #expect(linkHeader.browserURL == nil)

            // 1. PasteService minimal scope verification (.plainText vs .standard vs .filePath).
            spyStore.resetRecordedCalls()
            try pasteService.copy(textHeader, variant: .plainText)
            #expect(spyStore.loadingContentCalls == [.init(id: textHeader.id, scope: .body)])
            #expect(harness.pasteboard.string(forType: .string) == text40KB)

            spyStore.resetRecordedCalls()
            try pasteService.copy(richHeader, variant: .plainText)
            #expect(spyStore.loadingContentCalls == [.init(id: richHeader.id, scope: .body)])
            #expect(harness.pasteboard.string(forType: .string) == richText40KB)
            #expect(harness.pasteboard.data(forType: .rtf) == nil)
            #expect(harness.pasteboard.string(forType: .html) == nil)

            spyStore.resetRecordedCalls()
            try pasteService.copy(fileHeader, variant: .plainText)
            try pasteService.copy(fileHeader, variant: .filePath)
            try pasteService.copy(plainImageHeader, variant: .plainText)
            #expect(spyStore.loadingContentCalls.isEmpty)

            spyStore.resetRecordedCalls()
            try pasteService.copy(ocrImageHeader, variant: .plainText)
            #expect(spyStore.loadingContentCalls == [.init(id: ocrImageHeader.id, scope: .body)])
            #expect(harness.pasteboard.string(forType: .string) == ocrText40KB)

            spyStore.resetRecordedCalls()
            try pasteService.copy(htmlOnlyHeader, variant: .plainText)
            #expect(spyStore.loadingContentCalls == [.init(id: htmlOnlyHeader.id, scope: .full)])

            spyStore.resetRecordedCalls()
            try pasteService.copy(richHeader, variant: .standard)
            #expect(spyStore.loadingContentCalls == [.init(id: richHeader.id, scope: .full)])
            #expect(harness.pasteboard.string(forType: .string) == richText40KB)
            #expect(harness.pasteboard.data(forType: .rtf) == richRTF40KB)
            #expect(harness.pasteboard.string(forType: .html) == richHTML40KB)

            spyStore.resetRecordedCalls()
            try pasteService.copy(textHeader, variant: .standard)
            #expect(spyStore.loadingContentCalls == [.init(id: textHeader.id, scope: .body)])

            spyStore.resetRecordedCalls()
            try pasteService.copy(plainImageHeader, variant: .standard)
            try pasteService.copy(fileHeader, variant: .standard)
            #expect(spyStore.loadingContentCalls.isEmpty)
            #expect(harness.model.items.allSatisfy { !$0.isContentLoaded })

            // 2. copyTextFromImage & copyTextFromQRCode hydrate with .body scope.
            let contentVC = HistoryContentViewController(model: harness.model, coordinator: harness.coordinator)
            let toolbar = HistoryToolbar()
            toolbar.delegate = contentVC
            contentVC.attachToolbar(toolbar)
            defer { TestSupport.drainDelayedPerforms([contentVC]) }
            _ = contentVC.view

            spyStore.resetRecordedCalls()
            let copyOCRMenu = NSMenuItem()
            copyOCRMenu.representedObject = ocrImageHeader
            contentVC.copyTextFromImageMenuItem(copyOCRMenu)
            #expect(spyStore.loadingContentCalls == [.init(id: ocrImageHeader.id, scope: .body)])
            #expect(harness.pasteboard.string(forType: .string) == ocrText40KB)

            spyStore.resetRecordedCalls()
            let copyQRMenu = NSMenuItem()
            copyQRMenu.representedObject = ocrImageHeader
            contentVC.copyTextFromQRCodeMenuItem(copyQRMenu)
            #expect(spyStore.loadingContentCalls == [.init(id: ocrImageHeader.id, scope: .body)])
            #expect(harness.pasteboard.string(forType: .string) == qrText40KB)
            #expect(harness.model.items.allSatisfy { !$0.isContentLoaded })

            // 3. openInBrowser & openInAssociatedApplication on >8 KB URLs hydrate .body without launching any browser!
            let contextMenuBuilder = HistoryItemContextMenu(
                target: contentVC,
                availableTags: [],
                preferences: harness.model.preferences
            )
            spyStore.resetRecordedCalls()
            let linkMenuTitles = contextMenuBuilder.makeMenu(for: linkHeader).items.map(\.title)
            #expect(linkMenuTitles.contains(L10n.string("Open in Browser")))
            #expect(linkMenuTitles.contains(L10n.string("Transform")))
            #expect(spyStore.loadingContentCalls.isEmpty)

            spyStore.suppressBrowserURLOnLoadingContent = true
            defer { spyStore.suppressBrowserURLOnLoadingContent = false }

            spyStore.resetRecordedCalls()
            harness.coordinator.openInBrowser(linkHeader)
            #expect(spyStore.loadingContentCalls == [.init(id: linkHeader.id, scope: .body)])
            #expect(spyStore.resolvedBrowserURLsOnLoadingContent.map(\.absoluteString) == [longURLString])

            spyStore.resetRecordedCalls()
            harness.coordinator.openInAssociatedApplication(linkHeader)
            #expect(spyStore.loadingContentCalls == [.init(id: linkHeader.id, scope: .body)])
            #expect(spyStore.resolvedBrowserURLsOnLoadingContent.map(\.absoluteString) == [longURLString])
            spyStore.suppressBrowserURLOnLoadingContent = false
            #expect(harness.model.items.allSatisfy { !$0.isContentLoaded })

            // 4. transform(..., using: .upperCase) reads the body inside the store's tracked mutation (no coordinator hydration) and keeps model unloaded.
            spyStore.resetRecordedCalls()
            harness.coordinator.transform(richHeader, using: .upperCase)
            #expect(spyStore.loadingContentCalls.isEmpty)
            let transformedRichHeader = try #require(harness.currentItem(richHeader.id))
            #expect(!transformedRichHeader.isContentLoaded)
            #expect(!transformedRichHeader.hasFormatting)
            let hydratedTransformed = try spyStore.base.loadingContent(of: transformedRichHeader, scope: .full)
            #expect(hydratedTransformed.text == richText40KB.uppercased())
            #expect(hydratedTransformed.html == nil)
            #expect(hydratedTransformed.rtfData == nil)

            // 5. canMerge (0 reads) + merge (.body scope + deleteExistingMatches spares favorite/tagged/titled!) + Copy & Merge onto unloaded target.
            spyStore.resetRecordedCalls()
            #expect(harness.coordinator.canMerge([textHeader, transformedRichHeader]))
            #expect(!harness.coordinator.canMerge([textHeader, ocrImageHeader]))
            #expect(spyStore.loadingContentCalls.isEmpty)

            let mergeTag = try spyStore.createTag(name: "KeepOnMerge", color: "#EE5522")
            harness.model.tags = [mergeTag]
            let mergePartA = ClipboardItem.fixture(
                kind: .text,
                text: String(repeating: "m", count: 20_000),
                copiedAt: baseTime.addingTimeInterval(60)
            )
            let mergePartB = ClipboardItem.fixture(
                kind: .text,
                text: "Joined_\(Self.sentinel)",
                copiedAt: baseTime.addingTimeInterval(61)
            )
            let expectedMergedBody = "\(String(repeating: "m", count: 20_000))\nJoined_\(Self.sentinel)"

            let plainDup = ClipboardItem.fixture(
                kind: .text,
                text: expectedMergedBody,
                copiedAt: baseTime.addingTimeInterval(56)
            )
            let favoritedSameText = ClipboardItem.fixture(
                kind: .text,
                text: expectedMergedBody,
                copiedAt: baseTime.addingTimeInterval(57),
                isFavorite: true
            )
            let taggedSameText = ClipboardItem.fixture(
                kind: .text,
                text: expectedMergedBody,
                copiedAt: baseTime.addingTimeInterval(58),
                tags: [mergeTag.id]
            )
            let titledSameText = ClipboardItem.fixture(
                kind: .text,
                title: "Protected User Title",
                text: expectedMergedBody,
                copiedAt: baseTime.addingTimeInterval(59)
            )
            for item in [plainDup, favoritedSameText, taggedSameText, titledSameText, mergePartA, mergePartB] {
                try spyStore.saveAndReconcileItem(item, convertingExternalAssets: true)
            }
            harness.coordinator.loadHistory(sweepsCaches: false)

            let partAHeader = try #require(harness.currentItem(mergePartA.id))
            let partBHeader = try #require(harness.currentItem(mergePartB.id))
            spyStore.resetRecordedCalls()
            harness.coordinator.merge([partAHeader, partBHeader])
            #expect(spyStore.loadingContentCalls.allSatisfy { $0.scope == .body })
            #expect(harness.currentItem(plainDup.id) == nil, "Plain unkept duplicate must be deduplicated by deleteExistingMatches")
            #expect(harness.currentItem(favoritedSameText.id) != nil, "Favorited item with identical text must NEVER be deleted on merge")
            #expect(harness.currentItem(taggedSameText.id) != nil, "Tagged item with identical text must NEVER be deleted on merge")
            #expect(harness.currentItem(titledSameText.id) != nil, "Titled item with identical text must NEVER be deleted on merge")
            let mergedTop = try #require(harness.model.items.first)
            #expect(!mergedTop.isContentLoaded)
            #expect(try spyStore.base.loadingContent(of: mergedTop, scope: .body).text == expectedMergedBody)

            // Double-copy Copy & Merge onto an unloaded >8 KB target item in SQLite.
            harness.model.preferences.copyAndMergeEnabled = true
            harness.model.preferences.copyAndMergeSeparator = CopyAndMergeSeparatorPreference.space.rawValue
            harness.model.preferences.copyToClipboardAfterMerge = true
            harness.clipboardMonitor.updatePreferences(harness.model.preferences)

            harness.pasteboard.clearContents()
            harness.pasteboard.setString("DOUBLE_COPY_SUFFIX", forType: .string)
            await harness.clipboardMonitor.pollAndWaitForDelivery()
            harness.pasteboard.clearContents()
            harness.pasteboard.setString("DOUBLE_COPY_SUFFIX", forType: .string)
            await harness.clipboardMonitor.pollAndWaitForDelivery()

            let copyMergedHeader = try #require(harness.model.items.first)
            #expect(!copyMergedHeader.isContentLoaded)
            #expect(copyMergedHeader.storedContentKey != nil)
            #expect(
                try spyStore.base.loadingContent(of: copyMergedHeader, scope: .body).text
                    == "\(expectedMergedBody) DOUBLE_COPY_SUFFIX"
            )
            harness.model.preferences.copyAndMergeEnabled = false
            harness.clipboardMonitor.updatePreferences(harness.model.preferences)

            // 6. canSplit & split with newlines past char 10,000 keeps newly split items unloaded.
            let singleLineShort = try spyStore.saveAndReconcileItem(
                ClipboardItem.fixture(kind: .text, text: "Single line without newline", copiedAt: baseTime.addingTimeInterval(70)),
                convertingExternalAssets: true
            )
            let splitPast10KText = String(repeating: "L", count: 10_500) + "\nSecondLine_\(Self.sentinel)"
            let splitSourceSaved = try spyStore.saveAndReconcileItem(
                ClipboardItem.fixture(kind: .text, text: splitPast10KText, copiedAt: baseTime.addingTimeInterval(71)),
                convertingExternalAssets: true
            )
            harness.coordinator.loadHistory(sweepsCaches: false)

            let shortHeader = try #require(harness.currentItem(singleLineShort.id))
            let splitSourceHeader = try #require(harness.currentItem(splitSourceSaved.id))
            spyStore.resetRecordedCalls()
            #expect(!harness.coordinator.canSplit(shortHeader))
            #expect(spyStore.loadingContentCalls.isEmpty)

            #expect(harness.coordinator.canSplit(splitSourceHeader))
            #expect(spyStore.loadingContentCalls == [.init(id: splitSourceHeader.id, scope: .body)])

            spyStore.resetRecordedCalls()
            harness.coordinator.split(splitSourceHeader)
            #expect(spyStore.loadingContentCalls == [.init(id: splitSourceHeader.id, scope: .body)])
            #expect(harness.model.items.allSatisfy { !$0.isContentLoaded })
            #expect(harness.model.items[0].characterCount == 10_500)
            #expect(
                try spyStore.base.loadingContent(of: harness.model.items[1], scope: .body).text
                    == "SecondLine_\(Self.sentinel)"
            )

            // 7. editContent (.body scope) + blank edit to Trash + Undo + restore preserve unloaded headers & full bodies.
            let editableRichSaved = try spyStore.saveAndReconcileItem(
                ClipboardItem.fixture(
                    kind: .richText,
                    text: Self.make40KBBody(prefix: "BeforeEdit "),
                    rtfData: richRTF40KB,
                    html: richHTML40KB,
                    copiedAt: baseTime.addingTimeInterval(80)
                ),
                convertingExternalAssets: true
            )
            harness.coordinator.loadHistory(sweepsCaches: false)
            let editableHeader = try #require(harness.currentItem(editableRichSaved.id))
            let edited40KB = Self.make40KBBody(prefix: "AfterEdit ")

            spyStore.resetRecordedCalls()
            harness.coordinator.editContent(editableHeader, text: edited40KB)
            #expect(spyStore.loadingContentCalls.isEmpty)
            let afterEditHeader = try #require(harness.currentItem(editableHeader.id))
            #expect(!afterEditHeader.isContentLoaded)
            #expect(!afterEditHeader.hasFormatting)
            #expect(try spyStore.base.loadingContent(of: afterEditHeader, scope: .body).text == edited40KB)

            // 7b. Transforming a large unloaded clip with off-window hidden Unicode invalidates HiddenUnicodeCache.
            HiddenUnicodeCache.removeAll()
            defer { HiddenUnicodeCache.removeAll() }
            let offWindowBidiText = String(repeating: "a", count: 9_999) + "\u{202E}"
            let offWindowSaved = try spyStore.saveAndReconcileItem(
                ClipboardItem.fixture(kind: .text, text: offWindowBidiText, copiedAt: baseTime.addingTimeInterval(85)),
                convertingExternalAssets: true
            )
            harness.coordinator.loadHistory(sweepsCaches: false)
            let offWindowLoaded = try spyStore.base.loadingContent(of: offWindowSaved, scope: .body)
            #expect(HiddenUnicodeCache.report(for: offWindowLoaded).hasAlert)
            let offWindowUnloaded = try #require(harness.currentItem(offWindowSaved.id))
            #expect(!offWindowUnloaded.isContentLoaded)
            #expect(HiddenUnicodeCache.report(for: offWindowUnloaded).hasAlert)

            harness.coordinator.transform(offWindowUnloaded, using: .removeHiddenUnicode)
            let cleanedUnloaded = try #require(harness.currentItem(offWindowSaved.id))
            #expect(!cleanedUnloaded.isContentLoaded)
            #expect(!HiddenUnicodeCache.report(for: cleanedUnloaded).hasAlert)

            // Blank edit moves to Trash; Undo and explicit putBack keep headers unloaded while preserving 40 KB body.
            harness.coordinator.editContent(afterEditHeader, text: "   \n ")
            #expect(harness.currentItem(editableHeader.id) == nil)
            harness.model.trashedItems = try spyStore.fetchTrashedItems()
            #expect(harness.model.trashedItems.allSatisfy { !$0.isContentLoaded })

            harness.coordinator.undoHistoryChange()
            let restoredByUndo = try #require(harness.currentItem(editableHeader.id))
            #expect(!restoredByUndo.isContentLoaded)
            #expect(try spyStore.base.loadingContent(of: restoredByUndo, scope: .body).text == edited40KB)

            harness.coordinator.delete(restoredByUndo)
            harness.model.trashedItems = try spyStore.fetchTrashedItems()
            let trashedHeader = try #require(harness.model.trashedItems.first { $0.id == editableHeader.id })
            #expect(!trashedHeader.isContentLoaded)
            harness.coordinator.putBack([trashedHeader])
            let restoredExplicit = try #require(harness.currentItem(editableHeader.id))
            #expect(!restoredExplicit.isContentLoaded)
            #expect(try spyStore.base.loadingContent(of: restoredExplicit, scope: .body).text == edited40KB)

            // 8. setSensitiveContentLifetime(.dontSave) catches a secret at char 250,000 via containsRestSecret!
            let secretToken250K = ["ghp", "_", String(repeating: "k9M2pQ4r", count: 5)].joined()
            let tailSecret250KText = String(repeating: "p", count: 250_000) + " " + secretToken250K
            let tailSecretSaved = try spyStore.saveAndReconcileItem(
                ClipboardItem.fixture(kind: .text, text: tailSecret250KText, copiedAt: baseTime.addingTimeInterval(90)),
                convertingExternalAssets: true
            )
            harness.coordinator.loadHistory(sweepsCaches: false)
            let tailSecretHeader = try #require(harness.currentItem(tailSecretSaved.id))
            #expect(!tailSecretHeader.isContentLoaded)
            #expect(!tailSecretHeader.containsPreviewSecret)
            #expect(tailSecretHeader.containsRestSecret)

            let confirmDeletionModal = OSAllocatedUnfairLock(initialState: true)
            RunLoop.main.perform(inModes: [.modalPanel]) {
                guard confirmDeletionModal.withLock({ state in
                    defer { state = false }
                    return state
                }) else { return }
                MainActor.assumeIsolated {
                    if NSApp.modalWindow != nil {
                        NSApp.stopModal(withCode: .alertFirstButtonReturn)
                    }
                }
            }
            harness.coordinator.setSensitiveContentLifetime(ContentLifetime.dontSave)
            confirmDeletionModal.withLock { $0 = false }
            #expect(harness.currentItem(tailSecretSaved.id) == nil)
            #expect(try !spyStore.base.fetchAll().contains { $0.id == tailSecretSaved.id })
            harness.coordinator.setSensitiveContentLifetime(ContentLifetime.keep)

            // 9. Tag rename & delete update both model.items and model.trashedItems in one batch with 0 N+1 upserts!
            let batchTag = try spyStore.createTag(name: "InitialBatchTag", color: "#00AA88")
            harness.model.tags = try spyStore.fetchTags()

            let activeTaggedA = try spyStore.saveAndReconcileItem(
                ClipboardItem.fixture(kind: .text, text: "Active tagged A", copiedAt: baseTime.addingTimeInterval(100), tags: [batchTag.id]),
                convertingExternalAssets: true
            )
            let activeTaggedB = try spyStore.saveAndReconcileItem(
                ClipboardItem.fixture(kind: .text, text: "Active tagged B", copiedAt: baseTime.addingTimeInterval(101), tags: [batchTag.id]),
                convertingExternalAssets: true
            )
            let trashedTagged = try spyStore.saveAndReconcileItem(
                ClipboardItem.fixture(kind: .text, text: "Trashed tagged C", copiedAt: baseTime.addingTimeInterval(102), tags: [batchTag.id]),
                convertingExternalAssets: true
            )
            try spyStore.moveToTrash(ids: [trashedTagged.id], at: baseTime.addingTimeInterval(103))
            harness.coordinator.loadHistory(sweepsCaches: false)
            harness.model.trashedItems = try spyStore.fetchTrashedItems()

            let revActiveBefore = try #require(harness.currentItem(activeTaggedA.id)).searchRevision
            let revTrashedBefore = try #require(harness.model.trashedItems.first { $0.id == trashedTagged.id }).searchRevision

            spyStore.resetRecordedCalls()
            harness.coordinator.updateTag(batchTag, name: "RenamedBatchTag", color: .systemOrange)
            #expect(spyStore.upsertCallIDs.isEmpty, "updateTag must not run N+1 upserts")
            #expect(spyStore.loadingContentCalls.isEmpty, "updateTag must not hydrate bodies")
            #expect(harness.model.items.allSatisfy { !$0.isContentLoaded })
            #expect(harness.model.trashedItems.allSatisfy { !$0.isContentLoaded })
            #expect(try #require(harness.currentItem(activeTaggedA.id)).searchRevision != revActiveBefore)
            #expect(try #require(harness.model.trashedItems.first { $0.id == trashedTagged.id }).searchRevision != revTrashedBefore)

            // Headless search immediately matches RenamedBatchTag in both Active and Trash.
            harness.model.searchQuery = "RenamedBatchTag"
            #expect(Set(harness.model.filteredItems.map(\.id)) == [activeTaggedA.id, activeTaggedB.id])
            harness.model.selectedHistoryFilterContentTypes = [.trash]
            #expect(harness.model.filteredItems.map(\.id) == [trashedTagged.id])
            harness.model.selectedHistoryFilterContentTypes = []
            harness.model.searchQuery = ""

            let renamedTag = try #require(harness.model.tags.first { $0.id == batchTag.id })
            spyStore.resetRecordedCalls()
            harness.coordinator.deleteTag(renamedTag)
            #expect(spyStore.upsertCallIDs.isEmpty, "deleteTag must not run N+1 upserts")
            #expect(spyStore.loadingContentCalls.isEmpty, "deleteTag must not hydrate bodies")
            #expect(try #require(harness.currentItem(activeTaggedA.id)).tags.isEmpty)
            #expect(try #require(harness.model.trashedItems.first { $0.id == trashedTagged.id }).tags.isEmpty)

            harness.model.searchQuery = "RenamedBatchTag"
            #expect(harness.model.filteredItems.isEmpty)
            harness.model.searchQuery = ""
        }
    }

    @Suite
    struct PreferencesSavingTests {
        struct ShortcutRow: Sendable, CustomTestStringConvertible {
            let identifier: GlobalShortcutIdentifier
            var hasDefault = true
            let edit: @MainActor @Sendable (inout AppPreferences) -> Void

            var testDescription: String { "\(identifier)" }
        }

        private static let shortcutRows = [
            ShortcutRow(identifier: .showHistory) { $0.showHistoryShortcut = "ctrl+shift+cmd+a" },
            ShortcutRow(identifier: .pauseCapture, hasDefault: false) { $0.pauseShortcut = "ctrl+shift+cmd+b" },
            ShortcutRow(identifier: .pasteNext) { $0.pasteNextShortcut = "ctrl+shift+cmd+c" },
            ShortcutRow(identifier: .pasteNextRich) { $0.pasteNextRichShortcut = "ctrl+shift+cmd+d" },
            ShortcutRow(identifier: .pasteNextAndDelete) { $0.pasteNextAndDeleteShortcut = "ctrl+shift+cmd+e" },
            ShortcutRow(identifier: .pasteNextRichAndDelete) { $0.pasteNextRichAndDeleteShortcut = "ctrl+shift+cmd+f" }
        ]

        @Test
        func everyGlobalShortcutHasARowAndAListedPreference() {
            #expect(Set(Self.shortcutRows.map(\.identifier)) == Set(GlobalShortcutIdentifier.allCases))
            #expect(AppPreferences().globalShortcuts.count == GlobalShortcutIdentifier.allCases.count)
        }

        /// Every configured global shortcut is registered by `configureShortcuts()`, and `savePreferences()`
        /// registers them again when `AppPreferences.globalShortcuts` changes.
        @Test(arguments: shortcutRows)
        @MainActor
        func changingAGlobalShortcutRegistersTheHotKeysAgain(row: ShortcutRow) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.coordinator.savePreferences()
            #expect(harness.globalShortcuts.hasHandler(for: row.identifier) == row.hasDefault)
            let passes = harness.globalShortcuts.unregisterAllCallCount

            row.edit(&harness.model.preferences)
            harness.coordinator.savePreferences()

            #expect(harness.globalShortcuts.unregisterAllCallCount == passes + 1)
            #expect(harness.globalShortcuts.hasHandler(for: row.identifier))
        }

        struct ChangeRow: Sendable, CustomTestStringConvertible {
            let label: String
            let edit: @MainActor @Sendable (inout AppPreferences) -> Void
            let expected: AppCoordinator.PreferenceChanges

            var testDescription: String { label }
        }

        private static let none = AppCoordinator.PreferenceChanges(
            appearance: false, language: false, launchAtLogin: false, automaticUpdateChecks: false, globalShortcuts: false
        )

        private static let changeRows: [ChangeRow] = {
            func only(_ keyPath: WritableKeyPath<AppCoordinator.PreferenceChanges, Bool>) -> AppCoordinator.PreferenceChanges {
                var changes = none
                changes[keyPath: keyPath] = true
                return changes
            }
            return [
                ChangeRow(label: "nothing", edit: { _ in }, expected: none),
                ChangeRow(label: "an unrelated setting", edit: { $0.warnOnClearHistory.toggle() }, expected: none),
                ChangeRow(label: "appearance", edit: { $0.appearance = $0.appearance == .dark ? .light : .dark }, expected: only(\.appearance)),
                ChangeRow(label: "language", edit: { $0.language = $0.language == "de" ? "en" : "de" }, expected: only(\.language)),
                ChangeRow(label: "launch at login", edit: { $0.launchAtLogin.toggle() }, expected: only(\.launchAtLogin)),
                ChangeRow(label: "update checks", edit: { $0.checkForUpdatesAutomatically.toggle() }, expected: only(\.automaticUpdateChecks)),
                ChangeRow(label: "a global shortcut", edit: { $0.pauseShortcut = "ctrl+shift+cmd+b" }, expected: only(\.globalShortcuts)),
            ]
        }()

        @Test(arguments: changeRows)
        @MainActor
        func preferenceChangesListOnlyWhatChanged(row: ChangeRow) {
            let previous = AppPreferences()
            var current = previous
            row.edit(&current)
            #expect(AppCoordinator.preferenceChanges(from: previous, to: current) == row.expected)
        }

        @Test
        @MainActor
        func everythingCountsAsChangedBeforeTheFirstSave() {
            #expect(
                AppCoordinator.preferenceChanges(from: nil, to: AppPreferences())
                    == AppCoordinator.PreferenceChanges(
                        appearance: true, language: true, launchAtLogin: true, automaticUpdateChecks: true, globalShortcuts: true
                    )
            )
        }

        @Test
        @MainActor
        func savePreferencesReappliesOnlyChangedSettings() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let coordinator = harness.coordinator

            let checksForUpdates = harness.model.preferences.checkForUpdatesAutomatically

            // The first save applies everything.
            coordinator.savePreferences()
            #expect(harness.updateService.automaticChecksEnabledValues == [checksForUpdates])
            let shortcutPasses = harness.globalShortcuts.unregisterAllCallCount

            // An unrelated setting leaves the update check and the hotkeys alone.
            harness.model.preferences.warnOnClearHistory.toggle()
            coordinator.savePreferences()
            coordinator.savePreferences()
            #expect(harness.updateService.automaticChecksEnabledValues == [checksForUpdates])
            #expect(harness.globalShortcuts.unregisterAllCallCount == shortcutPasses)

            // Changing the update check applies it once.
            harness.model.preferences.checkForUpdatesAutomatically = !checksForUpdates
            coordinator.savePreferences()
            coordinator.savePreferences()
            #expect(harness.updateService.automaticChecksEnabledValues == [checksForUpdates, !checksForUpdates])
            #expect(harness.globalShortcuts.unregisterAllCallCount == shortcutPasses)

            // Changing a global shortcut registers the hotkeys again, once.
            harness.model.preferences.pauseShortcut = "shift+cmd+o"
            coordinator.savePreferences()
            coordinator.savePreferences()
            #expect(harness.globalShortcuts.unregisterAllCallCount == shortcutPasses + 1)
        }

        @Test
        @MainActor
        func pendingEncryptedImageOCRResumesOnUnlockAndArchiveImport() async throws {
            try await TestSupport.withTemporaryDirectory { workspace in
                let activePNG = try TestSupport.makePNGData(pixelWidth: 20, pixelHeight: 20, color: .systemTeal)
                let trashedPNG = try TestSupport.makePNGData(pixelWidth: 28, pixelHeight: 20, color: .systemPurple)
                let activeImageID = UUID()
                let trashedImageID = UUID()

                // 1. Seed active + trashed unverified .enc images in a store, lock it, unlock via retryUnlockHistoryStore(),
                //    and verify both resume OCR (active benign demotes to .png; trashed secret purges).
                let unlockDir = workspace.appendingPathComponent("UnlockResumeStore", isDirectory: true)
                let sharedKeyProvider = InMemoryDatabaseKeyProvider()
                let secretToken = ["sk", "-", String(repeating: "rS7tU8vW", count: 4)].joined()

                do {
                    let seedStore = GRDBHistoryStore(directory: unlockDir, keyProvider: sharedKeyProvider)
                    defer { seedStore.close() }
                    let activeEnc = try seedStore.writeManagedAsset(pngData: activePNG, role: .image, clipID: activeImageID, encrypted: true)
                    let trashedEnc = try seedStore.writeManagedAsset(pngData: trashedPNG, role: .image, clipID: trashedImageID, encrypted: true)
                    let activeItem = ClipboardItem.fixture(
                        id: activeImageID,
                        kind: .image,
                        text: nil,
                        qrCodeText: nil,
                        assetPath: activeEnc.path,
                        imageDigest: seedStore.computeImageDigest(forPNGData: activePNG),
                        copiedAt: Date(timeIntervalSince1970: 1_710_800_000)
                    )
                    var trashedItem = ClipboardItem.fixture(
                        id: trashedImageID,
                        kind: .image,
                        text: nil,
                        qrCodeText: nil,
                        assetPath: trashedEnc.path,
                        imageDigest: seedStore.computeImageDigest(forPNGData: trashedPNG),
                        copiedAt: Date(timeIntervalSince1970: 1_710_800_001)
                    )
                    trashedItem.deletedAt = Date(timeIntervalSince1970: 1_710_800_002)
                    _ = try seedStore.saveAndReconcileItem(activeItem, convertingExternalAssets: false)
                    _ = try seedStore.saveAndReconcileItem(trashedItem, convertingExternalAssets: false)
                }

                // Lock the key provider before constructing the coordinator harness.
                sharedKeyProvider.setError(.encryptionKeyUnavailable(.interactionNotAllowed))
                let unlockHarness = try TestSupport.makeTestCoordinator(
                    supportDirectory: unlockDir,
                    keyProvider: sharedKeyProvider,
                    probeStoreBeforeInit: true,
                    recognizeImageData: { pngData in
                        pngData == activePNG
                            ? RecognizedImageContent(text: "Benign resumed text", qrCodeText: nil)
                            : RecognizedImageContent(text: secretToken, qrCodeText: nil)
                    },
                    bindsMonitorDelegate: true
                )
                defer { unlockHarness.cleanup() }
                #expect(unlockHarness.model.storeLockState == .locked(.interactionNotAllowed))

                sharedKeyProvider.setError(nil)
                #expect(unlockHarness.coordinator.retryUnlockHistoryStore())

                #expect(await TestSupport.waitUntil {
                    guard let active = unlockHarness.model.items.first(where: { $0.id == activeImageID }),
                          let activePath = active.assetPath else {
                        return false
                    }
                    let trashed = (try? unlockHarness.historyStore.fetchTrashedItems()) ?? []
                    return activePath.hasSuffix(".png") && !trashed.contains { $0.id == trashedImageID }
                })

                // 2. Verify performImportHistoryArchive invokes resumePendingImageRecognitions when unverified .enc images exist.
                let importDir = workspace.appendingPathComponent("ImportResumeStore", isDirectory: true)
                let preExistingPendingID = UUID()
                let importOCRCalls = OSAllocatedUnfairLock(initialState: 0)
                let importHarness = try TestSupport.makeTestCoordinator(
                    supportDirectory: importDir,
                    recognizeImageData: { _ in
                        importOCRCalls.withLock { $0 += 1 }
                        return RecognizedImageContent(text: "Post-import resumed OCR", qrCodeText: nil)
                    },
                    bindsMonitorDelegate: true
                )
                defer { importHarness.cleanup() }

                let pendingEncURL = try importHarness.historyStore.writeManagedAsset(
                    pngData: activePNG,
                    role: .image,
                    clipID: preExistingPendingID,
                    encrypted: true
                )
                let preExistingPendingItem = ClipboardItem.fixture(
                    id: preExistingPendingID,
                    kind: .image,
                    text: nil,
                    qrCodeText: nil,
                    assetPath: pendingEncURL.path,
                    imageDigest: importHarness.historyStore.computeImageDigest(forPNGData: activePNG)
                )
                _ = try importHarness.historyStore.saveAndReconcileItem(preExistingPendingItem, convertingExternalAssets: false)
                #expect(importHarness.coordinator.loadHistory(sweepsCaches: false))

                // Export a tiny v1 archive from a separate directory and import it into importHarness.
                let archiveSourceDir = workspace.appendingPathComponent("ArchiveSource", isDirectory: true)
                let archiveURL = workspace.appendingPathComponent("Minimal.clipbookarchive", isDirectory: true)
                try ClipBookArchiveService(supportDirectory: archiveSourceDir).export(
                    items: [ClipboardItem.fixture(kind: .text, text: "Imported note")],
                    tags: [],
                    to: archiveURL
                )

                let importResult: Result<ClipBookArchiveImportResult, Error> = await withCheckedContinuation { continuation in
                    let started = importHarness.coordinator.performImportHistoryArchive(
                        from: archiveURL,
                        passphrase: nil,
                        progress: { _ in },
                        completion: { continuation.resume(returning: $0) }
                    )
                    #expect(started)
                }
                _ = try importResult.get()

                #expect(await TestSupport.waitUntil {
                    importOCRCalls.withLock { $0 >= 1 }
                        && importHarness.model.items.first(where: { $0.id == preExistingPendingID })?.assetPath?.hasSuffix(".png") == true
                })
            }
        }
    }
}

extension SharedProcessStateTests {
    @Suite(.serialized)
    struct CoordinatorPendingLinkPreviewMutationTests {
        private nonisolated final class StubLinkPreviewURLProtocol: URLProtocol {
            static let host = "clipbook-pending-preview.test"

            override class func canInit(with request: URLRequest) -> Bool {
                request.url?.host == host
            }

            override class func canonicalRequest(for request: URLRequest) -> URLRequest {
                request
            }

            override func startLoading() {
                guard let url = request.url else {
                    client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                    return
                }
                let html = """
                <html><head>
                <meta property="og:title" content="Fetched Preview Title" />
                <meta property="og:description" content="Fetched Preview Description" />
                </head><body>ok</body></html>
                """
                let data = Data(html.utf8)
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/html; charset=utf-8"]
                )!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            }

            override func stopLoading() {}
        }

        @Test
        @MainActor
        func mutationsDuringPendingLinkPreviewFlushPreserveLinkPreviewAndApplyMutations() async throws {
            let harness = try TestSupport.makeTestCoordinator(configureInitialPreferences: {
                $0.showPreviewForLinks = true
            })
            defer { harness.cleanup() }
            let stubConfig = URLSessionConfiguration.ephemeral
            stubConfig.protocolClasses = [StubLinkPreviewURLProtocol.self]
            let stubSession = URLSession(configuration: stubConfig)
            defer { stubSession.invalidateAndCancel() }
            harness.coordinator.linkPreviewFetcher = LinkPreviewFetcher(session: stubSession)
            harness.coordinator.linkPreviewModelUpdateCoalescingDelayForTesting = .seconds(60)

            let workTag = try #require(harness.coordinator.createTag(name: "Reading", color: .systemBlue))
            let linkA = ClipboardItem.fixture(
                kind: .link,
                text: "https://\(StubLinkPreviewURLProtocol.host)/article-a",
                tags: [workTag.id]
            )
            let linkB = ClipboardItem.fixture(
                kind: .link,
                text: "https://\(StubLinkPreviewURLProtocol.host)/article-b",
                sensitivity: .sensitive
            )
            try harness.seedHistory([linkA, linkB])
            let seededA = try #require(harness.model.items.first { $0.id == linkA.id })
            let seededB = try #require(harness.model.items.first { $0.id == linkB.id })

            // 1. Trigger updateLink on linkA, assert pre-flush linkPreviewDetails == nil, then run toggleFavorite,
            //    rename, and deleteTag BEFORE any setSensitive call so resolvingPendingLinkPreviewUpdate is exercised.
            harness.coordinator.updateLink(seededA)
            #expect(await TestSupport.waitUntil {
                (try? harness.historyStore.fetchAll().first(where: { $0.id == seededA.id })?.linkPreviewDetails?.title)
                    == "Fetched Preview Title"
            })
            let pendingHeaderA = try #require(harness.model.items.first { $0.id == seededA.id })
            #expect(pendingHeaderA.linkPreviewDetails == nil, "Test must mutate before the coalescing flush fires")

            harness.coordinator.toggleFavorite(pendingHeaderA)
            let afterFavoriteA = try #require(harness.model.items.first { $0.id == seededA.id })
            harness.coordinator.rename(afterFavoriteA, title: "Saved Article")
            harness.coordinator.deleteTag(workTag)

            // 2. Trigger updateLink on linkB (sensitive), assert pre-flush linkPreviewDetails == nil, then mark not sensitive.
            harness.coordinator.updateLink(seededB)
            #expect(await TestSupport.waitUntil {
                (try? harness.historyStore.fetchAll().first(where: { $0.id == seededB.id })?.linkPreviewDetails?.title)
                    == "Fetched Preview Title"
            })
            let pendingHeaderB = try #require(harness.model.items.first { $0.id == seededB.id })
            #expect(pendingHeaderB.linkPreviewDetails == nil, "Test must mutate linkB before the coalescing flush fires")
            harness.coordinator.setSensitive(false, for: pendingHeaderB)

            // Flush any remaining pending updates deterministically instead of sleeping past 150ms.
            harness.coordinator.flushPendingLinkPreviewModelUpdatesForTesting()

            let modelA = try #require(harness.model.items.first { $0.id == seededA.id })
            #expect(modelA.isFavorite)
            #expect(modelA.title == "Saved Article")
            #expect(modelA.tags.isEmpty, "Pending flush must not resurrect deleted tag")
            #expect(modelA.linkPreviewDetails?.title == "Fetched Preview Title")

            let storedA = try #require(try harness.historyStore.fetchAll().first { $0.id == seededA.id })
            #expect(storedA.isFavorite)
            #expect(storedA.title == "Saved Article")
            #expect(storedA.tags.isEmpty)
            #expect(storedA.linkPreviewDetails?.title == "Fetched Preview Title")

            let modelB = try #require(harness.model.items.first { $0.id == seededB.id })
            #expect(modelB.sensitivity == .notSensitive)
            #expect(modelB.linkPreviewDetails?.title == "Fetched Preview Title")

            let storedB = try #require(try harness.historyStore.fetchAll().first { $0.id == seededB.id })
            #expect(storedB.sensitivity == .notSensitive)
            #expect(storedB.linkPreviewDetails?.title == "Fetched Preview Title")
        }

        @Test
        @MainActor
        func startScrubsPreCrashImageDragFilesForSupportDirectory() throws {
            let harness = try TestSupport.makeTestCoordinator(configureInitialPreferences: {
                $0.hasCompletedOnboarding = true
                $0.showMainWindowAtStartup = false
            })
            defer {
                harness.cleanup()
                ImageDragFiles.removeCopies(forSupportDirectory: harness.supportDirectory)
            }

            let pngData = try TestSupport.makePNGData(pixelWidth: 16, pixelHeight: 16)
            let partitionName = ContentDigest.sha256(
                Data(ImageAssetStore.canonicalDirectoryURL(harness.supportDirectory).path.utf8)
            )
            let preCrashFolder = ImageDragFiles.directory
                .appendingPathComponent(partitionName, isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: preCrashFolder, withIntermediateDirectories: true)
            let preCrashFile = preCrashFolder.appendingPathComponent("sensitive-leftover.png")
            try pngData.write(to: preCrashFile)
            #expect(FileManager.default.fileExists(atPath: preCrashFile.path))

            harness.coordinator.start()
            #expect(!FileManager.default.fileExists(atPath: preCrashFile.path), "AppCoordinator.start must scrub pre-crash drag copies for its support directory")
        }

        @Test
        @MainActor
        func autoLoadsLinkPreviewSkipsFlaggedLookalikes() {
            let lookalike = ClipboardItem.fixture(kind: .link, text: "https://p\u{0430}ypal.com")
            let percentEncoded = ClipboardItem.fixture(kind: .link, text: "https://p%D0%B0ypal.com")
            let clean = ClipboardItem.fixture(kind: .link, text: "https://example.com")

            #expect(!AppCoordinator.autoLoadsLinkPreview(for: lookalike, showsPreviews: true))
            #expect(!AppCoordinator.autoLoadsLinkPreview(for: percentEncoded, showsPreviews: true))
            #expect(AppCoordinator.autoLoadsLinkPreview(for: clean, showsPreviews: true))
            #expect(!AppCoordinator.autoLoadsLinkPreview(for: clean, showsPreviews: false))
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func loadLinkPreviewIfNeededSkipsUnloadedLargeItemWithLateHomoglyphHost() async throws {
            final class CountingURLProtocol: URLProtocol, @unchecked Sendable {
                nonisolated(unsafe) static var requestCount = 0
                override class func canInit(with request: URLRequest) -> Bool {
                    requestCount += 1
                    return true
                }
                override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
                override func startLoading() {
                    client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
                }
                override func stopLoading() {}
            }

            let harness = try TestSupport.makeTestCoordinator(configureInitialPreferences: {
                $0.showPreviewForLinks = true
            })
            defer { harness.cleanup() }

            CountingURLProtocol.requestCount = 0
            let stubConfig = URLSessionConfiguration.ephemeral
            stubConfig.protocolClasses = [CountingURLProtocol.self]
            let stubSession = URLSession(configuration: stubConfig)
            defer { stubSession.invalidateAndCancel() }
            harness.coordinator.linkPreviewFetcher = LinkPreviewFetcher(session: stubSession)

            let largeHomoglyphURL = "https://" + String(repeating: "u", count: 20_000) + "@p\u{0430}ypal.com/late-homoglyph-preview"
            #expect(largeHomoglyphURL.utf16.count > ClipboardItem.textPreviewMaxUTF16Length)
            let item = ClipboardItem.fixture(kind: .link, text: largeHomoglyphURL)
            try harness.seedHistory([item])

            let seededHeader = try #require(harness.model.items.first { $0.id == item.id })
            #expect(!seededHeader.isContentLoaded)
            #expect(seededHeader.browserURL == nil)

            harness.coordinator.loadLinkPreviewIfNeeded(for: seededHeader)
            // The loaded link is too long to check in place, so it is checked in the
            // background, and no page is fetched when the check alerts.
            let task = try #require(harness.coordinator.linkPreviewTasksByItemID[item.id])
            await task.value
            #expect(harness.coordinator.linkPreviewTasksByItemID[item.id] == nil)

            // The alerting link is remembered, so loading the list again does not check
            // it again in the background; an edit of the item forgets it.
            let context = HiddenUnicodeCache.context
            #expect(HiddenUnicodeCache.isKnownAlertingLink(itemID: item.id, context: context))
            harness.coordinator.loadLinkPreviewIfNeeded(for: seededHeader)
            #expect(harness.coordinator.linkPreviewTasksByItemID[item.id] == nil)
            HiddenUnicodeCache.invalidate(itemID: item.id)
            #expect(!HiddenUnicodeCache.isKnownAlertingLink(itemID: item.id, context: context))

            let stored = try #require(try harness.historyStore.fetchAll().first { $0.id == item.id })
            #expect(stored.linkPreviewDetails == nil)
            let modelItem = try #require(harness.model.items.first { $0.id == item.id })
            #expect(modelItem.linkPreviewDetails == nil)
            #expect(CountingURLProtocol.requestCount == 0)
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func loadLinkPreviewIfNeededFetchesLongCleanLinkAfterBackgroundCheck() async throws {
            final class CountingURLProtocol: URLProtocol, @unchecked Sendable {
                nonisolated(unsafe) static var requestCount = 0
                override class func canInit(with request: URLRequest) -> Bool {
                    requestCount += 1
                    return true
                }
                override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
                override func startLoading() {
                    client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
                }
                override func stopLoading() {}
            }

            let harness = try TestSupport.makeTestCoordinator(configureInitialPreferences: {
                $0.showPreviewForLinks = true
            })
            defer { harness.cleanup() }

            CountingURLProtocol.requestCount = 0
            let stubConfig = URLSessionConfiguration.ephemeral
            stubConfig.protocolClasses = [CountingURLProtocol.self]
            let stubSession = URLSession(configuration: stubConfig)
            defer { stubSession.invalidateAndCancel() }
            harness.coordinator.linkPreviewFetcher = LinkPreviewFetcher(session: stubSession)

            let longCleanURL = "https://example.com/?q=" + String(repeating: "a", count: 20_000)
            #expect(longCleanURL.utf16.count > HiddenUnicodeCache.synchronousScanUTF16Limit)
            let item = ClipboardItem.fixture(kind: .link, text: longCleanURL)
            try harness.seedHistory([item])
            let seededHeader = try #require(harness.model.items.first { $0.id == item.id })

            harness.coordinator.loadLinkPreviewIfNeeded(for: seededHeader)
            #expect(CountingURLProtocol.requestCount == 0)
            let task = try #require(harness.coordinator.linkPreviewTasksByItemID[item.id])
            await task.value

            #expect(CountingURLProtocol.requestCount > 0)
        }
    }

    @Suite
    struct SuspiciousUnicodeAlertTests {
        @Test
        @MainActor
        func capturingSuspiciousUnicodeSetsWarningAndHighlightsIcon() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
            var highlightCount = 0
            harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

            let rloItem = ClipboardItem.fixture(text: "if (x\u{202E}) {}")
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: rloItem,
                updatedItems: []
            )

            #expect(harness.model.hasSuspiciousUnicodeWarning)
            #expect(highlightCount == 1)
        }

        @Test
        @MainActor
        func capturingVisibleOnlyZeroWidthDoesNotAlertOrHighlight() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
            var highlightCount = 0
            harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

            let zeroWidthItem = ClipboardItem.fixture(text: "pay\u{200B}pal")
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: zeroWidthItem,
                updatedItems: []
            )

            #expect(!harness.model.hasSuspiciousUnicodeWarning)
            #expect(highlightCount == 0)
        }

        @Test
        @MainActor
        func capturingSuspiciousUnicodeWithWarningDisabledDoesNotAlert() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = false
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
            var highlightCount = 0
            harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

            let rloItem = ClipboardItem.fixture(text: "if (x\u{202E}) {}")
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: rloItem,
                updatedItems: []
            )

            #expect(!harness.model.hasSuspiciousUnicodeWarning)
            #expect(highlightCount == 0)
        }

        @MainActor
        private func capture(_ text: String, in harness: TestCoordinatorHarness) async -> Bool {
            var delivered = false
            let cancellable = harness.coordinator.capturedClipboardItems.sink { _ in delivered = true }
            defer { cancellable.cancel() }
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: ClipboardItem.fixture(text: text),
                updatedItems: []
            )
            return await TestSupport.waitUntil { delivered }
        }

        @Test
        @MainActor
        func suspiciousCapturePlaysConfiguredAlertSoundAndNotCopySound() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let soundName = try #require(SystemSound.names().first)
            let alertURL = try #require(SystemSound.url(named: soundName))
            let recorder = RecordingSoundPlayer()
            harness.coordinator.soundService = SoundService(player: recorder)
            harness.model.preferences.soundEffectsEnabled = true
            harness.model.preferences.playSoundOnCopy = true
            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = soundName

            #expect(await capture("if (x\u{202E}) {}", in: harness))
            #expect(await TestSupport.waitUntil { recorder.urls.count == 1 })
            #expect(recorder.urls == [alertURL])
            #expect(recorder.resources.isEmpty)
        }

        @Test
        @MainActor
        func suspiciousCaptureAlertsEvenWhenSoundEffectsAreOff() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let soundName = try #require(SystemSound.names().first)
            let recorder = RecordingSoundPlayer()
            harness.coordinator.soundService = SoundService(player: recorder)
            harness.model.preferences.soundEffectsEnabled = false
            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = soundName

            #expect(await capture("if (x\u{202E}) {}", in: harness))
            #expect(await TestSupport.waitUntil { recorder.urls.count == 1 })
            #expect(recorder.resources.isEmpty)
        }

        @Test
        @MainActor
        func cleanCapturePlaysCopySoundWithoutAlert() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let soundName = try #require(SystemSound.names().first)
            let recorder = RecordingSoundPlayer()
            harness.coordinator.soundService = SoundService(player: recorder)
            harness.model.preferences.soundEffectsEnabled = true
            harness.model.preferences.playSoundOnCopy = true
            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = soundName
            var highlightCount = 0
            harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

            #expect(await capture("hello world", in: harness))
            #expect(recorder.resources == ["copy"])
            #expect(recorder.urls.isEmpty)
            #expect(highlightCount == 0)
            #expect(!harness.model.hasSuspiciousUnicodeWarning)
        }

        @Test
        @MainActor
        func cleanCaptureWithCopySoundDisabledIsSilent() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let soundName = try #require(SystemSound.names().first)
            let recorder = RecordingSoundPlayer()
            harness.coordinator.soundService = SoundService(player: recorder)
            harness.model.preferences.soundEffectsEnabled = true
            harness.model.preferences.playSoundOnCopy = false
            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = soundName

            #expect(await capture("hello world", in: harness))
            #expect(recorder.resources.isEmpty)
            #expect(recorder.urls.isEmpty)
        }

        @Test
        @MainActor
        func suspiciousCaptureWithWarningDisabledUsesCopySoundNotAlert() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let soundName = try #require(SystemSound.names().first)
            let recorder = RecordingSoundPlayer()
            harness.coordinator.soundService = SoundService(player: recorder)
            harness.model.preferences.soundEffectsEnabled = true
            harness.model.preferences.playSoundOnCopy = true
            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = false
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = soundName

            #expect(await capture("if (x\u{202E}) {}", in: harness))
            #expect(recorder.resources == ["copy"])
            #expect(recorder.urls.isEmpty)
        }

        @Test
        @MainActor
        func emptyAlertSoundNameIsSilentButStillWarns() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let recorder = RecordingSoundPlayer()
            harness.coordinator.soundService = SoundService(player: recorder)
            harness.model.preferences.soundEffectsEnabled = true
            harness.model.preferences.playSoundOnCopy = true
            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""

            #expect(await capture("if (x\u{202E}) {}", in: harness))
            #expect(harness.model.hasSuspiciousUnicodeWarning)
            #expect(recorder.resources.isEmpty)
            #expect(recorder.urls.isEmpty)
        }

        @Test
        @MainActor
        func visibleHistorySuppressesPersistentWarningButStillAlerts() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let soundName = try #require(SystemSound.names().first)
            let recorder = RecordingSoundPlayer()
            harness.coordinator.soundService = SoundService(player: recorder)
            harness.coordinator.historyVisibilityOverrideForTesting = true
            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = soundName
            var highlightCount = 0
            harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

            #expect(await capture("if (x\u{202E}) {}", in: harness))
            #expect(!harness.model.hasSuspiciousUnicodeWarning)
            #expect(highlightCount == 1)
            #expect(recorder.urls == [SystemSound.url(named: soundName)])
        }

        @Test
        @MainActor
        func hiddenHistoryKeepsPersistentWarning() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.coordinator.soundService = SoundService(player: RecordingSoundPlayer())
            harness.coordinator.historyVisibilityOverrideForTesting = false
            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
            var highlightCount = 0
            harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

            #expect(await capture("if (x\u{202E}) {}", in: harness))
            #expect(harness.model.hasSuspiciousUnicodeWarning)
            #expect(highlightCount == 1)
        }

        #if DEBUG
        @Test
        @MainActor
        func lockedStoreClearsHiddenUnicodeCacheAndWarning() async throws {
            try await TestSupport.withTemporaryDirectory { workspace in
                let dir = workspace.appendingPathComponent("LockedAlertStore", isDirectory: true)
                let keyProvider = InMemoryDatabaseKeyProvider()
                do {
                    let seedStore = GRDBHistoryStore(directory: dir, keyProvider: keyProvider)
                    defer { seedStore.close() }
                    _ = try seedStore.fetchAll()
                }
                keyProvider.setError(.encryptionKeyUnavailable(.interactionNotAllowed))
                let harness = try TestSupport.makeTestCoordinator(
                    supportDirectory: dir,
                    keyProvider: keyProvider,
                    probeStoreBeforeInit: true
                )
                defer { harness.cleanup() }
                #expect(harness.model.storeLockState == .locked(.interactionNotAllowed))

                let text = "if (x\u{202E}) {}"
                HiddenUnicodeCache.removeAll()
                #expect(TestSupport.expectsCacheHit(
                    prime: { _ = HiddenUnicodeCache.report(forText: text) },
                    probe: { _ = HiddenUnicodeCache.report(forText: text) }
                ))
                harness.model.hasSuspiciousUnicodeWarning = true

                #expect(!harness.coordinator.retryUnlockHistoryStore())

                #expect(!harness.model.hasSuspiciousUnicodeWarning)
                let beforeRescan = HiddenUnicodeCache.scannedUTF16UnitsForTesting
                _ = HiddenUnicodeCache.report(forText: text)
                #expect(HiddenUnicodeCache.scannedUTF16UnitsForTesting > beforeRescan)
            }
        }
        #endif

        @Test
        @MainActor
        func historyPanelDidShowSynchronouslyClearsWarning() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""

            let rloItem = ClipboardItem.fixture(text: "if (x\u{202E}) {}")
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: rloItem,
                updatedItems: []
            )
            #expect(harness.model.hasSuspiciousUnicodeWarning)

            harness.coordinator.historyPanelDidShow.send()
            #expect(!harness.model.hasSuspiciousUnicodeWarning)
        }

        @Test
        @MainActor
        func disablingWarningInPreferencesAndSavingClearsWarning() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""

            let rloItem = ClipboardItem.fixture(text: "if (x\u{202E}) {}")
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: rloItem,
                updatedItems: []
            )
            #expect(harness.model.hasSuspiciousUnicodeWarning)

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = false
            harness.coordinator.savePreferences()
            #expect(!harness.model.hasSuspiciousUnicodeWarning)
        }

        // Longer than `HiddenUnicodeCache.synchronousScanUTF16Limit`, so it is
        // scanned in the background.
        private static let longSuspiciousText = String(repeating: "a", count: 20_000) + "\nif (x\u{202E}) {}"

        @Test
        @MainActor
        func capturingLongSuspiciousTextAlertsAfterBackgroundScan() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
            var highlightCount = 0
            harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

            let item = ClipboardItem.fixture(text: Self.longSuspiciousText)
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: item,
                updatedItems: []
            )
            #expect(!harness.model.hasSuspiciousUnicodeWarning)
            #expect(highlightCount == 0)

            let task = try #require(harness.coordinator.suspiciousUnicodeScanTasksByItemID[item.id])
            await task.value

            #expect(harness.model.hasSuspiciousUnicodeWarning)
            #expect(highlightCount == 1)
            #expect(harness.coordinator.suspiciousUnicodeScanTasksByItemID[item.id] == nil)
        }

        @Test
        @MainActor
        func longSuspiciousCaptureDoesNotAlertAfterWarningTurnedOff() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
            var highlightCount = 0
            harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

            let item = ClipboardItem.fixture(text: Self.longSuspiciousText)
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: item,
                updatedItems: []
            )
            let task = try #require(harness.coordinator.suspiciousUnicodeScanTasksByItemID[item.id])
            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = false
            harness.coordinator.savePreferences()
            await task.value

            #expect(!harness.model.hasSuspiciousUnicodeWarning)
            #expect(highlightCount == 0)
        }

        @Test
        @MainActor
        func longSuspiciousCaptureDoesNotAlertAfterItemDeleted() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
            var highlightCount = 0
            harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

            let item = ClipboardItem.fixture(text: Self.longSuspiciousText)
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: item,
                updatedItems: []
            )
            let task = try #require(harness.coordinator.suspiciousUnicodeScanTasksByItemID[item.id])
            harness.model.remove([item.id])
            await task.value

            #expect(!harness.model.hasSuspiciousUnicodeWarning)
            #expect(highlightCount == 0)
        }

        @Test
        @MainActor
        func recapturingSameItemCancelsEarlierScan() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
            var highlightCount = 0
            harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

            let item = ClipboardItem.fixture(text: Self.longSuspiciousText)
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: item,
                updatedItems: []
            )
            let firstTask = try #require(harness.coordinator.suspiciousUnicodeScanTasksByItemID[item.id])
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: item,
                updatedItems: []
            )
            #expect(firstTask.isCancelled)
            let secondTask = try #require(harness.coordinator.suspiciousUnicodeScanTasksByItemID[item.id])
            await firstTask.value
            await secondTask.value

            #expect(harness.model.hasSuspiciousUnicodeWarning)
            #expect(highlightCount == 1)
        }

        // An open store does not lock again in tests, so the store starts locked:
        // the capture still starts a background check, and its result is dropped.
        @Test
        @MainActor
        func longSuspiciousCaptureDoesNotAlertWhileStoreIsLocked() async throws {
            try await TestSupport.withTemporaryDirectory { workspace in
                let dir = workspace.appendingPathComponent("LockedLongAlertStore", isDirectory: true)
                let keyProvider = InMemoryDatabaseKeyProvider()
                do {
                    let seedStore = GRDBHistoryStore(directory: dir, keyProvider: keyProvider)
                    defer { seedStore.close() }
                    _ = try seedStore.fetchAll()
                }
                keyProvider.setError(.encryptionKeyUnavailable(.interactionNotAllowed))
                let harness = try TestSupport.makeTestCoordinator(
                    supportDirectory: dir,
                    keyProvider: keyProvider,
                    probeStoreBeforeInit: true
                )
                defer { harness.cleanup() }
                #expect(harness.historyStore.lockState == .locked(.interactionNotAllowed))

                harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
                harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
                var highlightCount = 0
                harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

                let item = ClipboardItem.fixture(text: Self.longSuspiciousText)
                harness.coordinator.pasteboardMonitor(
                    harness.clipboardMonitor,
                    didCapture: item,
                    updatedItems: []
                )
                let task = try #require(harness.coordinator.suspiciousUnicodeScanTasksByItemID[item.id])
                await task.value

                #expect(!harness.model.hasSuspiciousUnicodeWarning)
                #expect(highlightCount == 0)
            }
        }

        @Test
        @MainActor
        func longSensitiveSuspiciousCaptureAlertsWithoutCachingReport() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
            var highlightCount = 0
            harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

            let item = ClipboardItem.fixture(text: Self.longSuspiciousText, sensitivity: .sensitive)
            let context = HiddenUnicodeCache.context
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: item,
                updatedItems: []
            )
            let task = try #require(harness.coordinator.suspiciousUnicodeScanTasksByItemID[item.id])
            await task.value

            #expect(harness.model.hasSuspiciousUnicodeWarning)
            #expect(highlightCount == 1)
            #expect(!HiddenUnicodeCache.hasCachedReport(
                forText: Self.longSuspiciousText,
                cacheID: item.id.uuidString,
                context: context
            ))
        }

        @Test
        @MainActor
        func longCapturedItemWithCachedReportAlertsInPlace() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
            var highlightCount = 0
            harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

            let item = ClipboardItem.fixture(text: Self.longSuspiciousText)
            let context = HiddenUnicodeCache.context
            #expect(HiddenUnicodeCache.report(for: item, context: context).hasAlert)
            #expect(HiddenUnicodeCache.hasCachedReport(
                forText: Self.longSuspiciousText,
                cacheID: item.id.uuidString,
                context: context
            ))

            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: item,
                updatedItems: []
            )

            #expect(harness.coordinator.suspiciousUnicodeScanTasksByItemID[item.id] == nil)
            #expect(harness.model.hasSuspiciousUnicodeWarning)
            #expect(highlightCount == 1)
            HiddenUnicodeCache.invalidate(itemID: item.id)
        }

        @Test
        @MainActor
        func longCaptureWithLateAlertRefreshesItsRowAfterBackgroundScan() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
            var refreshedIDs: [UUID] = []
            let subscription = harness.coordinator.hiddenUnicodeReportDidChange.sink { refreshedIDs.append($0) }
            defer { subscription.cancel() }

            let item = ClipboardItem.fixture(text: Self.longSuspiciousText)
            let context = HiddenUnicodeCache.context
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: item,
                updatedItems: []
            )
            // The row holds the unloaded header, whose window misses the alert until
            // the background result is cached.
            let header = try #require(harness.model.items.first { $0.id == item.id })
            #expect(!header.isContentLoaded)
            let task = try #require(harness.coordinator.suspiciousUnicodeScanTasksByItemID[item.id])
            await task.value

            #expect(refreshedIDs == [item.id])
            #expect(HiddenUnicodeCache.report(for: header, context: context).hasAlert)
            HiddenUnicodeCache.invalidate(itemID: item.id)
        }

        @Test
        @MainActor
        func longCaptureInvalidatedDuringScanAlertsWithoutCaching() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
            var refreshedIDs: [UUID] = []
            let subscription = harness.coordinator.hiddenUnicodeReportDidChange.sink { refreshedIDs.append($0) }
            defer { subscription.cancel() }

            let item = ClipboardItem.fixture(text: Self.longSuspiciousText)
            let context = HiddenUnicodeCache.context
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: item,
                updatedItems: []
            )
            let task = try #require(harness.coordinator.suspiciousUnicodeScanTasksByItemID[item.id])
            // An edit saving other text invalidates the item while its scan runs.
            HiddenUnicodeCache.invalidate(itemID: item.id)
            await task.value

            #expect(harness.model.hasSuspiciousUnicodeWarning)
            #expect(refreshedIDs.isEmpty)
            #expect(!HiddenUnicodeCache.hasCachedReport(
                forText: Self.longSuspiciousText,
                cacheID: item.id.uuidString,
                context: context
            ))
        }

        @Test
        @MainActor
        func clearingHistoryCancelsBackgroundSuspiciousUnicodeScans() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.forkPreferences.suspiciousUnicodeAlertSound = ""
            var highlightCount = 0
            harness.coordinator.highlightMenuBarIcon = { highlightCount += 1 }

            let item = ClipboardItem.fixture(text: Self.longSuspiciousText)
            harness.coordinator.pasteboardMonitor(
                harness.clipboardMonitor,
                didCapture: item,
                updatedItems: []
            )
            let task = try #require(harness.coordinator.suspiciousUnicodeScanTasksByItemID[item.id])
            #expect(harness.coordinator.clearHistory())
            #expect(task.isCancelled)
            #expect(harness.coordinator.suspiciousUnicodeScanTasksByItemID.isEmpty)
            await task.value

            #expect(!harness.model.hasSuspiciousUnicodeWarning)
            #expect(highlightCount == 0)
        }

        @Test
        @MainActor
        func statusBarImageNamePrioritizesWarningAndAssetExistsInTestHost() {
            #expect(AppDelegate.statusBarImageName(isPaused: false, hasWarning: true) == "WarningStatusBarIcon")
            #expect(AppDelegate.statusBarImageName(isPaused: true, hasWarning: true) == "WarningStatusBarIcon")
            #expect(AppDelegate.statusBarImageName(isPaused: true, hasWarning: false) == "PausedStatusBarIcon")
            #expect(AppDelegate.statusBarImageName(isPaused: false, hasWarning: false) == "StatusBarIcon")
            #expect(NSImage(named: "WarningStatusBarIcon") != nil)
        }

        @Test
        @MainActor
        func statusItemPresentationShowsWarningOnlyWhenUnlocked() {
            let unlockedWarning = AppDelegate.statusItemPresentation(
                isPaused: false,
                storeLockState: .unlocked,
                hasSuspiciousUnicodeWarning: true
            )
            #expect(unlockedWarning.label == L10n.string("ClipBook — a recent copy contains suspicious hidden characters"))
            #expect(unlockedWarning.hasWarning)
            #expect(!unlockedWarning.isPausedIcon)

            let lockedWithWarning = AppDelegate.statusItemPresentation(
                isPaused: false,
                storeLockState: .locked(.interactionNotAllowed),
                hasSuspiciousUnicodeWarning: true
            )
            let lockedTitle = PersistenceErrorLocalization.statusTitle(for: .locked(.interactionNotAllowed))
            #expect(lockedWithWarning.label == "ClipBook — \(lockedTitle)")
            #expect(!lockedWithWarning.hasWarning)
            #expect(lockedWithWarning.isPausedIcon)
        }
    }
}

extension SharedProcessStateTests {
    @Suite(.serialized)
    struct ItemRevisionUndoTests {
        private static let baseDate = TestSupport.referenceDate

        private static func textItem(_ text: String, at offset: TimeInterval) -> ClipboardItem {
            .fixture(kind: .text, text: text, copiedAt: baseDate.addingTimeInterval(offset))
        }

        private static func expiringItem(_ text: String, at offset: TimeInterval, expiresIn seconds: TimeInterval) -> ClipboardItem {
            var item = textItem(text, at: offset)
            item.expiresAt = Date().addingTimeInterval(seconds)
            return item
        }

        /// Runs the expiry check and arms the timer for what is left, by way of a
        /// change that clears the expiry of `trigger`.
        @MainActor
        private static func runExpiryCheck(_ harness: TestCoordinatorHarness, using trigger: ClipboardItem) {
            harness.coordinator.setSensitive(false, for: harness.currentItem(trigger.id) ?? trigger)
        }

        private static func snapshot(
            sequence: Int,
            text: String,
            expiresAt: Date? = nil,
            isSensitive: Bool = false
        ) -> ClipboardRevisionSnapshot {
            ClipboardRevisionSnapshot(
                summary: ClipboardRevisionSummary(
                    sequence: sequence, action: sequence == 0 ? nil : .edit, transformRawValue: nil,
                    createdAt: baseDate, kind: .text, title: nil, byteSize: text.utf8.count, preview: text,
                    isSensitive: isSensitive, sensitivity: isSensitive ? .sensitive : nil, expiresAt: expiresAt
                ),
                text: text, html: nil, rtfData: nil
            )
        }

        // MARK: Undo chains

        @Test
        @MainActor
        func aSingleUndoSkipsATrashStepWhoseItemWasPurged() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let kept = Self.textItem("Trashed first", at: 100)
            let purged = Self.textItem("Trashed second", at: 200)
            try harness.seedHistory([kept, purged])

            harness.coordinator.delete(kept)
            harness.coordinator.delete(purged)
            #expect(try Set(harness.trashedIDs()) == [kept.id, purged.id])
            #expect(harness.coordinator.undoGroupSlots.count == 2)

            // The Trash period purges only the item trashed long ago.
            try harness.historyStore.moveToTrash(ids: [purged.id], at: Date().addingTimeInterval(-10 * 86_400))
            let days = harness.model.preferences.trashRetentionDays == 5 ? 6 : 5
            harness.coordinator.setTrashRetentionDays(days)
            #expect(try harness.trashedIDs() == [kept.id])

            harness.coordinator.undoHistoryChange()

            #expect(harness.currentItem(kept.id) != nil)
            #expect(harness.currentItem(purged.id) == nil)
            #expect(try harness.trashedIDs().isEmpty)
            #expect(harness.coordinator.undoGroupSlots.isEmpty)
            #expect(harness.coordinator.redoGroupSlots.count == 1)

            // The skipped step left nothing on the redo stack, so the slots and
            // the undo manager still agree, and the next pair is one key press each.
            let undoManager = harness.coordinator.historyUndoManager
            #expect(undoManager.canRedo == !harness.coordinator.redoGroupSlots.isEmpty)
            #expect(!undoManager.canUndo == harness.coordinator.undoGroupSlots.isEmpty)

            harness.coordinator.redoHistoryChange()
            #expect(harness.currentItem(kept.id) == nil)
            #expect(try harness.trashedIDs() == [kept.id])
            #expect(undoManager.canRedo == !harness.coordinator.redoGroupSlots.isEmpty)
            #expect(harness.coordinator.undoGroupSlots.count == 1)

            harness.coordinator.undoHistoryChange()
            #expect(harness.currentItem(kept.id) != nil)
            #expect(try harness.trashedIDs().isEmpty)
            #expect(undoManager.canRedo == !harness.coordinator.redoGroupSlots.isEmpty)
            #expect(undoManager.canRedo)
        }

        @Test
        @MainActor
        func undoAndRedoKeepTheirSlotsInStepWithTheUndoManager() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let first = Self.textItem("First", at: 100)
            let second = Self.textItem("Second", at: 200)
            try harness.seedHistory([first, second])

            harness.coordinator.delete(first)
            harness.coordinator.delete(second)
            #expect(harness.coordinator.undoGroupSlots.count == 2)
            #expect(harness.coordinator.redoGroupSlots.isEmpty)

            harness.coordinator.undoHistoryChange()
            #expect(harness.coordinator.undoGroupSlots.count == 1)
            #expect(harness.coordinator.redoGroupSlots.count == 1)
            #expect(harness.currentItem(second.id) != nil)
            #expect(harness.currentItem(first.id) == nil)

            harness.coordinator.redoHistoryChange()
            #expect(harness.coordinator.undoGroupSlots.count == 2)
            #expect(harness.coordinator.redoGroupSlots.isEmpty)
            #expect(harness.currentItem(second.id) == nil)

            // A new step clears what could have been redone.
            harness.coordinator.undoHistoryChange()
            let third = Self.textItem("Third", at: 300)
            try harness.seedHistory([third])
            harness.coordinator.delete(third)
            #expect(harness.coordinator.redoGroupSlots.isEmpty)
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
        }

        @Test
        @MainActor
        func deletingAnItemForGoodDropsItsUndoStepWithoutALostKeyPress() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let survivor = Self.textItem("Survivor", at: 100)
            let doomed = Self.textItem("Doomed", at: 200)
            try harness.seedHistory([survivor, doomed])
            harness.coordinator.delete(survivor)
            harness.coordinator.delete(doomed)

            // Trash retention of zero deletes everything in the Trash for good.
            harness.model.preferences.trashRetentionDays = 30
            harness.coordinator.setTrashRetentionDays(0)
            #expect(try harness.trashedIDs().isEmpty)

            harness.coordinator.undoHistoryChange()
            #expect(harness.model.items.isEmpty)
            #expect(harness.coordinator.undoGroupSlots.isEmpty)
        }

        // MARK: Clear history

        @Test(arguments: [true, false])
        @MainActor
        func clearingHistoryDropsUndoStepsAndDisarmsTheExpiryTimer(keepsFavorites: Bool) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.preferences.keepFavoritesOnClearHistory = keepsFavorites
            let trashed = Self.textItem("Trashed before clearing", at: 100)
            var favorite = Self.textItem("Favorite", at: 200)
            favorite.isFavorite = true
            let expiring = Self.expiringItem("Expiring", at: 300, expiresIn: 3_600)
            let trigger = Self.expiringItem("Trigger", at: 400, expiresIn: 7_200)
            try harness.seedHistory([trashed, favorite, expiring, trigger])
            harness.coordinator.delete(trashed)
            #expect(harness.coordinator.undoGroupSlots.count == 1)

            Self.runExpiryCheck(harness, using: trigger)
            #expect(harness.coordinator.expiryTimer?.isValid == true)

            #expect(harness.coordinator.clearHistory())

            #expect(harness.coordinator.expiryTimer == nil)
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
            #expect(try harness.trashedIDs().isEmpty)
            #expect(harness.model.items.map(\.id) == (keepsFavorites ? [favorite.id] : []))
            if !keepsFavorites {
                #expect(harness.coordinator.undoGroupSlots.isEmpty)
                #expect(harness.coordinator.redoGroupSlots.isEmpty)
            }

            harness.coordinator.undoHistoryChange()
            #expect(harness.currentItem(trashed.id) == nil)
            #expect(try harness.trashedIDs().isEmpty)
        }

        // MARK: Fork preferences

        @Test
        @MainActor
        func savingForkPreferencesPersistsThemAndTellsTheMonitor() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.hasSuspiciousUnicodeWarning = true

            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = false
            harness.model.forkPreferences.revisionHistoryLimit = RevisionHistoryLimit.sanitized(25)
            harness.model.forkPreferences.includeRevisionsInExport = true
            harness.coordinator.saveForkPreferences()

            #expect(!harness.model.hasSuspiciousUnicodeWarning)
            let stored = harness.preferencesStore.loadForkPreferences()
            #expect(stored == harness.model.forkPreferences)
            #expect(stored.revisionHistoryLimit == 25)
            #expect(stored.includeRevisionsInExport)
            #expect(harness.clipboardMonitor.forkPreferences == harness.model.forkPreferences)
        }

        @Test
        @MainActor
        func savingForkPreferencesKeepsTheWarningWhileWarningsStayOn() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.forkPreferences.warnsAboutSuspiciousUnicode = true
            harness.model.hasSuspiciousUnicodeWarning = true
            harness.model.forkPreferences.includeRevisionsInExport = true

            harness.coordinator.saveForkPreferences()

            #expect(harness.model.hasSuspiciousUnicodeWarning)
            #expect(harness.preferencesStore.loadForkPreferences().includeRevisionsInExport)
        }

        // MARK: Expiry of revisions

        @Test
        @MainActor
        func favoritingOrTaggingAnExpiringItemKeepsItsRevisionsFromExpiring() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let favorite = Self.expiringItem("Will be starred", at: 100, expiresIn: 3_600)
            let tagged = Self.expiringItem("Will be tagged", at: 200, expiresIn: 3_600)
            try harness.seedHistory([favorite, tagged])
            for item in [favorite, tagged] {
                _ = try harness.historyStore.applyTrackedMutation(
                    to: item.id, action: .edit, transformRawValue: nil, limit: .unlimited, modifiedAt: Date()
                ) { $0.text = "changed \(item.text ?? "")" }
            }
            harness.coordinator.loadHistory()
            for item in [favorite, tagged] {
                #expect(try harness.historyStore.fetchRevisions(for: item.id).allSatisfy { $0.expiresAt != nil })
            }

            harness.coordinator.toggleFavorite(try #require(harness.currentItem(favorite.id)))
            #expect(try harness.historyStore.fetchRevisions(for: favorite.id).allSatisfy { $0.expiresAt == nil })
            #expect(try harness.historyStore.fetchRevisions(for: tagged.id).allSatisfy { $0.expiresAt != nil })

            let tag = try harness.historyStore.createTag(name: "Keep", color: "#3B85ED")
            harness.coordinator.loadHistory()
            harness.coordinator.addTag(tag, to: try #require(harness.currentItem(tagged.id)))
            #expect(try harness.historyStore.fetchRevisions(for: tagged.id).allSatisfy { $0.expiresAt == nil })
            #expect(harness.currentItem(tagged.id)?.expiresAt == nil)
        }

        @Test
        @MainActor
        func theExpiryTimerFiresForTheEarliestOfItemsAndRevisions() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.expiringItem("Revised", at: 100, expiresIn: 500)
            let trigger = Self.expiringItem("Trigger", at: 200, expiresIn: 9_000)
            try harness.seedHistory([item, trigger])
            _ = try harness.historyStore.applyTrackedMutation(
                to: item.id, action: .edit, transformRawValue: nil, limit: .unlimited, modifiedAt: Date()
            ) { $0.text = "revised again" }
            let revisionExpiry = try #require(try harness.historyStore.fetchRevisions(for: item.id).first?.expiresAt)

            var later = try #require(try harness.historyStore.fetchActiveItemHeader(id: item.id))
            later.expiresAt = Date().addingTimeInterval(4_000)
            try harness.historyStore.upsert(later)
            harness.coordinator.loadHistory()

            Self.runExpiryCheck(harness, using: trigger)

            let fireDate = try #require(harness.coordinator.expiryTimer?.fireDate)
            #expect(abs(fireDate.timeIntervalSince(revisionExpiry)) < 2)
            #expect(try harness.historyStore.nextExpiryDate().map { abs($0.timeIntervalSince(revisionExpiry)) < 1 } == true)
        }

        @Test
        @MainActor
        func theExpiryCheckPurgesExpiredRevisionsAndKeepsTheClip() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.expiringItem("Outlives its revisions", at: 100, expiresIn: 7_200)
            let trigger = Self.expiringItem("Trigger", at: 200, expiresIn: 9_000)
            try harness.seedHistory([item, trigger])
            let now = Date()
            _ = try harness.historyStore.replaceRevisions(
                [
                    Self.snapshot(sequence: 0, text: "expired original", expiresAt: now.addingTimeInterval(-60)),
                    Self.snapshot(sequence: 1, text: "survivor", expiresAt: now.addingTimeInterval(3_600)),
                ],
                for: item.id, modifiedAt: now, lastAction: .edit, lastTransformRawValue: nil
            )
            harness.coordinator.loadHistory()
            #expect(harness.currentItem(item.id)?.revisionCount == 2)

            Self.runExpiryCheck(harness, using: trigger)

            let kept = try #require(harness.currentItem(item.id))
            #expect(kept.revisionCount == 1)
            let revisions = try harness.historyStore.fetchRevisions(for: item.id)
            #expect(revisions.map(\.sequence) == [0])
            #expect(revisions.first?.preview == "survivor")
            #expect(try harness.historyStore.fetchActiveItemHeader(id: item.id) != nil)
        }

        // MARK: Undo entries

        @Test
        func undoEntriesReportTheirExpirySensitivityAndRevisionCount() throws {
            let early = Self.baseDate.addingTimeInterval(100)
            let late = Self.baseDate.addingTimeInterval(900)
            var previous = ClipboardItem.fixture(text: "before")
            previous.expiresAt = late
            let post = ClipboardItem.fixture(id: previous.id, text: "after")
            var entry = SessionRevisionUndoEntry(itemID: previous.id, previousItem: previous, postItem: post, recordedSequence: 4)
            #expect(entry.earliestExpiresAt == late)
            #expect(!entry.holdsSensitiveState)

            entry.previousSnapshot = try EncodedRevisionSnapshot.encode(Self.snapshot(sequence: 4, text: "before", expiresAt: early))
            entry.evictedRevisions = [try EncodedRevisionSnapshot.encode(Self.snapshot(sequence: 1, text: "old", expiresAt: nil))]
            #expect(entry.earliestExpiresAt == early)

            #expect(!entry.exceedsUndoLimit(.unlimited))
            #expect(entry.exceedsUndoLimit(.off))
            #expect(!entry.exceedsUndoLimit(.originalOnly))
            // Undoing puts the evicted revision back and deletes the recorded one;
            // redoing does the reverse.
            #expect(entry.intermediateRevisionDelta(.undo) == 0)
            #expect(entry.intermediateRevisionDelta(.redo) == 0)

            entry.clearExpiry()
            #expect(entry.earliestExpiresAt == nil)
            #expect(entry.previousItem.expiresAt == nil)

            let unrecorded = SessionRevisionUndoEntry(itemID: post.id, previousItem: post, postItem: post)
            #expect(!unrecorded.exceedsUndoLimit(.off))
            #expect(unrecorded.intermediateRevisionDelta(.undo) == 0)
            #expect(unrecorded.intermediateRevisionDelta(.redo) == 0)

            var sensitive = entry
            sensitive.evictedRevisions = [try EncodedRevisionSnapshot.encode(Self.snapshot(sequence: 1, text: "secret", isSensitive: true))]
            #expect(sensitive.holdsSensitiveState)
            #expect(!entry.holdsSensitiveState)
            var marked = entry
            marked.markSensitive()
            #expect(marked.holdsSensitiveState)
        }

        @Test
        @MainActor
        func noItemExceedsTheUndoLimitOrHoldsSensitiveStateBeforeAnyStepIsRecorded() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            #expect(harness.coordinator.itemIDsExceedingUndoLimit(.off).isEmpty)
            #expect(harness.coordinator.itemIDsHoldingSensitiveUndoState().isEmpty)
        }

        @Test
        func undoEntriesCountTheRevisionsTheyHoldRatherThanTheirSequenceNumbers() throws {
            // Sequence numbers only grow and leave gaps as the oldest revisions go.
            let previous = ClipboardItem.fixture(text: "before")
            let post = ClipboardItem.fixture(id: previous.id, text: "after")
            var entry = SessionRevisionUndoEntry(itemID: previous.id, previousItem: previous, postItem: post, recordedSequence: 40)
            entry.previousSnapshot = try EncodedRevisionSnapshot.encode(Self.snapshot(sequence: 40, text: "before"))

            #expect(!entry.exceedsUndoLimit(.unlimited))
            #expect(!entry.exceedsUndoLimit(.revisions(1)))
            #expect(entry.exceedsUndoLimit(.off))
            #expect(entry.intermediateRevisionDelta(.undo) == -1)
            #expect(entry.intermediateRevisionDelta(.redo) == 1)

            entry.evictedRevisions = [try EncodedRevisionSnapshot.encode(Self.snapshot(sequence: 31, text: "old"))]
            #expect(entry.intermediateRevisionDelta(.undo) == 0)
            #expect(entry.intermediateRevisionDelta(.redo) == 0)

            // The original is not counted.
            var first = SessionRevisionUndoEntry(itemID: previous.id, previousItem: previous, postItem: post, recordedSequence: 0)
            first.previousSnapshot = try EncodedRevisionSnapshot.encode(Self.snapshot(sequence: 0, text: "before"))
            #expect(first.intermediateRevisionDelta(.undo) == 0)
            #expect(first.intermediateRevisionDelta(.redo) == 0)
        }

        @Test
        @MainActor
        func raisingTheRevisionLimitKeepsEveryUndoStepEvenWhenSequenceNumbersRanPastIt() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.forkPreferences.revisionHistoryLimit = RevisionHistoryLimit.revisions(10).rawValue
            let item = Self.textItem("v0", at: 100)
            try harness.seedHistory([item])
            for step in 1...30 {
                harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "v\(step)")
            }
            let stepCount = harness.coordinator.sessionUndoEntriesByToken.count
            #expect(stepCount == 30)
            let sequences = try harness.historyStore.fetchRevisions(for: item.id).map(\.sequence)
            #expect(sequences.count == 11)
            #expect((sequences.max() ?? 0) > 25)
            #expect(harness.coordinator.itemIDsExceedingUndoLimit(.revisions(25)).isEmpty)

            harness.coordinator.setRevisionHistoryLimit(25)

            #expect(harness.model.forkPreferences.revisionHistoryLimit == 25)
            #expect(harness.coordinator.sessionUndoEntriesByToken.count == stepCount)
            harness.coordinator.undoHistoryChange()
            #expect(try harness.fullItem(item.id).text == "v29")
        }

        @MainActor
        private static func editNineTimesThenRevertToSix(
            _ harness: TestCoordinatorHarness,
            _ item: ClipboardItem,
            limit: Int
        ) throws {
            harness.model.forkPreferences.revisionHistoryLimit = RevisionHistoryLimit.revisions(limit).rawValue
            try harness.seedHistory([item])
            for step in 1...9 {
                harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "v\(step)")
            }
            #expect(try harness.historyStore.fetchRevisions(for: item.id).map(\.sequence).sorted() == Array(0...8))
            harness.coordinator.revert(try #require(harness.currentItem(item.id)), toSequence: 6)
            #expect(try harness.historyStore.fetchRevisions(for: item.id).map(\.sequence).sorted() == Array(0...5))
        }

        @Test
        @MainActor
        func loweringTheLimitDropsARevertStepWhoseUndoWouldRestoreMoreRevisionsThanItKeeps() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem("v0", at: 100)
            try Self.editNineTimesThenRevertToSix(harness, item, limit: 10)

            // Five revisions after the original fit, so nothing is pruned, but
            // undoing the revert would bring three more back.
            harness.coordinator.setRevisionHistoryLimit(5)

            #expect(harness.model.forkPreferences.revisionHistoryLimit == 5)
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
        }

        @Test
        @MainActor
        func loweringTheLimitKeepsARevertStepWhoseUndoStillFits() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem("v0", at: 100)
            try Self.editNineTimesThenRevertToSix(harness, item, limit: 25)
            let stepCount = harness.coordinator.sessionUndoEntriesByToken.count

            // Undoing the revert brings back eight revisions after the original, within 10.
            harness.coordinator.setRevisionHistoryLimit(10)

            #expect(harness.model.forkPreferences.revisionHistoryLimit == 10)
            #expect(harness.coordinator.sessionUndoEntriesByToken.count == stepCount)
            harness.coordinator.undoHistoryChange()
            #expect(try harness.fullItem(item.id).text == "v9")
        }

        @Test
        @MainActor
        func loweringTheLimitDropsAStepWhoseRedoWouldRestoreMoreRevisionsThanItKeeps() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.forkPreferences.revisionHistoryLimit = RevisionHistoryLimit.revisions(10).rawValue
            let item = Self.textItem("v0", at: 100)
            try harness.seedHistory([item])
            for step in 1...7 {
                harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "v\(step)")
            }
            harness.coordinator.undoHistoryChange()
            #expect(try harness.historyStore.fetchRevisions(for: item.id).filter { $0.sequence > 0 }.count == 5)

            // Five revisions after the original fit, but redoing would bring a sixth back.
            harness.coordinator.setRevisionHistoryLimit(5)

            #expect(harness.model.forkPreferences.revisionHistoryLimit == 5)
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
        }

        @Test
        @MainActor
        func loweringTheLimitCountsEveryRedoOnTheWayAndOnlyDropsTheStepsOfTheItemThatWouldPassIt() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.forkPreferences.revisionHistoryLimit = RevisionHistoryLimit.revisions(10).rawValue
            let crowded = Self.textItem("c0", at: 100)
            let quiet = Self.textItem("q0", at: 200)
            try harness.seedHistory([crowded, quiet])
            for step in 1...7 {
                harness.coordinator.editContent(try #require(harness.currentItem(crowded.id)), text: "c\(step)")
                if step == 4 {
                    harness.coordinator.editContent(try #require(harness.currentItem(quiet.id)), text: "q1")
                }
            }
            // Undo twice: the store keeps four revisions after the crowded item's original.
            harness.coordinator.undoHistoryChange()
            harness.coordinator.undoHistoryChange()
            #expect(try harness.historyStore.fetchRevisions(for: crowded.id).filter { $0.sequence > 0 }.count == 4)

            // Each redo alone stays within 5; only the two together would pass it.
            harness.coordinator.setRevisionHistoryLimit(5)

            #expect(harness.model.forkPreferences.revisionHistoryLimit == 5)
            #expect(Self.undoStepItemIDs(harness) == [quiet.id])
        }

        // MARK: Partial clear, revival and fork preferences

        @MainActor
        private static func undoStepItemIDs(_ harness: TestCoordinatorHarness) -> Set<UUID> {
            Set(harness.coordinator.sessionUndoEntriesByToken.values.map(\.itemID))
        }

        @MainActor
        private static func copy(_ text: String, to harness: TestCoordinatorHarness) async {
            harness.pasteboard.clearContents()
            harness.pasteboard.setString(text, forType: .string)
            await harness.clipboardMonitor.pollAndWaitForDelivery()
        }

        @Test(arguments: [true, false])
        @MainActor
        func clearingHistoryKeepsTheUndoStepsOfTheItemsItKeepsOnly(keepsFavorites: Bool) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.preferences.keepFavoritesOnClearHistory = keepsFavorites
            var favorite = Self.textItem("Favorite original", at: 200)
            favorite.isFavorite = true
            let plain = Self.textItem("Plain original", at: 100)
            try harness.seedHistory([favorite, plain])
            harness.coordinator.editContent(try #require(harness.currentItem(favorite.id)), text: "Favorite edited")
            harness.coordinator.editContent(try #require(harness.currentItem(plain.id)), text: "Plain edited")
            #expect(Self.undoStepItemIDs(harness) == [favorite.id, plain.id])

            #expect(harness.coordinator.clearHistory())

            if keepsFavorites {
                #expect(harness.model.items.map(\.id) == [favorite.id])
                #expect(Self.undoStepItemIDs(harness) == [favorite.id])
                #expect(try harness.fullItem(favorite.id).text == "Favorite edited")

                harness.coordinator.undoHistoryChange()
                #expect(try harness.fullItem(favorite.id).text == "Favorite original")
                #expect(harness.currentItem(favorite.id)?.modifiedAt == nil)
                harness.coordinator.redoHistoryChange()
                #expect(try harness.fullItem(favorite.id).text == "Favorite edited")
            } else {
                #expect(harness.model.items.isEmpty)
                #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
            }
        }

        @Test
        @MainActor
        func savingForkPreferencesLeavesTheLanguageAndAppearanceOfTheProcessAlone() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let languageBefore = L10n.languageIdentifier
            let appearanceBefore = NSApp.appearance

            // Saving the general preferences would apply both of these to the whole process.
            harness.model.preferences.language = languageBefore == "de" ? "fr" : "de"
            harness.model.preferences.appearance = harness.model.preferences.appearance == .dark ? .light : .dark
            harness.model.forkPreferences.includeRevisionsInExport.toggle()
            harness.coordinator.saveForkPreferences()

            #expect(L10n.languageIdentifier == languageBefore)
            #expect(NSApp.appearance == appearanceBefore)
            #expect(harness.preferencesStore.loadForkPreferences() == harness.model.forkPreferences)
        }

        @Test
        @MainActor
        func recopyingTheContentOfAnEditedItemInTheTrashDropsItsOlderUndoSteps() async throws {
            let harness = try TestSupport.makeTestCoordinator(bindsMonitorDelegate: true)
            defer { harness.cleanup() }
            let item = Self.textItem("Revival original", at: 100)
            try harness.seedHistory([item])
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "Revival edited")
            #expect(Self.undoStepItemIDs(harness) == [item.id])
            harness.coordinator.delete(try #require(harness.currentItem(item.id)))
            #expect(try harness.trashedIDs() == [item.id])

            await Self.copy("Revival edited", to: harness)

            #expect(try harness.trashedIDs().isEmpty)
            let revived = try #require(harness.currentItem(item.id))
            #expect(revived.modifiedAt != nil)
            #expect(revived.revisionCount == 1)
            #expect(Self.undoStepItemIDs(harness).isEmpty)
            #expect(try harness.fullItem(item.id).text == "Revival edited")

            // Nothing is left that could put the text from before the item went to the Trash over the fresh copy.
            harness.coordinator.undoHistoryChange()
            harness.coordinator.undoHistoryChange()
            #expect(try harness.fullItem(item.id).text == "Revival edited")
            // The item keeps its revisions, as Put Back does.
            #expect(try harness.historyStore.fetchRevisions(for: item.id).map(\.sequence) == [0])
        }

        @Test
        @MainActor
        func puttingBackAnEditedItemFromTheTrashKeepsItsRevisionsAndCanStillRevertThem() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem("Put back original", at: 100)
            try harness.seedHistory([item])
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "Put back first")
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "Put back second")
            let edited = try #require(harness.currentItem(item.id))
            let modifiedAt = try #require(edited.modifiedAt)
            #expect(edited.revisionCount == 2)
            let revisionsBefore = try harness.historyStore.fetchRevisions(for: item.id)
            #expect(revisionsBefore.map(\.sequence).sorted() == [0, 1])

            harness.coordinator.delete(edited)
            #expect(try harness.trashedIDs() == [item.id])
            #expect(try harness.historyStore.fetchRevisions(for: item.id) == revisionsBefore)
            let trashed = try #require(try harness.historyStore.fetchTrashedItems().first { $0.id == item.id })

            harness.coordinator.putBack([trashed])

            #expect(try harness.trashedIDs().isEmpty)
            let restored = try #require(harness.currentItem(item.id))
            #expect(restored.revisionCount == 2)
            // Dates go through SQLite, which can move them by a fraction of a millisecond.
            #expect(abs(try #require(restored.modifiedAt).timeIntervalSince(modifiedAt)) < 0.001)
            #expect(try harness.fullItem(item.id).text == "Put back second")
            #expect(try harness.historyStore.fetchRevisions(for: item.id) == revisionsBefore)

            harness.coordinator.revertLastChange(for: restored)

            #expect(try harness.fullItem(item.id).text == "Put back first")
            #expect(try harness.historyStore.fetchRevisions(for: item.id).map(\.sequence) == [0])
            #expect(harness.currentItem(item.id)?.revisionCount == 1)
        }

        @Test
        @MainActor
        func anOrdinaryRecopyOfAnEditedItemKeepsItsUndoSteps() async throws {
            let harness = try TestSupport.makeTestCoordinator(bindsMonitorDelegate: true)
            defer { harness.cleanup() }
            let item = Self.textItem("Recopy original", at: 100)
            try harness.seedHistory([item])
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "Recopy edited")
            let copyCountBefore = try #require(harness.currentItem(item.id)).copyCount

            await Self.copy("Recopy edited", to: harness)

            let recopied = try #require(harness.currentItem(item.id))
            #expect(recopied.copyCount == copyCountBefore + 1)
            #expect(recopied.modifiedAt != nil)
            #expect(Self.undoStepItemIDs(harness) == [item.id])
            #expect(try harness.historyStore.fetchRevisions(for: item.id).map(\.sequence) == [0])

            harness.coordinator.undoHistoryChange()
            #expect(try harness.fullItem(item.id).text == "Recopy original")
            #expect(harness.currentItem(item.id)?.copyCount == copyCountBefore + 1)
            harness.coordinator.redoHistoryChange()
            #expect(try harness.fullItem(item.id).text == "Recopy edited")
        }

        @Test
        @MainActor
        func anOrdinaryRecopyOfAnItemWhoseEditWasUndoneKeepsItsRedoStep() async throws {
            let harness = try TestSupport.makeTestCoordinator(bindsMonitorDelegate: true)
            defer { harness.cleanup() }
            let item = Self.textItem("Undone original", at: 100)
            try harness.seedHistory([item])
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "Undone edited")
            harness.coordinator.undoHistoryChange()
            #expect(harness.currentItem(item.id)?.modifiedAt == nil)
            #expect(try harness.fullItem(item.id).text == "Undone original")
            #expect(Self.undoStepItemIDs(harness) == [item.id])
            let copyCountBefore = try #require(harness.currentItem(item.id)).copyCount

            await Self.copy("Undone original", to: harness)

            let recopied = try #require(harness.currentItem(item.id))
            #expect(recopied.copyCount == copyCountBefore + 1)
            #expect(recopied.modifiedAt == nil)
            #expect(Self.undoStepItemIDs(harness) == [item.id])

            harness.coordinator.redoHistoryChange()
            #expect(try harness.fullItem(item.id).text == "Undone edited")
            #expect(harness.currentItem(item.id)?.modifiedAt != nil)
        }

        // MARK: Overwriting sensitive undo payloads

        @Test
        func droppingAStepZeroesEverySlotItHeld() throws {
            let secretBody = ["sk", "-proj-", "ZEROED_PAYLOAD_", String(repeating: "q", count: 600)].joined()
            let previous = ClipboardItem.fixture(text: secretBody, sensitivity: .sensitive)
            let post = ClipboardItem.fixture(id: previous.id, text: "after", sensitivity: .sensitive)
            let held = try EncodedRevisionSnapshot.encode(Self.snapshot(sequence: 3, text: secretBody, isSensitive: true))
            var entry = SessionRevisionUndoEntry(itemID: previous.id, previousItem: previous, postItem: post, recordedSequence: 3)
            entry.previousSnapshot = held
            // A change that leaves the body as it was holds the same payload as the state before it.
            entry.postPayload = held.payload
            entry.evictedRevisions = [try EncodedRevisionSnapshot.encode(Self.snapshot(sequence: 1, text: secretBody, isSensitive: true))]
            entry.poppedRevisions = [try EncodedRevisionSnapshot.encode(Self.snapshot(sequence: 2, text: secretBody, isSensitive: true))]
            entry.preRevertSnapshot = try EncodedRevisionSnapshot.encode(Self.snapshot(sequence: 4, text: secretBody, isSensitive: true))
            entry.clearedRevisions = [try EncodedRevisionSnapshot.encode(Self.snapshot(sequence: 5, text: secretBody, isSensitive: true))]
            #expect(entry.holdsSensitiveState)

            func slotBytes(_ entry: SessionRevisionUndoEntry) -> [Data] {
                var payloads: [EncodedRevisionPayload] = []
                payloads += entry.previousSnapshot.map { [$0.payload] } ?? []
                payloads += entry.postPayload.map { [$0] } ?? []
                payloads += (entry.evictedRevisions + entry.poppedRevisions + entry.clearedRevisions).map(\.payload)
                payloads += entry.preRevertSnapshot.map { [$0.payload] } ?? []
                return payloads.compactMap { $0.text?.bytes }
            }
            let before = slotBytes(entry)
            #expect(before.count == 6)
            #expect(before.allSatisfy { !$0.isEmpty && $0.contains { $0 != 0 } })

            entry.zeroPayloads()

            let after = slotBytes(entry)
            #expect(after.map(\.count) == before.map(\.count))
            #expect(after.allSatisfy { $0.allSatisfy { $0 == 0 } })
        }
    }
}

extension SharedProcessStateTests {
    @Suite(.serialized)
    struct ItemRevisionCoordinatorTests {
        private static let baseDate = TestSupport.referenceDate

        private static func textItem(_ text: String, at offset: TimeInterval = 100) -> ClipboardItem {
            .fixture(kind: .text, text: text, copiedAt: baseDate.addingTimeInterval(offset))
        }

        private static func richItem(at offset: TimeInterval = 100) -> ClipboardItem {
            .fixture(
                kind: .richText, text: "Formatted body", rtfData: TestSupport.formattedRTF, html: TestSupport.formattedHTML,
                copiedAt: baseDate.addingTimeInterval(offset)
            )
        }

        @MainActor
        private static func revisions(_ harness: TestCoordinatorHarness, _ item: ClipboardItem) throws -> [ClipboardRevisionSummary] {
            try harness.historyStore.fetchRevisions(for: item.id)
        }

        @MainActor
        private static func copiedFormats(_ harness: TestCoordinatorHarness, _ item: ClipboardItem) throws -> (rtf: Data?, html: String?, string: String?) {
            harness.pasteboard.clearContents()
            #expect(harness.coordinator.copy(try #require(harness.currentItem(item.id))))
            return (harness.pasteboard.data(forType: .rtf), harness.pasteboard.string(forType: .html), harness.pasteboard.string(forType: .string))
        }

        // MARK: Tracked changes

        @Test
        @MainActor
        func editsTransformsAndRenamesAreRecordedAndCanBeRevertedStepByStep() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem("original words")
            try harness.seedHistory([item])

            harness.coordinator.editContent(item, text: "edited words")
            harness.coordinator.transform(try #require(harness.currentItem(item.id)), using: .upperCase)
            harness.coordinator.rename(try #require(harness.currentItem(item.id)), title: "Named")

            let current = try #require(harness.currentItem(item.id))
            #expect(current.modifiedAt != nil)
            #expect(current.revisionCount == 3)
            #expect(current.title == "Named")
            #expect(try Self.revisions(harness, item).map(\.sequence) == [2, 1, 0])
            #expect(harness.coordinator.fetchRevisions(for: current).map(\.sequence) == [2, 1, 0])
            let summaries = try Self.revisions(harness, item)
            #expect(summaries[0].action == .transform && summaries[0].transformRawValue == ClipboardTextTransform.upperCase.rawValue)
            #expect(summaries[1].action == .edit)
            #expect(summaries[2].isOriginal)

            harness.coordinator.revertLastChange(for: current)
            #expect(harness.currentItem(item.id)?.title == nil)
            #expect(try harness.fullItem(item.id).text == "EDITED WORDS")
            #expect(try Self.revisions(harness, item).map(\.sequence) == [1, 0])

            harness.coordinator.revert(try #require(harness.currentItem(item.id)), toSequence: 1)
            #expect(try harness.fullItem(item.id).text == "edited words")
            #expect(try Self.revisions(harness, item).map(\.sequence) == [0])

            harness.coordinator.revertToOriginal(try #require(harness.currentItem(item.id)))
            let original = try harness.fullItem(item.id)
            #expect(original.text == "original words")
            #expect(original.modifiedAt == nil)
            #expect(original.revisionCount == nil)
            #expect(try Self.revisions(harness, item).isEmpty)
        }

        @Test
        @MainActor
        func noOpTransformsAndRenamesRecordNothingAndKeepFormatting() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let shouting = Self.textItem("ALREADY UPPER")
            let rich = ClipboardItem.fixture(
                kind: .richText, text: "ALREADY UPPER RICH", rtfData: TestSupport.formattedRTF, html: TestSupport.formattedHTML,
                copiedAt: Self.baseDate.addingTimeInterval(200)
            )
            try harness.seedHistory([shouting, rich])

            harness.coordinator.transform(shouting, using: .upperCase)
            harness.coordinator.rename(shouting, title: nil)
            harness.coordinator.rename(shouting, title: "   ")
            harness.coordinator.transform(rich, using: .upperCase)

            for item in [shouting, rich] {
                #expect(try Self.revisions(harness, item).isEmpty)
                #expect(harness.currentItem(item.id)?.modifiedAt == nil)
            }
            let keptRich = try harness.fullItem(rich.id)
            #expect(keptRich.kind == .richText)
            #expect(keptRich.html == TestSupport.formattedHTML)
            #expect(keptRich.rtfData == TestSupport.formattedRTF)
            #expect(harness.coordinator.undoGroupSlots.isEmpty)
        }

        @Test
        @MainActor
        func transformingAnImageSetsAnErrorAndRecordsNothing() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let image = ClipboardItem.fixture(kind: .image, text: "Recognized", assetPath: nil)
            try harness.seedHistory([image])
            harness.model.lastError = nil

            harness.coordinator.transform(image, using: .upperCase)

            #expect(harness.model.lastError == L10n.string("%@ cannot be transformed.", ClipboardKind.image.title))
            #expect(try Self.revisions(harness, image).isEmpty)
        }

        @Test
        @MainActor
        func editingToWhitespaceTrashesTheItemAndKeepsItsEarlierRevisions() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem("keep my history")
            try harness.seedHistory([item])
            harness.coordinator.editContent(item, text: "first edit")
            #expect(try Self.revisions(harness, item).count == 1)

            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: " \n\t ")

            #expect(harness.currentItem(item.id) == nil)
            #expect(try harness.trashedIDs() == [item.id])
            #expect(try Self.revisions(harness, item).count == 1)
        }

        @Test
        @MainActor
        func editingAfterCopyingKeepsTheLiveCopyDetailsWhenUndone() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem("copy me")
            try harness.seedHistory([item])
            harness.coordinator.editContent(item, text: "copy me edited")
            #expect(harness.coordinator.copy(try #require(harness.currentItem(item.id))))
            let copied = try #require(harness.currentItem(item.id))
            #expect(copied.copyCount == item.copyCount + 1)

            harness.coordinator.undoHistoryChange()

            let undone = try #require(harness.currentItem(item.id))
            #expect(try harness.fullItem(item.id).text == "copy me")
            #expect(undone.copyCount == copied.copyCount)
            // Dates round-trip through SQLite as seconds since 1970, which can move
            // them by a fraction of a microsecond.
            #expect(abs(undone.copiedAt.timeIntervalSince(copied.copiedAt)) < 0.001)
            #expect(undone.modifiedAt == nil)
        }

        @Test
        @MainActor
        func aLargeTailEditAdvancesTheSearchRevisionWhenReverted() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem(String(repeating: "a", count: 12_000))
            try harness.seedHistory([item])
            harness.coordinator.editContent(item, text: String(repeating: "a", count: 12_000) + "TAIL")
            let edited = try #require(harness.currentItem(item.id))

            harness.coordinator.revertLastChange(for: edited)

            let reverted = try #require(harness.currentItem(item.id))
            #expect(reverted.searchRevision != edited.searchRevision)
            #expect(try harness.fullItem(item.id).text?.utf8.count == 12_000)
        }

        @Test
        @MainActor
        func tagOrdersSurviveRevertUndoAndRedo() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let tag = try harness.historyStore.createTag(name: "Ordered", color: "#3B85ED")
            var item = Self.textItem("tagged text")
            item.tags = [tag.id]
            item.tagOrders = [tag.id: 6]
            try harness.seedHistory([item])
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "tagged text edited")
            #expect(harness.currentItem(item.id)?.tagOrders == [tag.id: 6])

            harness.coordinator.revertToOriginal(try #require(harness.currentItem(item.id)))
            #expect(harness.currentItem(item.id)?.tagOrders == [tag.id: 6])
            harness.coordinator.undoHistoryChange()
            #expect(harness.currentItem(item.id)?.tagOrders == [tag.id: 6])
            #expect(try harness.fullItem(item.id).text == "tagged text edited")
            harness.coordinator.redoHistoryChange()
            #expect(harness.currentItem(item.id)?.tagOrders == [tag.id: 6])
            #expect(try harness.fullItem(item.id).text == "tagged text")
        }

        // MARK: Rich text and pasteboard

        @Test
        @MainActor
        func richTextFormattingFollowsEditRevertUndoAndRedoOntoThePasteboard() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.richItem()
            try harness.seedHistory([item])
            #expect(harness.currentItem(item.id)?.isContentLoaded == false)

            func expectFormatted(_ step: String) throws {
                let formats = try Self.copiedFormats(harness, item)
                #expect(formats.rtf == TestSupport.formattedRTF, "\(step)")
                #expect(formats.html == TestSupport.formattedHTML, "\(step)")
            }
            func expectPlain(_ step: String, text: String) throws {
                let formats = try Self.copiedFormats(harness, item)
                #expect(formats.rtf == nil, "\(step)")
                #expect(formats.html == nil, "\(step)")
                #expect(formats.string == text, "\(step)")
            }

            try expectFormatted("start")
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "plain now")
            try expectPlain("edit", text: "plain now")
            harness.coordinator.revertToOriginal(try #require(harness.currentItem(item.id)))
            try expectFormatted("revert")
            harness.coordinator.undoHistoryChange()
            try expectPlain("undo revert", text: "plain now")
            harness.coordinator.redoHistoryChange()
            try expectFormatted("redo revert")
            harness.coordinator.undoHistoryChange()
            harness.coordinator.undoHistoryChange()
            try expectFormatted("undo edit")
            harness.coordinator.redoHistoryChange()
            try expectPlain("redo edit", text: "plain now")
        }

        @Test
        @MainActor
        func renamingARichTextItemKeepsItsFormattingThroughUndoAndRedo() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.richItem()
            try harness.seedHistory([item])

            func expectFormatted(_ step: String) throws {
                let formats = try Self.copiedFormats(harness, item)
                #expect(formats.rtf == TestSupport.formattedRTF, "\(step)")
                #expect(formats.html == TestSupport.formattedHTML, "\(step)")
            }
            harness.coordinator.rename(try #require(harness.currentItem(item.id)), title: "Renamed rich")
            #expect(harness.currentItem(item.id)?.title == "Renamed rich")
            try expectFormatted("rename")
            harness.coordinator.undoHistoryChange()
            #expect(harness.currentItem(item.id)?.title == nil)
            try expectFormatted("undo")
            harness.coordinator.redoHistoryChange()
            #expect(harness.currentItem(item.id)?.title == "Renamed rich")
            try expectFormatted("redo")
        }

        @Test
        @MainActor
        func aRichTextItemEditedIntoALinkLeavesNoLinkPreviewFilesBehind() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.richItem()
            try harness.seedHistory([item])
            harness.coordinator.editContent(item, text: "https://example.com/page")
            #expect(harness.currentItem(item.id)?.kind == .link)

            let png = try TestSupport.makePNGData(pixelWidth: 8, pixelHeight: 8, color: .systemBlue)
            let previewURL = try harness.historyStore.writeManagedAsset(pngData: png, role: .linkPreview, clipID: item.id, encrypted: false)
            var header = try #require(try harness.historyStore.fetchActiveItemHeader(id: item.id))
            header.linkPreviewDetails = LinkPreviewDetails(
                url: "https://example.com/page", title: "Page", description: nil,
                imagePath: previewURL.path, faviconPath: nil, fetchedAt: Date()
            )
            try harness.historyStore.upsert(header)
            harness.coordinator.loadHistory()
            #expect(FileManager.default.fileExists(atPath: previewURL.path))

            let linkPreviews = harness.supportDirectory.appendingPathComponent("LinkPreviews", isDirectory: true)
            func previewFiles() -> [String] {
                (try? FileManager.default.contentsOfDirectory(atPath: linkPreviews.path)) ?? []
            }

            harness.coordinator.revertToOriginal(try #require(harness.currentItem(item.id)))
            #expect(harness.currentItem(item.id)?.kind == .richText)
            #expect(previewFiles().isEmpty)
            harness.coordinator.undoHistoryChange()
            #expect(previewFiles().isEmpty)
            #expect(harness.currentItem(item.id)?.kind == .link)
            harness.coordinator.redoHistoryChange()
            #expect(previewFiles().isEmpty)
            #expect(harness.currentItem(item.id)?.kind == .richText)
        }

        // MARK: Markdown and rich text

        private static let boldRichText = "Hello bold and a link"
        private static let boldRichHTML = "<p>Hello <b>bold</b> and <a href=\"https://example.com/page\">a link</a></p>"

        /// RTF written by AppKit, with a bold run and a link, as a rich copy from another app has.
        private static func boldRichRTF() throws -> Data {
            let regular: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13)]
            let text = NSMutableAttributedString(string: "Hello ", attributes: regular)
            text.append(NSAttributedString(string: "bold", attributes: [.font: NSFont.boldSystemFont(ofSize: 13)]))
            text.append(NSAttributedString(string: " and ", attributes: regular))
            text.append(NSAttributedString(
                string: "a link",
                attributes: [.font: NSFont.systemFont(ofSize: 13), .link: URL(string: "https://example.com/page")!]
            ))
            return try text.data(
                from: NSRange(location: 0, length: text.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            )
        }

        /// The value of every `name="..."` attribute in `html`, in order.
        private static func attributeValues(_ name: String, in html: String) -> [String] {
            html.components(separatedBy: "\(name)=\"").dropFirst().compactMap { $0.components(separatedBy: "\"").first }
        }

        @Test
        @MainActor
        func aPageThatMentionsATagIsConvertedFromItsFormattingAndNotFromItsText() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = ClipboardItem.fixture(
                kind: .richText, text: "Line breaks\nWrite <br> or <b>x</b>",
                html: "<h1>Line breaks</h1><p>Write <code>&lt;br&gt;</code> or <code>&lt;b&gt;x&lt;/b&gt;</code></p>",
                copiedAt: Self.baseDate.addingTimeInterval(100)
            )
            try harness.seedHistory([item])

            harness.coordinator.transform(try #require(harness.currentItem(item.id)), using: .convertToMarkdown)

            #expect(try harness.fullItem(item.id).text == "# Line breaks\n\nWrite `<br>` or `<b>x</b>`")
        }

        @Test(arguments: [
            // A page about a tag can begin with it.
            ("<br> breaks a line", "<p><code>&lt;br&gt;</code> breaks a <b>line</b></p>", true, "`<br>` breaks a **line**"),
            // HTML with no text to show leaves the RTF to be read.
            ("Hello bold and a link", "<p> </p>", true, "Hello **bold** and [a link](https://example.com/page)"),
            // Raw HTML in text with no formatting is all there is to read.
            ("Hello <b>bold</b>", nil, false, "Hello **bold**"),
            ("\n<p>Hello <b>bold</b></p>\n", "<span>&lt;p&gt;Hello</span>", false, "Hello **bold**"),
            // Formatting with nothing to show leaves the text as it is.
            ("Only <br> text", "<p> </p>", false, "Only <br> text"),
            // A Markdown table is Markdown already, with its line breaks and its literal tags.
            ("| A |\n| --- |\n| x <br>y |\n| \\<br> |", nil, false, "| A |\n| --- |\n| x <br>y |\n| \\<br> |"),
            // Other tags in a line that begins with a bar are HTML, beside the line breaks of a table.
            ("| <em>x</em> |", nil, false, "| *x* |"),
            ("| A |\n| --- |\n| x <br>y <b>z</b> |", nil, false, "| A |\n| --- |\n| x <br>y **z** |")
        ] as [(String, String?, Bool, String)])
        @MainActor
        func theMarkdownComesFromTheFirstSourceThatHasText(text: String, html: String?, hasRTF: Bool, expected: String) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = ClipboardItem.fixture(
                kind: html == nil ? .text : .richText, text: text, rtfData: hasRTF ? try Self.boldRichRTF() : nil, html: html,
                copiedAt: Self.baseDate.addingTimeInterval(100)
            )
            try harness.seedHistory([item])

            harness.coordinator.transform(try #require(harness.currentItem(item.id)), using: .convertToMarkdown)

            #expect(try harness.fullItem(item.id).text == expected)
        }

        @Test
        @MainActor
        func richTextWithNoMarkdownInItKeepsItsFormattingAndRichTextWithMarkdownIsConverted() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let rtf = try Self.boldRichRTF()
            let plainWords = ClipboardItem.fixture(
                kind: .richText, text: Self.boldRichText + "\n", rtfData: rtf, html: Self.boldRichHTML,
                copiedAt: Self.baseDate.addingTimeInterval(100)
            )
            let markdown = ClipboardItem.fixture(
                kind: .richText, text: "Hello **bold**", html: "<pre>Hello **bold**</pre>",
                copiedAt: Self.baseDate.addingTimeInterval(200)
            )
            try harness.seedHistory([plainWords, markdown])

            harness.coordinator.transform(try #require(harness.currentItem(plainWords.id)), using: .markdownToRichText)
            let kept = try harness.fullItem(plainWords.id)
            #expect(kept.rtfData == rtf && kept.html == Self.boldRichHTML)
            #expect(try Self.revisions(harness, plainWords).isEmpty)

            harness.coordinator.transform(try #require(harness.currentItem(markdown.id)), using: .markdownToRichText)
            let converted = try harness.fullItem(markdown.id)
            #expect(converted.text == "Hello bold")
            #expect(converted.html?.contains("<strong>bold</strong>") == true)
        }

        @Test(arguments: ["<pre>1. Install\n2. Run</pre>", "<pre><code>1. Install\n2. Run</code></pre>"])
        @MainActor
        func aListFromACodeEditorOrACodeBlockBecomesAListThoughItsWordsStayTheSame(html: String) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = ClipboardItem.fixture(
                kind: .richText, text: "1. Install\n2. Run", html: html,
                copiedAt: Self.baseDate.addingTimeInterval(100)
            )
            try harness.seedHistory([item])

            harness.coordinator.transform(try #require(harness.currentItem(item.id)), using: .markdownToRichText)

            #expect(try harness.fullItem(item.id).html?.contains("<ol>") == true)
        }

        @Test
        @MainActor
        func aNumberedListCopiedAsRTFBecomesAListUnlessItsTextIsFormatted() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let text = "1. Install\n2. Run"
            func rtf(boldLength: Int) throws -> Data {
                let list = NSMutableAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13)])
                list.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 13), range: NSRange(location: 3, length: boldLength))
                return try list.data(
                    from: NSRange(location: 0, length: list.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
                )
            }
            let plain = ClipboardItem.fixture(
                kind: .richText, text: text, rtfData: try rtf(boldLength: 0), copiedAt: Self.baseDate.addingTimeInterval(100)
            )
            let bold = ClipboardItem.fixture(
                kind: .richText, text: text, rtfData: try rtf(boldLength: 7), copiedAt: Self.baseDate.addingTimeInterval(200)
            )
            try harness.seedHistory([plain, bold])

            for item in [plain, bold] {
                harness.coordinator.transform(try #require(harness.currentItem(item.id)), using: .markdownToRichText)
            }

            #expect(try harness.fullItem(plain.id).html?.contains("<ol>") == true)
            #expect(try harness.fullItem(bold.id).rtfData == bold.rtfData)
        }

        @Test
        @MainActor
        func aFormattedListWhoseBulletsAreDashesKeepsItsFormatting() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let html = "<ul><li><b>one</b></li></ul>"
            let item = ClipboardItem.fixture(
                kind: .richText, text: "- one", html: html, copiedAt: Self.baseDate.addingTimeInterval(100)
            )
            try harness.seedHistory([item])

            harness.coordinator.transform(try #require(harness.currentItem(item.id)), using: .markdownToRichText)

            #expect(try harness.fullItem(item.id).html == html)
            #expect(try Self.revisions(harness, item).isEmpty)
        }

        @Test
        @MainActor
        func convertingMarkdownToRichTextTwiceKeepsWhatTheFirstTimeMade() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem("1. **Install** [guide](https://example.com)")
            try harness.seedHistory([item])

            harness.coordinator.transform(try #require(harness.currentItem(item.id)), using: .markdownToRichText)
            let first = try harness.fullItem(item.id)
            #expect(first.html?.contains("<strong>Install</strong>") == true)
            harness.coordinator.transform(try #require(harness.currentItem(item.id)), using: .markdownToRichText)

            let second = try harness.fullItem(item.id)
            #expect(second.html == first.html && second.rtfData == first.rtfData)
            #expect(try Self.revisions(harness, item).count == 1)
        }

        @Test(arguments: ["htmlAndRTF", "htmlOnly", "rtfOnly"])
        @MainActor
        func richTextBecomesMarkdownAndRevertUndoAndRedoRestoreItsFormatsByteForByte(source: String) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let originalRTF: Data? = try source == "htmlOnly" ? nil : Self.boldRichRTF()
            let originalHTML: String? = source == "rtfOnly" ? nil : Self.boldRichHTML
            let item = ClipboardItem.fixture(
                kind: .richText, text: Self.boldRichText, rtfData: originalRTF, html: originalHTML,
                copiedAt: Self.baseDate.addingTimeInterval(100)
            )
            try harness.seedHistory([item])
            // The transform works from the header the history list holds.
            #expect(harness.currentItem(item.id)?.isContentLoaded == false)

            func expectOriginal(_ step: String) throws {
                let stored = try harness.fullItem(item.id)
                #expect(stored.kind == .richText, "\(step)")
                #expect(stored.text == Self.boldRichText, "\(step)")
                #expect(stored.rtfData == originalRTF, "\(step)")
                #expect(stored.html == originalHTML, "\(step)")
                let formats = try Self.copiedFormats(harness, item)
                #expect(formats.rtf == originalRTF, "\(step)")
                #expect(formats.html == originalHTML, "\(step)")
                #expect(formats.string == Self.boldRichText, "\(step)")
            }
            var markdown = ""
            func expectMarkdown(_ step: String) throws {
                let stored = try harness.fullItem(item.id)
                #expect(stored.kind == .text, "\(step)")
                #expect(stored.text == markdown, "\(step)")
                #expect(!stored.hasFormatting, "\(step)")
                #expect(stored.rtfData == nil && stored.html == nil, "\(step)")
                #expect(stored.byteSize == markdown.utf8.count, "\(step)")
                let formats = try Self.copiedFormats(harness, item)
                #expect(formats.rtf == nil && formats.html == nil, "\(step)")
                #expect(formats.string == markdown, "\(step)")
            }

            try expectOriginal("start")
            harness.coordinator.transform(try #require(harness.currentItem(item.id)), using: .convertToMarkdown)
            markdown = try #require(try harness.fullItem(item.id).text)
            #expect(markdown.contains("**bold**"))
            #expect(markdown.contains("a link"))
            #expect(!markdown.contains("<"))
            try expectMarkdown("transform")
            // The one revision kept is the original, which Revert goes back to.
            #expect(try Self.revisions(harness, item).map(\.sequence) == [0])
            #expect(harness.currentItem(item.id)?.modifiedAt != nil)

            harness.coordinator.revertLastChange(for: try #require(harness.currentItem(item.id)))
            try expectOriginal("revert")
            harness.coordinator.undoHistoryChange()
            try expectMarkdown("undo revert")
            harness.coordinator.redoHistoryChange()
            try expectOriginal("redo revert")
            harness.coordinator.undoHistoryChange()
            harness.coordinator.undoHistoryChange()
            try expectOriginal("undo transform")
            harness.coordinator.redoHistoryChange()
            try expectMarkdown("redo transform")
        }

        @Test
        @MainActor
        func rawHTMLInTheTextWinsOverTheHighlightingHTMLBesideItAndAngleBracketsSurvive() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            // A code editor puts the markup it was copied from in the text, and only colours it in the HTML.
            let markup = ClipboardItem.fixture(
                kind: .richText, text: "<p>Use <b>bold</b> text</p>",
                html: "<span style=\"color:#d00\">&lt;p&gt;Use &lt;b&gt;bold&lt;/b&gt; text&lt;/p&gt;</span>",
                copiedAt: Self.baseDate.addingTimeInterval(100)
            )
            let generic = ClipboardItem.fixture(
                kind: .richText, text: "let values: Array<Int> = []",
                html: "<pre><code>let values: Array&lt;Int&gt; = []</code></pre>",
                copiedAt: Self.baseDate.addingTimeInterval(200)
            )
            try harness.seedHistory([markup, generic])

            harness.coordinator.transform(try #require(harness.currentItem(markup.id)), using: .convertToMarkdown)
            harness.coordinator.transform(try #require(harness.currentItem(generic.id)), using: .convertToMarkdown)

            let converted = try #require(try harness.fullItem(markup.id).text)
            #expect(converted.contains("**bold**"))
            #expect(!converted.contains("<b>") && !converted.contains("<p>") && !converted.contains("color"))
            let angled = try #require(try harness.fullItem(generic.id).text)
            #expect(angled.contains("Array<Int>"))
            for item in [markup, generic] {
                #expect(try harness.fullItem(item.id).kind == .text)
                #expect(try harness.fullItem(item.id).hasFormatting == false)
            }
        }

        @Test
        @MainActor
        func aRichItemWhoseMarkdownEqualsItsTextStillDropsItsFormattingAndAPlainOneChangesNothing() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let words = "Just some words"
            let rtf = try TestSupport.makeRTFData(text: words)
            let html = "<p>Just some words</p>"
            let rich = ClipboardItem.fixture(
                kind: .richText, text: words, rtfData: rtf, html: html, copiedAt: Self.baseDate.addingTimeInterval(100)
            )
            let plain = Self.textItem(words, at: 200)
            try harness.seedHistory([rich, plain])

            harness.coordinator.transform(try #require(harness.currentItem(plain.id)), using: .convertToMarkdown)
            #expect(try Self.revisions(harness, plain).isEmpty)
            #expect(harness.currentItem(plain.id)?.modifiedAt == nil)
            #expect(harness.coordinator.undoGroupSlots.isEmpty)

            harness.coordinator.transform(try #require(harness.currentItem(rich.id)), using: .convertToMarkdown)
            let converted = try harness.fullItem(rich.id)
            #expect(converted.text == words)
            #expect(converted.kind == .text)
            #expect(!converted.hasFormatting && converted.rtfData == nil && converted.html == nil)
            #expect(try Self.revisions(harness, rich).count == 1)

            harness.coordinator.revertLastChange(for: try #require(harness.currentItem(rich.id)))
            let restored = try harness.fullItem(rich.id)
            #expect(restored.kind == .richText)
            #expect(restored.rtfData == rtf)
            #expect(restored.html == html)
        }

        @Test
        @MainActor
        func markdownBecomesRichTextWithItsFormatsAndRevertUndoAndRedoRestoreThePlainItem() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let markdown = "## Heading\n\nSome **bold** words and a [link](https://example.com/page)."
            let item = Self.textItem(markdown)
            try harness.seedHistory([item])
            #expect(harness.currentItem(item.id)?.isContentLoaded == false)

            func expectPlain(_ step: String) throws {
                let stored = try harness.fullItem(item.id)
                #expect(stored.kind == .text, "\(step)")
                #expect(stored.text == markdown, "\(step)")
                #expect(!stored.hasFormatting && stored.rtfData == nil && stored.html == nil, "\(step)")
                #expect(stored.byteSize == markdown.utf8.count, "\(step)")
                #expect(harness.currentItem(item.id)?.kind == .text, "\(step)")
                let formats = try Self.copiedFormats(harness, item)
                #expect(formats.rtf == nil && formats.html == nil, "\(step)")
                #expect(formats.string == markdown, "\(step)")
            }
            try expectPlain("start")

            harness.coordinator.transform(try #require(harness.currentItem(item.id)), using: .markdownToRichText)
            let rich = try harness.fullItem(item.id)
            let richRTF = try #require(rich.rtfData)
            let richHTML = try #require(rich.html)
            let richText = try #require(rich.text)
            // What the converted item is, as meaning rather than as bytes.
            #expect(rich.kind == .richText)
            #expect(rich.hasFormatting)
            #expect(richText.contains("Some bold words and a link."))
            #expect(!richText.contains("**") && !richText.contains("["))
            #expect(richHTML.contains("<h2>Heading</h2>"))
            #expect(richHTML.contains("<strong>bold</strong>"))
            #expect(richHTML.contains("<a href=\"https://example.com/page\">link</a>"))
            let parsed = try #require(NSAttributedString(rtf: richRTF, documentAttributes: nil))
            #expect(parsed.string == richText)
            let boldRange = (parsed.string as NSString).range(of: "bold")
            let boldFont = try #require(parsed.attribute(.font, at: boldRange.location, effectiveRange: nil) as? NSFont)
            #expect(boldFont.fontDescriptor.symbolicTraits.contains(.bold))
            #expect(rich.htmlDigest == ContentDigest.sha256(Data(richHTML.utf8)))
            let expectedByteSize = richRTF.count + richHTML.utf8.count + richText.utf8.count
            #expect(rich.byteSize == expectedByteSize)
            #expect(harness.currentItem(item.id)?.kind == .richText)
            #expect(harness.currentItem(item.id)?.byteSize == expectedByteSize)
            #expect(try Self.revisions(harness, item).map(\.sequence) == [0])
            #expect(harness.currentItem(item.id)?.modifiedAt != nil)

            func expectRich(_ step: String) throws {
                let stored = try harness.fullItem(item.id)
                #expect(stored.kind == .richText, "\(step)")
                #expect(stored.text == richText, "\(step)")
                #expect(stored.rtfData == richRTF, "\(step)")
                #expect(stored.html == richHTML, "\(step)")
                #expect(stored.htmlDigest == rich.htmlDigest, "\(step)")
                #expect(stored.byteSize == expectedByteSize, "\(step)")
                let formats = try Self.copiedFormats(harness, item)
                #expect(formats.rtf == richRTF, "\(step)")
                #expect(formats.html == richHTML, "\(step)")
                #expect(formats.string == richText, "\(step)")
            }
            try expectRich("transform")
            harness.coordinator.revertLastChange(for: try #require(harness.currentItem(item.id)))
            try expectPlain("revert")
            harness.coordinator.undoHistoryChange()
            try expectRich("undo revert")
            harness.coordinator.redoHistoryChange()
            try expectPlain("redo revert")
            harness.coordinator.undoHistoryChange()
            harness.coordinator.undoHistoryChange()
            try expectPlain("undo transform")
            harness.coordinator.redoHistoryChange()
            try expectRich("redo transform")
        }

        @Test
        @MainActor
        func markdownWithNoTextToShowChangesAndRecordsNothing() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let blanks = ["![](x.png)", "![](x.png)\n\n![](y.png)", "  \n  "]
            let items = blanks.enumerated().map { Self.textItem($0.element, at: 100 + TimeInterval($0.offset)) }
            // A text of nothing but whitespace is a real item, though the history never keeps one.
            try harness.seedHistory(items)
            // The same transform changes a Markdown that does have text, so the others are not skipped for another reason.
            let visible = Self.textItem("**shown**", at: 300)
            try harness.seedHistory([visible])

            for (item, blank) in zip(items, blanks) {
                harness.coordinator.transform(try #require(harness.currentItem(item.id)), using: .markdownToRichText)
                #expect(try Self.revisions(harness, item).isEmpty, "\(blank.debugDescription)")
                #expect(harness.currentItem(item.id)?.modifiedAt == nil, "\(blank.debugDescription)")
                #expect(try harness.fullItem(item.id).text == blank, "\(blank.debugDescription)")
                #expect(try harness.fullItem(item.id).kind == .text, "\(blank.debugDescription)")
            }
            #expect(harness.coordinator.undoGroupSlots.isEmpty)

            harness.coordinator.transform(try #require(harness.currentItem(visible.id)), using: .markdownToRichText)
            #expect(try harness.fullItem(visible.id).kind == .richText)
            #expect(try Self.revisions(harness, visible).count == 1)
        }

        @Test
        @MainActor
        func theHTMLMadeFromMarkdownEscapesRawTextAndRejectsScriptLinksAndImages() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let unsafe = [
                "javascript:alert1", "JaVaScRiPt:alert1", "&#106;avascript:alert1", "javascript&colon;alert1",
                "vbscript:msgbox1", "data:text/html;base64,PHNjcmlwdD4"
            ]
            var paragraphs: [String] = []
            for (index, destination) in unsafe.enumerated() {
                paragraphs.append("[linklabel\(index)](\(destination))")
                paragraphs.append("![imagealt\(index)](\(destination))")
            }
            paragraphs += ["[safelink](https://example.com/ok)", "![safeimage](https://example.com/p.png)", "<script>rawscript</script>"]
            let item = Self.textItem(paragraphs.joined(separator: "\n\n"))
            try harness.seedHistory([item])

            harness.coordinator.transform(try #require(harness.currentItem(item.id)), using: .markdownToRichText)

            let stored = try harness.fullItem(item.id)
            let html = try #require(stored.html)
            let text = try #require(stored.text)
            // The safe link and image are there, so the others are missing for being unsafe.
            #expect(Self.attributeValues("href", in: html) == ["https://example.com/ok"])
            #expect(Self.attributeValues("src", in: html) == ["https://example.com/p.png"])
            let lowercased = html.lowercased()
            for scheme in ["avascript", "vbscript", "data:text/html"] {
                #expect(!lowercased.contains(scheme), "\(scheme)")
            }
            #expect(!html.contains("<script"))
            #expect(html.contains("&lt;script&gt;rawscript&lt;/script&gt;"))
            // Their labels and descriptions stay as text.
            for index in unsafe.indices {
                #expect(text.contains("linklabel\(index)") && text.contains("imagealt\(index)"), "\(unsafe[index])")
            }
            let storedRTF = try #require(stored.rtfData)
            let parsed = try #require(NSAttributedString(rtf: storedRTF, documentAttributes: nil))
            var links: [String] = []
            parsed.enumerateAttribute(.link, in: NSRange(location: 0, length: parsed.length)) { value, _, _ in
                if let url = value as? URL {
                    links.append(url.absoluteString)
                } else if let string = value as? String {
                    links.append(string)
                }
            }
            #expect(links == ["https://example.com/ok"])
        }

        // MARK: Images

        @Test
        @MainActor
        func renamingAnImageWhileItsTextIsBeingRecognizedKeepsItsFileEncrypted() async throws {
            defer { ImageDragFiles.removeAll() }
            let gate = DispatchSemaphore(value: 0)
            let harness = try TestSupport.makeTestCoordinator(
                recognizeImageData: { _ in
                    _ = gate.wait(timeout: .now() + 20)
                    return .empty
                },
                bindsMonitorDelegate: true
            )
            defer { harness.cleanup() }
            let png = try TestSupport.makePNGData(pixelWidth: 12, pixelHeight: 12, color: .systemPurple)
            harness.pasteboard.clearContents()
            harness.pasteboard.setData(png, forType: .png)
            await harness.clipboardMonitor.pollAndWaitForDelivery()

            let image = try #require(harness.model.items.first)
            #expect(harness.clipboardMonitor.isImageRecognitionPending(for: image.id))
            let encURL = harness.supportDirectory.appendingPathComponent("Images/\(image.id.uuidString).enc")
            #expect(FileManager.default.fileExists(atPath: encURL.path))

            harness.coordinator.rename(image, title: "Screenshot name")

            #expect(harness.currentItem(image.id)?.title == "Screenshot name")
            #expect(FileManager.default.fileExists(atPath: encURL.path))
            let entries = try FileManager.default.contentsOfDirectory(
                atPath: harness.supportDirectory.appendingPathComponent("Images").path
            )
            #expect(entries == ["\(image.id.uuidString).enc"])
            #expect(try Data(contentsOf: encURL).starts(with: ImageAssetStore.encryptedMagic))

            gate.signal()
            _ = await TestSupport.waitUntil { !harness.clipboardMonitor.isImageRecognitionPending(for: image.id) }
        }

        /// Captures an image whose text is still being recognized. Recognition
        /// finishes with `content` once `gate` is signalled.
        @MainActor
        private static func captureImageWithPendingRecognition(
            returning content: RecognizedImageContent,
            gate: DispatchSemaphore,
            configure: ((inout AppPreferences) -> Void)? = nil
        ) async throws -> (harness: TestCoordinatorHarness, image: ClipboardItem) {
            let harness = try TestSupport.makeTestCoordinator(
                recognizeImageData: { _ in
                    _ = gate.wait(timeout: .now() + 20)
                    return content
                },
                bindsMonitorDelegate: true,
                configureInitialPreferences: configure
            )
            let png = try TestSupport.makePNGData(pixelWidth: 12, pixelHeight: 12, color: .systemIndigo)
            harness.pasteboard.clearContents()
            harness.pasteboard.setData(png, forType: .png)
            await harness.clipboardMonitor.pollAndWaitForDelivery()
            let image = try #require(harness.model.items.first)
            #expect(harness.clipboardMonitor.isImageRecognitionPending(for: image.id))
            return (harness, image)
        }

        @Test
        @MainActor
        func textAndQRCodeRecognizedAfterARenameSurviveUndoAndRedo() async throws {
            defer { ImageDragFiles.removeAll() }
            let gate = DispatchSemaphore(value: 0)
            let content = RecognizedImageContent(text: "Words read from the picture", qrCodeText: "https://qr.example.com/code")
            let (harness, image) = try await Self.captureImageWithPendingRecognition(returning: content, gate: gate)
            defer { harness.cleanup() }

            harness.coordinator.rename(image, title: "Renamed picture")
            #expect(harness.coordinator.sessionUndoEntriesByToken.count == 1)
            gate.signal()
            let recognized = await TestSupport.waitUntil { !harness.clipboardMonitor.isImageRecognitionPending(for: image.id) }
            #expect(recognized)

            func expectRecognized(_ step: String, title: String?) throws {
                let current = try #require(harness.currentItem(image.id))
                #expect(current.title == title, "\(step)")
                let loaded = try harness.historyStore.loadingContent(of: current, scope: .full)
                #expect(loaded.text == content.text, "\(step)")
                #expect(loaded.qrCodeText == content.qrCodeText, "\(step)")
            }
            try expectRecognized("recognized", title: "Renamed picture")
            harness.coordinator.undoHistoryChange()
            try expectRecognized("undo", title: nil)
            harness.coordinator.redoHistoryChange()
            try expectRecognized("redo", title: "Renamed picture")
        }

        @Test
        @MainActor
        func textRecognizedInAPictureThatReadsAsASecretDropsItsUndoSteps() async throws {
            defer { ImageDragFiles.removeAll() }
            let gate = DispatchSemaphore(value: 0)
            let secret = ["sk", "-proj-", "OCR_PURGE_", "0123456789abcdef"].joined()
            let content = RecognizedImageContent(text: "token \(secret)", qrCodeText: nil)
            let (harness, image) = try await Self.captureImageWithPendingRecognition(
                returning: content,
                gate: gate,
                configure: { $0.sensitiveContentLifetime = 3_600 }
            )
            defer { harness.cleanup() }

            harness.coordinator.rename(image, title: "Renamed picture")
            #expect(harness.coordinator.sessionUndoEntriesByToken.count == 1)
            #expect(harness.currentItem(image.id)?.expiresAt == nil)
            gate.signal()
            let recognized = await TestSupport.waitUntil { !harness.clipboardMonitor.isImageRecognitionPending(for: image.id) }
            #expect(recognized)

            let current = try #require(harness.currentItem(image.id))
            #expect(current.expiresAt != nil, "recognition gave the picture an expiry")
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)

            // Undoing the rename would have given the picture back its lack of an expiry.
            harness.coordinator.undoHistoryChange()
            #expect(harness.currentItem(image.id)?.title == "Renamed picture")
            #expect(harness.currentItem(image.id)?.expiresAt != nil)
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func aLinkPreviewThatReadsAsASecretAndGivesTheItemAnExpiryDropsItsUndoSteps() async throws {
            final class PreviewURLProtocol: URLProtocol {
                nonisolated(unsafe) static var pageHTML = ""
                override class func canInit(with request: URLRequest) -> Bool { true }
                override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
                override func startLoading() {
                    guard let url = request.url else {
                        client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                        return
                    }
                    let isPage = url.path == "/page"
                    let response = HTTPURLResponse(
                        url: url,
                        statusCode: isPage ? 200 : 404,
                        httpVersion: "HTTP/1.1",
                        headerFields: ["Content-Type": "text/html"]
                    )!
                    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                    if isPage {
                        client?.urlProtocol(self, didLoad: Data(Self.pageHTML.utf8))
                    }
                    client?.urlProtocolDidFinishLoading(self)
                }
                override func stopLoading() {}
            }

            let secret = ["sk", "-proj-", "LINK_PURGE_", "0123456789abcdef"].joined()
            PreviewURLProtocol.pageHTML = """
                <html><head><title>A page</title>
                <meta property="og:description" content="Your key is \(secret)">
                </head><body></body></html>
                """
            let harness = try TestSupport.makeTestCoordinator(configureInitialPreferences: {
                $0.sensitiveContentLifetime = 3_600
            })
            defer { harness.cleanup() }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [PreviewURLProtocol.self]
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            harness.coordinator.linkPreviewFetcher = LinkPreviewFetcher(session: session)

            let link = ClipboardItem.fixture(kind: .link, text: "https://example.com/page", copiedAt: Date())
            try harness.seedHistory([link])
            harness.coordinator.rename(try #require(harness.currentItem(link.id)), title: "Named link")
            #expect(harness.coordinator.sessionUndoEntriesByToken.count == 1)
            #expect(harness.currentItem(link.id)?.expiresAt == nil)

            harness.coordinator.updateLink(try #require(harness.currentItem(link.id)))
            let task = try #require(harness.coordinator.linkPreviewTasksByItemID[link.id])
            await task.value
            harness.coordinator.flushPendingLinkPreviewModelUpdatesForTesting()

            let current = try #require(harness.currentItem(link.id))
            #expect(current.linkPreviewDetails?.description?.contains(secret) == true)
            #expect(current.expiresAt != nil, "the preview gave the link an expiry")
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
            harness.coordinator.undoHistoryChange()
            #expect(harness.currentItem(link.id)?.title == "Named link")
            #expect(harness.currentItem(link.id)?.expiresAt != nil)
        }

        // MARK: Reverting items too large to keep

        @Test
        @MainActor
        func revertingAnItemWhoseBodyIsTooLargeToKeepSucceedsWithoutAnUndoStepAndDropsOlderOnes() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem("small original")
            try harness.seedHistory([item])
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "small edited")
            #expect(harness.coordinator.sessionUndoEntriesByToken.count == 1)

            // A body over the size a revision can hold is changed without being recorded.
            let huge = String(repeating: "a", count: RevisionBlobCodec.defaultMaxOutputBytes + 1)
            _ = try harness.historyStore.applyTrackedMutation(
                to: item.id, action: .edit, transformRawValue: nil, limit: .unlimited, modifiedAt: Date()
            ) { $0.text = huge }
            harness.coordinator.loadHistory()
            #expect(try Self.revisions(harness, item).map(\.sequence) == [1, 0])
            harness.model.lastError = nil

            // The revert is asked for first, as it would be on confirming the alert.
            let oversized = try #require(harness.currentItem(item.id))
            #expect(harness.coordinator.changeCannotBeRecorded(.revert(toSequence: 0), for: oversized))
            harness.coordinator.applyTrackedChange(.revert(toSequence: 0), to: oversized, confirmed: true)

            #expect(harness.model.lastError == nil)
            #expect(try harness.fullItem(item.id).text == "small original")
            #expect(try Self.revisions(harness, item).isEmpty)
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)

            // Neither the revert nor the step before it can be undone, so undo changes nothing.
            harness.coordinator.undoHistoryChange()
            #expect(try harness.fullItem(item.id).text == "small original")
        }

        // MARK: Changes that cannot be recorded

        @MainActor
        private static func seedOversizedItem(_ harness: TestCoordinatorHarness) throws -> ClipboardItem {
            let item = textItem("small original")
            try harness.seedHistory([item])
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "small edited")
            let huge = String(repeating: "a", count: RevisionBlobCodec.defaultMaxOutputBytes + 1)
            _ = try harness.historyStore.applyTrackedMutation(
                to: item.id, action: .edit, transformRawValue: nil, limit: .unlimited, modifiedAt: Date()
            ) { $0.text = huge }
            harness.coordinator.loadHistory()
            return try #require(harness.currentItem(item.id))
        }

        @Test
        @MainActor
        func aChangeThatCannotBeRecordedIsRecognizedBeforeItIsMade() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let small = Self.textItem("small body")
            try harness.seedHistory([small])
            let oversized = try Self.seedOversizedItem(harness)
            let smallItem = try #require(harness.currentItem(small.id))

            let changes: [AppCoordinator.TrackedChange] = [
                .rename("Named"), .edit("replacement"), .transform(.upperCase), .revert(toSequence: 0)
            ]
            for change in changes {
                #expect(harness.coordinator.changeCannotBeRecorded(change, for: oversized), "\(change)")
                #expect(!harness.coordinator.changeCannotBeRecorded(change, for: smallItem), "\(change)")
            }

            // The text an edit brings does not matter, only the body it replaces, and a blank edit never changes a revision.
            let hugeText = String(repeating: "b", count: RevisionBlobCodec.defaultMaxOutputBytes + 1)
            #expect(!harness.coordinator.changeCannotBeRecorded(.edit(hugeText), for: smallItem))
            #expect(!harness.coordinator.changeCannotBeRecorded(.edit("  \n"), for: oversized))
        }

        @Test
        @MainActor
        func theUnrecordableChangeAlertOffersContinueAndCancel() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            let alert = harness.coordinator.makeUnrecordableChangeAlert()

            #expect(alert.messageText == L10n.string("This change cannot be undone."))
            #expect(alert.informativeText == L10n.string(
                "This item is too large to keep a saved version of it. If you continue, the change is made anyway, and neither it nor the changes before it can be undone."
            ))
            #expect(alert.buttons.map(\.title) == [L10n.string("Continue"), L10n.string("Cancel")])
        }

        @Test
        @MainActor
        func decliningAnUnrecordableChangeLeavesTheItemAndItsUndoStepsAlone() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let oversized = try Self.seedOversizedItem(harness)
            let entriesBefore = harness.coordinator.sessionUndoEntriesByToken.count
            let revisionsBefore = try harness.historyStore.fetchRevisions(for: oversized.id).map(\.sequence)

            let changes: [AppCoordinator.TrackedChange] = [
                .rename("Named"), .edit("replacement"), .transform(.upperCase), .revert(toSequence: 0)
            ]
            for change in changes {
                harness.coordinator.applyTrackedChange(change, to: oversized, confirmed: false)
            }

            let current = try #require(harness.currentItem(oversized.id))
            #expect(current.title == nil)
            #expect(try harness.fullItem(oversized.id).text?.utf8.count == RevisionBlobCodec.defaultMaxOutputBytes + 1)
            #expect(try harness.historyStore.fetchRevisions(for: oversized.id).map(\.sequence) == revisionsBefore)
            #expect(harness.coordinator.sessionUndoEntriesByToken.count == entriesBefore)
        }

        @Test
        @MainActor
        func confirmingAnUnrecordableChangeMakesItWithoutAnUndoStepAndDropsOlderOnes() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let oversized = try Self.seedOversizedItem(harness)
            #expect(harness.coordinator.sessionUndoEntriesByToken.count == 1)
            let revisionsBefore = try harness.historyStore.fetchRevisions(for: oversized.id).map(\.sequence)

            harness.coordinator.applyTrackedChange(.rename("Named"), to: oversized, confirmed: true)

            #expect(harness.model.lastError == nil)
            #expect(harness.currentItem(oversized.id)?.title == "Named")
            #expect(try harness.historyStore.fetchRevisions(for: oversized.id).map(\.sequence) == revisionsBefore)
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
            harness.coordinator.undoHistoryChange()
            #expect(harness.currentItem(oversized.id)?.title == "Named")
        }

        @Test
        @MainActor
        func aTransformThatGrowsABodyPastTheLimitIsRecordedUndoesExactlyAndCannotBeRedone() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            // Base64 makes a body a third longer, which takes this one past the limit.
            let original = TestSupport.quicklyScannedText(utf8Count: 13 * 1024 * 1024)
            let item = Self.textItem(original)
            try harness.seedHistory([item])
            #expect(!harness.coordinator.changeCannotBeRecorded(.transform(.base64Encode), for: item))

            harness.coordinator.transform(try #require(harness.currentItem(item.id)), using: .base64Encode)

            #expect(harness.model.lastError == nil)
            #expect(try harness.fullItem(item.id).text?.utf8.count ?? 0 > RevisionBlobCodec.defaultMaxOutputBytes)
            #expect(try Self.revisions(harness, item).map(\.sequence) == [0])
            #expect(harness.coordinator.sessionUndoEntriesByToken.count == 1)

            harness.coordinator.undoHistoryChange()

            #expect(try harness.fullItem(item.id).text == original)
            #expect(try Self.revisions(harness, item).isEmpty)
            #expect(!harness.coordinator.historyUndoManager.canRedo)
            #expect(harness.coordinator.redoGroupSlots.isEmpty)
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
        }

        @Test
        @MainActor
        func undoDoesNothingToAnItemThatChangedSinceTheStepAndDropsItsSteps() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem("merge original")
            try harness.seedHistory([item])
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "merge edited")
            #expect(harness.coordinator.sessionUndoEntriesByToken.count == 1)

            // A merge the coordinator has not delivered yet changes the item behind the step's back.
            _ = try harness.historyStore.applyTrackedMutation(
                to: item.id, action: .copyAndMerge, transformRawValue: nil, limit: .unlimited, modifiedAt: Date()
            ) { $0.text = "merge edited and merged" }
            harness.coordinator.loadHistory()

            harness.coordinator.undoHistoryChange()

            #expect(try harness.fullItem(item.id).text == "merge edited and merged")
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
            #expect(try Self.revisions(harness, item).map(\.sequence) == [1, 0])
        }

        @Test
        @MainActor
        func revisionCodecErrorsHaveLocalizedMessages() throws {
            #expect(
                PersistenceErrorLocalization.message(for: RevisionBlobCodecError.outputLimitExceeded)
                    == L10n.string("This item is too large to keep a saved version of it.")
            )
            let unverifiable = PersistenceErrorLocalization.message(for: HistoryStoreError.authenticationFailed)
            for error in [RevisionBlobCodecError.corruptedData, .lengthMismatch, .checksumMismatch] {
                #expect(PersistenceErrorLocalization.message(for: error) == unverifiable, "\(error)")
            }
            #expect(unverifiable != PersistenceErrorLocalization.message(for: RevisionBlobCodecError.outputLimitExceeded))
        }

        // MARK: Clearing change history

        @Test
        @MainActor
        func clearingChangeHistoryIsUndoableAndRedoable() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = Self.textItem("clearable")
            try harness.seedHistory([item])
            harness.coordinator.editContent(item, text: "clearable one")
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "clearable two")
            #expect(try Self.revisions(harness, item).count == 2)

            harness.coordinator.clearChangeHistory(for: try #require(harness.currentItem(item.id)))
            #expect(try Self.revisions(harness, item).isEmpty)
            #expect(harness.currentItem(item.id)?.modifiedAt == nil)
            #expect(harness.currentItem(item.id)?.revisionCount == nil)
            #expect(try harness.fullItem(item.id).text == "clearable two")

            harness.coordinator.undoHistoryChange()
            #expect(try Self.revisions(harness, item).map(\.sequence) == [1, 0])
            #expect(harness.currentItem(item.id)?.modifiedAt != nil)
            #expect(try harness.fullItem(item.id).text == "clearable two")

            harness.coordinator.redoHistoryChange()
            #expect(try Self.revisions(harness, item).isEmpty)
            #expect(harness.currentItem(item.id)?.modifiedAt == nil)
        }

        @Test
        @MainActor
        func clearingSensitiveChangeHistoryNeedsConfirmationAndDropsUndoSteps() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let secret = ["sk", "-proj-", "COORD_CLEAR_", "0123456789abcdef"].joined()
            let item = ClipboardItem.fixture(kind: .text, text: secret, copiedAt: Self.baseDate, sensitivity: .sensitive)
            try harness.seedHistory([item])
            harness.coordinator.editContent(item, text: "redacted")
            let edited = try #require(harness.currentItem(item.id))
            #expect(edited.holdsSensitiveRevisionContent)
            #expect(harness.coordinator.itemIDsHoldingSensitiveUndoState() == [item.id])

            let alert = harness.coordinator.makeClearSensitiveRevisionsAlert()
            #expect(alert.buttons.count == 2)

            harness.coordinator.applyClearChangeHistory(for: edited, isSensitiveClear: true, confirmed: false)
            #expect(try Self.revisions(harness, item).count == 1)
            #expect(!harness.coordinator.sessionUndoEntriesByToken.isEmpty)

            harness.coordinator.applyClearChangeHistory(for: edited, isSensitiveClear: true, confirmed: true)
            #expect(try Self.revisions(harness, item).isEmpty)
            #expect(harness.currentItem(item.id)?.revisionCount == nil)
            #expect(harness.currentItem(item.id)?.hasSensitiveRevisions == nil)
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
            #expect(harness.coordinator.itemIDsHoldingSensitiveUndoState().isEmpty)

            harness.coordinator.undoHistoryChange()
            #expect(try harness.fullItem(item.id).text == "redacted")
            #expect(try Self.revisions(harness, item).isEmpty)
        }

        // MARK: Undo chains

        @Test
        @MainActor
        func permanentlyDeletingAnEditedItemDoesNotCostAKeyPress() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let first = Self.textItem("first item", at: 100)
            let second = Self.textItem("second item", at: 200)
            try harness.seedHistory([first, second])
            harness.coordinator.editContent(first, text: "first item edited")
            harness.coordinator.editContent(second, text: "second item edited")
            harness.coordinator.delete(try #require(harness.currentItem(second.id)))

            // Delete the second item for good: it is trashed long ago, and the Trash period passes.
            try harness.historyStore.moveToTrash(ids: [second.id], at: Date().addingTimeInterval(-10 * 86_400))
            harness.coordinator.setTrashRetentionDays(harness.model.preferences.trashRetentionDays == 5 ? 6 : 5)
            #expect(try harness.trashedIDs().isEmpty)

            harness.coordinator.undoHistoryChange()

            #expect(try harness.fullItem(first.id).text == "first item")
            #expect(harness.currentItem(first.id)?.modifiedAt == nil)
            #expect(harness.currentItem(second.id) == nil)
        }

        @Test
        @MainActor
        func undoStillWorksWhenTheHistoryIsOffAndNoRevisionIsKept() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.forkPreferences.revisionHistoryLimit = RevisionHistoryLimit.off.rawValue
            let item = Self.textItem("untracked")
            try harness.seedHistory([item])

            harness.coordinator.editContent(item, text: "untracked edited")
            #expect(try Self.revisions(harness, item).isEmpty)
            #expect(harness.currentItem(item.id)?.modifiedAt != nil)
            #expect(try harness.fullItem(item.id).text == "untracked edited")

            harness.coordinator.undoHistoryChange()
            #expect(try harness.fullItem(item.id).text == "untracked")
            #expect(try Self.revisions(harness, item).isEmpty)
            harness.coordinator.redoHistoryChange()
            #expect(try harness.fullItem(item.id).text == "untracked edited")
        }
    }
}

extension SharedProcessStateTests {
    @Suite(.serialized)
    struct ItemRevisionSecretTests {
        private typealias SQL = SQLiteHistoryStoreAndArchiveTests.RevisionStoreTests
        private static let baseDate = TestSupport.referenceDate
        private static let secret = "private words one"

        private static func expiry() -> Date {
            Date().addingTimeInterval(86_400)
        }

        @MainActor
        private static func dbURL(_ harness: TestCoordinatorHarness) -> URL {
            TestSupport.historyDatabaseURL(in: harness.supportDirectory)
        }

        @MainActor
        private static func current(_ harness: TestCoordinatorHarness, _ id: UUID) throws -> ClipboardItem {
            try #require(harness.currentItem(id))
        }

        @MainActor
        private static func text(_ harness: TestCoordinatorHarness, _ id: UUID) throws -> String? {
            try harness.historyStore.loadingContent(of: try current(harness, id), scope: .body).text
        }

        /// A sensitive item that expires, as a concealed copy is saved.
        @MainActor
        private static func seedConfidential(_ harness: TestCoordinatorHarness, text: String = secret, at offset: TimeInterval = 100) throws -> ClipboardItem {
            var item = ClipboardItem.fixture(kind: .text, text: text, copiedAt: baseDate.addingTimeInterval(offset), sensitivity: .sensitive)
            item.expiresAt = expiry()
            try harness.seedHistory([item])
            return item
        }

        @MainActor
        private static func edit(_ harness: TestCoordinatorHarness, _ id: UUID, _ text: String) throws {
            harness.coordinator.editContent(try current(harness, id), text: text)
        }

        @MainActor
        private static func setSensitive(_ harness: TestCoordinatorHarness, _ id: UUID, _ value: Bool) throws {
            harness.coordinator.setSensitive(value, for: try current(harness, id))
        }

        // MARK: Marking sensitive

        @Test
        @MainActor
        func markingSensitiveEncryptsRevisionsAndUndoStepsAndLeavesNoPlaintext() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let first = "ZPCANARY_ONE_0123456789abcdef"
            let second = "ZPCANARY_TWO_fedcba9876543210"
            let item = ClipboardItem.fixture(kind: .text, text: first, copiedAt: Self.baseDate)
            try harness.seedHistory([item])

            try Self.edit(harness, item.id, second)
            harness.coordinator.revertToOriginal(try Self.current(harness, item.id))
            try Self.setSensitive(harness, item.id, true)
            #expect(harness.coordinator.itemIDsHoldingSensitiveUndoState() == [item.id])

            harness.coordinator.undoHistoryChange()
            #expect(try Self.text(harness, item.id) == second)
            let db = Self.dbURL(harness)
            #expect(try SQL.count(at: db, "clip_revisions") > 0)
            #expect(try SQL.count(at: db, "clip_revisions", where: "isEncrypted = 0 OR isSensitive = 0") == 0)
            #expect(try SQL.count(at: db, "clip_revision_blobs", where: "hash NOT LIKE 'e:%'") == 0)

            harness.historyStore.flushPendingFreePageRelease()
            try TestSupport.expectNoPlaintext([first, second], inDatabaseAt: harness.supportDirectory)
        }

        @Test
        @MainActor
        func markingSensitiveScrubsPlainRevisionsFromTheDatabaseFiles() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let first = "ZPCANARY_THREE_0123456789abcd"
            let item = ClipboardItem.fixture(kind: .text, text: first, copiedAt: Self.baseDate)
            try harness.seedHistory([item])
            try Self.edit(harness, item.id, "changed away")

            try Self.setSensitive(harness, item.id, true)
            harness.historyStore.flushPendingFreePageRelease()

            #expect(try SQL.count(at: Self.dbURL(harness), "clip_revisions", where: "isEncrypted = 1") == 1)
            try TestSupport.expectNoPlaintext([first], inDatabaseAt: harness.supportDirectory)
        }

        // MARK: Marking not sensitive

        @Test(arguments: ["unmodified", "rename", "roundTrip"])
        @MainActor
        func markingNotSensitiveKeepsTheExpiryWhileTheSecretIsStillThere(scenario: String) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = try Self.seedConfidential(harness)
            switch scenario {
            case "rename":
                harness.coordinator.rename(try Self.current(harness, item.id), title: "A name")
            case "roundTrip":
                try Self.edit(harness, item.id, "x")
                try Self.edit(harness, item.id, Self.secret)
            default:
                break
            }
            #expect(try Self.current(harness, item.id).expiresAt != nil)

            try Self.setSensitive(harness, item.id, false)

            #expect(try Self.current(harness, item.id).expiresAt != nil, "\(scenario)")
            #expect(try Self.current(harness, item.id).sensitivity == .notSensitive)
        }

        @Test(arguments: ["redacted", "redactedAndRenamed"])
        @MainActor
        func markingNotSensitiveClearsTheExpiryOnceTheSecretWasReplaced(scenario: String) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = try Self.seedConfidential(harness)
            try Self.edit(harness, item.id, "REDACTED")
            if scenario == "redactedAndRenamed" {
                harness.coordinator.rename(try Self.current(harness, item.id), title: "A name")
            }
            #expect(try Self.current(harness, item.id).expiresAt != nil)

            try Self.setSensitive(harness, item.id, false)

            #expect(try Self.current(harness, item.id).expiresAt == nil, "\(scenario)")
        }

        @Test(arguments: [RevisionHistoryLimit.revisions(10), .off])
        @MainActor
        func redactingUndoingAndRedactingAgainKeepsTheExpiryRulesStraight(limit: RevisionHistoryLimit) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.forkPreferences.revisionHistoryLimit = limit.rawValue
            let item = try Self.seedConfidential(harness)

            try Self.edit(harness, item.id, "REDACTED")
            try Self.setSensitive(harness, item.id, false)
            #expect(try Self.current(harness, item.id).expiresAt == nil)

            harness.coordinator.undoHistoryChange()
            #expect(try Self.text(harness, item.id) == Self.secret)
            #expect(try Self.current(harness, item.id).sensitivity == .sensitive)
            #expect(try Self.current(harness, item.id).expiresAt != nil)

            try Self.edit(harness, item.id, "SAFE")
            try Self.setSensitive(harness, item.id, false)
            #expect(try Self.text(harness, item.id) == "SAFE")
            #expect(try Self.current(harness, item.id).expiresAt == nil)
            #expect(try Self.current(harness, item.id).sensitivity == .notSensitive)
        }

        @Test
        @MainActor
        func revertingLastChangeAndRevertingToTheOriginalDifferOnMultiEditItems() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = ClipboardItem.fixture(kind: .text, text: "version A", copiedAt: Self.baseDate)
            try harness.seedHistory([item])
            try Self.edit(harness, item.id, "version B")
            try Self.edit(harness, item.id, "version C")

            harness.coordinator.revertLastChange(for: try Self.current(harness, item.id))
            #expect(try Self.text(harness, item.id) == "version B")
            harness.coordinator.revertToOriginal(try Self.current(harness, item.id))
            #expect(try Self.text(harness, item.id) == "version A")
            #expect(try Self.current(harness, item.id).revisionCount == nil)
        }

        // MARK: Format conversions

        /// Built at runtime, as the pre-commit hook blocks secrets written out in full.
        private static let password = ["Xk9", "#mP2", "$vL5", "@qR7"].joined()
        private static let urlPassword = ["Tq4", "xM7", "rLw", "9Zc"].joined()

        /// A secret that a change of format takes out of what the detectors read.
        enum ConversionScenario: String, CaseIterable, CustomTestStringConvertible {
            /// A password in a code font becomes backticked text, which the detector skips.
            case codeFontHTML
            case codeFontRTF
            /// A Markdown link with a credential in its address becomes its label, and a link the HTML and RTF keep.
            case markdownHTTPSCredentialLink
            /// The same with a scheme the converters drop, so nothing of the address is left in the HTML and RTF.
            case markdownFTPCredentialLink

            var testDescription: String { rawValue }

            var transform: ClipboardTextTransform {
                switch self {
                case .codeFontHTML, .codeFontRTF: .convertToMarkdown
                case .markdownHTTPSCredentialLink, .markdownFTPCredentialLink: .markdownToRichText
                }
            }

            /// Whether what the converted item holds is no longer found to be a secret at rest. The HTML that
            /// keeps an https address still is.
            var losesEncryption: Bool { self != .markdownHTTPSCredentialLink }
        }

        private static func canary(for scenario: ConversionScenario) -> String {
            switch scenario {
            case .codeFontHTML, .codeFontRTF: password
            case .markdownHTTPSCredentialLink, .markdownFTPCredentialLink: urlPassword
            }
        }

        private static func conversionItem(
            _ scenario: ConversionScenario,
            sensitivity: ItemSensitivity? = nil,
            expiresAt: Date?
        ) throws -> ClipboardItem {
            var item: ClipboardItem
            switch scenario {
            case .codeFontHTML:
                item = .fixture(kind: .richText, text: password, html: "<p><code>\(password)</code></p>", sensitivity: sensitivity)
            case .codeFontRTF:
                let code = NSAttributedString(
                    string: password,
                    attributes: [.font: NSFont(name: "Menlo", size: 13) ?? .monospacedSystemFont(ofSize: 13, weight: .regular)]
                )
                let rtf = try code.data(
                    from: NSRange(location: 0, length: code.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
                )
                item = .fixture(kind: .richText, text: password, rtfData: rtf, sensitivity: sensitivity)
            case .markdownHTTPSCredentialLink:
                item = .fixture(kind: .text, text: "[open the portal](https://deploy:\(urlPassword)@host.example.com/login)", sensitivity: sensitivity)
            case .markdownFTPCredentialLink:
                item = .fixture(kind: .text, text: "[open the portal](ftp://deploy:\(urlPassword)@host.example.com/login)", sensitivity: sensitivity)
            }
            item.expiresAt = expiresAt
            return item
        }

        @Test
        @MainActor
        func aSecretTheConversionHidesFromTheDetectorProtectsTheItemEvenWhenAnotherIsStillFound() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let word = ["hunt", "er22", "xq"].joined()
            let key = ["sk", "-proj-", "abc-", String(repeating: "h7J3pQ5w", count: 4)].joined()
            let item = ClipboardItem.fixture(
                kind: .richText, text: "password: \(word)\nkey \(key)",
                html: "<p><b>password:</b> \(word)</p><p>key \(key)</p>"
            )
            #expect(SensitiveContentDetector.secrets(in: item.text ?? "", detectsPasswordLikeText: true).count == 2)
            try harness.seedHistory([item])

            harness.coordinator.transform(try Self.current(harness, item.id), using: .convertToMarkdown)

            let converted = try harness.fullItem(item.id)
            let shown = SensitiveContent.maskedText(converted.text ?? "", for: converted, detectsAutomatically: true)
            #expect(converted.text?.contains(word) == true)
            #expect(!shown.contains(word))
            #expect(!shown.contains(key))
        }

        @Test
        @MainActor
        func aSecretTheConversionRemovesWithItsMarkupDoesNotHideTheText() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let url = "https://deploy:\(Self.urlPassword)@host.example.com/a.css"
            let item = ClipboardItem.fixture(
                kind: .richText, text: "Release notes", html: "<style>@import '\(url)';</style><p>Release <b>notes</b></p>"
            )
            #expect(SensitiveContent.shouldEncryptAtRest(item))
            #expect(!SensitiveContent.isMasked(item, detectsAutomatically: true))
            try harness.seedHistory([item])

            harness.coordinator.transform(try Self.current(harness, item.id), using: .convertToMarkdown)

            let converted = try harness.fullItem(item.id)
            #expect(converted.text == "Release **notes**")
            #expect(converted.sensitivity == nil)
            #expect(converted.expiresAt == nil)
        }

        @Test
        @MainActor
        func aSecretShapedLikeAnEmailAddressStaysProtectedWhenItsFormattingGoes() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let secret = ["Build9", "sample.test"].joined(separator: "@")
            let expiry = Self.expiry()
            var item = ClipboardItem.fixture(kind: .richText, text: secret, html: "<p>\(secret)</p>")
            item.expiresAt = expiry
            #expect(SensitiveContent.shouldEncryptAtRest(item))
            try harness.seedHistory([item])

            harness.coordinator.transform(try Self.current(harness, item.id), using: .convertToMarkdown)

            let converted = try harness.fullItem(item.id)
            #expect(converted.kind == .email && converted.text == secret)
            #expect(SensitiveContent.shouldEncryptAtRest(converted))
            #expect(SensitiveContent.isMasked(converted, detectsAutomatically: true))
            #expect(abs((converted.expiresAt ?? .distantPast).timeIntervalSince(expiry)) < 0.001)
        }

        /// A text, a transform of it, and the parts of its secret that the result shows if it is not hidden.
        struct ExposureCase: Sendable, CustomTestStringConvertible {
            let name: String
            let text: String
            var html: String?
            let transform: ClipboardTextTransform
            let exposed: [String]

            var testDescription: String { name }

            static let secret = ["hunt", "er22", "xq"].joined()

            static let all: [ExposureCase] = {
                let github = ["gh", "p_", String(repeating: "aB3dE6gH9", count: 4)].joined()
                let card = ["4111", "1111", "1111", "1111"].joined(separator: " ")
                let marks = ["BEGIN", "END"].map { ["-----\($0) PRIV", "ATE KEY-----"].joined() }
                let keyLines = (1...4).map { "\($0)h7J3pQ5wK9mN2rT6vX8zB4" }
                let notes = (1...6).map { "note \($0)" }.joined(separator: "\n")
                return [
                    // Something else that reads as a secret is not the one that was there.
                    ExposureCase(
                        name: "a card number in the hex", text: "4111111111111111\npassword: \(secret)", transform: .hexEncode,
                        exposed: [Data(secret.utf8).map { String(format: "%02x", $0) }.joined()]
                    ),
                    ExposureCase(
                        name: "a date that becomes a card number",
                        text: "Card 4111.1111.1111.1111 pay\npassword: \(secret)", transform: .slugify, exposed: [secret]
                    ),
                    ExposureCase(
                        name: "a key turned upside down", text: "\(notes)\n\(([marks[0]] + keyLines + [marks[1]]).joined(separator: "\n"))",
                        transform: .reverseLines, exposed: keyLines
                    ),
                    // Of two copies, one is still found.
                    ExposureCase(
                        name: "a token found once of twice", text: "token: \(github)\nexport \(github) end", transform: .upperCase,
                        exposed: [github.uppercased()]
                    ),
                    ExposureCase(
                        name: "the found copy is the one removed", text: "\(secret)\npassword:\n\(secret)",
                        transform: .removeDuplicateLines, exposed: [secret]
                    ),
                    ExposureCase(
                        name: "a link password of letters only", text: "Docs",
                        html: "<a href=\"https://a.example.com/r?password=\(["correct", "horse"].joined())\">Docs</a>",
                        transform: .convertToMarkdown, exposed: [["correct", "horse"].joined()]
                    ),
                    // Only a part of the secret, or its parts on lines of their own.
                    ExposureCase(name: "a card in four numbers", text: "card \(card)", transform: .extractNumbers, exposed: [
                        "4111\n1111"
                    ]),
                    ExposureCase(
                        name: "the end of a URL password", text: "https://deploy:pa$\(secret)@host.example.com/x",
                        transform: .extractEmails, exposed: [secret]
                    ),
                    ExposureCase(
                        name: "the start of a URL password", text: "https://deploy:\(secret)\"x9@host.example.com/x",
                        transform: .extractURLs, exposed: [secret]
                    )
                ] + [ClipboardTextTransform.upperCase, .base64Encode, .reverseText].map { transform in
                    // The text shows it, and only the HTML says that it is one.
                    ExposureCase(
                        name: "a code only its link gives away, \(transform)", text: "Code \(secret)",
                        html: "<a href=\"https://app.example.com/reset?token=\(secret)\">Code \(secret)</a>",
                        transform: transform, exposed: []
                    )
                }
            }()
        }

        @Test(arguments: ExposureCase.all)
        @MainActor
        func aTransformThatShowsMoreOfASecretHidesTheItem(exposure: ExposureCase) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let expiry = Self.expiry()
            var item = ClipboardItem.fixture(kind: exposure.html == nil ? .text : .richText, text: exposure.text, html: exposure.html)
            item.expiresAt = expiry
            #expect(SensitiveContent.shouldEncryptAtRest(item))
            try harness.seedHistory([item])

            harness.coordinator.transform(try Self.current(harness, item.id), using: exposure.transform)

            let converted = try harness.fullItem(item.id)
            #expect(converted.text != exposure.text)
            #expect(SensitiveContent.shouldEncryptAtRest(converted))
            #expect(abs((converted.expiresAt ?? .distantPast).timeIntervalSince(expiry)) < 0.001)
            let shown = SensitiveContent.maskedText(converted.text ?? "", for: converted, detectsAutomatically: true)
            #expect(!exposure.exposed.contains { shown.contains($0) })
        }

        /// Every line of the result holds a secret, and is compared with the secrets of the text.
        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func extractingTheAddressesOfALongLogTakesNoLongerThanItsLength() throws {
            let tokens = ["a", "b"].map { "\($0)\(ExposureCase.secret)" }
            let log = (0..<20_000).map { "https://app.example.com/\($0)?token=\(tokens[$0 / 10_000])" }.joined(separator: "\n")
            let before = ClipboardItem.fixture(kind: .text, text: "log\n\(log)")
            let after = ClipboardItem.fixture(kind: .text, text: ClipboardTextTransform.extractURLs.apply(to: before.text ?? ""))
            #expect(after.text == log)

            #expect(!SensitiveContent.losesTrackOfSecret(from: before, to: after, through: .extractURLs))
        }

        /// The detector finds a word such as "password" in the place of a URL's password, though not after a name.
        @Test(arguments: [ClipboardTextTransform.base64Encode, .snakeCase, .reverseText, .upperCase, .markdownToHTML])
        @MainActor
        func aPlaceholderUsedAsAURLPasswordStaysProtected(transform: ClipboardTextTransform) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let expiry = Self.expiry()
            var item = ClipboardItem.fixture(
                kind: .text, text: "use this\n\(["https://admin", "password@db.example.com/x"].joined(separator: ":"))"
            )
            item.expiresAt = expiry
            #expect(SensitiveContent.shouldEncryptAtRest(item))
            try harness.seedHistory([item])

            harness.coordinator.transform(try Self.current(harness, item.id), using: transform)

            let converted = try harness.fullItem(item.id)
            #expect(converted.text != item.text)
            #expect(SensitiveContent.shouldEncryptAtRest(converted))
            #expect(abs((converted.expiresAt ?? .distantPast).timeIntervalSince(expiry)) < 0.001)
            let shown = SensitiveContent.maskedText(converted.text ?? "", for: converted, detectsAutomatically: true)
            #expect(shown.range(of: "password", options: .caseInsensitive) == nil)
        }

        /// The password is still found, or gone with the rest, so there is nothing to hide the item for.
        @Test
        @MainActor
        func aTransformThatShowsNoMoreOfASecretLeavesTheRestToRead() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let secret = ExposureCase.secret
            let links = (0..<60).map { "<a href=\"https://app.example.com/reset?token=\(secret)\($0)\">link \($0)</a>" }.joined(separator: " ")
            let cases: [(item: ClipboardItem, transform: ClipboardTextTransform)] = [
                (.fixture(kind: .text, text: "note one\npassword: “\(secret)”"), .straightQuotes),
                (.fixture(kind: .text, text: "note two\npassword: hunt\u{200B}\(secret)"), .removeHiddenUnicode),
                (.fixture(kind: .text, text: "note three 2026\npassword: \(secret)"), .extractNumbers),
                (.fixture(kind: .text, text: "note four\npassword: \(secret)"), .generateUUID),
                (.fixture(kind: .richText, text: "note five", html: "<p>note five</p>\(links)"), .upperCase),
                // The word that stands for the password is in a harmless link as well.
                (
                    .fixture(
                        kind: .text,
                        text: "\(["postgres://user", "password@localhost/app"].joined(separator: ":")) https://example.com/password-reset"
                    ),
                    .extractURLs
                )
            ]
            try harness.seedHistory(cases.map(\.item))

            for (item, transform) in cases {
                #expect(SensitiveContent.shouldEncryptAtRest(item), "\(transform)")
                harness.coordinator.transform(try Self.current(harness, item.id), using: transform)

                let converted = try harness.fullItem(item.id)
                #expect(converted.text != item.text, "\(transform)")
                #expect(converted.sensitivity == nil, "\(transform)")
                let shown = SensitiveContent.maskedText(converted.text ?? "", for: converted, detectsAutomatically: true)
                #expect(!shown.contains(secret), "\(transform)")
            }
        }

        /// The transforms whose result can leave the text out.
        private static let transformsThatLeaveContentOut: Set<ClipboardTextTransform> = [
            .extractEmails, .extractNumbers, .extractURLs, .generateUUID, .md5Hash, .sha256Hash, .cronToHumanReadable
        ]

        /// Whatever a transform makes of a password, encoded, split or in another markup, the item stays protected.
        @Test(arguments: [
            "password: %@", "password: P&%@", "login https://deploy:%@@host.example.com", "Tr0ub4dor&%@"
        ])
        @MainActor
        func noTransformTakesTheProtectionFromAPasswordItKeeps(format: String) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let secret = ["hunt7", "er22", "xQ"].joined()
            let expiry = Self.expiry()
            let isWholeText = !format.contains(" ")
            let transforms = ClipboardTextTransform.allCases
            let items = transforms.enumerated().map { index, _ in
                let text = format.replacingOccurrences(of: "%@", with: secret)
                var item = ClipboardItem.fixture(kind: .text, text: isWholeText ? "\(text)\(index)" : "note \(index)\n\(text)")
                item.expiresAt = expiry
                return item
            }
            try harness.seedHistory(items)

            for (transform, item) in zip(transforms, items) {
                #expect(SensitiveContent.shouldEncryptAtRest(item))
                harness.coordinator.transform(try Self.current(harness, item.id), using: transform)

                let converted = try harness.fullItem(item.id)
                let text = converted.text ?? ""
                let showsSecret = text.range(of: secret, options: .caseInsensitive) != nil
                if Self.transformsThatLeaveContentOut.contains(transform), !showsSecret {
                    continue
                }
                #expect(SensitiveContent.shouldEncryptAtRest(converted), "\(transform) leaves it unencrypted")
                #expect(converted.expiresAt.map { abs($0.timeIntervalSince(expiry)) < 0.001 } == true, "\(transform) drops the expiry")
                let shown = SensitiveContent.maskedText(text, for: converted, detectsAutomatically: true)
                #expect(shown.range(of: secret, options: .caseInsensitive) == nil, "\(transform) shows it")
            }
        }

        @Test
        @MainActor
        func aTransformHidesOnlyThePasswordItStillFindsAndNothingOnceThePasswordIsGone() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let secret = ["hunt7", "er22", "xq"].joined()
            let items = ["one", "two", "three"].map {
                ClipboardItem.fixture(kind: .text, text: "\($0) for ann@example.com\npassword: \(secret)\npassword: \(secret)")
            }
            try harness.seedHistory(items)
            let transforms: [ClipboardTextTransform] = [.upperCase, .removeDuplicateLines, .extractEmails]

            for (transform, item) in zip(transforms, items) {
                harness.coordinator.transform(try Self.current(harness, item.id), using: transform)

                let converted = try harness.fullItem(item.id)
                #expect(converted.sensitivity == nil, "\(transform)")
                let shown = SensitiveContent.maskedText(converted.text ?? "", for: converted, detectsAutomatically: true)
                #expect(shown.range(of: "ann@example.com", options: .caseInsensitive) != nil, "\(transform)")
                #expect(shown.range(of: secret, options: .caseInsensitive) == nil, "\(transform)")
            }
        }

        /// The table sets the password apart from its name. The detector finds one with digits all the same. One of
        /// letters only could be any word, so its item is hidden.
        @Test(arguments: ["A,B\n1,\"password:\n%@\"", "A\tpassword:\t%@"], [true, false])
        @MainActor
        func aPasswordThatATableSetsApartFromItsNameStaysHiddenAndExpires(format: String, hasDigits: Bool) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let secret = (hasDigits ? ["hunt", "er22", "xq"] : ["correct", "horse"]).joined()
            let expiry = Self.expiry()
            var item = ClipboardItem.fixture(kind: .text, text: format.replacingOccurrences(of: "%@", with: secret))
            item.expiresAt = expiry
            #expect(SensitiveContent.shouldEncryptAtRest(item))
            try harness.seedHistory([item])

            harness.coordinator.transform(try Self.current(harness, item.id), using: .csvToMarkdownTable)

            let converted = try harness.fullItem(item.id)
            #expect(converted.text?.hasPrefix("| A |") == true)
            #expect(converted.text?.contains(secret) == true)
            #expect(converted.sensitivity == (hasDigits ? nil : .sensitive))
            #expect(SensitiveContent.shouldEncryptAtRest(converted))
            #expect(abs((converted.expiresAt ?? .distantPast).timeIntervalSince(expiry)) < 0.001)
            #expect(!SensitiveContent.maskedText(converted.text ?? "", for: converted, detectsAutomatically: true).contains(secret))
        }

        @Test
        @MainActor
        func aPasswordWithAnEscapedCharacterIsMaskedWithoutHidingItsTable() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let start = ["Pw", "7x"].joined()
            let item = ClipboardItem.fixture(kind: .text, text: "| A |\n| --- |\n| password: \(start)\\|ss1234 |\n| note |")
            try harness.seedHistory([item])

            harness.coordinator.transform(try Self.current(harness, item.id), using: .markdownToRichText)

            let converted = try harness.fullItem(item.id)
            #expect(converted.text?.contains("\(start)|ss1234") == true)
            #expect(converted.sensitivity == nil)
            let shown = SensitiveContent.maskedText(converted.text ?? "", for: converted, detectsAutomatically: true)
            #expect(!shown.contains(start) && shown.contains("note"))
        }

        @Test
        @MainActor
        func aConversionDoesNotHideAKeyThatIsStillFoundOrCodeThatNamesAType() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let marks = ["BEGIN", "END"].map { ["-----\($0) PRIV", "ATE KEY-----"].joined() }
            let body = String(repeating: "h7J3pQ5w", count: 6)
            let key = ClipboardItem.fixture(
                kind: .text, text: "| Key |\n| --- |\n| \(marks[0]) <br>\(body) <br>\(marks[1]) |\n| note |"
            )
            #expect(SensitiveContent.shouldEncryptAtRest(key))
            let code = ClipboardItem.fixture(
                kind: .richText, text: "let password: Binding<String>", html: "<pre>let password: Binding&lt;String&gt;</pre>"
            )
            try harness.seedHistory([key, code])

            harness.coordinator.transform(try Self.current(harness, key.id), using: .markdownToRichText)
            harness.coordinator.transform(try Self.current(harness, code.id), using: .convertToMarkdown)

            let converted = try harness.fullItem(key.id)
            #expect(converted.kind == .richText && converted.sensitivity == nil)
            let shown = SensitiveContent.maskedText(converted.text ?? "", for: converted, detectsAutomatically: true)
            #expect(!shown.contains(body) && shown.contains("note"))
            let convertedCode = try harness.fullItem(code.id)
            #expect(convertedCode.kind == .text && convertedCode.sensitivity == nil)
        }

        @Test
        @MainActor
        func aPasswordOnlyTheHTMLGaveAwayStaysProtectedBesideALiteralTag() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let secret = ["hunt", "er22", "xq"].joined()
            let item = ClipboardItem.fixture(
                kind: .richText, text: "password: \(secret)<br>note",
                html: "<table><tr><td>password: \(secret)&lt;br&gt;note</td></tr></table>"
            )
            #expect(SensitiveContent.shouldEncryptAtRest(item))
            try harness.seedHistory([item])

            harness.coordinator.transform(try Self.current(harness, item.id), using: .convertToMarkdown)

            let converted = try harness.fullItem(item.id)
            #expect(converted.text?.contains(secret) == true)
            #expect(converted.sensitivity == .sensitive)
        }

        /// A password before a line break in a table cell, through every form the table takes.
        @Test
        @MainActor
        func aPasswordBeforeALineBreakInATableStaysMaskedFromCSVToRichTextAndBack() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let secret = ["hunt", "er22", "xq"].joined()
            let expiry = Self.expiry()
            var item = ClipboardItem.fixture(kind: .text, text: "A,B\n1,\"password: \(secret)\nnote\"")
            item.expiresAt = expiry
            try harness.seedHistory([item])

            for transform in [ClipboardTextTransform.csvToMarkdownTable, .markdownToRichText, .convertToMarkdown] {
                harness.coordinator.transform(try Self.current(harness, item.id), using: transform)

                let converted = try harness.fullItem(item.id)
                let text = try #require(converted.text)
                #expect(converted.kind == (transform == .markdownToRichText ? .richText : .text), "\(transform)")
                #expect(text.contains(secret) && text.contains("note"), "\(transform)")
                #expect(SensitiveContent.shouldEncryptAtRest(converted), "\(transform)")
                #expect(abs((converted.expiresAt ?? .distantPast).timeIntervalSince(expiry)) < 0.001, "\(transform)")
                #expect(converted.sensitivity == nil, "\(transform): the password alone is masked")
                let shown = SensitiveContent.maskedText(text, for: converted, detectsAutomatically: true)
                #expect(!shown.contains(secret) && shown.contains("note"), "\(transform)")
            }
        }

        @Test
        @MainActor
        func aLongListOfSecretsThatAreStillFoundIsNotHiddenAsAWhole() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let secrets = (100..<160).map { ["hunt", "er", "\($0)", "xq"].joined() }
            let item = ClipboardItem.fixture(
                kind: .richText, text: secrets.map { "password: \($0)" }.joined(separator: "\n"),
                html: secrets.map { "<p>password: \($0)</p>" }.joined()
            )
            try harness.seedHistory([item])

            harness.coordinator.transform(try Self.current(harness, item.id), using: .convertToMarkdown)

            let converted = try harness.fullItem(item.id)
            #expect(converted.kind == .text)
            #expect(converted.sensitivity == nil)
            let shown = SensitiveContent.maskedText(converted.text ?? "", for: converted, detectsAutomatically: true)
            #expect(!secrets.contains { shown.contains($0) })
        }

        /// The Markdown shows a secret that only the formatting held, or sets one apart from its name. The detector finds
        /// all but the password of letters only, whose item is hidden, also when it does not look for secrets.
        @Test(arguments: [
            "tokenOfALink", "tokenWithABackslash", "tokenOfALinkInATable", "tokenOfAnRTFLink", "repeatedPassword",
            "repeatedPasswordOfLetters"
        ], [true, false])
        @MainActor
        func aSecretTheMarkdownShowsStaysProtected(scenario: String, detectsSensitiveContent: Bool) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.preferences.detectSensitiveContent = detectsSensitiveContent
            let isFound = scenario != "repeatedPasswordOfLetters"
            let secret = (isFound ? ["abc1", "23de", "f456"] : ["correct", "horse"]).joined()
            let address = "https://app.example.com/reset?token=\(secret)"
            var item: ClipboardItem
            switch scenario {
            case "tokenWithABackslash":
                item = .fixture(kind: .richText, text: "Reset it", html: "<a href=\"\(address)\\_1x\">Reset it</a>")
            case "tokenOfALink":
                item = .fixture(kind: .richText, text: "Reset it", html: "<a href=\"\(address)\">Reset it</a>")
            case "tokenOfALinkInATable":
                item = .fixture(
                    kind: .richText, text: "Step\nReset it today",
                    html: "<table><tr><td>Step</td></tr><tr><td><a href=\"\(address)\">Reset it</a><br>today</td></tr></table>"
                )
            case "tokenOfAnRTFLink":
                let link = NSAttributedString(string: "Reset it", attributes: [.link: try #require(URL(string: address))])
                let rtf = try link.data(
                    from: NSRange(location: 0, length: link.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
                )
                item = .fixture(kind: .richText, text: "Reset it", rtfData: rtf)
            default:
                item = .fixture(
                    kind: .richText, text: "password: \(secret)\npassword: \(secret)",
                    html: "<p>password: \(secret)</p><p><b>password:</b> \(secret)</p>"
                )
            }
            let expiry = Self.expiry()
            item.expiresAt = expiry
            #expect(SensitiveContent.shouldEncryptAtRest(item))
            try harness.seedHistory([item])

            harness.coordinator.transform(try Self.current(harness, item.id), using: .convertToMarkdown)

            let converted = try harness.fullItem(item.id)
            #expect(converted.text?.contains(secret) == true)
            #expect(converted.sensitivity == (isFound ? nil : .sensitive))
            #expect(SensitiveContent.shouldEncryptAtRest(converted))
            #expect(abs((converted.expiresAt ?? .distantPast).timeIntervalSince(expiry)) < 0.001)
            // Without detection nothing is masked but an item marked sensitive.
            if detectsSensitiveContent || !isFound {
                let shown = SensitiveContent.maskedText(
                    converted.text ?? "", for: converted, detectsAutomatically: detectsSensitiveContent
                )
                #expect(!shown.contains(secret))
            }
        }

        @Test
        @MainActor
        func aConversionDoesNotHideADocumentThatHoldsNoSecretOrWhoseSecretIsStillFound() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let secret = ["hunt", "er22", "xq"].joined()
            let texts = [
                "Field `password: string` is required",
                "Set `DB_PASSWORD=\(secret)` in .env",
                "**password: \(secret)**"
            ]
            // The same texts as a code block and as an RTF copy hold them.
            let items = try texts.flatMap { text in
                let plain = NSAttributedString(string: text)
                let rtf = try plain.data(
                    from: NSRange(location: 0, length: plain.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
                )
                return [
                    ClipboardItem.fixture(kind: .text, text: text),
                    ClipboardItem.fixture(kind: .richText, text: text, html: "<pre>\(text)</pre>"),
                    ClipboardItem.fixture(kind: .richText, text: text, rtfData: rtf)
                ]
            }
            try harness.seedHistory(items)

            for item in items {
                harness.coordinator.transform(try Self.current(harness, item.id), using: .markdownToRichText)

                let converted = try harness.fullItem(item.id)
                let text = try #require(converted.text)
                #expect(converted.kind == .richText)
                #expect(converted.sensitivity == nil, "\(text.count) characters are hidden")
                #expect(!SensitiveContent.maskedText(text, for: converted, detectsAutomatically: true).contains(secret))
            }
        }

        @Test(arguments: ConversionScenario.allCases)
        @MainActor
        func aFormatConversionKeepsASecretHiddenEncryptedAndExpiringThroughUndoRedoAndRevert(scenario: ConversionScenario) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let expiry = Self.expiry()
            let canary = Self.canary(for: scenario)
            let seed = try Self.conversionItem(scenario, expiresAt: expiry)
            try harness.seedHistory([seed])

            func expectProtected(_ step: String, _ sensitivity: ItemSensitivity?) throws {
                let item = try harness.fullItem(seed.id)
                #expect(item.sensitivity == sensitivity, "\(step)")
                #expect(SensitiveContent.shouldEncryptAtRest(item), "\(step)")
                #expect(SensitiveContent.isMasked(item, detectsAutomatically: true), "\(step)")
                #expect(abs((item.expiresAt ?? .distantPast).timeIntervalSince(expiry)) < 0.001, "\(step)")
                harness.historyStore.flushPendingFreePageRelease()
                try TestSupport.expectNoPlaintext([canary], inDatabaseAt: harness.supportDirectory)
            }
            // The item is found to be a secret by its content alone, and is stored encrypted.
            try expectProtected("seeded", nil)

            harness.coordinator.transform(try Self.current(harness, seed.id), using: scenario.transform)

            try expectProtected("converted", .sensitive)
            // Without the protection the item was given, its new content would not hold it.
            var unprotected = try harness.fullItem(seed.id)
            unprotected.sensitivity = nil
            #expect(!SensitiveContent.isMasked(unprotected, detectsAutomatically: true))
            #expect(SensitiveContent.shouldEncryptAtRest(unprotected) == !scenario.losesEncryption)

            harness.coordinator.undoHistoryChange()
            try expectProtected("undo", nil)
            harness.coordinator.redoHistoryChange()
            try expectProtected("redo", .sensitive)
            harness.coordinator.revertToOriginal(try Self.current(harness, seed.id))
            try expectProtected("revert", nil)
            harness.coordinator.undoHistoryChange()
            try expectProtected("undo revert", .sensitive)
        }

        @Test(arguments: [ItemSensitivity.sensitive, .notSensitive])
        @MainActor
        func aFormatConversionKeepsWhatTheUserSaidAboutTheItem(sensitivity: ItemSensitivity) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let isHidden = sensitivity == .sensitive
            let expiry: Date? = isHidden ? Self.expiry() : nil
            let seed = try Self.conversionItem(.codeFontHTML, sensitivity: sensitivity, expiresAt: expiry)
            try harness.seedHistory([seed])

            func expectUnchanged(_ step: String) throws {
                let item = try harness.fullItem(seed.id)
                #expect(item.sensitivity == sensitivity, "\(step)")
                #expect(SensitiveContent.shouldEncryptAtRest(item) == isHidden, "\(step)")
                #expect(SensitiveContent.isMasked(item, detectsAutomatically: true) == isHidden, "\(step)")
                #expect((item.expiresAt != nil) == isHidden, "\(step)")
                if let expiry, let stored = item.expiresAt {
                    #expect(abs(stored.timeIntervalSince(expiry)) < 0.001, "\(step)")
                }
                if isHidden {
                    harness.historyStore.flushPendingFreePageRelease()
                    try TestSupport.expectNoPlaintext([Self.password], inDatabaseAt: harness.supportDirectory)
                }
            }
            try expectUnchanged("seeded")
            harness.coordinator.transform(try Self.current(harness, seed.id), using: .convertToMarkdown)
            #expect(try Self.current(harness, seed.id).kind == .text)
            try expectUnchanged("converted")
            harness.coordinator.undoHistoryChange()
            #expect(try Self.current(harness, seed.id).kind == .richText)
            try expectUnchanged("undo")
            harness.coordinator.redoHistoryChange()
            try expectUnchanged("redo")
            harness.coordinator.revertToOriginal(try Self.current(harness, seed.id))
            try expectUnchanged("revert")
        }

        // MARK: Deleting

        @Test
        @MainActor
        func itemsHoldingSensitiveRevisionsOrUndoStateAreDeletedInsteadOfTrashed() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            // Sensitive revisions, though the item is marked not sensitive now.
            let withRevisions = try Self.seedConfidential(harness, at: 100)
            try Self.edit(harness, withRevisions.id, "REDACTED")
            try Self.setSensitive(harness, withRevisions.id, false)
            #expect(try Self.current(harness, withRevisions.id).holdsSensitiveRevisionContent)
            harness.coordinator.delete(try Self.current(harness, withRevisions.id))
            #expect(harness.currentItem(withRevisions.id) == nil)
            #expect(try harness.trashedIDs().isEmpty)

            // Only the undo step holds the secret, as the history keeps no revisions.
            harness.model.forkPreferences.revisionHistoryLimit = RevisionHistoryLimit.off.rawValue
            let undoOnly = try Self.seedConfidential(harness, at: 200)
            try Self.edit(harness, undoOnly.id, "x")
            try Self.setSensitive(harness, undoOnly.id, false)
            #expect(try SQL.count(at: Self.dbURL(harness), "clip_revisions") == 0)
            #expect(harness.coordinator.itemIDsHoldingSensitiveUndoState() == [undoOnly.id])
            harness.coordinator.delete(try Self.current(harness, undoOnly.id))
            #expect(harness.currentItem(undoOnly.id) == nil)
            #expect(try harness.trashedIDs().isEmpty)

            // An ordinary item still goes to the Trash.
            let plain = ClipboardItem.fixture(kind: .text, text: "plain note", copiedAt: Self.baseDate.addingTimeInterval(300))
            try harness.seedHistory([plain])
            harness.coordinator.delete(plain)
            #expect(try harness.trashedIDs() == [plain.id])
        }

        // MARK: Expiry

        @Test
        @MainActor
        func theExpiryCheckPurgesAnExpiredOriginalAndKeepsTheRedactedClip() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = try Self.seedConfidential(harness)
            let trigger: ClipboardItem = {
                var trigger = ClipboardItem.fixture(kind: .text, text: "trigger", copiedAt: Self.baseDate.addingTimeInterval(500))
                trigger.expiresAt = Self.expiry()
                return trigger
            }()
            try harness.seedHistory([trigger])
            try Self.edit(harness, item.id, "REDACTED")
            try Self.setSensitive(harness, item.id, false)
            try Self.edit(harness, item.id, "second edit")
            let db = Self.dbURL(harness)
            #expect(try SQL.revisionSequences(at: db, item.id) == [0, 1])
            #expect(try Self.current(harness, item.id).hasSensitiveRevisions == true)

            try SQL.exec(at: db, "UPDATE clip_revisions SET expiresAt = 100 WHERE clipId = '\(item.id.uuidString)' AND sequence = 0;")
            harness.coordinator.setSensitive(false, for: try Self.current(harness, trigger.id))

            let kept = try Self.current(harness, item.id)
            #expect(kept.hasSensitiveRevisions == nil)
            #expect(kept.revisionCount == 1)
            #expect(try SQL.revisionSequences(at: db, item.id) == [0])
            #expect(try Self.text(harness, item.id) == "second edit")
        }

        // MARK: Don't Save

        @Test
        @MainActor
        func theDontSaveAlertsSayWhatWillBeDeleted() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let one = ClipboardItem.fixture(kind: .text, text: "a", sensitivity: .sensitive)
            let two = ClipboardItem.fixture(kind: .text, text: "b", sensitivity: .sensitive)
            let coordinator = harness.coordinator

            let revisionsOnly = coordinator.makeSensitiveContentDontSaveAlert(items: [], hasStoredSensitiveRevisions: true)
            #expect(revisionsOnly.messageText == L10n.string("Your history contains sensitive content in saved item revisions. Do you want to delete those revisions?"))
            #expect(revisionsOnly.informativeText == L10n.string("Only the sensitive revisions will be deleted; the items themselves will be kept. This action cannot be undone."))

            let single = coordinator.makeSensitiveContentDontSaveAlert(items: [one], hasStoredSensitiveRevisions: false)
            #expect(single.messageText == L10n.string("Your history contains an item with sensitive content. Do you want to delete it?"))
            let several = coordinator.makeSensitiveContentDontSaveAlert(items: [one, two], hasStoredSensitiveRevisions: false)
            #expect(several.messageText == L10n.string("Your history contains %d items with sensitive content. Do you want to delete these items?", 2))

            harness.model.preferences.keepFavoritesOnClearHistory = true
            let keeping = coordinator.makeSensitiveContentDontSaveAlert(items: [one], hasStoredSensitiveRevisions: true)
            #expect(keeping.informativeText == L10n.string("Favorites and tagged items won't be deleted, except sensitive revisions saved on any item will be removed. This action cannot be undone."))
            harness.model.preferences.keepFavoritesOnClearHistory = false
            let everything = coordinator.makeSensitiveContentDontSaveAlert(items: [one], hasStoredSensitiveRevisions: true)
            #expect(everything.informativeText == L10n.string("Favorites, tagged items, and saved sensitive revisions will be deleted too. This action cannot be undone."))
            for alert in [revisionsOnly, single, several, keeping, everything] {
                #expect(alert.buttons.count == 2)
            }
        }

        @Test
        @MainActor
        func theDontSaveDeletionDoesNothingUntilConfirmedAndThenPurgesItemsRevisionsAndUndoSteps() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let secretItem = try Self.seedConfidential(harness, at: 100)
            let plain = ClipboardItem.fixture(kind: .text, text: "plain words", copiedAt: Self.baseDate.addingTimeInterval(200))
            try harness.seedHistory([plain])
            try Self.edit(harness, plain.id, "plain words edited")
            harness.coordinator.rename(try Self.current(harness, plain.id), title: "Plain")
            // The plain item picks up a sensitive revision when it is marked sensitive and then not.
            try Self.setSensitive(harness, plain.id, true)
            try Self.setSensitive(harness, plain.id, false)
            let db = Self.dbURL(harness)
            #expect(try SQL.count(at: db, "clip_revisions", where: "isSensitive = 1") > 0)

            harness.coordinator.applySensitiveContentDontSaveDeletion(items: [try Self.current(harness, secretItem.id)], confirmed: false)
            #expect(harness.currentItem(secretItem.id) != nil)
            #expect(try SQL.count(at: db, "clip_revisions", where: "isSensitive = 1") > 0)

            harness.coordinator.applySensitiveContentDontSaveDeletion(items: [try Self.current(harness, secretItem.id)], confirmed: true)
            #expect(harness.currentItem(secretItem.id) == nil)
            #expect(try SQL.count(at: db, "clip_revisions", where: "isSensitive = 1 OR isEncrypted = 1") == 0)
            #expect(harness.coordinator.itemIDsHoldingSensitiveUndoState().isEmpty)
            #expect(harness.currentItem(plain.id) != nil)
            #expect(try Self.current(harness, plain.id).hasSensitiveRevisions == nil)
        }

        @Test
        @MainActor
        func turningOnDontSaveDropsSecretsHeldOnlyByUndoStepsWithoutAsking() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.forkPreferences.revisionHistoryLimit = RevisionHistoryLimit.off.rawValue
            let item = try Self.seedConfidential(harness)
            try Self.edit(harness, item.id, "x")
            try Self.setSensitive(harness, item.id, false)
            #expect(harness.coordinator.itemIDsHoldingSensitiveUndoState() == [item.id])
            harness.model.preferences.sensitiveContentLifetime = 60

            harness.coordinator.setSensitiveContentLifetime(ContentLifetime.dontSave)

            #expect(harness.model.preferences.sensitiveContentLifetime == ContentLifetime.dontSave)
            #expect(harness.coordinator.itemIDsHoldingSensitiveUndoState().isEmpty)
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
            harness.coordinator.undoHistoryChange()
            #expect(try Self.text(harness, item.id) == "x")
        }

        // MARK: Revision limit

        @Test
        @MainActor
        func theLimitChangeAlertsDescribeWhatIsDeleted() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let off = harness.coordinator.makeRevisionLimitChangeAlert(for: .off)
            #expect(off.messageText == L10n.string("Turn off modification history and delete saved changes?"))
            #expect(off.informativeText == L10n.string("All saved original versions and intermediate revisions will be deleted. Current item contents won't be changed. This action cannot be undone."))
            for limit in [RevisionHistoryLimit.originalOnly, .revisions(5)] {
                let alert = harness.coordinator.makeRevisionLimitChangeAlert(for: limit)
                #expect(alert.messageText == L10n.string("You have items with more saved revisions than the new limit. Do you want to delete the older revisions?"))
                #expect(alert.informativeText == L10n.string("Each item's original version will be kept, and only older intermediate revisions exceeding the new limit will be deleted. This action cannot be undone."))
                #expect(alert.buttons.count == 2)
            }
        }

        @Test
        @MainActor
        func loweringTheLimitWhenNothingExceedsItAppliesAtOnce() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = ClipboardItem.fixture(kind: .text, text: "limit text", copiedAt: Self.baseDate)
            try harness.seedHistory([item])
            try Self.edit(harness, item.id, "limit text edited")

            harness.coordinator.setRevisionHistoryLimit(5)

            #expect(harness.model.forkPreferences.revisionHistoryLimit == 5)
            #expect(harness.preferencesStore.loadForkPreferences().revisionHistoryLimit == 5)
            #expect(try harness.historyStore.fetchRevisions(for: item.id).map(\.sequence) == [0])
            harness.coordinator.setRevisionHistoryLimit(RevisionHistoryLimit.unlimited)
            #expect(harness.model.forkPreferences.revisionHistoryLimit == -1)
        }

        @Test
        @MainActor
        func cancellingALimitChangeRestoresThePreviousLimit() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.forkPreferences.revisionHistoryLimit = RevisionHistoryLimit.off.rawValue

            harness.coordinator.applyRevisionHistoryLimit(.originalOnly, previousLimit: 25, confirmed: false)

            #expect(harness.model.forkPreferences.revisionHistoryLimit == 25)
        }

        @Test(arguments: [RevisionHistoryLimit.originalOnly, .revisions(5)])
        @MainActor
        func aConfirmedLowerLimitPrunesButNeverTouchesTheOriginalOrTheCurrentContent(limit: RevisionHistoryLimit) throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = ClipboardItem.fixture(kind: .text, text: "version 0", copiedAt: Self.baseDate)
            try harness.seedHistory([item])
            for step in 1...8 {
                try Self.edit(harness, item.id, "version \(step)")
            }
            #expect(try harness.historyStore.fetchRevisions(for: item.id).count == 8)

            harness.coordinator.applyRevisionHistoryLimit(limit, previousLimit: -1, confirmed: true)

            let expected = limit == .originalOnly ? [0] : [7, 6, 5, 4, 3, 0]
            #expect(try harness.historyStore.fetchRevisions(for: item.id).map(\.sequence) == expected)
            #expect(try Self.text(harness, item.id) == "version 8")
            #expect(harness.model.forkPreferences.revisionHistoryLimit == limit.rawValue)
            #expect(harness.preferencesStore.loadForkPreferences().revisionHistoryLimit == limit.rawValue)
            let original = try #require(try harness.historyStore.fetchExportableItemBundle(id: item.id, includesRevisions: true)?.revisions.first)
            #expect(original.text == "version 0")
            #expect(original.summary.isOriginal)
        }

        @Test
        @MainActor
        func loweringTheLimitDropsUndoStepsSoUndoNeverReachesBackOverIt() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = ClipboardItem.fixture(kind: .text, text: "v0", copiedAt: Self.baseDate)
            try harness.seedHistory([item])
            try Self.edit(harness, item.id, "v1")
            try Self.edit(harness, item.id, "v2")

            harness.coordinator.applyRevisionHistoryLimit(.originalOnly, previousLimit: 10, confirmed: true)
            harness.coordinator.undoHistoryChange()

            #expect(try Self.text(harness, item.id) == "v2")
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
        }

        @Test
        @MainActor
        func turningTheHistoryOffDeletesEveryRevisionAndKeepsTheContent() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let item = ClipboardItem.fixture(kind: .text, text: "before", copiedAt: Self.baseDate)
            try harness.seedHistory([item])
            try Self.edit(harness, item.id, "after")

            harness.coordinator.applyRevisionHistoryLimit(.off, previousLimit: 10, confirmed: true)

            #expect(try harness.historyStore.fetchRevisions(for: item.id).isEmpty)
            #expect(try Self.text(harness, item.id) == "after")
            #expect(harness.model.forkPreferences.revisionHistoryLimit == RevisionHistoryLimit.off.rawValue)
        }

        @Test
        @MainActor
        func aFailedPruneKeepsThePreviousLimitInTheModelAndInTheStoredPreferences() throws {
            let (harness, spy, _) = try TestSupport.makeSpiedTestCoordinator()
            defer { harness.cleanup() }
            harness.model.forkPreferences.revisionHistoryLimit = RevisionHistoryLimit.unlimited.rawValue
            harness.coordinator.saveForkPreferences()
            let item = ClipboardItem.fixture(kind: .text, text: "v0", copiedAt: Self.baseDate)
            try harness.seedHistory([item])
            for step in 1...3 {
                try Self.edit(harness, item.id, "v\(step)")
            }
            #expect(try harness.historyStore.fetchRevisions(for: item.id).count == 3)

            let failure = TestSQLiteFixtureError.stepFailed("Simulated pruneRevisions failure")
            spy.pruneRevisionsError = failure
            harness.model.lastError = nil
            harness.coordinator.applyRevisionHistoryLimit(
                .originalOnly, previousLimit: RevisionHistoryLimit.unlimited.rawValue, confirmed: true
            )

            #expect(harness.model.forkPreferences.revisionHistoryLimit == RevisionHistoryLimit.unlimited.rawValue)
            #expect(harness.preferencesStore.loadForkPreferences().revisionHistoryLimit == RevisionHistoryLimit.unlimited.rawValue)
            #expect(harness.model.lastError == PersistenceErrorLocalization.message(for: failure))
            #expect(try harness.historyStore.fetchRevisions(for: item.id).count == 3)
            #expect(harness.coordinator.sessionUndoEntriesByToken.count == 3)

            // The choice can be made again once the store works.
            spy.pruneRevisionsError = nil
            harness.coordinator.applyRevisionHistoryLimit(
                .originalOnly, previousLimit: RevisionHistoryLimit.unlimited.rawValue, confirmed: true
            )
            #expect(harness.model.forkPreferences.revisionHistoryLimit == RevisionHistoryLimit.originalOnly.rawValue)
            #expect(harness.preferencesStore.loadForkPreferences().revisionHistoryLimit == RevisionHistoryLimit.originalOnly.rawValue)
            #expect(try harness.historyStore.fetchRevisions(for: item.id).map(\.sequence) == [0])
        }

        @Test
        @MainActor
        func anExpiryLookupThatFailsIsReportedInsteadOfIgnored() throws {
            let (harness, spy, _) = try TestSupport.makeSpiedTestCoordinator()
            defer { harness.cleanup() }
            let item = ClipboardItem.fixture(kind: .text, text: "v0", copiedAt: Self.baseDate)
            try harness.seedHistory([item])
            try Self.edit(harness, item.id, "v1")

            let failure = TestSQLiteFixtureError.stepFailed("Simulated nextExpiryDate failure")
            spy.nextExpiryDateError = failure
            harness.model.lastError = nil
            // Deleting imported revisions prunes, and then arms the expiry timer for what is left.
            harness.coordinator.applyImportedRevisionsLimitDecision(maxIntermediateRevisions: 1, keepRevisions: false)
            #expect(harness.model.lastError == PersistenceErrorLocalization.message(for: failure))

            spy.nextExpiryDateError = nil
            harness.model.lastError = nil
            harness.coordinator.applyImportedRevisionsLimitDecision(maxIntermediateRevisions: 1, keepRevisions: false)
            #expect(harness.model.lastError == nil)
        }

        // MARK: Captures that raise protection

        @Test
        @MainActor
        func aConcealedCopyThatMakesAnEditedItemSensitiveSealsItsRevisionsAndDropsItsUndoSteps() async throws {
            let harness = try TestSupport.makeTestCoordinator(
                bindsMonitorDelegate: true,
                configureInitialPreferences: {
                    $0.confidentialContentLifetime = 120
                    $0.sensitiveContentLifetime = 3_600
                }
            )
            defer { harness.cleanup() }
            let canary = "ZPCANARY_CAPTURE_0123456789abcdef"
            let item = ClipboardItem.fixture(kind: .text, text: canary, copiedAt: Date().addingTimeInterval(-30))
            try harness.seedHistory([item])
            harness.coordinator.rename(try Self.current(harness, item.id), title: "A name")
            let db = Self.dbURL(harness)
            let idClause = "clipId = '\(item.id.uuidString)'"
            #expect(try Self.current(harness, item.id).sensitivity == nil)
            #expect(try SQL.count(at: db, "clip_revisions", where: "\(idClause) AND isEncrypted = 0") == 1)
            #expect(harness.coordinator.sessionUndoEntriesByToken.count == 1)

            harness.pasteboard.clearContents()
            harness.pasteboard.setString(canary, forType: .string)
            harness.pasteboard.setData(Data("1".utf8), forType: PasteboardReader.concealedType)
            await harness.clipboardMonitor.pollAndWaitForDelivery()

            let current = try Self.current(harness, item.id)
            #expect(current.sensitivity == .sensitive)
            #expect(try SQL.count(at: db, "clip_revisions", where: idClause) == 1)
            #expect(try SQL.count(at: db, "clip_revisions", where: "\(idClause) AND isEncrypted = 1 AND isSensitive = 1 AND sensitivity = 'sensitive'") == 1)
            #expect(try SQL.count(at: db, "clip_revision_blobs", where: "hash NOT LIKE 'e:%'") == 0)
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)

            // Undoing the rename would have put the item back as not sensitive.
            harness.coordinator.undoHistoryChange()
            #expect(try Self.current(harness, item.id).sensitivity == .sensitive)
            #expect(try Self.current(harness, item.id).title == "A name")
            harness.historyStore.flushPendingFreePageRelease()
            try TestSupport.expectNoPlaintext([canary], inDatabaseAt: harness.supportDirectory)
        }
    }
}

extension SharedProcessStateTests {
    @Suite(.serialized)
    struct ItemRevisionArchiveCoordinatorTests {
        private typealias Revisions = SQLiteHistoryStoreAndArchiveTests.RevisionStoreTests
        private static let baseDate = TestSupport.referenceDate
        private static let secretToken = ["sk", "-proj-", String(repeating: "aB3dE5fG", count: 4)].joined()
        private static let sensitiveWords = "private words one"
        private static let passphrase = "coordinator-archive-passphrase"

        // MARK: Helpers

        private struct ArchiveFixture {
            var url: URL
            var inlineSecret: ClipboardItem
            var declaredSensitive: ClipboardItem
            var plain: ClipboardItem
        }

        /// Builds a v2 archive whose history holds an inline-secret revision, a declared-sensitive
        /// revision and ordinary revisions, using a store of its own.
        private static func makeSensitiveRevisionArchive(in workspace: URL) throws -> ArchiveFixture {
            let sourceSupport = workspace.appendingPathComponent("ArchiveSource", isDirectory: true)
            try FileManager.default.createDirectory(at: sourceSupport, withIntermediateDirectories: true)
            let store = GRDBHistoryStore(directory: sourceSupport, keyProvider: InMemoryDatabaseKeyProvider())
            defer { store.close() }

            let inlineSecret = ClipboardItem.fixture(text: secretToken, copiedAt: baseDate.addingTimeInterval(300))
            try store.upsert(inlineSecret)
            try Revisions.mutate(store, inlineSecret.id) { $0.text = "clean inline" }
            _ = try store.setSensitivity(.notSensitive, for: inlineSecret.id)

            let declared = ClipboardItem.fixture(text: sensitiveWords, copiedAt: baseDate.addingTimeInterval(200), sensitivity: .sensitive)
            try store.upsert(declared)
            try Revisions.mutate(store, declared.id) { $0.text = "clean declared" }
            _ = try store.setSensitivity(.notSensitive, for: declared.id)

            let plain = ClipboardItem.fixture(text: "plain zero", copiedAt: baseDate.addingTimeInterval(100))
            try store.upsert(plain)
            try Revisions.mutate(store, plain.id) { $0.text = "plain one" }
            try Revisions.mutate(store, plain.id) { $0.text = "plain two" }

            let url = workspace.appendingPathComponent("Sensitive.clipbookarchive")
            try ClipBookArchiveService(supportDirectory: sourceSupport).export(
                itemIDs: [inlineSecret.id, declared.id, plain.id],
                tags: [],
                to: url,
                passphrase: passphrase,
                includesRevisionHistory: true,
                loadBundle: { try store.fetchExportableItemBundle(id: $0, includesRevisions: true) }
            )
            return ArchiveFixture(url: url, inlineSecret: inlineSecret, declaredSensitive: declared, plain: plain)
        }

        @MainActor
        private static func runImport(
            _ harness: TestCoordinatorHarness,
            from url: URL,
            passphrase: String?
        ) async -> Result<ClipBookArchiveImportResult, Error> {
            await withCheckedContinuation { continuation in
                let started = harness.coordinator.performImportHistoryArchive(
                    from: url,
                    passphrase: passphrase,
                    progress: { _ in },
                    completion: { continuation.resume(returning: $0) }
                )
                #expect(started)
            }
        }

        @MainActor
        private static func makeHarness(limit: RevisionHistoryLimit = .unlimited) throws -> TestCoordinatorHarness {
            let harness = try TestSupport.makeTestCoordinator()
            harness.model.forkPreferences.revisionHistoryLimit = limit.rawValue
            return harness
        }

        @MainActor
        private static func revisionRows(_ harness: TestCoordinatorHarness, _ id: UUID) throws -> Int {
            try Revisions.count(
                at: TestSupport.historyDatabaseURL(in: harness.supportDirectory),
                "clip_revisions",
                where: "clipId = '\(id.uuidString)'"
            )
        }

        private static func thrownError(_ body: () throws -> Void) -> NSError? {
            do {
                try body()
                return nil
            } catch {
                return error as NSError
            }
        }

        // MARK: Panel delegates

        @Test
        @MainActor
        func savePanelDelegateRequiresTheArchiveExtension() {
            let delegate = ArchiveSavePanelDelegate()
            let panel = NSSavePanel()
            let folder = URL(fileURLWithPath: "/Users/example/Exports", isDirectory: true)

            for name in ["Backup.clipbookarchive", "BACKUP.CLIPBOOKARCHIVE", "My.Backup.ClipBookArchive"] {
                #expect(Self.thrownError { try delegate.panel(panel, validate: folder.appendingPathComponent(name)) } == nil, "\(name)")
            }
            for name in ["Backup.txt", "Backup", "Backup.clipbookarchive.zip", "Backup.clipbookarchive "] {
                let error = Self.thrownError { try delegate.panel(panel, validate: folder.appendingPathComponent(name)) }
                #expect(error?.domain == NSCocoaErrorDomain, "\(name)")
                #expect(error?.code == NSFileWriteInvalidFileNameError, "\(name)")
                #expect(error?.localizedDescription == L10n.string("The file name must end in .clipbookarchive."), "\(name)")
            }
        }

        @Test
        @MainActor
        func savePanelDelegateRejectsDestinationsInsideAnArchiveFolderAndAcceptsItsParent() {
            let delegate = ArchiveSavePanelDelegate()
            let panel = NSSavePanel()
            let parent = URL(fileURLWithPath: "/Users/example/Exports", isDirectory: true)
            let existing = parent.appendingPathComponent("Old.clipbookarchive", isDirectory: true)
            let message = L10n.string("Choose a destination outside the existing .clipbookarchive folder, or enter its name in the parent folder to replace it.")

            let inside = [
                existing.appendingPathComponent("New.clipbookarchive"),
                existing.appendingPathComponent("assets/New.clipbookarchive"),
                existing.appendingPathComponent("assets/images/../New.clipbookarchive"),
            ]
            for url in inside {
                let error = Self.thrownError { try delegate.panel(panel, validate: url) }
                #expect(error?.code == NSFileWriteInvalidFileNameError, "\(url.path)")
                #expect(error?.localizedDescription == message, "\(url.path)")
            }

            let acceptable = [
                parent.appendingPathComponent("New.clipbookarchive"),
                parent.appendingPathComponent("Old.clipbookarchive"),
                parent.appendingPathComponent("Folder", isDirectory: true).appendingPathComponent("New.clipbookarchive"),
                URL(fileURLWithPath: "/Root.clipbookarchive"),
            ]
            for url in acceptable {
                #expect(Self.thrownError { try delegate.panel(panel, validate: url) } == nil, "\(url.path)")
            }
        }

        @Test
        @MainActor
        func openPanelDelegateEnablesArchivesAndBrowsableFoldersOnly() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let fileManager = FileManager.default
                let delegate = ArchiveOpenPanelDelegate()
                let panel = NSOpenPanel()

                let archiveFile = workspace.appendingPathComponent("File.clipbookarchive")
                try Data("archive".utf8).write(to: archiveFile)
                let archiveFolder = workspace.appendingPathComponent("Folder.clipbookarchive", isDirectory: true)
                try fileManager.createDirectory(at: archiveFolder, withIntermediateDirectories: true)
                let plainFolder = workspace.appendingPathComponent("Plain", isDirectory: true)
                try fileManager.createDirectory(at: plainFolder, withIntermediateDirectories: true)
                let appBundle = workspace.appendingPathComponent("Tool.app", isDirectory: true)
                try fileManager.createDirectory(at: appBundle.appendingPathComponent("Contents", isDirectory: true), withIntermediateDirectories: true)
                try Data("<plist/>".utf8).write(to: appBundle.appendingPathComponent("Contents/Info.plist"))
                let textFile = workspace.appendingPathComponent("Notes.txt")
                try Data("notes".utf8).write(to: textFile)
                let missing = workspace.appendingPathComponent("Missing.bin")

                #expect(delegate.panel(panel, shouldEnable: archiveFile))
                #expect(delegate.panel(panel, shouldEnable: archiveFolder))
                #expect(delegate.panel(panel, shouldEnable: plainFolder))
                #expect(!delegate.panel(panel, shouldEnable: appBundle))
                #expect(!delegate.panel(panel, shouldEnable: textFile))
                #expect(!delegate.panel(panel, shouldEnable: missing))
                #expect(!delegate.panel(panel, shouldEnable: URL(string: "https://example.com/a.clipbookarchive")!))
            }
        }

        @Test
        @MainActor
        func openPanelDelegateValidationRejectsPlainFoldersAndOtherFiles() throws {
            try TestSupport.withTemporaryDirectory { workspace in
                let delegate = ArchiveOpenPanelDelegate()
                let panel = NSOpenPanel()
                let plainFolder = workspace.appendingPathComponent("Plain", isDirectory: true)
                try FileManager.default.createDirectory(at: plainFolder, withIntermediateDirectories: true)
                let archiveFolder = workspace.appendingPathComponent("Chosen.clipbookarchive", isDirectory: true)
                try FileManager.default.createDirectory(at: archiveFolder, withIntermediateDirectories: true)
                let archiveFile = workspace.appendingPathComponent("Chosen2.CLIPBOOKARCHIVE")
                try Data("x".utf8).write(to: archiveFile)

                #expect(Self.thrownError { try delegate.panel(panel, validate: archiveFolder) } == nil)
                #expect(Self.thrownError { try delegate.panel(panel, validate: archiveFile) } == nil)
                for rejected in [plainFolder, workspace.appendingPathComponent("Notes.txt")] {
                    let error = Self.thrownError { try delegate.panel(panel, validate: rejected) }
                    #expect(error?.domain == NSCocoaErrorDomain, "\(rejected.lastPathComponent)")
                    #expect(error?.code == NSFileReadInvalidFileNameError, "\(rejected.lastPathComponent)")
                    #expect(error?.localizedDescription == L10n.string("Choose a .clipbookarchive file or archive folder."))
                }
            }
        }

        // MARK: Import and sensitive revisions

        @Test
        @MainActor
        func anImportedSensitiveRevisionIsDeletedPermanentlyInsteadOfTrashed() async throws {
            let harness = try Self.makeHarness()
            defer { harness.cleanup() }
            try await TestSupport.withTemporaryDirectory { workspace in
                let fixture = try Self.makeSensitiveRevisionArchive(in: workspace)
                let result = try await Self.runImport(harness, from: fixture.url, passphrase: Self.passphrase).get()
                #expect(result.itemIDs == [fixture.inlineSecret.id, fixture.declaredSensitive.id, fixture.plain.id])
                #expect(try Self.revisionRows(harness, fixture.inlineSecret.id) == 1)
                #expect(try Self.revisionRows(harness, fixture.declaredSensitive.id) == 1)
                #expect(try Self.revisionRows(harness, fixture.plain.id) == 2)
                #expect(harness.currentItem(fixture.inlineSecret.id)?.holdsSensitiveRevisionContent == true)
                #expect(harness.currentItem(fixture.declaredSensitive.id)?.holdsSensitiveRevisionContent == true)
                #expect(harness.currentItem(fixture.plain.id)?.holdsSensitiveRevisionContent != true)

                harness.coordinator.delete([
                    try #require(harness.currentItem(fixture.inlineSecret.id)),
                    try #require(harness.currentItem(fixture.declaredSensitive.id)),
                    try #require(harness.currentItem(fixture.plain.id)),
                ])

                // The sensitive ones are gone for good, with their revisions; the ordinary one is in the Trash.
                #expect(try harness.trashedIDs() == [fixture.plain.id])
                #expect(harness.currentItem(fixture.inlineSecret.id) == nil)
                #expect(harness.currentItem(fixture.declaredSensitive.id) == nil)
                #expect(try Self.revisionRows(harness, fixture.inlineSecret.id) == 0)
                #expect(try Self.revisionRows(harness, fixture.declaredSensitive.id) == 0)
                harness.historyStore.flushPendingFreePageRelease()
                try TestSupport.expectNoPlaintext([Self.secretToken, Self.sensitiveWords], inDatabaseAt: harness.supportDirectory)
            }
        }

        @Test
        @MainActor
        func importingUnderDontSaveScrubsInlineSecretAndDeclaredSensitiveRevisions() async throws {
            let harness = try Self.makeHarness()
            defer { harness.cleanup() }
            harness.model.preferences.sensitiveContentLifetime = ContentLifetime.dontSave
            try await TestSupport.withTemporaryDirectory { workspace in
                let fixture = try Self.makeSensitiveRevisionArchive(in: workspace)
                let result = try await Self.runImport(harness, from: fixture.url, passphrase: Self.passphrase).get()
                #expect(result.itemCount == 3)

                #expect(try Self.revisionRows(harness, fixture.inlineSecret.id) == 0)
                #expect(try Self.revisionRows(harness, fixture.declaredSensitive.id) == 0)
                #expect(try Self.revisionRows(harness, fixture.plain.id) == 2)
                #expect(harness.currentItem(fixture.inlineSecret.id)?.holdsSensitiveRevisionContent != true)
                #expect(harness.currentItem(fixture.declaredSensitive.id)?.holdsSensitiveRevisionContent != true)
                harness.historyStore.flushPendingFreePageRelease()
                try TestSupport.expectNoPlaintext([Self.secretToken, Self.sensitiveWords], inDatabaseAt: harness.supportDirectory)

                let plainBundle = try #require(try harness.historyStore.fetchExportableItemBundle(id: fixture.plain.id, includesRevisions: true))
                #expect(plainBundle.revisions.map(\.text) == ["plain zero", "plain one"])
            }
        }

        @Test
        @MainActor
        func importingPurgesSessionUndoStepsOfTheImportedItemsOnly() async throws {
            let harness = try Self.makeHarness()
            defer { harness.cleanup() }
            let overwritten = ClipboardItem.fixture(text: "local zero", copiedAt: Self.baseDate.addingTimeInterval(500))
            let untouched = ClipboardItem.fixture(text: "other zero", copiedAt: Self.baseDate.addingTimeInterval(400))
            try harness.seedHistory([overwritten, untouched])
            for item in [overwritten, untouched] {
                harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "\(item.text ?? "") edited")
            }
            #expect(Set(harness.coordinator.sessionUndoEntriesByToken.values.map(\.itemID)) == [overwritten.id, untouched.id])

            try await TestSupport.withTemporaryDirectory { workspace in
                let sourceSupport = workspace.appendingPathComponent("Source", isDirectory: true)
                try FileManager.default.createDirectory(at: sourceSupport, withIntermediateDirectories: true)
                let source = GRDBHistoryStore(directory: sourceSupport, keyProvider: InMemoryDatabaseKeyProvider())
                defer { source.close() }
                let incoming = ClipboardItem.fixture(id: overwritten.id, text: "incoming zero", copiedAt: Self.baseDate.addingTimeInterval(600))
                try source.upsert(incoming)
                try Revisions.mutate(source, incoming.id) { $0.text = "incoming one" }
                let url = workspace.appendingPathComponent("Incoming.clipbookarchive")
                try ClipBookArchiveService(supportDirectory: sourceSupport).export(
                    itemIDs: [incoming.id],
                    tags: [],
                    to: url,
                    includesRevisionHistory: true,
                    loadBundle: { try source.fetchExportableItemBundle(id: $0, includesRevisions: true) }
                )

                let result = try await Self.runImport(harness, from: url, passphrase: nil).get()
                #expect(result.itemIDs == [overwritten.id])
                #expect(Set(harness.coordinator.sessionUndoEntriesByToken.values.map(\.itemID)) == [untouched.id])
                let liveTokens = Set(harness.coordinator.undoGroupSlots.compactMap { $0 })
                #expect(liveTokens.isSubset(of: Set(harness.coordinator.sessionUndoEntriesByToken.keys)))
            }
        }

        // MARK: Imported revisions over the local limit

        @Test(arguments: [RevisionHistoryLimit.off, .originalOnly, .revisions(5)])
        @MainActor
        func theImportedRevisionsAlertExplainsWhatKeepingAndDeletingDo(localLimit: RevisionHistoryLimit) throws {
            let harness = try Self.makeHarness(limit: localLimit)
            defer { harness.cleanup() }
            let target = RevisionHistoryLimit(rawValue: RevisionHistoryLimit.minimumPresetCovering(intermediateCount: 7))
            #expect(target == .revisions(10))

            let alert = harness.coordinator.makeImportedRevisionsLimitAlert(maxIntermediateRevisions: 7, localLimit: localLimit)
            #expect(alert.alertStyle == .warning)
            #expect(alert.messageText == L10n.string("Some imported items include more modification history than your current setting allows. Do you want to keep it?"))
            #expect(alert.informativeText.contains(target.title))
            if localLimit == .off {
                #expect(alert.informativeText == L10n.string("Keeping it sets Modification history to %@. Otherwise imported original versions and revisions will be deleted.", target.title))
                #expect(alert.informativeText.contains("original versions"))
            } else {
                #expect(alert.informativeText == L10n.string("Keeping it sets Modification history to %@. Otherwise older intermediate revisions will be deleted while keeping each item's original version.", target.title))
                #expect(!alert.informativeText.contains("imported original versions"))
            }
            #expect(alert.buttons.map(\.title) == [L10n.string("Keep Revisions"), L10n.string("Delete")])
            #expect(alert.buttons[1].hasDestructiveAction)

            let unlimitedAlert = harness.coordinator.makeImportedRevisionsLimitAlert(maxIntermediateRevisions: 80, localLimit: localLimit)
            #expect(unlimitedAlert.informativeText.contains(RevisionHistoryLimit.unlimited.title))
        }

        @Test
        @MainActor
        func keepingImportedRevisionsRaisesTheLimitToTheSmallestCoveringPresetAndPersistsItWithoutPruning() throws {
            let harness = try Self.makeHarness()
            defer { harness.cleanup() }
            let item = ClipboardItem.fixture(text: "v0", copiedAt: Self.baseDate)
            try harness.seedHistory([item])
            for step in 1...8 {
                harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "v\(step)")
            }
            let rowsBefore = try Self.revisionRows(harness, item.id)
            #expect(rowsBefore == 8)

            harness.model.forkPreferences.revisionHistoryLimit = RevisionHistoryLimit.revisions(5).rawValue
            harness.coordinator.applyImportedRevisionsLimitDecision(maxIntermediateRevisions: 7, keepRevisions: true)

            #expect(harness.model.forkPreferences.revisionHistoryLimit == RevisionHistoryLimit.revisions(10).rawValue)
            #expect(harness.preferencesStore.loadForkPreferences().revisionHistoryLimit == 10)
            #expect(try Self.revisionRows(harness, item.id) == rowsBefore)
            #expect(!harness.coordinator.sessionUndoEntriesByToken.isEmpty)

            harness.coordinator.applyImportedRevisionsLimitDecision(maxIntermediateRevisions: 60, keepRevisions: true)
            #expect(harness.model.forkPreferences.revisionHistoryLimit == RevisionHistoryLimit.unlimited.rawValue)
            #expect(harness.preferencesStore.loadForkPreferences().revisionHistoryLimit == -1)
            #expect(try Self.revisionRows(harness, item.id) == rowsBefore)
        }

        @Test
        @MainActor
        func deletingImportedRevisionsPrunesToTheLocalLimitKeepsTheOriginalAndPurgesUndo() throws {
            let harness = try Self.makeHarness()
            defer { harness.cleanup() }
            let item = ClipboardItem.fixture(text: "v0", copiedAt: Self.baseDate)
            try harness.seedHistory([item])
            for step in 1...8 {
                harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "v\(step)")
            }
            #expect(!harness.coordinator.sessionUndoEntriesByToken.isEmpty)
            #expect(try Self.revisionRows(harness, item.id) == 8)

            harness.model.forkPreferences.revisionHistoryLimit = RevisionHistoryLimit.revisions(5).rawValue
            harness.coordinator.applyImportedRevisionsLimitDecision(maxIntermediateRevisions: 7, keepRevisions: false)

            #expect(harness.model.forkPreferences.revisionHistoryLimit == 5)
            let summaries = try harness.historyStore.fetchRevisions(for: item.id)
            #expect(summaries.count == 6)
            #expect(summaries.last?.isOriginal == true)
            let original = try harness.historyStore.fetchExportableItemBundle(id: item.id, includesRevisions: true)?.revisions.first
            #expect(original?.text == "v0")
            #expect(harness.currentItem(item.id)?.revisionCount == 6)
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
            #expect(harness.coordinator.undoGroupSlots.compactMap { $0 }.isEmpty)
        }

        @Test
        @MainActor
        func deletingImportedRevisionsWithTheHistoryOffRemovesTheOriginalsToo() throws {
            let harness = try Self.makeHarness()
            defer { harness.cleanup() }
            let item = ClipboardItem.fixture(text: "v0", copiedAt: Self.baseDate)
            try harness.seedHistory([item])
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "v1")
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "v2")
            #expect(try Self.revisionRows(harness, item.id) == 2)

            harness.model.forkPreferences.revisionHistoryLimit = RevisionHistoryLimit.off.rawValue
            harness.coordinator.applyImportedRevisionsLimitDecision(maxIntermediateRevisions: 1, keepRevisions: false)
            #expect(try Self.revisionRows(harness, item.id) == 0)
            #expect(harness.coordinator.sessionUndoEntriesByToken.isEmpty)
        }

        // MARK: Streaming export

        @Test
        @MainActor
        func skippingSensitiveItemsStillExportsAnItemWhoseOnlySensitiveContentIsInItsRevisions() async throws {
            let harness = try Self.makeHarness()
            defer { harness.cleanup() }
            harness.model.forkPreferences.includeRevisionsInExport = true
            let hidden = ClipboardItem.fixture(text: "hidden current", copiedAt: Self.baseDate.addingTimeInterval(300), sensitivity: .sensitive)
            let revisedOnly = ClipboardItem.fixture(text: Self.sensitiveWords, copiedAt: Self.baseDate.addingTimeInterval(200), sensitivity: .sensitive)
            let plain = ClipboardItem.fixture(text: "plain zero", copiedAt: Self.baseDate.addingTimeInterval(100))
            try harness.seedHistory([hidden, revisedOnly, plain])
            harness.coordinator.editContent(try #require(harness.currentItem(revisedOnly.id)), text: "clean current")
            harness.coordinator.setSensitive(false, for: try #require(harness.currentItem(revisedOnly.id)))
            harness.coordinator.editContent(try #require(harness.currentItem(plain.id)), text: "plain one")
            let current = try #require(harness.currentItem(revisedOnly.id))
            #expect(current.sensitivity == .notSensitive)
            #expect(current.holdsSensitiveRevisionContent)

            try await TestSupport.withTemporaryDirectory { workspace in
                let archiveURL = workspace.appendingPathComponent("Skip.clipbookarchive")
                let exported: Result<ClipBookArchiveExportResult, Error> = await withCheckedContinuation { continuation in
                    let started = harness.coordinator.beginExportHistoryArchive(
                        mode: .unencryptedSkippingSensitive,
                        destinationURL: archiveURL,
                        progress: { _ in },
                        completion: { continuation.resume(returning: $0) }
                    )
                    #expect(started)
                }
                #expect(try exported.get().itemCount == 2)

                let extracted = workspace.appendingPathComponent("Extracted", isDirectory: true)
                try SQLiteHistoryStoreAndArchiveTests.CompressedArchiveTests.extract(archiveURL, into: extracted)
                let historyURL = extracted.appendingPathComponent("history.json")
                let historyText = try String(contentsOf: historyURL, encoding: .utf8)
                #expect(!historyText.contains(hidden.id.uuidString))
                #expect(historyText.contains(revisedOnly.id.uuidString))
                #expect(historyText.contains(plain.id.uuidString))
                #expect(!historyText.contains("\"isSensitive\""))
                #expect(!historyText.contains(Self.sensitiveWords))
                #expect(historyText.contains("clean current"))
                let revisions = try SQLiteHistoryStoreAndArchiveTests.CompressedArchiveTests.revisionJSON(inHistoryAt: historyURL)
                #expect(revisions.contains("plain zero"))
                #expect(!revisions.contains(Self.sensitiveWords))
            }
        }

        @Test(arguments: [true, false])
        @MainActor
        func exportingThroughTheCoordinatorFollowsTheIncludeRevisionsPreference(includesRevisions: Bool) async throws {
            let harness = try Self.makeHarness()
            defer { harness.cleanup() }
            harness.model.forkPreferences.includeRevisionsInExport = includesRevisions
            let item = ClipboardItem.fixture(text: "export zero", copiedAt: Self.baseDate)
            try harness.seedHistory([item])
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "export one")
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "export two")

            try await TestSupport.withTemporaryDirectory { workspace in
                let archiveURL = workspace.appendingPathComponent("Out.clipbookarchive")
                var reportedProgress: [ClipBookArchiveProgress] = []
                let exported: Result<ClipBookArchiveExportResult, Error> = await withCheckedContinuation { continuation in
                    let started = harness.coordinator.beginExportHistoryArchive(
                        mode: .unencryptedIncludingSensitive,
                        destinationURL: archiveURL,
                        progress: { reportedProgress.append($0) },
                        completion: { continuation.resume(returning: $0) }
                    )
                    #expect(started)
                }
                #expect(try exported.get().itemCount == 1)
                #expect(reportedProgress.last?.totalItemCount == 1)

                // Read back with the system tool.
                let extracted = workspace.appendingPathComponent("Extracted", isDirectory: true)
                try SQLiteHistoryStoreAndArchiveTests.CompressedArchiveTests.extract(archiveURL, into: extracted)
                let historyText = try String(contentsOf: extracted.appendingPathComponent("history.json"), encoding: .utf8)
                #expect(historyText.contains("\"revisions\"") == includesRevisions)
                #expect(historyText.contains("\"modifiedAt\"") == includesRevisions)
                #expect(historyText.contains("\"lastAction\"") == includesRevisions)
                #expect(historyText.contains("export zero") == includesRevisions)
                #expect(historyText.contains("export two"))

                // And with the importer.
                let destSupport = workspace.appendingPathComponent("Dest", isDirectory: true)
                try FileManager.default.createDirectory(at: destSupport, withIntermediateDirectories: true)
                let dest = GRDBHistoryStore(directory: destSupport, keyProvider: InMemoryDatabaseKeyProvider())
                defer { dest.close() }
                let imported = try ClipBookArchiveService(supportDirectory: destSupport).import(from: archiveURL, into: dest)
                #expect(imported.itemIDs == [item.id])
                let bundle = try #require(try dest.fetchExportableItemBundle(id: item.id, includesRevisions: true))
                #expect(bundle.revisions.map(\.text) == (includesRevisions ? ["export zero", "export one"] : []))
                #expect((bundle.item.modifiedAt != nil) == includesRevisions)
            }
        }
    }
}
