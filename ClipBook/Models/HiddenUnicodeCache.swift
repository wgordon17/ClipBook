import Foundation
import os

@MainActor
enum HiddenUnicodeCache {
    static var context: HiddenUnicodeContext = .none

    #if DEBUG
    static var scannedUTF16UnitsForTesting = 0
    #endif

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

    private static let cachedKeysByItemID = OSAllocatedUnfairLock<[UUID: Set<NSString>]>(initialState: [:])

    nonisolated static func removeAll() {
        itemCache.removeAllObjects()
        largeItemCache.removeAllObjects()
        textCache.removeAllObjects()
        cachedKeysByItemID.withLock { $0.removeAll() }
    }

    nonisolated static func invalidate(itemID: UUID) {
        let keys = cachedKeysByItemID.withLock { $0.removeValue(forKey: itemID) }
        guard let keys else {
            return
        }
        for key in keys {
            itemCache.removeObject(forKey: key)
            largeItemCache.removeObject(forKey: key)
        }
    }

    static func report(
        for item: ClipboardItem,
        context: HiddenUnicodeContext? = nil,
        cachesResult: Bool = true
    ) -> HiddenUnicodeReport {
        let text: String
        switch item.kind {
        case .image, .color:
            return .empty
        case .text, .richText, .link, .email:
            text = item.previewText
        case .file:
            guard !item.filePaths.isEmpty else {
                return .empty
            }
            text = item.filePaths.flatMap { path -> [String] in
                let nsPath = path as NSString
                return [nsPath.deletingLastPathComponent, nsPath.lastPathComponent]
            }.joined(separator: "\n")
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
            return text.isEmpty ? .empty : scanAndCount(text, context: resolvedContext)
        }

        if isUnloadedTruncatedHeader {
            let headerReport = report(
                forText: text,
                cacheID: headerCacheID,
                expectedPreview: nil,
                itemID: item.id,
                context: resolvedContext,
                cachesResult: true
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
            itemID: item.id,
            context: resolvedContext,
            cachesResult: true
        )
    }

    static func report(
        forText text: String,
        cacheID: String,
        context: HiddenUnicodeContext? = nil,
        cachesResult: Bool = true
    ) -> HiddenUnicodeReport {
        report(
            forText: text,
            cacheID: cacheID,
            expectedPreview: nil,
            itemID: nil,
            context: context,
            cachesResult: cachesResult
        )
    }

    private static func report(
        forText text: String,
        cacheID: String,
        expectedPreview: String?,
        itemID: UUID?,
        context: HiddenUnicodeContext? = nil,
        cachesResult: Bool = true
    ) -> HiddenUnicodeReport {
        guard !text.isEmpty else {
            return .empty
        }
        let resolvedContext = context ?? Self.context
        let key = "\(cacheID)\u{1F}\(resolvedContext.cacheSignature)" as NSString
        guard cachesResult else {
            itemCache.removeObject(forKey: key)
            largeItemCache.removeObject(forKey: key)
            return scanAndCount(text, context: resolvedContext)
        }
        let isLarge = text.utf16.count > largeItemUTF16Threshold
        let targetCache = isLarge ? largeItemCache : itemCache
        if let cached = targetCache.object(forKey: key), cached.text == text {
            return cached.report
        }

        let scanned = scanAndCount(text, context: resolvedContext)
        let entry = CachedItemReport(text: text, expectedPreview: expectedPreview, report: scanned)
        if let itemID {
            cachedKeysByItemID.withLock { map in
                map[itemID, default: []].insert(key)
            }
        }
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

    private static func scanAndCount(_ text: String, context: HiddenUnicodeContext) -> HiddenUnicodeReport {
        #if DEBUG
        scannedUTF16UnitsForTesting += text.utf16.count
        #endif
        return HiddenUnicode.scan(text, context: context)
    }
}
