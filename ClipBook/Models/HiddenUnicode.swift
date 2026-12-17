import Foundation

nonisolated enum HiddenUnicodeSeverity: Equatable, Hashable, Sendable {
    case alert
    case visible
}

nonisolated enum HiddenUnicodeRule: Equatable, Hashable, Sendable {
    case bidiOverride
    case unbalancedBidi
    case bidiOutsideRTLText
    case tagPayload(decoded: String)
    case variationSelectorPayload(count: Int)
    case hiddenCharacterInHost
    case mixedScriptHost
    case latinLookalikeInHost
    case wholeScriptLookalikeHost
    case mixedScriptIdentifier
    case invisibleIdentifier
    case zeroWidthPayload(count: Int)
    case invisibleCharacter
    case spacingWatermark
    case controlCharacter

    var severity: HiddenUnicodeSeverity {
        switch self {
        case .bidiOverride,
             .unbalancedBidi,
             .bidiOutsideRTLText,
             .tagPayload,
             .variationSelectorPayload,
             .hiddenCharacterInHost,
             .mixedScriptHost,
             .latinLookalikeInHost,
             .wholeScriptLookalikeHost,
             .mixedScriptIdentifier,
             .invisibleIdentifier,
             .zeroWidthPayload:
            return .alert
        case .invisibleCharacter,
             .spacingWatermark,
             .controlCharacter:
            return .visible
        }
    }

    var isSpan: Bool {
        switch self {
        case .mixedScriptHost,
             .latinLookalikeInHost,
             .wholeScriptLookalikeHost,
             .mixedScriptIdentifier:
            return true
        case .bidiOverride,
             .unbalancedBidi,
             .bidiOutsideRTLText,
             .tagPayload,
             .variationSelectorPayload,
             .hiddenCharacterInHost,
             .invisibleIdentifier,
             .zeroWidthPayload,
             .invisibleCharacter,
             .spacingWatermark,
             .controlCharacter:
            return false
        }
    }

    fileprivate var priorityRank: Int {
        switch self {
        case .bidiOverride: return 11
        case .unbalancedBidi: return 10
        case .bidiOutsideRTLText: return 9
        case .tagPayload: return 8
        case .variationSelectorPayload: return 7
        case .zeroWidthPayload: return 6
        case .invisibleIdentifier: return 5
        case .hiddenCharacterInHost: return 4
        case .invisibleCharacter: return 3
        case .spacingWatermark: return 2
        case .controlCharacter: return 1
        case .mixedScriptHost,
             .latinLookalikeInHost,
             .wholeScriptLookalikeHost,
             .mixedScriptIdentifier:
            return 0
        }
    }
}

nonisolated struct HiddenUnicodeFinding: Equatable, Hashable, Sendable {
    let range: NSRange
    let rule: HiddenUnicodeRule
    let label: String

    var isSpan: Bool {
        rule.isSpan || label.isEmpty
    }
}

nonisolated struct HiddenUnicodeLookalike: Equatable, Hashable, Sendable {
    let range: NSRange
    let script: UnicodeScript
    let ascii: Character
    var isEncodedLabel: Bool = false
}

nonisolated struct HiddenUnicodeReport: Equatable, Sendable {
    var findings: [HiddenUnicodeFinding]
    var lookalikes: [HiddenUnicodeLookalike]

    var hasAlert: Bool {
        findings.contains { $0.rule.severity == .alert }
    }

    var characterFindings: [HiddenUnicodeFinding] {
        findings.filter { !$0.isSpan }
    }

    static let empty = HiddenUnicodeReport(findings: [], lookalikes: [])
}

