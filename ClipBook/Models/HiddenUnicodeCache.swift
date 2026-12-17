import Foundation
import os

/// A scan done off the main actor and handed back to `HiddenUnicodeCache`, so its
/// result is cached under the same rules as a scan done in place. It is used only
/// for the exact text and context it was made from.
nonisolated struct HiddenUnicodeScanResult: Sendable {
    let text: String
    let context: HiddenUnicodeContext
    let report: HiddenUnicodeReport
}

nonisolated extension String {
    /// Whether both strings hold the same UTF-8 bytes. `==` compares canonical
    /// equivalence instead, which treats an NFC text and its NFD form, or the Kelvin
    /// sign and `K`, as equal although their scalars and UTF-16 offsets differ.
    func hasSameUTF8(as other: String) -> Bool {
        utf8.count == other.utf8.count && utf8.elementsEqual(other.utf8)
    }
}

/// Runs background scans one at a time, off the actor. Callers asking for the same
/// text (the same UTF-8 bytes) and context while its scan is queued or running share
/// that one scan. A cancelled caller returns nil at once; a job whose callers are all
/// gone before its turn is dropped with its text and skipped.
actor HiddenUnicodeBackgroundScanner {
    static let shared = HiddenUnicodeBackgroundScanner()

    /// Every pass of `HiddenUnicode.scan` reads at most twice `maxScanUTF16Units`
    /// (leading whitespace, then the scanned span, or a URL whose `://` lies inside
    /// the scanned span and whose authority reaches `maxScanUTF16Units` further), plus
    /// a few scalars of lookahead. Text past this bound, with a wide margin, is never
    /// read, so it is not copied.
    nonisolated static let scannedPrefixUTF16Limit = 2 * HiddenUnicode.maxScanUTF16Units + 1_048_576

    /// A job's text and context. Equal keys hold the same UTF-8 bytes; the hash reads
    /// the byte count and a bounded sample from each end, so it costs the same for
    /// any length.
    private nonisolated struct Key: Hashable, Sendable {
        static let sampledBytes = 4_096

        let text: String
        let context: HiddenUnicodeContext

        static func == (lhs: Key, rhs: Key) -> Bool {
            lhs.context == rhs.context && lhs.text.hasSameUTF8(as: rhs.text)
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(context)
            let utf8 = text.utf8
            hasher.combine(utf8.count)
            for byte in utf8.prefix(Self.sampledBytes) {
                hasher.combine(byte)
            }
            for byte in utf8.suffix(Self.sampledBytes) {
                hasher.combine(byte)
            }
        }
    }

    private nonisolated struct Job: Sendable {
        let id: UInt64
        let key: Key
        var waiters: [UInt64: CheckedContinuation<HiddenUnicodeReport?, Never>]
        var isRunning = false
    }

    #if DEBUG
    /// How many scans ran per text hash, so tests can see that callers shared one.
    nonisolated static let runCountsForTesting = OSAllocatedUnfairLock<[Int: Int]>(initialState: [:])
    #endif

    private var jobIDsByKey: [Key: UInt64] = [:]
    private var jobsByID: [UInt64: Job] = [:]
    private var nextID: UInt64 = 0
    private var lastTask: Task<Void, Never>?

    func scan(_ text: String, context: HiddenUnicodeContext) async -> HiddenUnicodeScanResult? {
        guard !Task.isCancelled else {
            return nil
        }
        let key = Key(text: text, context: context)
        nextID += 1
        let waiterID = nextID
        let report = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                addWaiter(waiterID, continuation: continuation, for: key)
            }
        } onCancel: {
            Task {
                await self.removeWaiter(waiterID, for: key)
            }
        }
        guard !Task.isCancelled, let report else {
            return nil
        }
        return HiddenUnicodeScanResult(text: text, context: context, report: report)
    }

    private func addWaiter(
        _ waiterID: UInt64,
        continuation: CheckedContinuation<HiddenUnicodeReport?, Never>,
        for key: Key
    ) {
        if let jobID = jobIDsByKey[key] {
            jobsByID[jobID]?.waiters[waiterID] = continuation
            return
        }
        nextID += 1
        let jobID = nextID
        jobIDsByKey[key] = jobID
        jobsByID[jobID] = Job(id: jobID, key: key, waiters: [waiterID: continuation])
        // The queued task holds only the job's ID, so a dropped job's text is freed
        // before its turn.
        let previous = lastTask
        lastTask = Task.detached(priority: .userInitiated) {
            await previous?.value
            guard let key = await self.startJob(jobID) else {
                return
            }
            let scanned = Self.scannedPrefix(of: key.text)
            #if DEBUG
            Self.runCountsForTesting.withLock { $0[key.text.hashValue, default: 0] += 1 }
            #endif
            let report = HiddenUnicode.scan(scanned, context: key.context)
            await self.finishJob(jobID, report: report)
        }
    }

    /// A cancelled caller gets nil at once. A queued job left without callers is
    /// dropped, so a later caller of the same text starts a new one.
    private func removeWaiter(_ waiterID: UInt64, for key: Key) {
        guard let jobID = jobIDsByKey[key],
              var job = jobsByID[jobID],
              let continuation = job.waiters.removeValue(forKey: waiterID) else {
            return
        }
        continuation.resume(returning: nil)
        if job.waiters.isEmpty && !job.isRunning {
            dropJob(jobID)
        } else {
            jobsByID[jobID] = job
        }
    }

    /// The key of a job that still has callers, now marked as running; nil when the
    /// job was dropped.
    private func startJob(_ jobID: UInt64) -> Key? {
        guard var job = jobsByID[jobID] else {
            return nil
        }
        guard !job.waiters.isEmpty else {
            dropJob(jobID)
            return nil
        }
        job.isRunning = true
        jobsByID[jobID] = job
        return job.key
    }

    private func finishJob(_ jobID: UInt64, report: HiddenUnicodeReport) {
        guard let job = jobsByID[jobID] else {
            return
        }
        dropJob(jobID)
        for continuation in job.waiters.values {
            continuation.resume(returning: report)
        }
    }

    private func dropJob(_ jobID: UInt64) {
        guard let job = jobsByID.removeValue(forKey: jobID) else {
            return
        }
        if jobIDsByKey[job.key] == jobID {
            jobIDsByKey[job.key] = nil
        }
    }

    /// The text up to `scannedPrefixUTF16Limit`, as native UTF-8: text bridged from
    /// an NSString scans much slower. Finding ranges are UTF-16 offsets, so they are
    /// the same for the prefix as for the whole text.
    nonisolated static func scannedPrefix(of text: String) -> String {
        let utf16 = text.utf16
        if var end = utf16.index(utf16.startIndex, offsetBy: scannedPrefixUTF16Limit, limitedBy: utf16.endIndex),
           end < utf16.endIndex {
            if end.samePosition(in: text.unicodeScalars) == nil {
                end = utf16.index(before: end)
            }
            return String(text.unicodeScalars[..<end])
        }
        var native = text
        native.makeContiguousUTF8()
        return native
    }
}

