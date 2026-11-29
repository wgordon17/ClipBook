import Foundation

@MainActor
enum HiddenUnicodeCache {
    static var context: HiddenUnicodeContext = .none

    #if DEBUG
    static var scannedUTF16UnitsForTesting = 0
    #endif

    private static let maxTextCacheUTF16Length = 204_096

    private nonisolated final class CachedItemReport: Sendable {
        let text: String
        let report: HiddenUnicodeReport

        init(text: String, report: HiddenUnicodeReport) {
            self.text = text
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

    nonisolated(unsafe) private static let textCache: NSCache<NSString, CachedReport> = {
        let cache = NSCache<NSString, CachedReport>()
        cache.countLimit = 2_000
        cache.totalCostLimit = 8_000_000
        return cache
    }()

    nonisolated static func removeAll() {
        itemCache.removeAllObjects()
        textCache.removeAllObjects()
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
        return report(
            forText: text,
            cacheID: item.id.uuidString,
            context: context,
            cachesResult: shouldCache
        )
    }

    static func report(
        forText text: String,
        cacheID: String,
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
            return scanAndCount(text, context: resolvedContext)
        }
        if let cached = itemCache.object(forKey: key), cached.text == text {
            return cached.report
        }

        let scanned = scanAndCount(text, context: resolvedContext)
        let decodedTagBytes = scanned.findings.reduce(into: 0) { sum, finding in
            if case .tagPayload(let decoded) = finding.rule {
                sum += decoded.utf8.count
            }
        }
        let cost = 64 + (scanned.findings.count + scanned.lookalikes.count) * 48 + decodedTagBytes
        itemCache.setObject(CachedItemReport(text: text, report: scanned), forKey: key, cost: cost)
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