nonisolated struct HiddenUnicodeDisplay: Equatable {
    struct Token: Equatable {
        let range: NSRange
        let severity: HiddenUnicodeSeverity
        let original: String
        let rule: HiddenUnicodeRule
    }

    struct Span: Equatable {
        enum Kind: Equatable {
            case lookalike(script: UnicodeScript, ascii: Character)
            case encodedLookalike(script: UnicodeScript)
            case hiddenCharacterInHost
        }

        let range: NSRange
        let kind: Kind
    }

    let text: String
    let tokens: [Token]
    let spans: [Span]

    var lookalikeRanges: [NSRange] {
        spans.map(\.range)
    }

    static func make(text: String, report: HiddenUnicodeReport) -> HiddenUnicodeDisplay {
        if report.findings.isEmpty && report.lookalikes.isEmpty {
            return HiddenUnicodeDisplay(text: text, tokens: [], spans: [])
        }

        let charFindings = report.characterFindings.sorted { $0.range.location < $1.range.location }
        let encodedHostSpans = report.findings.filter { $0.isSpan && $0.rule == .hiddenCharacterInHost }

        if charFindings.isEmpty && report.lookalikes.isEmpty && encodedHostSpans.isEmpty {
            return HiddenUnicodeDisplay(text: text, tokens: [], spans: [])
        }

        let nsText = text as NSString
        let fullLength = nsText.length
        var output = ""
        var cursor = 0
        var cumulativeDelta = 0
        var tokens: [Token] = []
        var tokenMappings: [(origStart: Int, origEnd: Int, deltaBefore: Int, deltaAfter: Int)] = []

        if !charFindings.isEmpty {
            tokens.reserveCapacity(charFindings.count)
            tokenMappings.reserveCapacity(charFindings.count)

            for finding in charFindings {
                let start = max(cursor, min(finding.range.location, fullLength))
                let end = max(start, min(NSMaxRange(finding.range), fullLength))
                if start > cursor {
                    output += nsText.substring(with: NSRange(location: cursor, length: start - cursor))
                }
                let original = nsText.substring(with: NSRange(location: start, length: end - start))
                let replacement = "[\(finding.label)]"
                let displayLocation = start + cumulativeDelta
                let replacementLength = replacement.utf16.count
                let deltaAfter = cumulativeDelta + (replacementLength - (end - start))

                output += replacement
                tokens.append(Token(
                    range: NSRange(location: displayLocation, length: replacementLength),
                    severity: finding.rule.severity,
                    original: original,
                    rule: finding.rule
                ))
                tokenMappings.append((
                    origStart: start,
                    origEnd: end,
                    deltaBefore: cumulativeDelta,
                    deltaAfter: deltaAfter
                ))
                cumulativeDelta = deltaAfter
                cursor = end
            }

            if cursor < fullLength {
                output += nsText.substring(with: NSRange(location: cursor, length: fullLength - cursor))
            }
        } else {
            output = text
        }

        func mapStart(_ pos: Int) -> Int {
            guard !tokenMappings.isEmpty else { return pos }
            var lo = 0
            var hi = tokenMappings.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if tokenMappings[mid].origEnd <= pos {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            if lo < tokenMappings.count, tokenMappings[lo].origStart < pos {
                return tokenMappings[lo].origStart + tokenMappings[lo].deltaBefore
            }
            let delta = lo > 0 ? tokenMappings[lo - 1].deltaAfter : 0
            return pos + delta
        }

        func mapEnd(_ pos: Int) -> Int {
            guard !tokenMappings.isEmpty else { return pos }
            var lo = 0
            var hi = tokenMappings.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if tokenMappings[mid].origEnd <= pos {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            if lo < tokenMappings.count, tokenMappings[lo].origStart < pos {
                return tokenMappings[lo].origEnd + tokenMappings[lo].deltaAfter
            }
            let delta = lo > 0 ? tokenMappings[lo - 1].deltaAfter : 0
            return pos + delta
        }

        struct RawSpanCandidate {
            let range: NSRange
            let kind: Span.Kind
            let priority: Int
        }

        var rawCandidates: [RawSpanCandidate] = []
        rawCandidates.reserveCapacity(encodedHostSpans.count + report.lookalikes.count)

        for finding in encodedHostSpans {
            rawCandidates.append(RawSpanCandidate(
                range: finding.range,
                kind: .hiddenCharacterInHost,
                priority: 0
            ))
        }
        for lookalike in report.lookalikes {
            let kind: Span.Kind = lookalike.isEncodedLabel
                ? .encodedLookalike(script: lookalike.script)
                : .lookalike(script: lookalike.script, ascii: lookalike.ascii)
            rawCandidates.append(RawSpanCandidate(
                range: lookalike.range,
                kind: kind,
                priority: 1
            ))
        }

        rawCandidates.sort { lhs, rhs in
            if lhs.range.location != rhs.range.location {
                return lhs.range.location < rhs.range.location
            }
            if lhs.range.length != rhs.range.length {
                return lhs.range.length < rhs.range.length
            }
            return lhs.priority < rhs.priority
        }

        var spans: [Span] = []
        spans.reserveCapacity(rawCandidates.count)
        var lastMappedRange: NSRange?

        for candidate in rawCandidates {
            let mappedStart = mapStart(candidate.range.location)
            let mappedEnd = mapEnd(NSMaxRange(candidate.range))
            let mappedRange = NSRange(location: mappedStart, length: max(0, mappedEnd - mappedStart))
            if mappedRange == lastMappedRange {
                continue
            }
            spans.append(Span(range: mappedRange, kind: candidate.kind))
            lastMappedRange = mappedRange
        }

        return HiddenUnicodeDisplay(text: output, tokens: tokens, spans: spans)
    }
}

nonisolated struct HiddenUnicodeContext: Hashable, Sendable {
    let expectedScripts: Set<UnicodeScript>
    let languageCodes: Set<String>
    let cacheSignature: String

    static let none = HiddenUnicodeContext(expectedScripts: [], languageCodes: [])

    init(expectedScripts: Set<UnicodeScript>, languageCodes: Set<String>) {
        self.expectedScripts = expectedScripts
        self.languageCodes = languageCodes
        let scripts = expectedScripts.map { String($0.rawValue) }.sorted().joined(separator: ",")
        let langs = languageCodes.sorted().joined(separator: ",")
        self.cacheSignature = "\(scripts)|\(langs)"
    }
}

nonisolated enum HiddenUnicode {
    static let maxScanUTF16Units = 8_388_608
    private static let maxTagPayloadDecodedScalars = 256
    private static let maxBidiDepth = 125

    static func isInvisibleScalar(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if (0x180B...0x180D).contains(v) || v == 0x180F {
            return false
        }
        if v == 0x180E || v == 0x2800 || (0xFFF9...0xFFFB).contains(v) {
            return true
        }
        return UnicodeData.isDefaultIgnorable(v)
    }

    static func label(for scalarValue: UInt32) -> String {
        if let name = staticLabels[scalarValue] {
            return name
        }
        if (0xFE00...0xFE0F).contains(scalarValue) {
            return "VS\(scalarValue - 0xFE00 + 1)"
        }
        if (0xE0100...0xE01EF).contains(scalarValue) {
            return "VS\(scalarValue - 0xE0100 + 17)"
        }
        return String(format: "U+%04X", scalarValue)
    }

    private static let staticLabels: [UInt32: String] = [
        0x0000: "NUL", 0x0001: "SOH", 0x0002: "STX", 0x0003: "ETX",
        0x0004: "EOT", 0x0005: "ENQ", 0x0006: "ACK", 0x0007: "BEL",
        0x0008: "BS",  0x000B: "VT",  0x000C: "FF",  0x000E: "SO",
        0x000F: "SI",  0x0010: "DLE", 0x0011: "DC1", 0x0012: "DC2",
        0x0013: "DC3", 0x0014: "DC4", 0x0015: "NAK", 0x0016: "SYN",
        0x0017: "ETB", 0x0018: "CAN", 0x0019: "EOM", 0x001A: "SUB",
        0x001B: "ESC", 0x001C: "FS",  0x001D: "GS",  0x001E: "RS",
        0x001F: "US",  0x007F: "DEL", 0x0085: "NEL", 0x00A0: "NBSP",
        0x00AD: "SHY", 0x034F: "CGJ", 0x061C: "ALM", 0x180E: "MVS",
        0x200B: "ZWSP", 0x200C: "ZWNJ", 0x200D: "ZWJ",
        0x200E: "LRM", 0x200F: "RLM",
        0x202A: "LRE", 0x202B: "RLE", 0x202C: "PDF", 0x202D: "LRO", 0x202E: "RLO",
        0x202F: "NNBSP", 0x205F: "MMSP", 0x2060: "WJ",
        0x2066: "LRI", 0x2067: "RLI", 0x2068: "FSI", 0x2069: "PDI",
        0xFEFF: "BOM"
    ]

    static func mergeFindings(_ findings: [HiddenUnicodeFinding]) -> [HiddenUnicodeFinding] {
        guard !findings.isEmpty else {
            return []
        }

        let sorted = findings.sorted { lhs, rhs in
            if lhs.range.location != rhs.range.location {
                return lhs.range.location < rhs.range.location
            }
            if lhs.range.length != rhs.range.length {
                return lhs.range.length < rhs.range.length
            }
            if lhs.isSpan != rhs.isSpan {
                return !lhs.isSpan
            }
            if lhs.rule.priorityRank != rhs.rule.priorityRank {
                return lhs.rule.priorityRank > rhs.rule.priorityRank
            }
            return lhs.label < rhs.label
        }

        var result: [HiddenUnicodeFinding] = []
        result.reserveCapacity(sorted.count)
        var seenSpans: Set<HiddenUnicodeFinding> = []
        var lastChar: HiddenUnicodeFinding?

        for finding in sorted {
            if finding.isSpan {
                if seenSpans.insert(finding).inserted {
                    result.append(finding)
                }
                continue
            }

            if let prev = lastChar {
                if finding.range == prev.range {
                    // Sorted by priorityRank descending, so `prev` is already >= `finding`.
                    continue
                }
                assert(
                    finding.range.location >= NSMaxRange(prev.range),
                    "Character findings must not partially overlap: \(prev) vs \(finding)"
                )
            }
            result.append(finding)
            lastChar = finding
        }

        return result
    }

    private enum FastScanClassification {
        case safeASCIIPlain
        case safeASCIIWithHostsOrPercent
        case needsFullScan
    }

    static func scan(_ text: String, context: HiddenUnicodeContext) -> HiddenUnicodeReport {
        switch fastScanClassification(text) {
        case .safeASCIIPlain:
            return .empty
        case .safeASCIIWithHostsOrPercent:
            let (findings, lookalikes) = HiddenUnicodeHomoglyphs.scan(
                text,
                context: context,
                scannerFindings: []
            )
            return HiddenUnicodeReport(findings: mergeFindings(findings), lookalikes: lookalikes)
        case .needsFullScan:
            var state = ScannerState()
            state.scan(text)
            let scannerFindings = state.finish()
            let (findings, lookalikes) = HiddenUnicodeHomoglyphs.scan(
                text,
                context: context,
                scannerFindings: scannerFindings
            )
            return HiddenUnicodeReport(findings: mergeFindings(findings), lookalikes: lookalikes)
        }
    }

    static func scanScalarsOnly(_ text: String) -> [HiddenUnicodeFinding] {
        var state = ScannerState()
        state.scan(text)
        let findings = state.finish().filter { $0.rule != .spacingWatermark }
        return mergeFindings(findings)
    }

    nonisolated static func removingHiddenCharacters(from text: String) -> String {
        var current = text
        for _ in 0..<2 {
            let report = scan(current, context: .none)
            let ranges = report.findings
                .filter { !$0.isSpan && isStrippableRule($0.rule) }
                .map(\.range)
                .sorted { $0.location < $1.location }
            guard !ranges.isEmpty else {
                break
            }
            let mutable = NSMutableString(string: current)
            for range in ranges.reversed() {
                mutable.replaceCharacters(in: range, with: "")
            }
            current = mutable as String
        }
        return current
    }

    private static func isStrippableRule(_ rule: HiddenUnicodeRule) -> Bool {
        switch rule {
        case .bidiOverride,
             .unbalancedBidi,
             .bidiOutsideRTLText,
             .tagPayload,
             .variationSelectorPayload,
             .zeroWidthPayload,
             .hiddenCharacterInHost,
             .invisibleIdentifier,
             .invisibleCharacter:
            return true
        case .mixedScriptHost,
             .latinLookalikeInHost,
             .wholeScriptLookalikeHost,
             .mixedScriptIdentifier,
             .spacingWatermark,
             .controlCharacter:
            return false
        }
    }

    private static func fastScanClassification(_ text: String) -> FastScanClassification {
        var hasPercent = false
        var hasSchemeSep = false
        var hasXN = false
        var schemeState = 0
        var xnState = 0

        @inline(__always)
        func step(_ b: UInt8) -> Bool {
            if !isSafeASCIIByte(b) {
                return false
            }
            if b == 0x25 {
                hasPercent = true
            }
            if !hasSchemeSep {
                if b == 0x3A {
                    schemeState = 1
                } else if b == 0x2F {
                    if schemeState == 1 {
                        schemeState = 2
                    } else if schemeState == 2 {
                        hasSchemeSep = true
                        schemeState = 0
                    } else {
                        schemeState = 0
                    }
                } else {
                    schemeState = 0
                }
            }
            if !hasXN {
                let lower = (b >= 0x41 && b <= 0x5A) ? (b + 0x20) : b
                switch xnState {
                case 0:
                    xnState = (lower == 0x78) ? 1 : 0
                case 1:
                    xnState = (lower == 0x6E) ? 2 : ((lower == 0x78) ? 1 : 0)
                case 2:
                    xnState = (lower == 0x2D) ? 3 : ((lower == 0x78) ? 1 : 0)
                case 3:
                    if lower == 0x2D {
                        hasXN = true
                        xnState = 0
                    } else {
                        xnState = (lower == 0x78) ? 1 : 0
                    }
                default:
                    xnState = 0
                }
            }
            return true
        }

        @inline(__always)
        func isASCIIWhitespace(_ b: UInt8) -> Bool {
            b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D
        }

        let fastResult: FastScanClassification? = text.utf8.withContiguousStorageIfAvailable { buffer in
            var i = 0
            let leadingLimit = min(buffer.count, maxScanUTF16Units)
            while i < leadingLimit, isASCIIWhitespace(buffer[i]) {
                i += 1
            }
            let postLimit = min(buffer.count, i + maxScanUTF16Units)
            while i < postLimit {
                if !step(buffer[i]) {
                    return .needsFullScan
                }
                i += 1
            }
            return (hasXN || (hasSchemeSep && hasPercent)) ? .safeASCIIWithHostsOrPercent : .safeASCIIPlain
        }
        if let fastResult {
            return fastResult
        }

        var inLeadingWS = true
        var leadingCount = 0
        var postCount = 0
        for b in text.utf8 {
            if inLeadingWS {
                if leadingCount < maxScanUTF16Units && isASCIIWhitespace(b) {
                    leadingCount += 1
                    continue
                }
                inLeadingWS = false
            }
            if postCount >= maxScanUTF16Units {
                break
            }
            if !step(b) {
                return .needsFullScan
            }
            postCount += 1
        }
        return (hasXN || (hasSchemeSep && hasPercent)) ? .safeASCIIWithHostsOrPercent : .safeASCIIPlain
    }

    @inline(__always)
    private static func isSafeASCIIByte(_ b: UInt8) -> Bool {
        (b >= 0x20 && b <= 0x7E) || b == 0x09 || b == 0x0A || b == 0x0D
    }
}

// MARK: - Scalar Scanner Implementation

private nonisolated extension HiddenUnicode {
    struct ScalarEntry {
        let value: UInt32
        let utf16Offset: Int32
    }

    enum CandidateKind {
        case bidi(UInt32)
        case directionalMark(UInt32)
        case hangulFiller(UInt32)
    }

    struct LineCandidate {
        let scalarIndex: Int
        let range: NSRange
        let label: String
        let kind: CandidateKind
        var resolvedRule: HiddenUnicodeRule?
    }

    struct BidiStackEntry {
        let candidateIndex: Int
        let scalar: UInt32
        let isIsolate: Bool
        let isOverride: Bool
    }

    struct BalancedBidiPair {
        let openerCandidateIndex: Int
        let closerCandidateIndex: Int
        let openerScalar: UInt32
    }

    struct PendingScalarItem {
        enum Kind {
            case tagScalar(UInt32)
            case variationSelector(UInt32)
            case otherInvisible(UInt32)
            case nonCoalescing(rule: HiddenUnicodeRule, label: String, range: NSRange)
        }

        let range: NSRange
        let value: UInt32
        let kind: Kind
    }

    struct ScannerState {
        var allFindings: [HiddenUnicodeFinding] = []
        var spacingWatermarkCandidates: [(range: NSRange, label: String)] = []

        // Item-wide buffering for tag, variation-selector and zero-width payloads
        var pendingScalarItems: [PendingScalarItem] = []
        var nonFlagTagScalarCount = 0

        // Per-line state
        var lineScalars: [ScalarEntry] = []
        var lineCandidates: [LineCandidate] = []
        var lineHasRTLLetter = false
        var lineHasRTLCharacter = false
        var lineHasHangulLetter = false
        var lineHasHangulFiller = false

        // Per-line state for spacing-watermark detection
        var currentWordLetterCount = 0
        var lastNonMarkWasLetter = false
        var pendingSpacingCandidate: (range: NSRange, label: String)?
        var awaitingLetterSpacingCandidates: [(range: NSRange, label: String)] = []

        mutating func scan(_ text: String) {
            let scalars = text.unicodeScalars
            var index = scalars.startIndex
            var utf16Offset = 0

            var skippedLeadingUTF16 = 0
            while index < scalars.endIndex, skippedLeadingUTF16 < HiddenUnicode.maxScanUTF16Units {
                let scalar = scalars[index]
                let value = scalar.value
                guard value <= 0x3000,
                      scalar.properties.isWhitespace,
                      value != 0x0B, value != 0x0C, value != 0x85 else {
                    break
                }
                let len = scalar.utf16.count
                if skippedLeadingUTF16 + len > HiddenUnicode.maxScanUTF16Units {
                    break
                }
                skippedLeadingUTF16 += len
                utf16Offset += len
                index = scalars.index(after: index)
            }

            let scanEndUTF16 = utf16Offset + HiddenUnicode.maxScanUTF16Units
            while index < scalars.endIndex, utf16Offset < scanEndUTF16 {
                let scalar = scalars[index]
                let value = scalar.value
                let len = scalar.utf16.count
                let nextIndex = scalars.index(after: index)
                let nextScalar = nextIndex < scalars.endIndex ? scalars[nextIndex] : nil

                if value == 0x0D {
                    // CRLF as single line break
                    if let nextScalar, nextScalar.value == 0x0A {
                        resolveCurrentLine()
                        utf16Offset += len + nextScalar.utf16.count
                        index = scalars.index(after: nextIndex)
                        continue
                    } else {
                        resolveCurrentLine()
                        utf16Offset += len
                        index = nextIndex
                        continue
                    }
                } else if value == 0x0A || value == 0x2028 || value == 0x2029 {
                    resolveCurrentLine()
                    utf16Offset += len
                    index = nextIndex
                    continue
                } else if isLineEndingControl(value) {
                    let range = NSRange(location: utf16Offset, length: len)
                    let label = HiddenUnicode.label(for: value)
                    pendingScalarItems.append(PendingScalarItem(range: range, value: value, kind: .nonCoalescing(rule: .controlCharacter, label: label, range: range)))
                    resolveCurrentLine()
                    utf16Offset += len
                    index = nextIndex
                    continue
                }

                if value == 0x1F3F4, let flagEnd = matchValidFlagSequence(scalars: scalars, startIndex: index, currentUTF16: utf16Offset) {
                    // Process U+1F3F4 itself for line state (not a letter/mark)
                    trackSpacingWatermarkCandidate(value: value, utf16Offset: utf16Offset, nextValue: nextScalar?.value)
                    lineScalars.append(ScalarEntry(value: value, utf16Offset: Int32(utf16Offset)))
                    // Consume the flag tag scalars as exempt
                    var flagCursor = nextIndex
                    var flagUTF16 = utf16Offset + len
                    while flagCursor < flagEnd.endIndex, flagUTF16 < scanEndUTF16 {
                        let flagScalar = scalars[flagCursor]
                        let flagScalarLength = flagScalar.utf16.count
                        lineScalars.append(ScalarEntry(value: flagScalar.value, utf16Offset: Int32(flagUTF16)))
                        flagUTF16 += flagScalarLength
                        flagCursor = scalars.index(after: flagCursor)
                    }
                    utf16Offset = flagUTF16
                    index = flagCursor
                    continue
                }

                let scalarIdxInLine = lineScalars.count
                lineScalars.append(ScalarEntry(value: value, utf16Offset: Int32(utf16Offset)))

                let isLetter = UnicodeData.isLetter(value)
                let isMark = !isLetter && UnicodeData.isMark(value)

                if isLetter {
                    currentWordLetterCount += 1
                    lastNonMarkWasLetter = true
                    if !awaitingLetterSpacingCandidates.isEmpty {
                        spacingWatermarkCandidates.append(contentsOf: awaitingLetterSpacingCandidates)
                        awaitingLetterSpacingCandidates.removeAll(keepingCapacity: true)
                    }
                } else if !isMark {
                    trackSpacingWatermarkCandidate(value: value, utf16Offset: utf16Offset, nextValue: nextScalar?.value)
                }

                if value >= 0x0590 {
                    if let script = UnicodeData.script(of: value) {
                        if !UnicodeData.isDefaultIgnorable(value), UnicodeData.rtlScripts.contains(script) {
                            if isLetter {
                                lineHasRTLLetter = true
                                lineHasRTLCharacter = true
                            }
                        } else if script == .hangul, isLetter, !isHangulFiller(value) {
                            lineHasHangulLetter = true
                        }
                    }
                }

                let range = NSRange(location: utf16Offset, length: len)

                // Bidi controls, directional marks and Hangul fillers wait for end-of-line resolution; the rest are buffered for item-wide resolution
                if isControlCharacterScalar(value) {
                    let label = HiddenUnicode.label(for: value)
                    pendingScalarItems.append(PendingScalarItem(range: range, value: value, kind: .nonCoalescing(rule: .controlCharacter, label: label, range: range)))
                } else if isBidiControl(value) {
                    lineCandidates.append(LineCandidate(
                        scalarIndex: scalarIdxInLine,
                        range: range,
                        label: HiddenUnicode.label(for: value),
                        kind: .bidi(value),
                        resolvedRule: nil
                    ))
                } else if isDirectionalMark(value) {
                    if value == 0x200F || value == 0x061C {
                        lineHasRTLCharacter = true
                    }
                    lineCandidates.append(LineCandidate(
                        scalarIndex: scalarIdxInLine,
                        range: range,
                        label: HiddenUnicode.label(for: value),
                        kind: .directionalMark(value),
                        resolvedRule: nil
                    ))
                } else if isHangulFiller(value) {
                    lineHasHangulFiller = true
                    lineCandidates.append(LineCandidate(
                        scalarIndex: scalarIdxInLine,
                        range: range,
                        label: HiddenUnicode.label(for: value),
                        kind: .hangulFiller(value),
                        resolvedRule: nil
                    ))
                } else if isTagScalar(value) {
                    nonFlagTagScalarCount += 1
                    pendingScalarItems.append(PendingScalarItem(range: range, value: value, kind: .tagScalar(value)))
                } else if isVariationSelector(value) {
                    if !isExemptSingleVariationSelector(value, lineIndex: scalarIdxInLine, nextValue: nextScalar?.value) {
                        pendingScalarItems.append(PendingScalarItem(range: range, value: value, kind: .variationSelector(value)))
                    }
                } else if HiddenUnicode.isInvisibleScalar(scalar) {
                    if !isExemptOtherInvisible(value, lineIndex: scalarIdxInLine, scalars: scalars, nextIndex: nextIndex, nextValue: nextScalar?.value) {
                        if value == 0x2800 {
                            pendingScalarItems.append(PendingScalarItem(
                                range: range,
                                value: value,
                                kind: .nonCoalescing(rule: .invisibleCharacter, label: HiddenUnicode.label(for: value), range: range)
                            ))
                        } else {
                            pendingScalarItems.append(PendingScalarItem(range: range, value: value, kind: .otherInvisible(value)))
                        }
                    }
                }

                utf16Offset += len
                index = nextIndex
            }

            resolveCurrentLine()
        }

        private mutating func trackSpacingWatermarkCandidate(value v: UInt32, utf16Offset: Int, nextValue: UInt32?) {
            if let pending = pendingSpacingCandidate {
                awaitingLetterSpacingCandidates.append(pending)
                pendingSpacingCandidate = nil
            }
            if isSpacingWatermarkScalar(v),
               lastNonMarkWasLetter,
               currentWordLetterCount >= 4,
               let nextValue,
               UnicodeData.isLetter(nextValue) {
                pendingSpacingCandidate = (range: NSRange(location: utf16Offset, length: 1), label: HiddenUnicode.label(for: v))
            }
            currentWordLetterCount = 0
            lastNonMarkWasLetter = false
        }

        private func matchValidFlagSequence(
            scalars: String.UnicodeScalarView,
            startIndex: String.UnicodeScalarView.Index,
            currentUTF16: Int
        ) -> (endIndex: String.UnicodeScalarView.Index, ())? {
            var cursor = scalars.index(after: startIndex)
            var count = 0
            while cursor < scalars.endIndex, count < 6 {
                let v = scalars[cursor].value
                if (0xE0030...0xE0039).contains(v) || (0xE0061...0xE007A).contains(v) {
                    count += 1
                    cursor = scalars.index(after: cursor)
                } else {
                    break
                }
            }
            guard (5...6).contains(count), cursor < scalars.endIndex, scalars[cursor].value == 0xE007F else {
                return nil
            }
            return (scalars.index(after: cursor), ())
        }

        // MARK: - Exemptions That Produce No Token

        private func isExemptSingleVariationSelector(_ v: UInt32, lineIndex: Int, nextValue: UInt32?) -> Bool {
            // Adjacent to another variation selector: runs of 2+ are handled as a variation-selector payload, not as a single-selector exemption
            if lineIndex > 0, isVariationSelector(lineScalars[lineIndex - 1].value) {
                return false
            }
            if let nextValue, isVariationSelector(nextValue) {
                return false
            }

            guard lineIndex > 0 else {
                return false
            }
            let prev = lineScalars[lineIndex - 1].value

            if v == 0xFE0E || v == 0xFE0F {
                if prev > 0x7F, UnicodeData.isEmoji(prev) {
                    return true
                }
                if (0x30...0x39).contains(prev) || prev == 0x23 || prev == 0x2A,
                   nextValue == 0x20E3 {
                    return true
                }
            }

            if (0xE0100...0xE01EF).contains(v) || (0xFE00...0xFE02).contains(v) {
                if UnicodeData.script(of: prev) == .han {
                    return true
                }
            }

            return false
        }

        private func isExemptOtherInvisible(
            _ v: UInt32,
            lineIndex: Int,
            scalars: String.UnicodeScalarView,
            nextIndex: String.UnicodeScalarView.Index,
            nextValue: UInt32?
        ) -> Bool {
            if v == 0xFEFF {
                return false
            }

            // ZWNJ (0x200C) / ZWJ (0x200D)
            if v == 0x200C || v == 0x200D {
                @inline(__always)
                func isSkippableContextualMark(_ markValue: UInt32) -> Bool {
                    guard !UnicodeData.isDefaultIgnorable(markValue),
                          UnicodeData.isMark(markValue),
                          let script = UnicodeData.script(of: markValue) else {
                        return false
                    }
                    return script == .inherited || UnicodeData.brahmicScripts.contains(script)
                }

                // Walk forward skipping Inherited or Brahmic non-default-ignorable marks (e.g. Virama)
                var fwdIdx = nextIndex
                while fwdIdx < scalars.endIndex, isSkippableContextualMark(scalars[fwdIdx].value) {
                    fwdIdx = scalars.index(after: fwdIdx)
                }
                if fwdIdx < scalars.endIndex {
                    let followingLetterValue = scalars[fwdIdx].value
                    if UnicodeData.isLetter(followingLetterValue),
                       let nextScript = UnicodeData.script(of: followingLetterValue),
                       UnicodeData.arabicScripts.contains(nextScript) || UnicodeData.brahmicScripts.contains(nextScript) {
                        // Walk back skipping Inherited or Brahmic non-default-ignorable marks
                        var j = lineIndex - 1
                        while j >= 0, isSkippableContextualMark(lineScalars[j].value) {
                            j -= 1
                        }
                        if j >= 0 {
                            let precedingValue = lineScalars[j].value
                            if UnicodeData.isLetter(precedingValue),
                               let prevScript = UnicodeData.script(of: precedingValue),
                               UnicodeData.arabicScripts.contains(prevScript) || UnicodeData.brahmicScripts.contains(prevScript) {
                                return true
                            }
                        }
                    }
                }

                // ZWJ between Extended_Pictographic (allowing one skin tone modifier or VS16 before ZWJ)
                if v == 0x200D, let nextValue, UnicodeData.isExtendedPictographic(nextValue) {
                    var j = lineIndex - 1
                    if j >= 0 {
                        let precedingValue = lineScalars[j].value
                        if (0x1F3FB...0x1F3FF).contains(precedingValue) || precedingValue == 0xFE0F {
                            j -= 1
                        }
                    }
                    if j >= 0, UnicodeData.isExtendedPictographic(lineScalars[j].value) {
                        return true
                    }
                }

                return false
            }

            // U+2800 adjacent to another Braille pattern (0x2800...0x28FF)
            if v == 0x2800 {
                if lineIndex > 0, (0x2800...0x28FF).contains(lineScalars[lineIndex - 1].value) {
                    return true
                }
                if let nextValue, (0x2800...0x28FF).contains(nextValue) {
                    return true
                }
                return false
            }

            // U+180E between two Mongolian letters
            if v == 0x180E {
                if lineIndex > 0, let nextValue {
                    let precedingValue = lineScalars[lineIndex - 1].value
                    if UnicodeData.isLetter(precedingValue), UnicodeData.isLetter(nextValue),
                       UnicodeData.script(of: precedingValue) == .mongolian,
                       UnicodeData.script(of: nextValue) == .mongolian {
                        return true
                    }
                }
                return false
            }

            return false
        }

        // MARK: - Line Resolution (bidi controls, Hangul fillers, spacing watermark state)

        private mutating func resolveCurrentLine() {
            defer {
                lineScalars.removeAll(keepingCapacity: true)
                lineCandidates.removeAll(keepingCapacity: true)
                lineHasRTLLetter = false
                lineHasRTLCharacter = false
                lineHasHangulLetter = false
                lineHasHangulFiller = false
                currentWordLetterCount = 0
                lastNonMarkWasLetter = false
                pendingSpacingCandidate = nil
                awaitingLetterSpacingCandidates.removeAll(keepingCapacity: true)
            }

            guard !lineCandidates.isEmpty else {
                return
            }

            // 1. Bidi stack simulation (overrides and unbalanced embeddings/isolates)
            var bidiStack: [BidiStackEntry] = []
            var balancedPairs: [BalancedBidiPair] = []
            var overflowIsolateCount = 0
            var overflowEmbeddingCount = 0

            // Track RLM/ALM before digit with no RTL letter (A3c)
            var pendingRLMOrALMIndices: [Int] = []
            var candidateLookupByScalarIdx: [Int: Int] = [:]
            for (cIdx, cand) in lineCandidates.enumerated() {
                candidateLookupByScalarIdx[cand.scalarIndex] = cIdx
            }

            for (sIdx, entry) in lineScalars.enumerated() {
                let v = entry.value
                if !lineHasRTLLetter {
                    if UnicodeData.isDecimalDigit(v) {
                        for cIdx in pendingRLMOrALMIndices {
                            lineCandidates[cIdx].resolvedRule = .bidiOutsideRTLText
                        }
                        pendingRLMOrALMIndices.removeAll(keepingCapacity: true)
                    } else if UnicodeData.isLetter(v) {
                        pendingRLMOrALMIndices.removeAll(keepingCapacity: true)
                    }
                }

                guard let cIdx = candidateLookupByScalarIdx[sIdx] else {
                    continue
                }

                switch lineCandidates[cIdx].kind {
                case .directionalMark(let dv):
                    if !lineHasRTLLetter, (dv == 0x200F || dv == 0x061C) {
                        pendingRLMOrALMIndices.append(cIdx)
                    }

                case .bidi(let bv):
                    if bv == 0x2066 || bv == 0x2067 || bv == 0x2068 {
                        // Isolate opener
                        if bidiStack.count < HiddenUnicode.maxBidiDepth && overflowIsolateCount == 0 {
                            bidiStack.append(BidiStackEntry(candidateIndex: cIdx, scalar: bv, isIsolate: true, isOverride: false))
                        } else {
                            overflowIsolateCount += 1
                            lineCandidates[cIdx].resolvedRule = .unbalancedBidi
                        }
                    } else if bv == 0x202A || bv == 0x202B || bv == 0x202D || bv == 0x202E {
                        // Embedding / override opener
                        let isOverride = (bv == 0x202D || bv == 0x202E)
                        if bidiStack.count < HiddenUnicode.maxBidiDepth && overflowIsolateCount == 0 && overflowEmbeddingCount == 0 {
                            bidiStack.append(BidiStackEntry(candidateIndex: cIdx, scalar: bv, isIsolate: false, isOverride: isOverride))
                        } else {
                            if overflowIsolateCount == 0 {
                                overflowEmbeddingCount += 1
                            }
                            lineCandidates[cIdx].resolvedRule = isOverride ? .bidiOverride : .unbalancedBidi
                        }
                    } else if bv == 0x202C {
                        // PDF
                        if overflowIsolateCount > 0 {
                            lineCandidates[cIdx].resolvedRule = .unbalancedBidi
                        } else if overflowEmbeddingCount > 0 {
                            overflowEmbeddingCount -= 1
                            lineCandidates[cIdx].resolvedRule = .unbalancedBidi
                        } else if let top = bidiStack.last, !top.isIsolate {
                            bidiStack.removeLast()
                            if top.isOverride {
                                lineCandidates[top.candidateIndex].resolvedRule = .bidiOverride
                                lineCandidates[cIdx].resolvedRule = .bidiOverride
                            } else {
                                balancedPairs.append(BalancedBidiPair(
                                    openerCandidateIndex: top.candidateIndex,
                                    closerCandidateIndex: cIdx,
                                    openerScalar: top.scalar
                                ))
                            }
                        } else {
                            lineCandidates[cIdx].resolvedRule = .unbalancedBidi
                        }
                    } else if bv == 0x2069 {
                        // PDI
                        if overflowIsolateCount > 0 {
                            overflowIsolateCount -= 1
                            lineCandidates[cIdx].resolvedRule = .unbalancedBidi
                        } else if let isoPos = bidiStack.lastIndex(where: { $0.isIsolate }) {
                            overflowEmbeddingCount = 0
                            for i in (isoPos + 1)..<bidiStack.count {
                                let openEntry = bidiStack[i]
                                lineCandidates[openEntry.candidateIndex].resolvedRule = openEntry.isOverride ? .bidiOverride : .unbalancedBidi
                            }
                            let iso = bidiStack[isoPos]
                            bidiStack.removeSubrange(isoPos..<bidiStack.count)
                            balancedPairs.append(BalancedBidiPair(
                                openerCandidateIndex: iso.candidateIndex,
                                closerCandidateIndex: cIdx,
                                openerScalar: iso.scalar
                            ))
                        } else {
                            lineCandidates[cIdx].resolvedRule = .unbalancedBidi
                        }
                    }

                case .hangulFiller:
                    break
                }
            }

            // Unclosed openers on stack at line end
            for openEntry in bidiStack {
                lineCandidates[openEntry.candidateIndex].resolvedRule = openEntry.isOverride ? .bidiOverride : .unbalancedBidi
            }

            // 2. Compute code-like & quote spans only when needed
            var isCodeLike = false
            var quoteSpans: [(start: Int, end: Int)] = []
            if !balancedPairs.isEmpty || lineHasHangulFiller {
                isCodeLike = computeIsCodeLike()
                if !isCodeLike && !balancedPairs.isEmpty && lineHasRTLCharacter {
                    quoteSpans = computeQuoteSpans()
                }
            }

            // 3. Resolve balanced bidi pairs
            for pair in balancedPairs {
                let openerIdx = lineCandidates[pair.openerCandidateIndex].scalarIndex
                let closerIdx = lineCandidates[pair.closerCandidateIndex].scalarIndex
                let hasCrossQuoteImbalance = !quoteSpans.isEmpty
                    && quoteSpanID(for: openerIdx, in: quoteSpans) != quoteSpanID(for: closerIdx, in: quoteSpans)

                let rule: HiddenUnicodeRule?
                if !lineHasRTLLetter {
                    if pair.openerScalar == 0x202B || pair.openerScalar == 0x2067 {
                        rule = .bidiOutsideRTLText
                    } else if lineHasRTLCharacter && (isCodeLike || hasCrossQuoteImbalance) {
                        rule = .bidiOutsideRTLText
                    } else {
                        rule = .invisibleCharacter
                    }
                } else {
                    if isCodeLike || hasCrossQuoteImbalance {
                        rule = .bidiOutsideRTLText
                    } else {
                        rule = nil
                    }
                }

                lineCandidates[pair.openerCandidateIndex].resolvedRule = rule
                lineCandidates[pair.closerCandidateIndex].resolvedRule = rule
            }

            // 4. Resolve directional marks (LRM/RLM/ALM)
            for cIdx in lineCandidates.indices {
                if case .directionalMark = lineCandidates[cIdx].kind {
                    if lineCandidates[cIdx].resolvedRule == nil && !lineHasRTLLetter {
                        lineCandidates[cIdx].resolvedRule = .invisibleCharacter
                    }
                }
            }

            // 5. Resolve Hangul fillers
            resolveHangulFillers(isCodeLike: isCodeLike)

            // 6. Emit resolved line candidates into pendingScalarItems
            for cand in lineCandidates {
                if let rule = cand.resolvedRule {
                    pendingScalarItems.append(PendingScalarItem(
                        range: cand.range,
                        value: lineScalars[cand.scalarIndex].value,
                        kind: .nonCoalescing(rule: rule, label: cand.label, range: cand.range)
                    ))
                }
            }
        }

        private mutating func resolveHangulFillers(isCodeLike: Bool) {
            var cIdx = 0
            while cIdx < lineCandidates.count {
                guard case .hangulFiller = lineCandidates[cIdx].kind else {
                    cIdx += 1
                    continue
                }

                // Find contiguous run of Hangul fillers in lineScalars
                var runEndCand = cIdx
                while runEndCand + 1 < lineCandidates.count,
                      case .hangulFiller = lineCandidates[runEndCand + 1].kind,
                      lineCandidates[runEndCand + 1].scalarIndex == lineCandidates[runEndCand].scalarIndex + 1 {
                    runEndCand += 1
                }

                let firstScalarIdx = lineCandidates[cIdx].scalarIndex
                let lastScalarIdx = lineCandidates[runEndCand].scalarIndex

                let prevScalar = firstScalarIdx > 0 ? lineScalars[firstScalarIdx - 1].value : nil
                let nextScalar = lastScalarIdx + 1 < lineScalars.count ? lineScalars[lastScalarIdx + 1].value : nil

                // Check U+115F / U+1160 adjacent to non-filler Hangul jamo
                let firstVal = lineScalars[firstScalarIdx].value
                let prevIsJamo = prevScalar.map(isNonFillerHangulJamo) ?? false
                let nextIsJamo = nextScalar.map(isNonFillerHangulJamo) ?? false

                if cIdx == runEndCand, (firstVal == 0x115F || firstVal == 0x1160), (prevIsJamo || nextIsJamo) {
                    lineCandidates[cIdx].resolvedRule = nil
                    cIdx += 1
                    continue
                }

                // Check standalone token boundary
                let leftIsTokenBoundary = prevScalar.map(isTokenBoundary) ?? true
                let rightIsTokenBoundary = nextScalar.map(isTokenBoundary) ?? true
                if leftIsTokenBoundary && rightIsTokenBoundary {
                    let rule: HiddenUnicodeRule = (!lineHasHangulLetter || isCodeLike) ? .invisibleIdentifier : .invisibleCharacter
                    for i in cIdx...runEndCand {
                        let v = lineScalars[lineCandidates[i].scalarIndex].value
                        if (v == 0x115F || v == 0x1160) && ((i == cIdx && prevIsJamo) || (i == runEndCand && nextIsJamo)) {
                            lineCandidates[i].resolvedRule = nil
                        } else {
                            lineCandidates[i].resolvedRule = rule
                        }
                    }
                    cIdx = runEndCand + 1
                    continue
                }

                // Otherwise check each filler individually
                for i in cIdx...runEndCand {
                    let sIdx = lineCandidates[i].scalarIndex
                    let v = lineScalars[sIdx].value
                    let previousValue = sIdx > 0 ? lineScalars[sIdx - 1].value : nil
                    let nextValue = sIdx + 1 < lineScalars.count ? lineScalars[sIdx + 1].value : nil

                    if (v == 0x115F || v == 0x1160) && ((previousValue.map(isNonFillerHangulJamo) ?? false) || (nextValue.map(isNonFillerHangulJamo) ?? false)) {
                        lineCandidates[i].resolvedRule = nil
                        continue
                    }

                    let adjASCII = (previousValue.map(isASCIIIdentifierChar) ?? false) || (nextValue.map(isASCIIIdentifierChar) ?? false)
                    let adjHangul = (previousValue.map(isHangulLetter) ?? false) || (nextValue.map(isHangulLetter) ?? false)
                    if adjASCII && !adjHangul {
                        lineCandidates[i].resolvedRule = .invisibleIdentifier
                    } else {
                        lineCandidates[i].resolvedRule = .invisibleCharacter
                    }
                }

                cIdx = runEndCand + 1
            }
        }

        @inline(__always)
        private func isStrippedCodeLikeScalar(_ v: UInt32) -> Bool {
            !isHangulFiller(v) && (UnicodeScalar(v).map(HiddenUnicode.isInvisibleScalar) ?? false)
        }

        @inline(__always)
        private func nextStrippedIndex(from start: Int) -> Int {
            var k = start
            while k < lineScalars.count, isStrippedCodeLikeScalar(lineScalars[k].value) {
                k += 1
            }
            return k
        }

        private func computeIsCodeLike() -> Bool {
            var prevStripped: UInt32?
            var lastNonWS: UInt32?
            var hashWasAtStartOrAfterWS = false

            var i = nextStrippedIndex(from: 0)
            while i < lineScalars.count {
                let v = lineScalars[i].value

                if isASCIILetter(v) {
                    var j = nextStrippedIndex(from: i + 1)
                    var lastSchemeScalar = v
                    while j < lineScalars.count, isSchemeChar(lineScalars[j].value) {
                        lastSchemeScalar = lineScalars[j].value
                        j = nextStrippedIndex(from: j + 1)
                    }
                    let j1 = j < lineScalars.count ? nextStrippedIndex(from: j + 1) : lineScalars.count
                    let j2 = j1 < lineScalars.count ? nextStrippedIndex(from: j1 + 1) : lineScalars.count
                    if j2 < lineScalars.count,
                       lineScalars[j].value == 0x3A,     // ':'
                       lineScalars[j1].value == 0x2F,    // '/'
                       lineScalars[j2].value == 0x2F     // '/'
                    {
                        var k = nextStrippedIndex(from: j2 + 1)
                        while k < lineScalars.count, !isURLClosingOrWhitespace(lineScalars[k].value) {
                            k = nextStrippedIndex(from: k + 1)
                        }
                        prevStripped = 0x55 // 'U' placeholder
                        lastNonWS = 0x55
                        hashWasAtStartOrAfterWS = false
                        i = k
                        continue
                    } else {
                        prevStripped = lastSchemeScalar
                        lastNonWS = lastSchemeScalar
                        hashWasAtStartOrAfterWS = false
                        i = j
                        continue
                    }
                }

                if !isHorizontalOrLineWhitespace(v) {
                    lastNonWS = v
                }

                // Single-char code markers: { } ; =
                if v == 0x7B || v == 0x7D || v == 0x3B || v == 0x3D {
                    return true
                }
                // Two-char code markers: // /* && ||
                if let prev = prevStripped {
                    if (prev == 0x2F && (v == 0x2F || v == 0x2A))
                        || (prev == 0x26 && v == 0x26)
                        || (prev == 0x7C && v == 0x7C) {
                        return true
                    }
                    // `#` followed by space or tab, at line start (after optional whitespace) or preceded by whitespace
                    if (v == 0x20 || v == 0x09) && prev == 0x23 && hashWasAtStartOrAfterWS {
                        return true
                    }
                }

                hashWasAtStartOrAfterWS = (v == 0x23) && (prevStripped == nil || isHorizontalOrLineWhitespace(prevStripped!))
                prevStripped = v
                i = nextStrippedIndex(from: i + 1)
            }

            return lastNonWS == 0x3B || lastNonWS == 0x3A
        }

        private func quoteSpanID(for idx: Int, in spans: [(start: Int, end: Int)]) -> Int? {
            var lo = 0
            var hi = spans.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if spans[mid].start <= idx {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            let candidate = lo - 1
            if candidate >= 0, idx <= spans[candidate].end {
                return candidate
            }
            return nil
        }

        private func computeQuoteSpans() -> [(start: Int, end: Int)] {
            var spans: [(start: Int, end: Int)] = []
            var openQuote: UInt32?
            var openIdx = 0
            var backslashRun = 0

            for i in lineScalars.indices {
                let v = lineScalars[i].value
                if v == 0x5C { // '\'
                    backslashRun += 1
                    continue
                }
                let isEscaped = (backslashRun % 2 == 1)
                backslashRun = 0

                guard !isEscaped, (v == 0x22 || v == 0x27 || v == 0x60) else {
                    continue
                }

                if v == 0x27 {
                    // Ignore [Letter]'[Letter] and [HebrewLetter]'
                    let prevIsLetter = i > 0 && UnicodeData.isLetter(lineScalars[i - 1].value)
                    let nextIsLetter = i + 1 < lineScalars.count && UnicodeData.isLetter(lineScalars[i + 1].value)
                    if prevIsLetter && nextIsLetter {
                        continue
                    }
                    if prevIsLetter, UnicodeData.script(of: lineScalars[i - 1].value) == .hebrew {
                        continue
                    }
                } else if v == 0x22 {
                    // Ignore [HebrewLetter]"[HebrewLetter]
                    if i > 0, i + 1 < lineScalars.count,
                       UnicodeData.isLetter(lineScalars[i - 1].value),
                       UnicodeData.isLetter(lineScalars[i + 1].value),
                       UnicodeData.script(of: lineScalars[i - 1].value) == .hebrew,
                       UnicodeData.script(of: lineScalars[i + 1].value) == .hebrew {
                        continue
                    }
                }

                if let active = openQuote {
                    if active == v {
                        spans.append((start: openIdx, end: i))
                        openQuote = nil
                    }
                } else {
                    openQuote = v
                    openIdx = i
                }
            }

            return spans
        }

        // MARK: - Item-Wide Resolution (spacing watermark, tag, variation-selector and zero-width payloads)

        mutating func finish() -> [HiddenUnicodeFinding] {
            if spacingWatermarkCandidates.count >= 3 {
                for cand in spacingWatermarkCandidates {
                    allFindings.append(HiddenUnicodeFinding(
                        range: cand.range,
                        rule: .spacingWatermark,
                        label: cand.label
                    ))
                }
            }

            guard !pendingScalarItems.isEmpty else {
                return allFindings
            }

            // Sort pendingScalarItems by range.location (they are already nearly sorted, but ensure strict order)
            pendingScalarItems.sort { $0.range.location < $1.range.location }

            let useTagPayload = nonFlagTagScalarCount >= 3

            // First pass: resolve contiguous tag runs (when >= 3) and non-coalescing items,
            // while grouping coalescable invisible scalars into maximal contiguous UTF-16 runs.
            var idx = 0
            // Resolved findings after tag, variation-selector and run resolution, each with its count toward the item-wide zero-width threshold
            var resolvedItems: [(finding: HiddenUnicodeFinding, itemWideCount: Int)] = []
            var totalItemWideCount = 0

            while idx < pendingScalarItems.count {
                let item = pendingScalarItems[idx]

                // 1. Non-coalescing (bidi, hangul filler, control)
                if case .nonCoalescing(let rule, let label, let range) = item.kind {
                    allFindings.append(HiddenUnicodeFinding(range: range, rule: rule, label: label))
                    idx += 1
                    continue
                }

                // 2. Tag payload run
                if useTagPayload, case .tagScalar = item.kind {
                    var endIdx = idx + 1
                    var expectedNextLoc = NSMaxRange(item.range)
                    while endIdx < pendingScalarItems.count,
                          case .tagScalar = pendingScalarItems[endIdx].kind,
                          pendingScalarItems[endIdx].range.location == expectedNextLoc {
                        expectedNextLoc = NSMaxRange(pendingScalarItems[endIdx].range)
                        endIdx += 1
                    }
                    let count = endIdx - idx
                    var decoded = ""
                    var decodedCount = 0
                    var truncated = false
                    for k in idx..<endIdx {
                        let tagValue = pendingScalarItems[k].value
                        if (0xE0020...0xE007E).contains(tagValue), let ascii = UnicodeScalar(tagValue - 0xE0000) {
                            if decodedCount < HiddenUnicode.maxTagPayloadDecodedScalars {
                                decoded.unicodeScalars.append(ascii)
                                decodedCount += 1
                            } else {
                                truncated = true
                            }
                        }
                    }
                    if truncated {
                        decoded.append("…")
                    }
                    let startLoc = item.range.location
                    let totalLen = NSMaxRange(pendingScalarItems[endIdx - 1].range) - startLoc
                    allFindings.append(HiddenUnicodeFinding(
                        range: NSRange(location: startLoc, length: totalLen),
                        rule: .tagPayload(decoded: decoded),
                        label: "TAG ×\(count)"
                    ))
                    idx = endIdx
                    continue
                }

                // 3. Maximal contiguous run of remaining invisible scalars eligible for the zero-width payload rule
                // (tagScalar when < 3, variationSelector, otherInvisible)
                var endIdx = idx + 1
                var expectedNextLoc = NSMaxRange(item.range)
                while endIdx < pendingScalarItems.count {
                    let next = pendingScalarItems[endIdx]
                    if next.range.location != expectedNextLoc {
                        break
                    }
                    switch next.kind {
                    case .nonCoalescing:
                        break
                    case .tagScalar:
                        if useTagPayload {
                            break
                        }
                        expectedNextLoc = NSMaxRange(next.range)
                        endIdx += 1
                        continue
                    case .variationSelector, .otherInvisible:
                        expectedNextLoc = NSMaxRange(next.range)
                        endIdx += 1
                        continue
                    }
                    break
                }

                let runCount = endIdx - idx
                var onlyVS = true
                for k in idx..<endIdx {
                    if case .variationSelector = pendingScalarItems[k].kind {
                        continue
                    }
                    onlyVS = false
                    break
                }

                if runCount >= 8 && !onlyVS {
                    let startLoc = item.range.location
                    let totalLen = NSMaxRange(pendingScalarItems[endIdx - 1].range) - startLoc
                    allFindings.append(HiddenUnicodeFinding(
                        range: NSRange(location: startLoc, length: totalLen),
                        rule: .zeroWidthPayload(count: runCount),
                        label: "ZW ×\(runCount)"
                    ))
                    idx = endIdx
                    continue
                }

                // Otherwise, process sub-runs of variation selectors and singletons
                var subIdx = idx
                while subIdx < endIdx {
                    let sub = pendingScalarItems[subIdx]
                    if case .variationSelector = sub.kind {
                        var vsEnd = subIdx + 1
                        while vsEnd < endIdx, case .variationSelector = pendingScalarItems[vsEnd].kind {
                            vsEnd += 1
                        }
                        let vsCount = vsEnd - subIdx
                        let vsRange = NSRange(
                            location: sub.range.location,
                            length: NSMaxRange(pendingScalarItems[vsEnd - 1].range) - sub.range.location
                        )
                        if vsCount >= 4 {
                            allFindings.append(HiddenUnicodeFinding(
                                range: vsRange,
                                rule: .variationSelectorPayload(count: vsCount),
                                label: "VS ×\(vsCount)"
                            ))
                        } else if vsCount >= 2 {
                            totalItemWideCount += vsCount
                            resolvedItems.append((
                                finding: HiddenUnicodeFinding(range: vsRange, rule: .invisibleCharacter, label: "VS ×\(vsCount)"),
                                itemWideCount: vsCount
                            ))
                        } else {
                            totalItemWideCount += 1
                            resolvedItems.append((
                                finding: HiddenUnicodeFinding(range: vsRange, rule: .invisibleCharacter, label: HiddenUnicode.label(for: sub.value)),
                                itemWideCount: 1
                            ))
                        }
                        subIdx = vsEnd
                    } else {
                        let isExcludedFromItemWideCount = (sub.value == 0x200B || sub.value == 0x00AD)
                        let itemWideContribution = isExcludedFromItemWideCount ? 0 : 1
                        totalItemWideCount += itemWideContribution
                        resolvedItems.append((
                            finding: HiddenUnicodeFinding(range: sub.range, rule: .invisibleCharacter, label: HiddenUnicode.label(for: sub.value)),
                            itemWideCount: itemWideContribution
                        ))
                        subIdx += 1
                    }
                }

                idx = endIdx
            }

            // Item-wide: 16 or more invisible scalars other than ZWSP and SHY outside tag, variation-selector and run findings upgrade to zero-width payload
            let upgradeToZeroWidthPayload = totalItemWideCount >= 16
            for entry in resolvedItems {
                if upgradeToZeroWidthPayload && entry.itemWideCount > 0 {
                    allFindings.append(HiddenUnicodeFinding(
                        range: entry.finding.range,
                        rule: .zeroWidthPayload(count: entry.itemWideCount),
                        label: entry.finding.label
                    ))
                } else {
                    allFindings.append(entry.finding)
                }
            }

            return allFindings
        }

        // MARK: - Character Class Helpers

        @inline(__always)
        private func isControlCharacterScalar(_ v: UInt32) -> Bool {
            (v <= 0x08) || v == 0x0B || v == 0x0C || (0x0E...0x1F).contains(v) || v == 0x7F || (0x80...0x9F).contains(v)
        }

        @inline(__always)
        private func isLineEndingControl(_ v: UInt32) -> Bool {
            v == 0x0B || v == 0x0C || (0x1C...0x1E).contains(v) || v == 0x85
        }

        @inline(__always)
        private func isBidiControl(_ v: UInt32) -> Bool {
            (0x202A...0x202E).contains(v) || (0x2066...0x2069).contains(v)
        }

        @inline(__always)
        private func isDirectionalMark(_ v: UInt32) -> Bool {
            v == 0x200E || v == 0x200F || v == 0x061C
        }

        @inline(__always)
        private func isHangulFiller(_ v: UInt32) -> Bool {
            v == 0x3164 || v == 0xFFA0 || v == 0x115F || v == 0x1160
        }

        @inline(__always)
        private func isNonFillerHangulJamo(_ v: UInt32) -> Bool {
            ((0x1100...0x11FF).contains(v) && v != 0x115F && v != 0x1160)
                || (0xA960...0xA97F).contains(v)
                || (0xD7B0...0xD7FF).contains(v)
        }

        @inline(__always)
        private func isHangulLetter(_ v: UInt32) -> Bool {
            !isHangulFiller(v) && UnicodeData.script(of: v) == .hangul
        }

        @inline(__always)
        private func isASCIIIdentifierChar(_ v: UInt32) -> Bool {
            (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) || (0x30...0x39).contains(v) || v == 0x5F || v == 0x24
        }

        @inline(__always)
        private func isTokenBoundary(_ v: UInt32) -> Bool {
            if isHorizontalOrLineWhitespace(v) {
                return true
            }
            if v == 0x5F || v == 0x24 {
                return false
            }
            return (0x21...0x2F).contains(v) || (0x3A...0x40).contains(v) || (0x5B...0x60).contains(v) || (0x7B...0x7E).contains(v)
        }

        @inline(__always)
        private func isTagScalar(_ v: UInt32) -> Bool {
            (0xE0000...0xE007F).contains(v)
        }

        @inline(__always)
        private func isVariationSelector(_ v: UInt32) -> Bool {
            (0xFE00...0xFE0F).contains(v) || (0xE0100...0xE01EF).contains(v)
        }

        @inline(__always)
        private func isSpacingWatermarkScalar(_ v: UInt32) -> Bool {
            v == 0x00A0 || v == 0x202F || (0x2000...0x200A).contains(v) || v == 0x205F
        }

        @inline(__always)
        private func isASCIILetter(_ v: UInt32) -> Bool {
            (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v)
        }

        @inline(__always)
        private func isSchemeChar(_ v: UInt32) -> Bool {
            isASCIILetter(v) || (0x30...0x39).contains(v) || v == 0x2B || v == 0x2D || v == 0x2E
        }

        @inline(__always)
        private func isURLClosingOrWhitespace(_ v: UInt32) -> Bool {
            if isHorizontalOrLineWhitespace(v) {
                return true
            }
            switch v {
            case 0x22, 0x27, 0x60, 0x3C, 0x3E, 0x28, 0x29, 0x5B, 0x5D, 0x7B, 0x7D, 0x7C, 0x3B, 0x2C:
                return true
            default:
                return false
            }
        }

        @inline(__always)
        private func isHorizontalOrLineWhitespace(_ v: UInt32) -> Bool {
            if v == 0x20 || (0x09...0x0D).contains(v) || v == 0x85 || v == 0xA0 || v == 0x2028 || v == 0x2029 {
                return true
            }
            return UnicodeScalar(v)?.properties.isWhitespace ?? false
        }
    }
}