@MainActor
enum HiddenUnicodeCache {
    static var context: HiddenUnicodeContext = .none

    #if DEBUG
    static var scannedUTF16UnitsForTesting = 0
    #endif

    /// Text up to this length is scanned in place on the main actor, as rows already
    /// do with their previews; longer text is scanned in the background.
    static let synchronousScanUTF16Limit = ClipboardItem.textPreviewMaxUTF16Length

    private static let maxTextCacheUTF16Length = 204_096
    private static let largeItemUTF16Threshold = 262_144

    private nonisolated final class CachedItemReport: Sendable {
        let text: String
        let expectedPreview: String?
        let report: HiddenUnicodeReport

        init(text: String, expectedPreview: String? = nil, report: HiddenUnicodeReport) {
            self.text = text
            self.expectedPreview = expectedPreview
            self.report = report
        }
    }

    private nonisolated final class CachedReport: Sendable {
        let report: HiddenUnicodeReport

        init(_ report: HiddenUnicodeReport) {
            self.report = report
        }
    }

    nonisolated(unsafe) private static let itemCache: NSCache<NSString, CachedItemReport> = {
        let cache = NSCache<NSString, CachedItemReport>()
        cache.countLimit = 2_000
        cache.totalCostLimit = 16_000_000
        return cache
    }()

