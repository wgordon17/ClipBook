import Foundation

// MARK: - ISO 15924 & Context

private nonisolated let iso15924SingleScripts: [(code: String, script: UnicodeScript)] = [
    ("Latn", .latin),
    ("Cyrl", .cyrillic),
    ("Grek", .greek),
    ("Armn", .armenian),
    ("Geor", .georgian),
    ("Hebr", .hebrew),
    ("Arab", .arabic),
    ("Syrc", .syriac),
    ("Thaa", .thaana),
    ("Deva", .devanagari),
    ("Beng", .bengali),
    ("Guru", .gurmukhi),
    ("Gujr", .gujarati),
    ("Orya", .oriya),
    ("Taml", .tamil),
    ("Telu", .telugu),
    ("Knda", .kannada),
    ("Mlym", .malayalam),
    ("Sinh", .sinhala),
    ("Thai", .thai),
    ("Laoo", .lao),
    ("Tibt", .tibetan),
    ("Mymr", .myanmar),
    ("Khmr", .khmer),
    ("Ethi", .ethiopic),
    ("Cher", .cherokee),
    ("Mong", .mongolian),
    ("Hang", .hangul),
    ("Hira", .hiragana),
    ("Kana", .katakana),
    ("Copt", .coptic),
    ("Tfng", .tifinagh),
    ("Vaii", .vai),
    ("Yiii", .yi),
    ("Cans", .canadianAboriginal),
    ("Olck", .olChiki),
    ("Adlm", .adlam),
    ("Nkoo", .nko),
]

private nonisolated let iso15924ToScripts: [String: [UnicodeScript]] = {
    var map: [String: [UnicodeScript]] = [
        "Hans": [.han],
        "Hant": [.han],
        "Hani": [.han],
        "Jpan": [.han, .hiragana, .katakana],
        "Kore": [.hangul, .han],
    ]
    for (code, script) in iso15924SingleScripts {
        map[code] = [script]
    }
    return map
}()

private nonisolated let scriptToISO15924: [UnicodeScript: String] = {
    var map: [UnicodeScript: String] = [
        .han: "Hani",
        .bopomofo: "Bopo",
    ]
    for (code, script) in iso15924SingleScripts {
        map[script] = code
    }
    return map
}()

extension HiddenUnicodeContext {
    nonisolated static func make(languageIdentifiers: [String]) -> HiddenUnicodeContext {
        var scripts: Set<UnicodeScript> = []
        var languages: Set<String> = []
        for identifier in languageIdentifiers {
            let lang = Locale.Language(identifier: identifier)
            if let code = lang.languageCode?.identifier, !code.isEmpty {
                languages.insert(code.lowercased())
            }
            let maximal = Locale.Language(identifier: lang.maximalIdentifier)
            if let scriptCode = maximal.script?.identifier,
               let mapped = iso15924ToScripts[scriptCode] {
                for script in mapped {
                    scripts.insert(script)
                }
            }
        }
        return HiddenUnicodeContext(expectedScripts: scripts, languageCodes: languages)
    }
}

extension UnicodeScript {
    nonisolated var iso15924Code: String? {
        scriptToISO15924[self]
    }
}

// MARK: - Shared Scan Window

private nonisolated struct HiddenUnicodeScanWindow {
    static let windowUTF16Limit = 200_000 + 4_096

    let startIndex: String.Index
    let endIndex: String.Index
    let startUTF16: Int
    let endUTF16: Int

    static func compute(in text: String) -> HiddenUnicodeScanWindow {
        let scalars = text.unicodeScalars
        var index = scalars.startIndex
        var utf16Offset = 0

        while index < scalars.endIndex, utf16Offset < HiddenUnicode.maxScanUTF16Units {
            let s = scalars[index]
            if !s.properties.isWhitespace {
                break
            }
            let len = s.utf16.count
            if utf16Offset + len > HiddenUnicode.maxScanUTF16Units {
                break
            }
            utf16Offset += len
            index = scalars.index(after: index)
        }

        let startIndex = index
        let startUTF16 = utf16Offset
        let limitUTF16 = startUTF16 + windowUTF16Limit

        while index < scalars.endIndex {
            let len = scalars[index].utf16.count
            if utf16Offset + len > limitUTF16 {
                break
            }
            utf16Offset += len
            index = scalars.index(after: index)
        }

        return HiddenUnicodeScanWindow(
            startIndex: startIndex,
            endIndex: index,
            startUTF16: startUTF16,
            endUTF16: utf16Offset
        )
    }
}

// MARK: - Host Extraction & Normalization

nonisolated struct HostScalarSpan: Equatable, Sendable {
    let value: UInt32
    let rawRange: NSRange
    let isPercentDecoded: Bool

    init(value: UInt32, rawRange: NSRange, isPercentDecoded: Bool = false) {
        self.value = value
        self.rawRange = rawRange
        self.isPercentDecoded = isPercentDecoded
    }
}

nonisolated struct HostCandidate: Equatable, Sendable {
    let rawRange: NSRange
    let decodedScalars: [HostScalarSpan]
    let isUserinfo: Bool
    let isSchemeless: Bool
}

nonisolated struct HostScan: Equatable, Sendable {
    var candidates: [HostCandidate]
    var urlRanges: [NSRange]
}

nonisolated struct NormalizedLabel: Equatable, Sendable {
    struct PreNFKCLookalike: Equatable, Sendable {
        let scalar: UInt32
        let script: UnicodeScript
        let rawRange: NSRange
    }

    let text: String
    let rawRange: NSRange
    let isPunycodeLabel: Bool
    let preNFKCLookalikes: [PreNFKCLookalike]
    let scalarRanges: [NSRange]
    let encodedHiddenRanges: [NSRange]
}