    nonisolated(unsafe) private static let largeItemCache: NSCache<NSString, CachedItemReport> = {
        let cache = NSCache<NSString, CachedItemReport>()
        cache.countLimit = 4
        cache.totalCostLimit = 64_000_000
        return cache
    }()

    nonisolated(unsafe) private static let textCache: NSCache<NSString, CachedReport> = {
        let cache = NSCache<NSString, CachedReport>()
        cache.countLimit = 2_000
        cache.totalCostLimit = 8_000_000
        return cache
    }()

    /// Context signatures that currently have item-cache entries. Bounded by the number of distinct
    /// contexts seen since the last `removeAll()` (normally one or two), unlike a per-item key map.
    nonisolated private static let knownSignatures = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    /// Counts `invalidate(itemID:)` calls per item, so a background scan that started
    /// before an edit saved other text does not cache the text it scanned.
    nonisolated private static let invalidations = OSAllocatedUnfairLock<[UUID: UInt64]>(initialState: [:])

    /// Items whose link check alerted, with the context signatures it alerted under.
    /// They hold no text, and an item leaves when it is invalidated.
    nonisolated private static let alertingLinkSignatures = OSAllocatedUnfairLock<[UUID: Set<String>]>(initialState: [:])

    nonisolated static func invalidationCount(itemID: UUID) -> UInt64 {
        invalidations.withLock { $0[itemID] ?? 0 }
    }

    nonisolated static func removeAll() {
        itemCache.removeAllObjects()
        largeItemCache.removeAllObjects()
        textCache.removeAllObjects()
        knownSignatures.withLock { $0.removeAll() }
        alertingLinkSignatures.withLock { $0.removeAll() }
    }

    /// Remembers that the link check of `itemID` alerted under `context`, so the link
    /// is not checked again in the background after its cached report is evicted.
    nonisolated static func rememberAlertingLink(itemID: UUID, context: HiddenUnicodeContext) {
        alertingLinkSignatures.withLock { $0[itemID, default: []].insert(context.cacheSignature) }
    }

    /// Records the report of a link's background check, remembering an alert, and
    /// returns whether it alerted, so the link's row can be set up again.
    nonisolated static func recordLinkCheck(
        _ report: HiddenUnicodeReport,
        itemID: UUID,
        context: HiddenUnicodeContext
    ) -> Bool {
        guard report.hasAlert else {
            return false
        }
        rememberAlertingLink(itemID: itemID, context: context)
        return true
    }

    nonisolated static func isKnownAlertingLink(itemID: UUID, context: HiddenUnicodeContext) -> Bool {
        alertingLinkSignatures.withLock { $0[itemID]?.contains(context.cacheSignature) ?? false }
    }

    nonisolated static func invalidate(itemID: UUID) {
        invalidations.withLock { $0[itemID, default: 0] &+= 1 }
        alertingLinkSignatures.withLock { _ = $0.removeValue(forKey: itemID) }
        let signatures = knownSignatures.withLock { $0 }
        let id = itemID.uuidString
        for signature in signatures {
            for cacheID in [id, "\(id)/header", "\(id)/preview"] {
                let key = "\(cacheID)\u{1F}\(signature)" as NSString
                itemCache.removeObject(forKey: key)
                largeItemCache.removeObject(forKey: key)
            }
        }
    }

    nonisolated private static func registerSignature(_ signature: String) {
        knownSignatures.withLock { _ = $0.insert(signature) }
    }

    /// The text `report(for:)` checks for `item`, or nil for kinds that hold none.
    static func scannedText(for item: ClipboardItem) -> String? {
        switch item.kind {
        case .image, .color:
            return nil
        case .text, .richText, .link, .email:
            return item.previewText
        case .file:
            guard !item.filePaths.isEmpty else {
                return nil
            }
            return item.filePaths.flatMap { path -> [String] in
                let nsPath = path as NSString
                return [nsPath.deletingLastPathComponent, nsPath.lastPathComponent]
            }.joined(separator: "\n")
        }
    }

    /// Whether the report for `text` under `cacheID` is cached, so asking for it scans nothing.
    static func hasCachedReport(
        forText text: String,
        cacheID: String,
        context: HiddenUnicodeContext? = nil
    ) -> Bool {
        let resolvedContext = context ?? Self.context
        let key = "\(cacheID)\u{1F}\(resolvedContext.cacheSignature)" as NSString
        let cache = text.utf16.count > largeItemUTF16Threshold ? largeItemCache : itemCache
        return cache.object(forKey: key)?.text.hasSameUTF8(as: text) ?? false
    }

    /// The report of a background scan whose text may since have been edited, so
    /// it neither caches the report nor evicts the entries saved after the edit.
    static func uncachedReport(_ scanned: HiddenUnicodeScanResult) -> HiddenUnicodeReport {
        scanAndCount(scanned.text, context: scanned.context, precomputed: scanned)
    }

    /// The text `report(for:)` would scan for `item` when it is too long to scan in
    /// place and no report for it is cached; nil when `report(for:)` is cheap.
    static func textNeedingBackgroundScan(
        for item: ClipboardItem,
        context: HiddenUnicodeContext,
        cachesResult: Bool = true
    ) -> String? {
        guard item.isContentLoaded,
              let text = scannedText(for: item),
              text.utf16.count > synchronousScanUTF16Limit else {
            return nil
        }
        let shouldCache = cachesResult
            && !item.isStoredEncrypted
            && !SensitiveContent.shouldEncryptAtRest(item)
        if shouldCache, hasCachedReport(forText: text, cacheID: item.id.uuidString, context: context) {
            return nil
        }
        return text
    }

    static func report(
        for item: ClipboardItem,
        context: HiddenUnicodeContext? = nil,
        cachesResult: Bool = true,
        precomputed: HiddenUnicodeScanResult? = nil
    ) -> HiddenUnicodeReport {
        guard let text = scannedText(for: item) else {
            return .empty
        }

        let shouldCache = cachesResult
            && !item.isStoredEncrypted
            && !SensitiveContent.shouldEncryptAtRest(item)
        let isUnloadedTruncatedHeader = item.kind != .file
            && !item.isContentLoaded
            && !item.hasCompleteTextPreview
        let resolvedContext = context ?? Self.context
        let loadedCacheID = item.id.uuidString
        let headerCacheID = "\(loadedCacheID)/header"

        if !shouldCache {
            let loadedKey = "\(loadedCacheID)\u{1F}\(resolvedContext.cacheSignature)" as NSString
            let headerKey = "\(headerCacheID)\u{1F}\(resolvedContext.cacheSignature)" as NSString
            itemCache.removeObject(forKey: loadedKey)
            largeItemCache.removeObject(forKey: loadedKey)
            itemCache.removeObject(forKey: headerKey)
            largeItemCache.removeObject(forKey: headerKey)
            return text.isEmpty ? .empty : scanAndCount(text, context: resolvedContext, precomputed: precomputed)
        }

        if isUnloadedTruncatedHeader {
            let headerReport = report(
                forText: text,
                cacheID: headerCacheID,
                expectedPreview: nil,
                context: resolvedContext,
                cachesResult: true,
                precomputed: precomputed
            )
            if !headerReport.hasAlert {
                let loadedKey = "\(loadedCacheID)\u{1F}\(resolvedContext.cacheSignature)" as NSString
                let loadedCached = itemCache.object(forKey: loadedKey) ?? largeItemCache.object(forKey: loadedKey)
                if let loadedCached,
                   loadedCached.expectedPreview == item.textPreview,
                   let alertFinding = loadedCached.report.findings.first(where: { $0.rule.severity == .alert }) {
                    let offWindowFinding = alertFinding.range.location >= text.utf16.count
                        ? alertFinding
                        : HiddenUnicodeFinding(
                            range: NSRange(location: text.utf16.count, length: 0),
                            rule: alertFinding.rule,
                            label: alertFinding.label
                        )
                    return HiddenUnicodeReport(
                        findings: headerReport.findings + [offWindowFinding],
                        lookalikes: headerReport.lookalikes
                    )
                }
            }
            return headerReport
        }

        return report(
            forText: text,
            cacheID: loadedCacheID,
            expectedPreview: item.kind == .file ? nil : item.textPreview,
            context: resolvedContext,
            cachesResult: true,
            precomputed: precomputed
        )
    }