nonisolated enum HiddenUnicodeHosts {
    static let maxPieceRawUTF16Length = 4_096
    static let maxLabelUTF16Length = 63
    static let maxHostUTF16Length = 253
    /// How many out-of-window authorities whose hosts can raise a finding are kept for
    /// the host rules; hosts that cannot are dropped and never count.
    static let maxOutOfWindowAuthorities = 512

    static func isHostDotScalar(_ v: UInt32) -> Bool {
        v == 0x002E || v == 0x3002 || v == 0xFF0E || v == 0xFF61 || v == 0x2024 || v == 0xFE52
    }

    static func hosts(in text: String) -> HostScan {
        let window = HiddenUnicodeScanWindow.compute(in: text)
        return hosts(in: text, window: window)
    }

    fileprivate static func hosts(in text: String, window: HiddenUnicodeScanWindow) -> HostScan {
        guard window.startIndex < window.endIndex else {
            return HostScan(candidates: [], urlRanges: [])
        }

        var candidates: [HostCandidate] = []
        var urlRanges: [NSRange] = []

        // 1. Scheme-form URLs whose `://` begins inside `window`
        let windowTail = extractSchemeHosts(
            in: text,
            from: window.startIndex,
            fromUTF16: window.startUTF16,
            until: window.endIndex,
            untilUTF16: Int.max,
            floorIndex: window.startIndex,
            maxAuthorities: Int.max,
            candidates: &candidates,
            urlRanges: &urlRanges
        )

        // 1b. Scheme-form URLs whose `://` begins after `window`, up to the 8 MB scan cap and a bounded authority count
        extractSchemeHosts(
            in: text,
            from: windowTail.index,
            fromUTF16: windowTail.utf16,
            until: text.unicodeScalars.endIndex,
            untilUTF16: HiddenUnicode.maxScanUTF16Units,
            floorIndex: window.startIndex,
            maxAuthorities: maxOutOfWindowAuthorities,
            candidates: &candidates,
            urlRanges: &urlRanges
        )

        // 2. Scheme-less hosts inside `window` outside `urlRanges`
        extractSchemelessHosts(in: text, window: window, urlRanges: urlRanges, candidates: &candidates)

        return HostScan(candidates: candidates, urlRanges: urlRanges)
    }

    // MARK: Scheme-form Extraction

    @discardableResult
    private static func extractSchemeHosts(
        in text: String,
        from start: String.UnicodeScalarView.Index,
        fromUTF16 startUTF16: Int,
        until end: String.UnicodeScalarView.Index,
        untilUTF16 endUTF16Limit: Int,
        floorIndex: String.UnicodeScalarView.Index,
        maxAuthorities: Int,
        candidates: inout [HostCandidate],
        urlRanges: inout [NSRange]
    ) -> (index: String.UnicodeScalarView.Index, utf16: Int) {
        let scalars = text.unicodeScalars
        var cursor = start
        var cursorUTF16 = startUTF16
        var authorityCount = 0

        while cursor < end, cursorUTF16 < endUTF16Limit {
            let s = scalars[cursor]
            let sLen = s.utf16.count

            // Look for `://`
            if s.value == 0x3A { // ':'
                let afterColon = scalars.index(after: cursor)
                if afterColon < scalars.endIndex, scalars[afterColon].value == 0x2F { // '/'
                    let afterFirstSlash = scalars.index(after: afterColon)
                    if afterFirstSlash < scalars.endIndex, scalars[afterFirstSlash].value == 0x2F { // '/'
                        if let scheme = findSchemeStart(in: scalars, beforeColon: cursor, colonUTF16: cursorUTF16, floorIndex: floorIndex) {
                            let isFileScheme = isCaseInsensitiveFileScheme(scalars: scalars, start: scheme.index, end: cursor)
                            let afterSlashes = scalars.index(after: afterFirstSlash)
                            let afterSlashesUTF16 = cursorUTF16 + 3

                            if isFileScheme, afterSlashes < scalars.endIndex, scalars[afterSlashes].value == 0x2F {
                                // `file:///...`: authority is empty, urlRange ends at `file:///`
                                let endIdx = scalars.index(after: afterSlashes)
                                let endUTF16 = afterSlashesUTF16 + 1
                                urlRanges.append(NSRange(location: scheme.utf16, length: endUTF16 - scheme.utf16))
                                cursor = endIdx
                                cursorUTF16 = endUTF16
                                continue
                            }

                            var authStart = afterSlashes
                            var authStartUTF16 = afterSlashesUTF16
                            if !isFileScheme {
                                while authStart < scalars.endIndex {
                                    let av = scalars[authStart].value
                                    if av == 0x2F || av == 0x5C { // '/' or '\'
                                        authStartUTF16 += 1
                                        authStart = scalars.index(after: authStart)
                                    } else {
                                        break
                                    }
                                }
                            }

                            let maxScanEndUTF16 = scheme.utf16 + HiddenUnicode.maxScanUTF16Units
                            var authEnd = authStart
                            var authEndUTF16 = authStartUTF16
                            var reachedAuthEnd = false
                            var urlEnd = authStart
                            var urlEndUTF16 = authStartUTF16
                            var parenDepth = 0
                            var bracketDepth = 0

                            var scanIdx = authStart
                            var scanUTF16 = authStartUTF16
                            while scanIdx < scalars.endIndex, scanUTF16 < maxScanEndUTF16 {
                                let svLen = scalars[scanIdx].utf16.count
                                if scanUTF16 + svLen > maxScanEndUTF16 {
                                    break
                                }

                                if isURLTerminator(scalars[scanIdx], parenDepth: &parenDepth, bracketDepth: &bracketDepth) {
                                    urlEnd = scanIdx
                                    urlEndUTF16 = scanUTF16
                                    if !reachedAuthEnd {
                                        authEnd = scanIdx
                                        authEndUTF16 = scanUTF16
                                        reachedAuthEnd = true
                                    }
                                    break
                                }

                                if !reachedAuthEnd {
                                    if isHardAuthorityTerminator(scalars[scanIdx]) {
                                        authEnd = scanIdx
                                        authEndUTF16 = scanUTF16
                                        reachedAuthEnd = true
                                    }
                                }

                                scanUTF16 += svLen
                                scanIdx = scalars.index(after: scanIdx)
                                urlEnd = scanIdx
                                urlEndUTF16 = scanUTF16
                                if !reachedAuthEnd {
                                    authEnd = scanIdx
                                    authEndUTF16 = scanUTF16
                                }
                            }

                            // A bounded pass parses only authorities with a non-ASCII scalar, a `%`
                            // escape or an `xn--` label, and keeps the hosts of an authority only when
                            // one can raise a finding (`hostCanRaiseFinding`). Only those count toward
                            // `maxAuthorities`, which bounds the hosts kept for the host rules. Plain-
                            // ASCII and benign IDN decoys (`münchen.de`, `%61.de`, `xn--mnchen-3ya.de`)
                            // are parsed and dropped, so they cannot end the pass; parsing is linear in
                            // the authority, and the pass stops at the scan cap anyway.
                            var checksAuthority = authStart < authEnd
                            let isBoundedAuthority = checksAuthority && maxAuthorities != Int.max
                            if isBoundedAuthority {
                                checksAuthority = authorityNeedsHostChecks(scalars: scalars, start: authStart, end: authEnd)
                                if checksAuthority, authorityCount >= maxAuthorities {
                                    break
                                }
                            }

                            urlRanges.append(NSRange(location: scheme.utf16, length: urlEndUTF16 - scheme.utf16))

                            if checksAuthority {
                                let firstNewCandidate = candidates.count
                                parseAuthority(
                                    scalars: scalars,
                                    start: authStart,
                                    end: authEnd,
                                    startUTF16: authStartUTF16,
                                    endUTF16: authEndUTF16,
                                    candidates: &candidates
                                )
                                if isBoundedAuthority {
                                    if candidates[firstNewCandidate...].contains(where: hostCanRaiseFinding) {
                                        authorityCount += 1
                                    } else {
                                        candidates.removeSubrange(firstNewCandidate...)
                                    }
                                }
                            }

                            // Advance search past `urlEnd` (or at least past `://`)
                            if urlEnd > afterSlashes {
                                cursor = urlEnd
                                cursorUTF16 = urlEndUTF16
                            } else {
                                cursor = afterSlashes
                                cursorUTF16 = afterSlashesUTF16
                            }
                            continue
                        }
                    }
                }
            }

            cursorUTF16 += sLen
            cursor = scalars.index(after: cursor)
        }
        return (cursor, cursorUTF16)
    }

    private static func findSchemeStart(
        in scalars: String.UnicodeScalarView,
        beforeColon colon: String.UnicodeScalarView.Index,
        colonUTF16: Int,
        floorIndex: String.UnicodeScalarView.Index
    ) -> (index: String.UnicodeScalarView.Index, utf16: Int)? {
        var idx = colon
        var utf16 = colonUTF16

        while idx > floorIndex {
            let prev = scalars.index(before: idx)
            guard isSchemeChar(scalars[prev].value) else {
                break
            }
            idx = prev
            utf16 -= 1
        }

        // The scheme starts at its first ASCII letter, so leading digits, `+`, `-` and `.` are skipped.
        while idx < colon {
            if isASCIILetter(scalars[idx].value) {
                return (idx, utf16)
            }
            idx = scalars.index(after: idx)
            utf16 += 1
        }
        return nil
    }

    /// Whether an authority could raise a host finding: it holds a scalar outside
    /// printable ASCII (a lookalike, hidden or control character), a `%` escape,
    /// or an `xn--` label. Plain-ASCII authorities can never alert.
    private static func authorityNeedsHostChecks(
        scalars: String.UnicodeScalarView,
        start: String.UnicodeScalarView.Index,
        end: String.UnicodeScalarView.Index
    ) -> Bool {
        var labelStartsAt = true
        var punycodePrefixMatched = 0
        var idx = start
        while idx < end {
            let value = scalars[idx].value
            if value < 0x21 || value > 0x7E || value == 0x25 { // '%'
                return true
            }
            let lowered = (value >= 0x41 && value <= 0x5A) ? value + 0x20 : value
            if labelStartsAt || punycodePrefixMatched > 0 {
                let expected: [UInt32] = [0x78, 0x6E, 0x2D, 0x2D] // "xn--"
                if lowered == expected[punycodePrefixMatched] {
                    punycodePrefixMatched += 1
                    if punycodePrefixMatched == expected.count {
                        return true
                    }
                } else {
                    punycodePrefixMatched = 0
                }
            }
            // Userinfo pieces split on ':' are host candidates too.
            labelStartsAt = value == 0x2E || value == 0x40 || value == 0x3A // '.', '@' or ':'
            idx = scalars.index(after: idx)
        }
        return false
    }

    /// Whether a parsed host can raise a host finding. Its scalars are judged by value,
    /// after `%`-decoding, and an `xn--` label also by its decoded Punycode: a host can
    /// when some scalar can (`scalarCanRaiseHostFinding`). Mixed-script, Latin lookalike
    /// and whole-script lookalike labels all need a lookalike letter or a non-ASCII
    /// digit, so a host such as `münchen.de`, `%61.de` or `xn--mnchen-3ya.de` cannot.
    private static func hostCanRaiseFinding(_ candidate: HostCandidate) -> Bool {
        var label: [UInt32] = []
        for span in candidate.decodedScalars {
            let value = span.value
            if isHostDotScalar(value) || value == 0x40 || value == 0x3A { // '@' or ':'
                if labelCanRaiseHostFinding(label) {
                    return true
                }
                label.removeAll(keepingCapacity: true)
            } else {
                label.append(value)
            }
        }
        return labelCanRaiseHostFinding(label)
    }

    private static func labelCanRaiseHostFinding(_ label: [UInt32]) -> Bool {
        if label.contains(where: scalarCanRaiseHostFinding) {
            return true
        }
        guard startsWithXN(label) else {
            return false
        }
        // An undecodable `xn--` label is skipped by the host rules too.
        let encoded = String(String.UnicodeScalarView(label.dropFirst(4).compactMap(UnicodeScalar.init)))
        guard let decoded = Punycode.decode(Substring(encoded.lowercased())) else {
            return false
        }
        return decoded.unicodeScalars.contains { scalarCanRaiseHostFinding($0.value) }
    }

    /// A control character, or a non-ASCII scalar that is default-ignorable or
    /// invisible (its finding becomes `.hiddenCharacterInHost` inside a host), a
    /// lookalike letter, a decimal digit, neither a letter nor a mark, or one that
    /// NFKC folds to something else.
    private static func scalarCanRaiseHostFinding(_ value: UInt32) -> Bool {
        if value < 0x21 || value == 0x7F {
            return true
        }
        guard value > 0x7F else {
            return false
        }
        if UnicodeData.isDefaultIgnorable(value)
            || (Unicode.Scalar(value).map { HiddenUnicode.isInvisibleScalar($0) } ?? false) {
            return true
        }
        return UnicodeData.lookalikes[value] != nil
            || UnicodeData.isDecimalDigit(value)
            || !(UnicodeData.isLetter(value) || UnicodeData.isMark(value))
            || changesUnderNFKC(value)
    }

    /// The host rules judge labels after NFKC folding, so a scalar that folds to
    /// something else (a fullwidth `ｘ`, for example) is judged as what it becomes.
    private static func changesUnderNFKC(_ value: UInt32) -> Bool {
        guard let scalar = Unicode.Scalar(value) else {
            return false
        }
        let original = String(Character(scalar))
        return original.precomposedStringWithCompatibilityMapping != original
    }

    private static func isCaseInsensitiveFileScheme(
        scalars: String.UnicodeScalarView,
        start: String.UnicodeScalarView.Index,
        end: String.UnicodeScalarView.Index
    ) -> Bool {
        var idx = start
        let expected: [UInt32] = [0x66, 0x69, 0x6C, 0x65] // "file"
        var pos = 0
        while idx < end {
            guard pos < expected.count else {
                return false
            }
            var v = scalars[idx].value
            if v >= 0x41 && v <= 0x5A {
                v += 0x20
            }
            if v != expected[pos] {
                return false
            }
            pos += 1
            idx = scalars.index(after: idx)
        }
        return pos == expected.count
    }

    private static func parseAuthority(
        scalars: String.UnicodeScalarView,
        start: String.UnicodeScalarView.Index,
        end: String.UnicodeScalarView.Index,
        startUTF16: Int,
        endUTF16: Int,
        candidates: inout [HostCandidate]
    ) {
        // Zero-allocation scan for the last `@`
        var lastAtIndex: String.UnicodeScalarView.Index?
        var lastAtUTF16 = startUTF16
        var idx = start
        var utf16 = startUTF16
        while idx < end {
            if scalars[idx].value == 0x40 { // '@'
                lastAtIndex = idx
                lastAtUTF16 = utf16
            }
            utf16 += scalars[idx].utf16.count
            idx = scalars.index(after: idx)
        }

        let hostStart: String.UnicodeScalarView.Index
        let hostStartUTF16: Int

        if let atIdx = lastAtIndex {
            let afterAt = scalars.index(after: atIdx)
            let afterAtUTF16 = lastAtUTF16 + 1
            hostStart = afterAt
            hostStartUTF16 = afterAtUTF16

            // Process userinfo pieces split on `:` (bounded to first 8 + last 8 pieces)
            var pieceStart = start
            var pieceStartUTF16 = startUTF16
            var uIdx = start
            var uUTF16 = startUTF16
            var userinfoPieceCount = 0
            var trailingUserinfoPieces: [(
                start: String.UnicodeScalarView.Index,
                end: String.UnicodeScalarView.Index,
                startUTF16: Int,
                endUTF16: Int
            )] = []

            while uIdx <= atIdx {
                let isEnd = (uIdx == atIdx)
                let v = isEnd ? 0x3A : scalars[uIdx].value
                if v == 0x3A { // ':'
                    if pieceStart < uIdx {
                        if userinfoPieceCount < 8 {
                            if let userinfoCandidate = makeSchemePieceCandidate(
                                scalars: scalars,
                                start: pieceStart,
                                end: uIdx,
                                startUTF16: pieceStartUTF16,
                                endUTF16: uUTF16,
                                isUserinfo: true
                            ) {
                                candidates.append(userinfoCandidate)
                            }
                        } else {
                            if trailingUserinfoPieces.count == 8 {
                                trailingUserinfoPieces.removeFirst()
                            }
                            trailingUserinfoPieces.append((pieceStart, uIdx, pieceStartUTF16, uUTF16))
                        }
                        userinfoPieceCount += 1
                    }
                    if !isEnd {
                        pieceStartUTF16 = uUTF16 + 1
                        pieceStart = scalars.index(after: uIdx)
                    }
                }
                if isEnd { break }
                uUTF16 += scalars[uIdx].utf16.count
                uIdx = scalars.index(after: uIdx)
            }

            for piece in trailingUserinfoPieces {
                if let userinfoCandidate = makeSchemePieceCandidate(
                    scalars: scalars,
                    start: piece.start,
                    end: piece.end,
                    startUTF16: piece.startUTF16,
                    endUTF16: piece.endUTF16,
                    isUserinfo: true
                ) {
                    candidates.append(userinfoCandidate)
                }
            }
        } else {
            hostStart = start
            hostStartUTF16 = startUTF16
        }

        guard hostStart < end else {
            return
        }

        // `[` right after `@` or `://` starts an IPv6 literal -> no host candidate
        if scalars[hostStart].value == 0x5B {
            return
        }

        // Truncate hostPort at non-host authority delimiters (`!`, `(`, `)`, `^`, `[`, `]`)
        var hostPortEnd = hostStart
        var hostPortEndUTF16 = hostStartUTF16
        while hostPortEnd < end {
            let v = scalars[hostPortEnd].value
            if v == 0x21 || v == 0x28 || v == 0x29 || v == 0x5E || v == 0x5B || v == 0x5D {
                break
            }
            hostPortEndUTF16 += scalars[hostPortEnd].utf16.count
            hostPortEnd = scalars.index(after: hostPortEnd)
        }

        // Strip `:port` from host (zero-allocation backward scan)
        var hostEnd = hostPortEnd
        var hostEndUTF16 = hostPortEndUTF16
        var backIdx = hostPortEnd
        var backUTF16 = hostPortEndUTF16
        while backIdx > hostStart {
            let prev = scalars.index(before: backIdx)
            let pv = scalars[prev].value
            backUTF16 -= scalars[prev].utf16.count
            if pv >= 0x30 && pv <= 0x39 { // '0'...'9'
                backIdx = prev
                continue
            }
            if pv == 0x3A { // ':'
                hostEnd = prev
                hostEndUTF16 = backUTF16
            }
            break
        }

        guard hostStart < hostEnd else {
            return
        }

        if let hostCandidate = makeSchemePieceCandidate(
            scalars: scalars,
            start: hostStart,
            end: hostEnd,
            startUTF16: hostStartUTF16,
            endUTF16: hostEndUTF16,
            isUserinfo: false
        ) {
            candidates.append(hostCandidate)
        }
    }

    private static func makeSchemePieceCandidate(
        scalars: String.UnicodeScalarView,
        start: String.UnicodeScalarView.Index,
        end: String.UnicodeScalarView.Index,
        startUTF16: Int,
        endUTF16: Int,
        isUserinfo: Bool
    ) -> HostCandidate? {
        if isUserinfo {
            // Fast pre-check: skip dotless userinfo pieces without allocating
            var hasDotOrPercent = false
            var checkIdx = start
            while checkIdx < end {
                let v = scalars[checkIdx].value
                if v == 0x25 || isHostDotScalar(v) {
                    hasDotOrPercent = true
                    break
                }
                checkIdx = scalars.index(after: checkIdx)
            }
            guard hasDotOrPercent else {
                return nil
            }
        }

        let fullRawRange = NSRange(location: startUTF16, length: endUTF16 - startUTF16)

        // STRIDE-D-01: Bound raw slice to trailing <= 4,096 UTF-16 units on scalar & non-mid-%XX boundary
        let bounded = trailingBoundedStart(
            scalars: scalars,
            start: start,
            end: end,
            endUTF16: endUTF16,
            limitUTF16: maxPieceRawUTF16Length
        )

        var decoded = percentDecode(scalars: scalars, start: bounded.start, end: end, startUTF16: bounded.startUTF16)

        // Trim trailing dots (after percent-decoding, before mapping hostDotScalars)
        while let last = decoded.last, isHostDotScalar(last.value) {
            decoded.removeLast()
        }

        guard !decoded.isEmpty else {
            return nil
        }

        if isUserinfo {
            let containsDot = decoded.contains { isHostDotScalar($0.value) }
            guard containsDot else {
                return nil
            }
        }

        return HostCandidate(
            rawRange: fullRawRange,
            decodedScalars: decoded,
            isUserinfo: isUserinfo,
            isSchemeless: false
        )
    }

    private static func trailingBoundedStart(
        scalars: String.UnicodeScalarView,
        start: String.UnicodeScalarView.Index,
        end: String.UnicodeScalarView.Index,
        endUTF16: Int,
        limitUTF16: Int
    ) -> (start: String.UnicodeScalarView.Index, startUTF16: Int) {
        var idx = end
        var utf16 = endUTF16
        let minUTF16 = endUTF16 - limitUTF16

        while idx > start {
            let prev = scalars.index(before: idx)
            let len = scalars[prev].utf16.count
            if utf16 - len < minUTF16 {
                break
            }
            utf16 -= len
            idx = prev
        }

        // Avoid starting in the middle of a `%XX` escape
        if idx > start {
            let prev1 = scalars.index(before: idx)
            if scalars[prev1].value == 0x25 {
                let next1 = scalars.index(after: idx)
                if next1 < end, isHexDigit(scalars[idx].value), isHexDigit(scalars[next1].value) {
                    idx = prev1
                    utf16 -= 1
                }
            } else if prev1 > start {
                let prev2 = scalars.index(before: prev1)
                if scalars[prev2].value == 0x25,
                   isHexDigit(scalars[prev1].value),
                   isHexDigit(scalars[idx].value) {
                    idx = prev2
                    utf16 -= 2
                }
            }
        }

        return (idx, utf16)
    }

    private static func percentDecode(
        scalars: String.UnicodeScalarView,
        start: String.UnicodeScalarView.Index,
        end: String.UnicodeScalarView.Index,
        startUTF16: Int
    ) -> [HostScalarSpan] {
        var raw: [HostScalarSpan] = []
        var idx = start
        var utf16 = startUTF16
        while idx < end {
            let s = scalars[idx]
            let len = s.utf16.count
            raw.append(HostScalarSpan(value: s.value, rawRange: NSRange(location: utf16, length: len)))
            utf16 += len
            idx = scalars.index(after: idx)
        }

        var result: [HostScalarSpan] = []
        result.reserveCapacity(raw.count)
        var i = 0

        while i < raw.count {
            if raw[i].value == 0x25, // '%'
               i + 2 < raw.count,
               hexValue(raw[i + 1].value) != nil,
               hexValue(raw[i + 2].value) != nil {
                var bytes: [UInt8] = []
                var byteStartUTF16: [Int] = []
                var byteEndUTF16: [Int] = []

                while i + 2 < raw.count,
                      raw[i].value == 0x25,
                      let h = hexValue(raw[i + 1].value),
                      let l = hexValue(raw[i + 2].value) {
                    bytes.append((h << 4) | l)
                    byteStartUTF16.append(raw[i].rawRange.location)
                    byteEndUTF16.append(NSMaxRange(raw[i + 2].rawRange))
                    i += 3
                }

                decodeUTF8Bytes(
                    bytes,
                    byteStartUTF16: byteStartUTF16,
                    byteEndUTF16: byteEndUTF16,
                    into: &result
                )
            } else {
                result.append(raw[i])
                i += 1
            }
        }

        return result
    }

    private static func decodeUTF8Bytes(
        _ bytes: [UInt8],
        byteStartUTF16: [Int],
        byteEndUTF16: [Int],
        into result: inout [HostScalarSpan]
    ) {
        let count = bytes.count
        var pos = 0

        @inline(__always)
        func emit(_ value: UInt32, start: Int, endExclusive: Int) {
            let startUTF16 = byteStartUTF16[start]
            let endUTF16 = byteEndUTF16[endExclusive - 1]
            result.append(HostScalarSpan(
                value: value,
                rawRange: NSRange(location: startUTF16, length: endUTF16 - startUTF16),
                isPercentDecoded: true
            ))
        }

        @inline(__always)
        func isCont(_ b: UInt8) -> Bool {
            b >= 0x80 && b <= 0xBF
        }

        while pos < count {
            let b0 = bytes[pos]
            if b0 <= 0x7F {
                emit(UInt32(b0), start: pos, endExclusive: pos + 1)
                pos += 1
            } else if b0 >= 0xC2 && b0 <= 0xDF {
                if pos + 1 < count, isCont(bytes[pos + 1]) {
                    let cp = (UInt32(b0 & 0x1F) << 6) | UInt32(bytes[pos + 1] & 0x3F)
                    emit(cp, start: pos, endExclusive: pos + 2)
                    pos += 2
                } else {
                    emit(0xFFFD, start: pos, endExclusive: pos + 1)
                    pos += 1
                }
            } else if b0 >= 0xE0 && b0 <= 0xEF {
                let b1Min: UInt8 = (b0 == 0xE0) ? 0xA0 : 0x80
                let b1Max: UInt8 = (b0 == 0xED) ? 0x9F : 0xBF
                if pos + 1 < count, bytes[pos + 1] >= b1Min, bytes[pos + 1] <= b1Max {
                    if pos + 2 < count, isCont(bytes[pos + 2]) {
                        let cp = (UInt32(b0 & 0x0F) << 12)
                            | (UInt32(bytes[pos + 1] & 0x3F) << 6)
                            | UInt32(bytes[pos + 2] & 0x3F)
                        emit(cp, start: pos, endExclusive: pos + 3)
                        pos += 3
                    } else {
                        emit(0xFFFD, start: pos, endExclusive: pos + 2)
                        pos += 2
                    }
                } else {
                    emit(0xFFFD, start: pos, endExclusive: pos + 1)
                    pos += 1
                }
            } else if b0 >= 0xF0 && b0 <= 0xF4 {
                let b1Min: UInt8 = (b0 == 0xF0) ? 0x90 : 0x80
                let b1Max: UInt8 = (b0 == 0xF4) ? 0x8F : 0xBF
                if pos + 1 < count, bytes[pos + 1] >= b1Min, bytes[pos + 1] <= b1Max {
                    if pos + 2 < count, isCont(bytes[pos + 2]) {
                        if pos + 3 < count, isCont(bytes[pos + 3]) {
                            let cp = (UInt32(b0 & 0x07) << 18)
                                | (UInt32(bytes[pos + 1] & 0x3F) << 12)
                                | (UInt32(bytes[pos + 2] & 0x3F) << 6)
                                | UInt32(bytes[pos + 3] & 0x3F)
                            emit(cp, start: pos, endExclusive: pos + 4)
                            pos += 4
                        } else {
                            emit(0xFFFD, start: pos, endExclusive: pos + 3)
                            pos += 3
                        }
                    } else {
                        emit(0xFFFD, start: pos, endExclusive: pos + 2)
                        pos += 2
                    }
                } else {
                    emit(0xFFFD, start: pos, endExclusive: pos + 1)
                    pos += 1
                }
            } else {
                emit(0xFFFD, start: pos, endExclusive: pos + 1)
                pos += 1
            }
        }
    }

    // MARK: Scheme-less Extraction

    private static func extractSchemelessHosts(
        in text: String,
        window: HiddenUnicodeScanWindow,
        urlRanges: [NSRange],
        candidates: inout [HostCandidate]
    ) {
        let scalars = text.unicodeScalars
        var idx = window.startIndex
        var utf16 = window.startUTF16
        var urlCursor = 0

        var currentRun: [HostScalarSpan] = []

        func flushRun() {
            guard !currentRun.isEmpty else { return }
            processSchemelessRun(currentRun, into: &candidates)
            currentRun.removeAll(keepingCapacity: true)
        }

        while idx < window.endIndex {
            let s = scalars[idx]
            let len = s.utf16.count

            while urlCursor < urlRanges.count, NSMaxRange(urlRanges[urlCursor]) <= utf16 {
                urlCursor += 1
            }
            if urlCursor < urlRanges.count,
               utf16 >= urlRanges[urlCursor].location,
               utf16 < NSMaxRange(urlRanges[urlCursor]) {
                flushRun()
                utf16 += len
                idx = scalars.index(after: idx)
                continue
            }

            if isSchemelessHostScalar(s.value) {
                currentRun.append(HostScalarSpan(value: s.value, rawRange: NSRange(location: utf16, length: len)))
            } else {
                flushRun()
            }

            utf16 += len
            idx = scalars.index(after: idx)
        }
        flushRun()
    }

    private static func processSchemelessRun(_ run: [HostScalarSpan], into candidates: inout [HostCandidate]) {
        // Split where a letter of a no-space script not in lookalikes is directly followed by a letter of another script
        // (excluding compatible CJK writing-system pairs: {.han, .hiragana, .katakana} and {.han, .bopomofo}).
        var subStart = 0
        for i in 0..<(run.count - 1) {
            let curr = run[i].value
            let next = run[i + 1].value
            if UnicodeData.isLetter(curr),
               UnicodeData.isLetter(next),
               let currScript = UnicodeData.script(of: curr),
               isNoSpaceScript(currScript),
               UnicodeData.lookalikes[curr] == nil,
               let nextScript = UnicodeData.script(of: next),
               currScript != nextScript,
               !areCompatibleCJKScripts(currScript, nextScript) {
                evaluateSchemelessSubrun(Array(run[subStart...i]), into: &candidates)
                subStart = i + 1
            }
        }
        evaluateSchemelessSubrun(Array(run[subStart..<run.count]), into: &candidates)
    }

    private static func areCompatibleCJKScripts(_ a: UnicodeScript, _ b: UnicodeScript) -> Bool {
        let jpn: Set<UnicodeScript> = [.han, .hiragana, .katakana]
        if jpn.contains(a) && jpn.contains(b) {
            return true
        }
        let zho: Set<UnicodeScript> = [.han, .bopomofo]
        if zho.contains(a) && zho.contains(b) {
            return true
        }
        return false
    }

    private static func evaluateSchemelessSubrun(_ subrun: [HostScalarSpan], into candidates: inout [HostCandidate]) {
        // Trim leading and trailing dots
        var start = 0
        var end = subrun.count
        while start < end, isHostDotScalar(subrun[start].value) {
            start += 1
        }
        while end > start, isHostDotScalar(subrun[end - 1].value) {
            end -= 1
        }
        guard start < end else { return }

        var slice = Array(subrun[start..<end])

        // Split into dot-separated labels to apply end-of-candidate rules
        // End after a non-first label that starts with 2-24 ASCII letters directly followed by:
        // (1) a non-Latin letter, OR (2) for the run's last label when it doesn't start with `xn--`, `-`.
        var labelStart = 0
        var labelIndex = 0
        var i = 0
        while i <= slice.count {
            let isAtEnd = (i == slice.count)
            let isDot = !isAtEnd && isHostDotScalar(slice[i].value)
            if isAtEnd || isDot {
                if labelIndex > 0, labelStart < i {
                    let isLastLabel = isAtEnd
                    if let cutEnd = schemelessLabelCutEnd(
                        slice: slice,
                        labelStart: labelStart,
                        labelEnd: i,
                        isLastLabelOfRun: isLastLabel
                    ) {
                        slice = Array(slice[0..<cutEnd])
                        break
                    }
                }
                labelIndex += 1
                labelStart = i + 1
            }
            i += 1
        }

        // Trim trailing dots again if any
        while let last = slice.last, isHostDotScalar(last.value) {
            slice.removeLast()
        }
        guard !slice.isEmpty else { return }

        // Split into labels (removing default-ignorables for the TLD/label-count check)
        var labels: [[UInt32]] = [[]]
        for span in slice {
            if isHostDotScalar(span.value) {
                labels.append([])
            } else if !UnicodeData.isDefaultIgnorable(span.value) {
                labels[labels.count - 1].append(span.value)
            }
        }
        if labels.last?.isEmpty == true {
            labels.removeLast()
        }

        guard labels.count >= 2, let lastLabel = labels.last, !lastLabel.isEmpty else {
            return
        }

        let isValidLastLabel = isASCIIAlphaLength(lastLabel, min: 2, max: 24) || startsWithXN(lastLabel)
        guard isValidLastLabel else {
            return
        }

        let rawStart = slice.first!.rawRange.location
        let rawEnd = NSMaxRange(slice.last!.rawRange)
        candidates.append(HostCandidate(
            rawRange: NSRange(location: rawStart, length: rawEnd - rawStart),
            decodedScalars: slice,
            isUserinfo: false,
            isSchemeless: true
        ))
    }

    private static func schemelessLabelCutEnd(
        slice: [HostScalarSpan],
        labelStart: Int,
        labelEnd: Int,
        isLastLabelOfRun: Bool
    ) -> Int? {
        // Count leading ASCII letters (skipping default-ignorables)
        var asciiCount = 0
        var pos = labelStart
        var sawDefaultIgnorable = false
        while pos < labelEnd {
            let v = slice[pos].value
            if UnicodeData.isDefaultIgnorable(v) {
                sawDefaultIgnorable = true
                pos += 1
                continue
            }
            if isASCIILetter(v) {
                asciiCount += 1
                pos += 1
            } else {
                break
            }
        }

        guard (2...24).contains(asciiCount), pos < labelEnd else {
            return nil
        }

        let nextVal = slice[pos].value
        if UnicodeData.isLetter(nextVal),
           UnicodeData.script(of: nextVal) != .latin,
           UnicodeData.lookalikes[nextVal] == nil {
            if isLastLabelOfRun {
                return pos
            }
            // For non-last labels, only cut if the remaining labels after it do not form a valid ASCII/`xn--` TLD
            var lastDot = slice.count - 1
            while lastDot >= 0 && !isHostDotScalar(slice[lastDot].value) {
                lastDot -= 1
            }
            var remainingLastLabel: [UInt32] = []
            if lastDot + 1 < slice.count {
                for span in slice[(lastDot + 1)..<slice.count] where !UnicodeData.isDefaultIgnorable(span.value) {
                    remainingLastLabel.append(span.value)
                }
            }
            let hasValidRemainingTLD = isASCIIAlphaLength(remainingLastLabel, min: 2, max: 24)
                || startsWithXN(remainingLastLabel)
            if !hasValidRemainingTLD {
                return pos
            }
        }

        if isLastLabelOfRun && !sawDefaultIgnorable && nextVal == 0x2D { // '-'
            let prefix = slice[labelStart..<labelEnd].map(\.value)
            if !startsWithXN(prefix) {
                return pos
            }
        }

        return nil
    }

    // MARK: Normalization & Punycode

    static func normalizedLabels(_ candidate: HostCandidate) -> [NormalizedLabel] {
        // Split decodedScalars into raw labels on hostDotScalars
        var rawLabels: [[HostScalarSpan]] = [[]]
        for span in candidate.decodedScalars {
            if isHostDotScalar(span.value) {
                rawLabels.append([])
            } else {
                rawLabels[rawLabels.count - 1].append(span)
            }
        }
        if rawLabels.last?.isEmpty == true {
            rawLabels.removeLast()
        }

        var normalized: [NormalizedLabel] = []

        for rawLabel in rawLabels {
            guard !rawLabel.isEmpty else { continue }

            let fullLabelStart = rawLabel.first!.rawRange.location
            let fullLabelEnd = NSMaxRange(rawLabel.last!.rawRange)
            let rawLabelRange = NSRange(location: fullLabelStart, length: fullLabelEnd - fullLabelStart)

            // Pre-cap rawLabel to maxPieceRawUTF16Length (4,096) to bound NFKC work on long scheme-less runs
            let preCappedLabel = trailingCapScalars(rawLabel, maxUTF16: maxPieceRawUTF16Length)

            // Strip default-ignorables, record qualifying pre-NFKC lookalikes, apply NFKC + lowercased, and re-split on '.'
            let splitPieces = nfkcLowerAndSplitOnDot(
                rawScalars: preCappedLabel,
                fallbackRange: rawLabelRange
            )

            for rawPiece in splitPieces {
                // Apply 63-UTF-16 trailing cap per piece after default-ignorable stripping, NFKC, lowercasing, and '.' re-split
                let piece = trailingCapPiece(
                    text: rawPiece.text,
                    scalarRanges: rawPiece.scalarRanges,
                    preNFKC: rawPiece.preNFKC,
                    maxUTF16: maxLabelUTF16Length
                )

                // Derive each split piece's rawRange from its own scalarRanges span
                let pieceRawRange: NSRange
                if let firstRange = piece.scalarRanges.first, let lastRange = piece.scalarRanges.last {
                    pieceRawRange = NSRange(
                        location: firstRange.location,
                        length: NSMaxRange(lastRange) - firstRange.location
                    )
                } else {
                    pieceRawRange = rawLabelRange
                }

                if piece.text.hasPrefix("xn--") {
                    let encodedPart = piece.text.dropFirst(4)
                    guard let decoded = Punycode.decode(encodedPart) else {
                        // Undecodable xn-- label is skipped
                        continue
                    }

                    // Scan the raw decoded punycode text for hidden characters
                    let decodedEncodedHidden = !HiddenUnicode.scanScalarsOnly(decoded).isEmpty

                    let (subPieces, allDecodedPreNFKC) = normalizeDecodedPunycode(
                        decoded,
                        pieceRawRange: pieceRawRange
                    )

                    let nonEmptySubPieces = subPieces.filter { !$0.text.isEmpty }
                    if nonEmptySubPieces.isEmpty && decodedEncodedHidden {
                        // Decoded only to hidden chars; emit a label carrying encodedHiddenRanges
                        normalized.append(NormalizedLabel(
                            text: "",
                            rawRange: pieceRawRange,
                            isPunycodeLabel: true,
                            preNFKCLookalikes: allDecodedPreNFKC,
                            scalarRanges: [],
                            encodedHiddenRanges: [pieceRawRange]
                        ))
                    } else {
                        for (idx, sub) in nonEmptySubPieces.enumerated() {
                            let ranges = Array(repeating: pieceRawRange, count: sub.text.unicodeScalars.count)
                            normalized.append(NormalizedLabel(
                                text: sub.text,
                                rawRange: pieceRawRange,
                                isPunycodeLabel: true,
                                preNFKCLookalikes: sub.preNFKC,
                                scalarRanges: ranges,
                                encodedHiddenRanges: (idx == 0 && decodedEncodedHidden) ? [pieceRawRange] : []
                            ))
                        }
                    }
                } else if !piece.text.isEmpty {
                    normalized.append(NormalizedLabel(
                        text: piece.text,
                        rawRange: pieceRawRange,
                        isPunycodeLabel: false,
                        preNFKCLookalikes: piece.preNFKC,
                        scalarRanges: piece.scalarRanges,
                        encodedHiddenRanges: []
                    ))
                }
            }
        }

        // Enforce 253 UTF-16 host cap: keep trailing whole labels within 253
        var totalUTF16 = 0
        var startIndex = normalized.count
        for i in stride(from: normalized.count - 1, through: 0, by: -1) {
            let labelLen = normalized[i].text.utf16.count
            let needed = (startIndex == normalized.count) ? labelLen : (labelLen + 1)
            if totalUTF16 + needed > maxHostUTF16Length {
                break
            }
            totalUTF16 += needed
            startIndex = i
        }

        if startIndex > 0 && startIndex < normalized.count {
            return Array(normalized[startIndex...])
        }
        return normalized
    }

    private static func trailingCapScalars(_ spans: [HostScalarSpan], maxUTF16: Int) -> [HostScalarSpan] {
        var total = 0
        var startIdx = spans.count
        for i in stride(from: spans.count - 1, through: 0, by: -1) {
            let scalarLen = (spans[i].value > 0xFFFF) ? 2 : 1
            if total + scalarLen > maxUTF16 {
                break
            }
            total += scalarLen
            startIdx = i
        }
        if startIdx == 0 { return spans }
        return Array(spans[startIdx...])
    }

    private static func makePreNFKCLookalike(value: UInt32, rawRange: NSRange) -> NormalizedLabel.PreNFKCLookalike? {
        guard let asciiByte = UnicodeData.lookalikes[value],
              let scalar = UnicodeScalar(value),
              let script = UnicodeData.script(of: value) else {
            return nil
        }
        let nfkcLower = String(scalar).precomposedStringWithCompatibilityMapping.lowercased()
        let targetLower = String(UnicodeScalar(asciiByte)).lowercased()
        guard nfkcLower.unicodeScalars.allSatisfy({ $0.value <= 0x7F }),
              nfkcLower != targetLower else {
            return nil
        }
        return NormalizedLabel.PreNFKCLookalike(scalar: value, script: script, rawRange: rawRange)
    }

    private static func trailingCapPiece(
        text: String,
        scalarRanges: [NSRange],
        preNFKC: [NormalizedLabel.PreNFKCLookalike],
        maxUTF16: Int
    ) -> (text: String, scalarRanges: [NSRange], preNFKC: [NormalizedLabel.PreNFKCLookalike]) {
        guard text.utf16.count > maxUTF16 else {
            return (text, scalarRanges, preNFKC)
        }
        let scalars = text.unicodeScalars
        var total = 0
        var scalarCount = 0
        var idx = scalars.endIndex
        while idx > scalars.startIndex {
            let prev = scalars.index(before: idx)
            let len = scalars[prev].utf16.count
            if total + len > maxUTF16 {
                break
            }
            total += len
            scalarCount += 1
            idx = prev
        }
        let cappedText = String(scalars[idx...])
        let cappedRanges = Array(scalarRanges.suffix(scalarCount))
        let minStart = cappedRanges.first?.location ?? Int.max
        let cappedPreNFKC = preNFKC.filter { NSMaxRange($0.rawRange) > minStart }
        return (cappedText, cappedRanges, cappedPreNFKC)
    }

    private static func nfkcLowerAndSplitOnDot(
        rawScalars: [HostScalarSpan],
        fallbackRange: NSRange
    ) -> [(text: String, scalarRanges: [NSRange], preNFKC: [NormalizedLabel.PreNFKCLookalike])] {
        var stripped: [HostScalarSpan] = []
        stripped.reserveCapacity(rawScalars.count)
        var hasMarks = false
        var allASCII = true

        for span in rawScalars {
            if UnicodeData.isDefaultIgnorable(span.value) {
                continue
            }
            if span.value >= 0x80 {
                allASCII = false
            }
            if UnicodeData.isMark(span.value) {
                hasMarks = true
            }
            stripped.append(span)
        }

        // ASCII needs no NFKC or pre-NFKC lookalike work (lookalike keys are all non-ASCII), only lowercasing and the '.' split.
        if allASCII {
            var asciiPieces: [(text: String, scalarRanges: [NSRange], preNFKC: [NormalizedLabel.PreNFKCLookalike])] = [("", [], [])]
            for span in stripped {
                if span.value == 0x2E { // '.'
                    asciiPieces.append(("", [], []))
                    continue
                }
                let lowered = (span.value >= 0x41 && span.value <= 0x5A) ? span.value + 0x20 : span.value
                asciiPieces[asciiPieces.count - 1].text.unicodeScalars.append(UnicodeScalar(UInt8(lowered)))
                asciiPieces[asciiPieces.count - 1].scalarRanges.append(span.rawRange)
            }
            if asciiPieces.last?.text.isEmpty == true {
                asciiPieces.removeLast()
            }
            return asciiPieces
        }

        if hasMarks {
            var str = ""
            str.unicodeScalars.reserveCapacity(stripped.count)
            var preByPiece: [(pieceIdx: Int, item: NormalizedLabel.PreNFKCLookalike)] = []
            var pieceIdx = 0

            for span in stripped {
                if let scalar = UnicodeScalar(span.value) {
                    str.unicodeScalars.append(scalar)
                    let pre = makePreNFKCLookalike(value: span.value, rawRange: span.rawRange)
                    let singleFolded = String(scalar).precomposedStringWithCompatibilityMapping.lowercased()
                    var attachedPre = false
                    for foldedScalar in singleFolded.unicodeScalars {
                        if foldedScalar.value == 0x2E {
                            pieceIdx += 1
                        } else if let pre, !attachedPre {
                            preByPiece.append((pieceIdx, pre))
                            attachedPre = true
                        }
                    }
                    if let pre, !attachedPre {
                        preByPiece.append((pieceIdx, pre))
                    }
                }
            }

            let folded = str.precomposedStringWithCompatibilityMapping.lowercased()
            var parts = folded.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            if parts.last?.isEmpty == true {
                parts.removeLast()
            }
            return parts.enumerated().map { idx, part in
                let count = part.unicodeScalars.count
                let ranges = (count == stripped.count && parts.count == 1)
                    ? stripped.map(\.rawRange)
                    : Array(repeating: fallbackRange, count: count)
                let preForPiece = preByPiece.filter { $0.pieceIdx == idx }.map(\.item)
                return (part, ranges, preForPiece)
            }
        }

        var pieces: [(text: String, scalarRanges: [NSRange], preNFKC: [NormalizedLabel.PreNFKCLookalike])] = [("", [], [])]
        for span in stripped {
            guard let scalar = UnicodeScalar(span.value) else { continue }
            let pre = makePreNFKCLookalike(value: span.value, rawRange: span.rawRange)
            let folded = String(scalar).precomposedStringWithCompatibilityMapping.lowercased()
            var attachedPre = false
            for foldedScalar in folded.unicodeScalars {
                if foldedScalar.value == 0x2E { // '.'
                    pieces.append(("", [], []))
                } else {
                    if let pre, !attachedPre {
                        pieces[pieces.count - 1].preNFKC.append(pre)
                        attachedPre = true
                    }
                    pieces[pieces.count - 1].text.unicodeScalars.append(foldedScalar)
                    pieces[pieces.count - 1].scalarRanges.append(span.rawRange)
                }
            }
            if let pre, !attachedPre {
                pieces[pieces.count - 1].preNFKC.append(pre)
            }
        }
        if pieces.last?.text.isEmpty == true && pieces.last?.preNFKC.isEmpty == true {
            pieces.removeLast()
        }
        return pieces
    }

    private static func normalizeDecodedPunycode(
        _ decoded: String,
        pieceRawRange: NSRange
    ) -> (pieces: [(text: String, preNFKC: [NormalizedLabel.PreNFKCLookalike])], allPreNFKC: [NormalizedLabel.PreNFKCLookalike]) {
        var dotGroups: [[HostScalarSpan]] = [[]]
        for scalar in decoded.unicodeScalars {
            if isHostDotScalar(scalar.value) {
                dotGroups.append([])
            } else {
                dotGroups[dotGroups.count - 1].append(HostScalarSpan(
                    value: scalar.value,
                    rawRange: pieceRawRange
                ))
            }
        }
        if dotGroups.last?.isEmpty == true {
            dotGroups.removeLast()
        }

        var resultPieces: [(text: String, preNFKC: [NormalizedLabel.PreNFKCLookalike])] = []
        var allPreNFKC: [NormalizedLabel.PreNFKCLookalike] = []

        for group in dotGroups {
            let splitPieces = nfkcLowerAndSplitOnDot(rawScalars: group, fallbackRange: pieceRawRange)
            for rawPiece in splitPieces {
                let capped = trailingCapPiece(
                    text: rawPiece.text,
                    scalarRanges: rawPiece.scalarRanges,
                    preNFKC: rawPiece.preNFKC,
                    maxUTF16: maxLabelUTF16Length
                )
                resultPieces.append((capped.text, capped.preNFKC))
                allPreNFKC.append(contentsOf: capped.preNFKC)
            }
        }

        return (resultPieces, allPreNFKC)
    }

    // MARK: Character Helpers

    @inline(__always)
    private static func isASCIILetter(_ v: UInt32) -> Bool {
        (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
    }

    @inline(__always)
    private static func isSchemeChar(_ v: UInt32) -> Bool {
        isASCIILetter(v) || (v >= 0x30 && v <= 0x39) || v == 0x2B || v == 0x2D || v == 0x2E
    }

    @inline(__always)
    private static func isHexDigit(_ v: UInt32) -> Bool {
        (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x46) || (v >= 0x61 && v <= 0x66)
    }

    @inline(__always)
    private static func hexValue(_ v: UInt32) -> UInt8? {
        if v >= 0x30 && v <= 0x39 { return UInt8(v - 0x30) }
        if v >= 0x41 && v <= 0x46 { return UInt8(v - 0x41 + 10) }
        if v >= 0x61 && v <= 0x66 { return UInt8(v - 0x61 + 10) }
        return nil
    }

    @inline(__always)
    private static func isHardAuthorityTerminator(_ s: UnicodeScalar) -> Bool {
        if s.properties.isWhitespace { return true }
        switch s.value {
        case 0x2F, 0x3F, 0x23, 0x5C, 0x3C, 0x3E, 0x22, 0x27,
             0x60, 0x7B, 0x7D, 0x7C, 0x2C, 0x3B:
            return true
        default:
            return false
        }
    }

    @inline(__always)
    private static func isURLTerminator(
        _ s: UnicodeScalar,
        parenDepth: inout Int,
        bracketDepth: inout Int
    ) -> Bool {
        if s.properties.isWhitespace { return true }
        switch s.value {
        case 0x22, 0x27, 0x60, 0x3C, 0x3E, 0x7B, 0x7D, 0x7C, 0x3B, 0x2C:
            return true
        case 0x28: // '('
            parenDepth += 1
            return false
        case 0x29: // ')'
            if parenDepth > 0 {
                parenDepth -= 1
                return false
            }
            return true
        case 0x5B: // '['
            bracketDepth += 1
            return false
        case 0x5D: // ']'
            if bracketDepth > 0 {
                bracketDepth -= 1
                return false
            }
            return true
        default:
            return false
        }
    }

    @inline(__always)
    private static func isSchemelessHostScalar(_ v: UInt32) -> Bool {
        v == 0x2D
            || isHostDotScalar(v)
            || UnicodeData.isLetter(v)
            || UnicodeData.isDecimalDigit(v)
            || UnicodeData.isMark(v)
            || UnicodeData.isDefaultIgnorable(v)
    }

    @inline(__always)
    private static func isNoSpaceScript(_ script: UnicodeScript) -> Bool {
        switch script {
        case .han, .hiragana, .katakana, .bopomofo, .thai, .lao, .khmer, .myanmar:
            return true
        default:
            return false
        }
    }

    private static func isASCIIAlphaLength(_ scalars: [UInt32], min: Int, max: Int) -> Bool {
        guard (min...max).contains(scalars.count) else { return false }
        return scalars.allSatisfy(isASCIILetter)
    }

    private static func startsWithXN(_ scalars: [UInt32]) -> Bool {
        guard scalars.count >= 4 else { return false }
        let s0 = (scalars[0] >= 0x41 && scalars[0] <= 0x5A) ? scalars[0] + 0x20 : scalars[0]
        let s1 = (scalars[1] >= 0x41 && scalars[1] <= 0x5A) ? scalars[1] + 0x20 : scalars[1]
        return s0 == 0x78 && s1 == 0x6E && scalars[2] == 0x2D && scalars[3] == 0x2D
    }
}

// MARK: - Homoglyph Rules (hosts and identifiers)

nonisolated enum HiddenUnicodeHomoglyphs {
    private static let tldsByScript: [UnicodeScript: Set<String>] = [
        .cyrillic: [
            "ru", "su", "рф", "by", "бел", "ua", "укр", "bg", "бг", "kz", "қаз",
            "mk", "мкд", "rs", "срб", "mn", "мон", "kg", "tj", "uz", "рус",
            "сайт", "онлайн", "москва", "дети", "орг", "ком",
        ],
        .greek: ["gr", "ελ", "cy", "eu", "ευ"],
        .armenian: ["am", "հայ"],
        .georgian: ["ge", "გე"],
        .hebrew: ["il", "ישראל"],
        .arabic: [
            "sa", "السعودية", "ae", "امارات", "eg", "مصر", "ir", "ایران", "qa", "قطر",
            "jo", "الاردن", "ma", "المغرب", "dz", "الجزائر", "tn", "تونس", "sy", "سورية",
            "iq", "عراق", "om", "عمان", "ps", "فلسطين", "sd", "سودان", "ye", "اليمن",
            "bh", "البحرين", "mr", "موريتانيا", "pk", "پاکستان", "kw", "lb", "ly", "af",
            "عرب", "شبكة",
        ],
    ]

    private static let fileExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "heic", "webp", "svg", "tif", "tiff", "bmp",
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "rtf", "csv",
        "json", "xml", "htm", "html", "js", "swift", "kt", "cpp", "mp3", "mp4",
        "wav", "m4a", "aac", "mkv", "avi", "psd", "dmg", "pkg", "exe", "dll",
        "iso", "tar", "gz", "rar",
    ]

    private static let allowedHostMixes: [Set<UnicodeScript>] = [
        [.latin, .han, .hiragana, .katakana],
        [.latin, .han, .hangul],
        [.latin, .han, .bopomofo],
    ]

    private static let cjkAllowedMixScripts: Set<UnicodeScript> = [
        .han, .bopomofo, .hiragana, .katakana, .hangul,
    ]

    private static let identifierMixedScripts: Set<UnicodeScript> = [
        .latin, .cyrillic, .armenian, .cherokee,
    ]

    private static let identifierSingleNonLatinScripts: Set<UnicodeScript> = [
        .cyrillic, .armenian, .cherokee,
    ]

    static func scan(
        _ text: String,
        context: HiddenUnicodeContext,
        scannerFindings: [HiddenUnicodeFinding]
    ) -> (findings: [HiddenUnicodeFinding], lookalikes: [HiddenUnicodeLookalike]) {
        let window = HiddenUnicodeScanWindow.compute(in: text)
        let hostScan = HiddenUnicodeHosts.hosts(in: text, window: window)

        var findings = scannerFindings
        var lookalikes: [HiddenUnicodeLookalike] = []

        // Sorted by location so the loop below can binary-search them.
        let sortedHostRanges = hostScan.candidates.map(\.rawRange).sorted { lhs, rhs in
            lhs.location < rhs.location
        }

        // Rewrite raw invisible and control-character findings inside host ranges to .hiddenCharacterInHost
        if !sortedHostRanges.isEmpty {
            for index in findings.indices {
                let finding = findings[index]
                guard !finding.isSpan,
                      finding.rule == .invisibleCharacter || finding.rule == .controlCharacter else {
                    continue
                }
                if rangeIsInsideAny(finding.range, sortedRanges: sortedHostRanges) {
                    findings[index] = HiddenUnicodeFinding(
                        range: finding.range,
                        rule: .hiddenCharacterInHost,
                        label: finding.label
                    )
                }
            }
        }

        // Host rules: encoded hidden characters, mixed-script, Latin lookalike and whole-script lookalike labels
        for candidate in hostScan.candidates {
            evaluateHostCandidate(
                candidate,
                context: context,
                findings: &findings,
                lookalikes: &lookalikes
            )
        }

        // Identifier rule
        evaluateIdentifiers(
            in: text,
            window: window,
            context: context,
            urlRanges: hostScan.urlRanges,
            hostRanges: sortedHostRanges,
            findings: &findings,
            lookalikes: &lookalikes
        )

        lookalikes.sort { lhs, rhs in
            if lhs.range.location != rhs.range.location {
                return lhs.range.location < rhs.range.location
            }
            return lhs.range.length < rhs.range.length
        }

        return (findings, lookalikes)
    }

    // MARK: Host Evaluation

    private static func evaluateHostCandidate(
        _ candidate: HostCandidate,
        context: HiddenUnicodeContext,
        findings: inout [HiddenUnicodeFinding],
        lookalikes: inout [HiddenUnicodeLookalike]
    ) {
        // Percent-decoded non-exempt invisible, bidi, filler and control scalars, found via the scalar scanner
        if candidate.decodedScalars.contains(where: \.isPercentDecoded) {
            var decodedText = ""
            decodedText.unicodeScalars.reserveCapacity(candidate.decodedScalars.count)
            var spanMap: [(decodedRange: NSRange, rawRange: NSRange, isPercentDecoded: Bool)] = []
            spanMap.reserveCapacity(candidate.decodedScalars.count)
            var decodedUTF16 = 0
            for span in candidate.decodedScalars {
                guard let scalar = UnicodeScalar(span.value) else { continue }
                let len = scalar.utf16.count
                decodedText.unicodeScalars.append(scalar)
                spanMap.append((
                    decodedRange: NSRange(location: decodedUTF16, length: len),
                    rawRange: span.rawRange,
                    isPercentDecoded: span.isPercentDecoded
                ))
                decodedUTF16 += len
            }
            let decodedFindings = HiddenUnicode.scanScalarsOnly(decodedText)
            for df in decodedFindings {
                var minStart = Int.max
                var maxEnd = Int.min
                var overlapsPercentDecoded = false
                for entry in spanMap where NSIntersectionRange(entry.decodedRange, df.range).length > 0 {
                    if entry.isPercentDecoded {
                        overlapsPercentDecoded = true
                        minStart = min(minStart, entry.rawRange.location)
                        maxEnd = max(maxEnd, NSMaxRange(entry.rawRange))
                    }
                }
                if overlapsPercentDecoded {
                    findings.append(HiddenUnicodeFinding(
                        range: NSRange(location: minStart, length: maxEnd - minStart),
                        rule: .hiddenCharacterInHost,
                        label: ""
                    ))
                }
            }
        }

        let labels = HiddenUnicodeHosts.normalizedLabels(candidate)
        guard !labels.isEmpty else { return }

        let normalizedTLD = labels.last?.text ?? ""
        let exemptTurkish = normalizedTLD == "tr" || normalizedTLD == "az"
            || context.languageCodes.contains("tr") || context.languageCodes.contains("az")
        let exemptIcelandic = normalizedTLD == "is" || context.languageCodes.contains("is")

        func isExemptLatin(_ v: UInt32) -> Bool {
            (v == 0x0131 && exemptTurkish) || (v == 0x00FE && exemptIcelandic)
        }

        for label in labels {
            // Punycode-decoded hidden, bidi, filler and control scalars
            for hiddenRange in label.encodedHiddenRanges {
                findings.append(HiddenUnicodeFinding(
                    range: hiddenRange,
                    rule: .hiddenCharacterInHost,
                    label: ""
                ))
            }

            let scalars = Array(label.text.unicodeScalars)
            var scripts: Set<UnicodeScript> = []
            var letterInfos: [(value: UInt32, script: UnicodeScript?, rawRange: NSRange)] = []
            var hasNonASCIIDecimalDigit = false
            var hasAnyLookalikeLetter = !label.preNFKCLookalikes.isEmpty

            for (idx, s) in scalars.enumerated() {
                let v = s.value
                let rawRange = idx < label.scalarRanges.count ? label.scalarRanges[idx] : label.rawRange

                if UnicodeData.isLetter(v) {
                    let script = UnicodeData.script(of: v)
                    if let script, script != .common, script != .inherited {
                        scripts.insert(script)
                    }
                    if UnicodeData.lookalikes[v] != nil {
                        hasAnyLookalikeLetter = true
                    }
                    letterInfos.append((v, script, rawRange))
                } else if v > 0x7F && UnicodeData.isDecimalDigit(v) {
                    hasNonASCIIDecimalDigit = true
                    if let script = UnicodeData.script(of: v), script != .common, script != .inherited {
                        scripts.insert(script)
                    }
                }
            }

            for pre in label.preNFKCLookalikes {
                if pre.script != .common && pre.script != .inherited {
                    scripts.insert(pre.script)
                }
            }

            // Mixed-script host label
            var triggeredMixedScript = false
            if scripts.count > 1 {
                let isAllowedMix = allowedHostMixes.contains { scripts.isSubset(of: $0) }
                if !isAllowedMix && (hasAnyLookalikeLetter || hasNonASCIIDecimalDigit) {
                    triggeredMixedScript = true
                } else if isAllowedMix {
                    // Trigger if a Han/Bopomofo/Hiragana/Katakana/Hangul lookalike letter is directly next to an ASCII letter
                    for idx in scalars.indices {
                        let v = scalars[idx].value
                        guard UnicodeData.isLetter(v),
                              UnicodeData.lookalikes[v] != nil,
                              let script = UnicodeData.script(of: v),
                              cjkAllowedMixScripts.contains(script) else {
                            continue
                        }
                        let prevIsASCII = idx > 0 && isASCIILetter(scalars[idx - 1].value)
                        let nextIsASCII = idx + 1 < scalars.count && isASCIILetter(scalars[idx + 1].value)
                        if prevIsASCII || nextIsASCII {
                            triggeredMixedScript = true
                            break
                        }
                    }
                }
            }

            if triggeredMixedScript {
                findings.append(HiddenUnicodeFinding(
                    range: label.rawRange,
                    rule: .mixedScriptHost,
                    label: ""
                ))
                appendHostLookalikes(
                    letterInfos: letterInfos,
                    preNFKC: label.preNFKCLookalikes,
                    isPunycodeLabel: label.isPunycodeLabel,
                    filter: { v, _ in UnicodeData.lookalikes[v] != nil },
                    into: &lookalikes
                )
                continue
            }

            // Latin-script lookalike in host
            let allLettersAreLatin = !letterInfos.isEmpty
                && letterInfos.allSatisfy { $0.script == .latin }
                && label.preNFKCLookalikes.allSatisfy { $0.script == .latin }
                && (scripts == [.latin] || (scripts.isEmpty && !label.preNFKCLookalikes.isEmpty))
            if allLettersAreLatin {
                let hasNonExemptLatinLookalike = letterInfos.contains { info in
                    info.value > 0x7F && UnicodeData.lookalikes[info.value] != nil && !isExemptLatin(info.value)
                } || label.preNFKCLookalikes.contains { !isExemptLatin($0.scalar) }

                if hasNonExemptLatinLookalike {
                    findings.append(HiddenUnicodeFinding(
                        range: label.rawRange,
                        rule: .latinLookalikeInHost,
                        label: ""
                    ))
                    appendHostLookalikes(
                        letterInfos: letterInfos,
                        preNFKC: label.preNFKCLookalikes,
                        isPunycodeLabel: label.isPunycodeLabel,
                        filter: { v, _ in v > 0x7F && UnicodeData.lookalikes[v] != nil && !isExemptLatin(v) },
                        into: &lookalikes
                    )
                    continue
                }
            }

            // Whole-script lookalike host
            if !(candidate.isSchemeless && fileExtensions.contains(normalizedTLD)),
               letterInfos.count >= 4,
               scripts.count == 1,
               let singleScript = scripts.first,
               singleScript != .latin,
               letterInfos.allSatisfy({ UnicodeData.lookalikes[$0.value] != nil }) {
                let isExpectedForTLD = context.expectedScripts.contains(singleScript)
                    && (tldsByScript[singleScript]?.contains(normalizedTLD) ?? false)
                if !isExpectedForTLD {
                    findings.append(HiddenUnicodeFinding(
                        range: label.rawRange,
                        rule: .wholeScriptLookalikeHost,
                        label: ""
                    ))
                    appendHostLookalikes(
                        letterInfos: letterInfos,
                        preNFKC: [],
                        isPunycodeLabel: label.isPunycodeLabel,
                        filter: { v, _ in UnicodeData.lookalikes[v] != nil },
                        into: &lookalikes
                    )
                }
            }
        }
    }

    private static func appendHostLookalikes(
        letterInfos: [(value: UInt32, script: UnicodeScript?, rawRange: NSRange)],
        preNFKC: [NormalizedLabel.PreNFKCLookalike],
        isPunycodeLabel: Bool,
        filter: (UInt32, UnicodeScript?) -> Bool,
        into lookalikes: inout [HiddenUnicodeLookalike]
    ) {
        var emittedEncodedRanges: Set<NSRange> = []

        for pre in preNFKC {
            guard filter(pre.scalar, pre.script),
                  let asciiByte = UnicodeData.lookalikes[pre.scalar] else {
                continue
            }
            let asciiScalar = UnicodeScalar(asciiByte)
            if isPunycodeLabel {
                guard emittedEncodedRanges.insert(pre.rawRange).inserted else { continue }
            }
            lookalikes.append(HiddenUnicodeLookalike(
                range: pre.rawRange,
                script: pre.script,
                ascii: Character(asciiScalar),
                isEncodedLabel: isPunycodeLabel
            ))
        }

        for info in letterInfos {
            guard filter(info.value, info.script),
                  let asciiByte = UnicodeData.lookalikes[info.value],
                  let script = info.script else {
                continue
            }
            let asciiScalar = UnicodeScalar(asciiByte)
            if isPunycodeLabel {
                guard emittedEncodedRanges.insert(info.rawRange).inserted else { continue }
            }
            lookalikes.append(HiddenUnicodeLookalike(
                range: info.rawRange,
                script: script,
                ascii: Character(asciiScalar),
                isEncodedLabel: isPunycodeLabel
            ))
        }
    }

    // MARK: Identifier Evaluation

    private static func evaluateIdentifiers(
        in text: String,
        window: HiddenUnicodeScanWindow,
        context: HiddenUnicodeContext,
        urlRanges: [NSRange],
        hostRanges: [NSRange],
        findings: inout [HiddenUnicodeFinding],
        lookalikes: inout [HiddenUnicodeLookalike]
    ) {
        let scalars = text.unicodeScalars
        var idx = window.startIndex
        var utf16 = window.startUTF16
        var urlCursor = 0

        let exemptTurkish = context.languageCodes.contains("tr") || context.languageCodes.contains("az")
        let exemptIcelandic = context.languageCodes.contains("is")

        func isExemptIdentifierLetter(_ v: UInt32) -> Bool {
            (v == 0x0131 && exemptTurkish) || (v == 0x00FE && exemptIcelandic)
        }

        var token: [HostScalarSpan] = []

        func flushToken() {
            guard !token.isEmpty else { return }
            defer { token.removeAll(keepingCapacity: true) }

            let tokenRange = NSRange(
                location: token.first!.rawRange.location,
                length: NSMaxRange(token.last!.rawRange) - token.first!.rawRange.location
            )
            if rangeOverlapsAny(tokenRange, sortedRanges: urlRanges) {
                return
            }

            // Check identifier-like & ASCII-letter gate
            var hasUnderscore = false
            var hasCamelCase = false
            var hasSlash = false
            let startsWithDash = token.first?.value == 0x2D
            var startsWithSlashOrTildeSlash = false
            var asciiLetterCount = 0
            var prevLetterScalar: UnicodeScalar?

            if token.first?.value == 0x2F {
                startsWithSlashOrTildeSlash = true
            } else if token.count >= 2, token[0].value == 0x7E, token[1].value == 0x2F {
                startsWithSlashOrTildeSlash = true
            }

            for span in token {
                let v = span.value
                if v == 0x5F { hasUnderscore = true }
                if v == 0x2F { hasSlash = true }
                if isASCIILetter(v) { asciiLetterCount += 1 }

                if UnicodeData.isLetter(v), let s = UnicodeScalar(v) {
                    if let prev = prevLetterScalar,
                       Character(prev).isLowercase,
                       Character(s).isUppercase {
                        hasCamelCase = true
                    }
                    prevLetterScalar = s
                } else if !UnicodeData.isDefaultIgnorable(v) && !UnicodeData.isMark(v) {
                    prevLetterScalar = nil
                }
            }

            guard hasUnderscore || hasCamelCase || startsWithDash || hasSlash else { return }
            guard asciiLetterCount >= 2 || startsWithSlashOrTildeSlash else { return }

            // Split into `/` components (or single component if no `/`)
            var components: [[HostScalarSpan]] = [[]]
            if hasSlash {
                for span in token {
                    if span.value == 0x2F {
                        components.append([])
                    } else {
                        components[components.count - 1].append(span)
                    }
                }
            } else {
                components[0] = token
            }

            for comp in components {
                guard !comp.isEmpty else { continue }
                let compUTF16Len = NSMaxRange(comp.last!.rawRange) - comp.first!.rawRange.location
                guard compUTF16Len <= 256 else { continue }

                let hasCJKOrHangul = comp.contains { span in
                    guard UnicodeData.isLetter(span.value),
                          let script = UnicodeData.script(of: span.value) else {
                        return false
                    }
                    return script == .han || script == .hiragana || script == .katakana || script == .hangul
                }
                if hasCJKOrHangul {
                    continue
                }

                // Split component into segments at `~ _ - . $` and lower->upper transitions
                var segments: [[HostScalarSpan]] = [[]]
                var segPrevLetter: UnicodeScalar?

                for span in comp {
                    let v = span.value
                    if v == 0x7E || v == 0x5F || v == 0x2D || v == 0x2E || v == 0x24 {
                        segments.append([])
                        segPrevLetter = nil
                        continue
                    }

                    if UnicodeData.isLetter(v), let s = UnicodeScalar(v) {
                        if let prev = segPrevLetter,
                           Character(prev).isLowercase,
                           Character(s).isUppercase {
                            segments.append([])
                        }
                        segPrevLetter = s
                    } else if !UnicodeData.isDefaultIgnorable(v) && !UnicodeData.isMark(v) {
                        segPrevLetter = nil
                    }

                    segments[segments.count - 1].append(span)
                }

                for seg in segments {
                    guard !seg.isEmpty else { continue }
                    let segRange = NSRange(
                        location: seg.first!.rawRange.location,
                        length: NSMaxRange(seg.last!.rawRange) - seg.first!.rawRange.location
                    )
                    if rangeIsInsideAny(segRange, sortedRanges: hostRanges) {
                        continue
                    }

                    var asciiLetters = 0
                    var nonASCIILetters: [(value: UInt32, script: UnicodeScript?, rawRange: NSRange)] = []
                    var hasExemptNonASCII = false

                    for span in seg {
                        let v = span.value
                        guard UnicodeData.isLetter(v) else { continue }
                        if v <= 0x7F {
                            asciiLetters += 1
                        } else if isExemptIdentifierLetter(v) {
                            hasExemptNonASCII = true
                        } else {
                            nonASCIILetters.append((v, UnicodeData.script(of: v), span.rawRange))
                        }
                    }

                    guard !nonASCIILetters.isEmpty else { continue }

                    if asciiLetters > 0 {
                        // Mixed ASCII and non-ASCII letters: every non-exempt non-ASCII letter is in lookalikes with script in
                        // {latin, cyrillic, armenian, cherokee}, or {greek} when asciiLetters >= 3
                        let allValid = nonASCIILetters.allSatisfy { info in
                            guard UnicodeData.lookalikes[info.value] != nil, let script = info.script else {
                                return false
                            }
                            if script == .greek {
                                return asciiLetters >= 3
                            }
                            return identifierMixedScripts.contains(script)
                        }
                        if allValid {
                            findings.append(HiddenUnicodeFinding(
                                range: segRange,
                                rule: .mixedScriptIdentifier,
                                label: ""
                            ))
                            for info in nonASCIILetters {
                                if let asciiByte = UnicodeData.lookalikes[info.value],
                                   let script = info.script {
                                    lookalikes.append(HiddenUnicodeLookalike(
                                        range: info.rawRange,
                                        script: script,
                                        ascii: Character(UnicodeScalar(asciiByte))
                                    ))
                                }
                            }
                        }
                    } else if !hasExemptNonASCII {
                        // No ASCII letters: only non-exempt .latin lookalikes, OR only lookalikes of one script in
                        // {cyrillic, armenian, cherokee} not in expectedScripts
                        let allInLookalikes = nonASCIILetters.allSatisfy { UnicodeData.lookalikes[$0.value] != nil }
                        guard allInLookalikes else { continue }

                        let segScripts = Set(nonASCIILetters.compactMap(\.script))
                        guard segScripts.count == 1, let onlyScript = segScripts.first else { continue }

                        let triggers: Bool
                        if onlyScript == .latin {
                            triggers = true
                        } else if identifierSingleNonLatinScripts.contains(onlyScript) {
                            triggers = !context.expectedScripts.contains(onlyScript)
                        } else {
                            triggers = false
                        }

                        if triggers {
                            findings.append(HiddenUnicodeFinding(
                                range: segRange,
                                rule: .mixedScriptIdentifier,
                                label: ""
                            ))
                            for info in nonASCIILetters {
                                if let asciiByte = UnicodeData.lookalikes[info.value] {
                                    lookalikes.append(HiddenUnicodeLookalike(
                                        range: info.rawRange,
                                        script: onlyScript,
                                        ascii: Character(UnicodeScalar(asciiByte))
                                    ))
                                }
                            }
                        }
                    }
                }
            }
        }

        while idx < window.endIndex {
            let s = scalars[idx]
            let v = s.value
            let len = s.utf16.count

            while urlCursor < urlRanges.count, NSMaxRange(urlRanges[urlCursor]) <= utf16 {
                urlCursor += 1
            }
            if urlCursor < urlRanges.count,
               utf16 >= urlRanges[urlCursor].location,
               utf16 < NSMaxRange(urlRanges[urlCursor]) {
                flushToken()
                utf16 += len
                idx = scalars.index(after: idx)
                continue
            }

            if token.isEmpty && v == 0x7E { // leading '~' immediately followed by '/'
                let nextIdx = scalars.index(after: idx)
                if nextIdx < window.endIndex, scalars[nextIdx].value == 0x2F {
                    token.append(HostScalarSpan(value: v, rawRange: NSRange(location: utf16, length: len)))
                    utf16 += len
                    idx = nextIdx
                    continue
                }
            }

            if isIdentifierTokenScalar(v) {
                token.append(HostScalarSpan(value: v, rawRange: NSRange(location: utf16, length: len)))
            } else {
                flushToken()
            }

            utf16 += len
            idx = scalars.index(after: idx)
        }
        flushToken()
    }

    // MARK: Binary Search & Helpers

    private static func rangeIsInsideAny(_ target: NSRange, sortedRanges: [NSRange]) -> Bool {
        guard !sortedRanges.isEmpty else { return false }
        var lo = 0
        var hi = sortedRanges.count - 1
        var candidateIdx = -1

        while lo <= hi {
            let mid = lo + (hi - lo) / 2
            if sortedRanges[mid].location <= target.location {
                candidateIdx = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }

        // Check candidateIdx and earlier overlapping ranges if any (rarely > 1, e.g. userinfo vs full)
        var i = candidateIdx
        while i >= 0 {
            let r = sortedRanges[i]
            if NSMaxRange(target) <= NSMaxRange(r) && target.location >= r.location {
                return true
            }
            if NSMaxRange(r) <= target.location {
                break
            }
            i -= 1
        }
        return false
    }

    private static func rangeOverlapsAny(_ target: NSRange, sortedRanges: [NSRange]) -> Bool {
        guard !sortedRanges.isEmpty else { return false }
        let targetEnd = NSMaxRange(target)
        var lo = 0
        var hi = sortedRanges.count - 1
        while lo <= hi {
            let mid = lo + (hi - lo) / 2
            let r = sortedRanges[mid]
            if NSMaxRange(r) <= target.location {
                lo = mid + 1
            } else if r.location >= targetEnd {
                hi = mid - 1
            } else {
                return true
            }
        }
        return false
    }

    @inline(__always)
    private static func isASCIILetter(_ v: UInt32) -> Bool {
        (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
    }

    @inline(__always)
    private static func isIdentifierTokenScalar(_ v: UInt32) -> Bool {
        v == 0x5F || v == 0x2D || v == 0x2E || v == 0x2F || v == 0x24
            || UnicodeData.isLetter(v)
            || UnicodeData.isMark(v)
            || UnicodeData.isDecimalDigit(v)
            || UnicodeData.isDefaultIgnorable(v)
    }
}