    static func report(
        forText text: String,
        cacheID: String,
        context: HiddenUnicodeContext? = nil,
        cachesResult: Bool = true,
        precomputed: HiddenUnicodeScanResult? = nil
    ) -> HiddenUnicodeReport {
        report(
            forText: text,
            cacheID: cacheID,
            expectedPreview: nil,
            context: context,
            cachesResult: cachesResult,
            precomputed: precomputed
        )
    }

    private static func report(
        forText text: String,
        cacheID: String,
        expectedPreview: String?,
        context: HiddenUnicodeContext? = nil,
        cachesResult: Bool = true,
        precomputed: HiddenUnicodeScanResult? = nil
    ) -> HiddenUnicodeReport {
        guard !text.isEmpty else {
            return .empty
        }
        let resolvedContext = context ?? Self.context
        let key = "\(cacheID)\u{1F}\(resolvedContext.cacheSignature)" as NSString
        guard cachesResult else {
            itemCache.removeObject(forKey: key)
            largeItemCache.removeObject(forKey: key)
            return scanAndCount(text, context: resolvedContext, precomputed: precomputed)
        }
        let isLarge = text.utf16.count > largeItemUTF16Threshold
        let targetCache = isLarge ? largeItemCache : itemCache
        if let cached = targetCache.object(forKey: key), cached.text.hasSameUTF8(as: text) {
            return cached.report
        }

        let scanned = scanAndCount(text, context: resolvedContext, precomputed: precomputed)
        let entry = CachedItemReport(text: text, expectedPreview: expectedPreview, report: scanned)
        registerSignature(resolvedContext.cacheSignature)
        if isLarge {
            itemCache.removeObject(forKey: key)
            largeItemCache.setObject(entry, forKey: key, cost: 1)
        } else {
            largeItemCache.removeObject(forKey: key)
            let decodedTagBytes = scanned.findings.reduce(into: 0) { sum, finding in
                if case .tagPayload(let decoded) = finding.rule {
                    sum += decoded.utf8.count
                }
            }
            let cost = 64 + text.utf8.count + (scanned.findings.count + scanned.lookalikes.count) * 48 + decodedTagBytes
            itemCache.setObject(entry, forKey: key, cost: cost)
        }
        return scanned
    }

    static func report(
        forText text: String,
        context: HiddenUnicodeContext? = nil,
        cachesResult: Bool = true
    ) -> HiddenUnicodeReport {
        guard !text.isEmpty else {
            return .empty
        }
        let resolvedContext = context ?? Self.context
        let shouldCache = cachesResult && text.utf16.count <= maxTextCacheUTF16Length
        if shouldCache {
            let key = "\(resolvedContext.cacheSignature)\u{1F}\(text)" as NSString
            if let cached = textCache.object(forKey: key) {
                return cached.report
            }
            let scanned = scanAndCount(text, context: resolvedContext)
            textCache.setObject(CachedReport(scanned), forKey: key, cost: key.length)
            return scanned
        }
        return scanAndCount(text, context: resolvedContext)
    }

    private static func scanAndCount(
        _ text: String,
        context: HiddenUnicodeContext,
        precomputed: HiddenUnicodeScanResult? = nil
    ) -> HiddenUnicodeReport {
        #if DEBUG
        scannedUTF16UnitsForTesting += text.utf16.count
        #endif
        if let precomputed, precomputed.context == context, precomputed.text.hasSameUTF8(as: text) {
            return precomputed.report
        }
        return HiddenUnicode.scan(text, context: context)
    }
}
