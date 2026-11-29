import CryptoKit
import Foundation

// MARK: - CLI & Errors

private struct GeneratorError: Error, CustomStringConvertible {
    let description: String
}

private func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("Error: \(message)\n").utf8))
    exit(1)
}

// MARK: - Validation & Sanitization

private let swiftKeywords: Set<String> = [
    "associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func",
    "import", "init", "inout", "internal", "let", "open", "operator", "private",
    "precedencegroup", "protocol", "public", "rethrows", "static", "struct",
    "subscript", "typealias", "var", "break", "case", "catch", "continue", "default",
    "defer", "do", "else", "fallthrough", "for", "guard", "if", "in", "repeat",
    "return", "throw", "switch", "where", "while", "as", "any", "false", "is",
    "nil", "self", "super", "throws", "true", "try", "async", "await",
]

private func isValidVersion(_ version: String) -> Bool {
    let parts = version.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return false }
    return parts.allSatisfy { part in
        !part.isEmpty && part.allSatisfy { $0.isASCII && $0.isNumber }
    }
}

private func isValidScriptName(_ name: String) -> Bool {
    guard let first = name.first, first.isASCII, first.isLetter else {
        return false
    }
    return name.allSatisfy { ch in
        ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_")
    }
}

private func lowerCamelCase(_ scriptName: String) -> String {
    let parts = scriptName.split(separator: "_", omittingEmptySubsequences: false)
    guard let first = parts.first, !first.isEmpty else { return "" }
    var result = first.lowercased()
    for part in parts.dropFirst() {
        guard !part.isEmpty else { return "" }
        let lower = part.lowercased()
        result += lower.prefix(1).uppercased() + lower.dropFirst()
    }
    return result
}

private func sanitizeComment(_ raw: String, file: String) throws -> String {
    if raw.contains("/*") || raw.contains("*/") {
        throw GeneratorError(description: "\(file): comment contains forbidden /* or */ sequence")
    }
    var scalars: [Unicode.Scalar] = []
    scalars.reserveCapacity(raw.unicodeScalars.count)
    for scalar in raw.unicodeScalars {
        let v = scalar.value
        if v == 0x0D || v == 0x0A {
            continue
        }
        // Strip Cc (0x00...0x1F, 0x7F) and Cf / non-ASCII; allow printable ASCII 0x20...0x7E
        if v >= 0x20 && v <= 0x7E {
            scalars.append(scalar)
        }
    }
    let sanitized = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
    if sanitized.contains("/*") || sanitized.contains("*/") {
        throw GeneratorError(description: "\(file): sanitized comment contains forbidden /* or */ sequence")
    }
    return sanitized
}

// MARK: - Input Loading & Provenance

private let requiredFiles: [String] = [
    "confusables.txt",
    "Scripts.txt",
    "DerivedGeneralCategory.txt",
    "DerivedCoreProperties.txt",
    "DerivedBidiClass.txt",
    "IndicSyllabicCategory.txt",
    "emoji-data.txt",
]

private func sha256Hex(of data: Data) -> String {
    let digest = SHA256.hash(data: data)
    return digest.map { String(format: "%02x", $0) }.joined()
}

private func verifySHA256Manifest(at manifestURL: URL, digests: [String: String]) throws {
    let content: String
    do {
        content = try String(contentsOf: manifestURL, encoding: .utf8)
    } catch {
        throw GeneratorError(description: "Failed to read \(manifestURL.path): \(error)")
    }

    var seen: [String: String] = [:]
    for (index, rawLine) in content.split(whereSeparator: \.isNewline).enumerated() {
        let line = String(rawLine).trimmingCharacters(in: .whitespaces)
        if line.isEmpty { continue }
        let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
        guard parts.count == 2 else {
            throw GeneratorError(description: "unicode-data.sha256 line \(index + 1): invalid format")
        }
        let hash = String(parts[0]).lowercased()
        let filename = String(parts[1]).trimmingCharacters(in: .whitespaces)
        guard hash.count == 64, hash.allSatisfy({ ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") }) else {
            throw GeneratorError(description: "unicode-data.sha256 line \(index + 1): invalid SHA-256 hex digest for \(filename)")
        }
        if seen[filename] != nil {
            throw GeneratorError(description: "unicode-data.sha256: duplicate entry for \(filename)")
        }
        seen[filename] = hash
    }

    let expectedSet = Set(requiredFiles)
    let seenSet = Set(seen.keys)
    let missing = expectedSet.subtracting(seenSet).sorted()
    if !missing.isEmpty {
        throw GeneratorError(description: "unicode-data.sha256: missing entries for \(missing.joined(separator: ", "))")
    }
    let extra = seenSet.subtracting(expectedSet).sorted()
    if !extra.isEmpty {
        throw GeneratorError(description: "unicode-data.sha256: unexpected entries \(extra.joined(separator: ", "))")
    }

    for file in requiredFiles {
        guard let expected = seen[file], let actual = digests[file] else {
            throw GeneratorError(description: "unicode-data.sha256: missing digest for \(file)")
        }
        if expected != actual {
            throw GeneratorError(description: "unicode-data.sha256: SHA-256 mismatch for \(file) (expected \(expected), got \(actual))")
        }
    }
}

private func extractVersion(from content: String, filename: String) throws -> String {
    let lines = content.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).prefix(30)
    switch filename {
    case "confusables.txt", "emoji-data.txt":
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("# Version:") {
                let ver = trimmed.dropFirst("# Version:".count).trimmingCharacters(in: .whitespaces)
                guard isValidVersion(ver) else {
                    throw GeneratorError(description: "\(filename): invalid version '\(ver)'")
                }
                return ver
            }
        }
        throw GeneratorError(description: "\(filename): missing '# Version: X.Y.Z' header")
    default:
        let stem = filename.replacingOccurrences(of: ".txt", with: "")
        let prefix = "# \(stem)-"
        let suffix = ".txt"
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(prefix) && trimmed.hasSuffix(suffix) {
                let start = trimmed.index(trimmed.startIndex, offsetBy: prefix.count)
                let end = trimmed.index(trimmed.endIndex, offsetBy: -suffix.count)
                let ver = String(trimmed[start..<end])
                guard isValidVersion(ver) else {
                    throw GeneratorError(description: "\(filename): invalid version '\(ver)'")
                }
                return ver
            }
        }
        throw GeneratorError(description: "\(filename): missing '\(prefix)X.Y.Z\(suffix)' header")
    }
}

// MARK: - Parsing Helpers

private func parseRangeToken(_ token: String, file: String, lineNumber: Int) throws -> (UInt32, UInt32) {
    let trimmed = token.trimmingCharacters(in: .whitespaces)
    if let dots = trimmed.range(of: "..") {
        let lowerStr = String(trimmed[..<dots.lowerBound])
        let upperStr = String(trimmed[dots.upperBound...])
        guard let lower = UInt32(lowerStr, radix: 16),
              let upper = UInt32(upperStr, radix: 16),
              lower <= upper, upper <= 0x10FFFF else {
            throw GeneratorError(description: "\(file):\(lineNumber): invalid codepoint range '\(trimmed)'")
        }
        return (lower, upper)
    } else {
        guard let value = UInt32(trimmed, radix: 16), value <= 0x10FFFF else {
            throw GeneratorError(description: "\(file):\(lineNumber): invalid codepoint '\(trimmed)'")
        }
        return (value, value)
    }
}

private func mergeRanges(_ ranges: [(UInt32, UInt32)]) -> [(UInt32, UInt32)] {
    guard !ranges.isEmpty else { return [] }
    let sorted = ranges.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
    var merged: [(UInt32, UInt32)] = []
    merged.reserveCapacity(sorted.count)
    var current = sorted[0]
    for next in sorted.dropFirst() {
        if next.0 <= current.1 + 1 {
            current.1 = max(current.1, next.1)
        } else {
            merged.append(current)
            current = next
        }
    }
    merged.append(current)
    return merged
}

private func rangesContain(_ sortedMerged: [(UInt32, UInt32)], _ scalar: UInt32) -> Bool {
    var low = 0
    var high = sortedMerged.count - 1
    while low <= high {
        let mid = low + (high - low) / 2
        let (l, u) = sortedMerged[mid]
        if scalar < l {
            high = mid - 1
        } else if scalar > u {
            low = mid + 1
        } else {
            return true
        }
    }
    return false
}

private func parsePropertyRanges(
    _ content: String,
    filename: String,
    matching properties: Set<String>
) throws -> [(UInt32, UInt32)] {
    var result: [(UInt32, UInt32)] = []
    for (idx, rawLine) in content.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
        let lineNoComment: Substring
        if let hash = rawLine.firstIndex(of: "#") {
            lineNoComment = rawLine[..<hash]
        } else {
            lineNoComment = rawLine
        }
        let trimmed = lineNoComment.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { continue }
        guard let semi = trimmed.firstIndex(of: ";") else { continue }
        let propPart = trimmed[trimmed.index(after: semi)...]
        let propName: String
        if let nextSemi = propPart.firstIndex(of: ";") {
            propName = propPart[..<nextSemi].trimmingCharacters(in: .whitespaces)
        } else {
            propName = propPart.trimmingCharacters(in: .whitespaces)
        }
        if properties.contains(propName) {
            let rangeToken = String(trimmed[..<semi])
            result.append(try parseRangeToken(rangeToken, file: filename, lineNumber: idx + 1))
        }
    }
    return mergeRanges(result)
}

// MARK: - Main

func run() throws {
    guard CommandLine.arguments.count == 3 else {
        throw GeneratorError(description: "Usage: swift scripts/GenerateUnicodeData.swift <data-dir> <output-file>")
    }

    let dataDirURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let outputFileURL = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: false)

    var fileData: [String: Data] = [:]
    var fileContents: [String: String] = [:]
    var fileDigests: [String: String] = [:]

    for filename in requiredFiles {
        let url = dataDirURL.appendingPathComponent(filename)
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw GeneratorError(description: "Missing or unreadable input file \(url.path): \(error)")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw GeneratorError(description: "\(filename): not valid UTF-8")
        }
        fileData[filename] = data
        fileContents[filename] = text
        fileDigests[filename] = sha256Hex(of: data)
    }

    let manifestURL = dataDirURL.appendingPathComponent("unicode-data.sha256")
    if FileManager.default.fileExists(atPath: manifestURL.path) {
        try verifySHA256Manifest(at: manifestURL, digests: fileDigests)
    }

    var versions: [String: String] = [:]
    for filename in requiredFiles {
        versions[filename] = try extractVersion(from: fileContents[filename]!, filename: filename)
    }
    let uniqueVersions = Set(versions.values)
    guard uniqueVersions.count == 1, let unicodeVersion = uniqueVersions.first else {
        let details = requiredFiles.map { "\($0)=\(versions[$0] ?? "?")" }.joined(separator: ", ")
        throw GeneratorError(description: "Input file versions disagree: \(details)")
    }

    // 1. Parse Scripts.txt
    struct ScriptRange {
        let lower: UInt32
        var upper: UInt32
        let scriptName: String
    }

    var rawScriptRanges: [ScriptRange] = []
    var scriptNamesInOrder: [String] = []
    var seenScriptNames: Set<String> = []

    let scriptsText = fileContents["Scripts.txt"]!
    for (idx, rawLine) in scriptsText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
        let lineNoComment: Substring
        if let hash = rawLine.firstIndex(of: "#") {
            lineNoComment = rawLine[..<hash]
        } else {
            lineNoComment = rawLine
        }
        let trimmed = lineNoComment.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { continue }
        guard let semi = trimmed.firstIndex(of: ";") else {
            throw GeneratorError(description: "Scripts.txt:\(idx + 1): missing ';'")
        }
        let rangeToken = String(trimmed[..<semi])
        let scriptName = trimmed[trimmed.index(after: semi)...].trimmingCharacters(in: .whitespaces)
        guard isValidScriptName(scriptName) else {
            throw GeneratorError(description: "Scripts.txt:\(idx + 1): invalid script name '\(scriptName)'")
        }
        let caseName = lowerCamelCase(scriptName)
        guard !caseName.isEmpty, !swiftKeywords.contains(caseName) else {
            throw GeneratorError(description: "Scripts.txt:\(idx + 1): script name '\(scriptName)' maps to invalid or reserved Swift identifier '\(caseName)'")
        }
        let (lower, upper) = try parseRangeToken(rangeToken, file: "Scripts.txt", lineNumber: idx + 1)
        rawScriptRanges.append(ScriptRange(lower: lower, upper: upper, scriptName: scriptName))
        if seenScriptNames.insert(scriptName).inserted {
            scriptNamesInOrder.append(scriptName)
        }
    }

    scriptNamesInOrder.sort()
    var scriptIDByName: [String: UInt16] = [:]
    for (index, name) in scriptNamesInOrder.enumerated() {
        scriptIDByName[name] = UInt16(index)
    }

    rawScriptRanges.sort { $0.lower == $1.lower ? $0.upper < $1.upper : $0.lower < $1.lower }
    var mergedScriptRanges: [ScriptRange] = []
    mergedScriptRanges.reserveCapacity(rawScriptRanges.count)
    for range in rawScriptRanges {
        if let last = mergedScriptRanges.last {
            if range.lower <= last.upper {
                throw GeneratorError(description: "Scripts.txt: overlapping ranges at \(String(format: "0x%X", range.lower))")
            }
            if last.scriptName == range.scriptName && last.upper + 1 == range.lower {
                mergedScriptRanges[mergedScriptRanges.count - 1].upper = range.upper
                continue
            }
        }
        mergedScriptRanges.append(range)
    }

    func scriptOf(_ scalar: UInt32) -> String? {
        var low = 0
        var high = mergedScriptRanges.count - 1
        while low <= high {
            let mid = low + (high - low) / 2
            let r = mergedScriptRanges[mid]
            if scalar < r.lower {
                high = mid - 1
            } else if scalar > r.upper {
                low = mid + 1
            } else {
                return r.scriptName
            }
        }
        return nil
    }

    // 2. Parse DerivedGeneralCategory.txt
    let dgcText = fileContents["DerivedGeneralCategory.txt"]!
    let letterCategories: Set<String> = ["Lu", "Ll", "Lt", "Lm", "Lo"]
    let markCategories: Set<String> = ["Mn", "Mc", "Me"]
    let letterRanges = try parsePropertyRanges(dgcText, filename: "DerivedGeneralCategory.txt", matching: letterCategories)
    let markRanges = try parsePropertyRanges(dgcText, filename: "DerivedGeneralCategory.txt", matching: markCategories)
    let decimalDigitRanges = try parsePropertyRanges(dgcText, filename: "DerivedGeneralCategory.txt", matching: ["Nd"])

    // 3. Parse DerivedCoreProperties.txt
    let dcpText = fileContents["DerivedCoreProperties.txt"]!
    let defaultIgnorableRanges = try parsePropertyRanges(dcpText, filename: "DerivedCoreProperties.txt", matching: ["Default_Ignorable_Code_Point"])

    // 4. Parse emoji-data.txt
    let emojiText = fileContents["emoji-data.txt"]!
    let extendedPictographicRanges = try parsePropertyRanges(emojiText, filename: "emoji-data.txt", matching: ["Extended_Pictographic"])
    let emojiRanges = try parsePropertyRanges(emojiText, filename: "emoji-data.txt", matching: ["Emoji"])

    // 5. Parse DerivedBidiClass.txt -> rtlScripts
    let bidiText = fileContents["DerivedBidiClass.txt"]!
    let rtlBidiRanges = try parsePropertyRanges(bidiText, filename: "DerivedBidiClass.txt", matching: ["R", "AL"])
    var rtlScriptSet: Set<String> = []
    for (lower, upper) in rtlBidiRanges {
        var s = lower
        while s <= upper {
            // Find the script range containing s, if any, to jump across large blocks quickly
            var low = 0
            var high = mergedScriptRanges.count - 1
            var matched: ScriptRange?
            while low <= high {
                let mid = low + (high - low) / 2
                let r = mergedScriptRanges[mid]
                if s < r.lower {
                    high = mid - 1
                } else if s > r.upper {
                    low = mid + 1
                } else {
                    matched = r
                    break
                }
            }
            if let r = matched {
                if r.scriptName != "Common" && r.scriptName != "Inherited" {
                    rtlScriptSet.insert(r.scriptName)
                }
                s = min(upper, r.upper) + 1
            } else {
                // Jump to next script range start if any
                if low < mergedScriptRanges.count && mergedScriptRanges[low].lower <= upper {
                    s = mergedScriptRanges[low].lower
                } else {
                    break
                }
            }
        }
    }

    // 6. Parse IndicSyllabicCategory.txt -> brahmicScripts
    let indicText = fileContents["IndicSyllabicCategory.txt"]!
    let viramaRanges = try parsePropertyRanges(indicText, filename: "IndicSyllabicCategory.txt", matching: ["Virama", "Invisible_Stacker"])
    var brahmicScriptSet: Set<String> = []
    for (lower, upper) in viramaRanges {
        for s in lower...upper {
            if let name = scriptOf(s), name != "Common", name != "Inherited" {
                brahmicScriptSet.insert(name)
            }
        }
    }

    // 7. Constant arabicScripts
    let arabicScriptNames: [String] = [
        "Arabic", "Syriac", "Nko", "Mandaic", "Hanifi_Rohingya",
        "Adlam", "Mongolian", "Manichaean", "Psalter_Pahlavi",
        "Sogdian", "Old_Sogdian", "Old_Uyghur", "Chorasmian",
    ]
    for name in arabicScriptNames where scriptIDByName[name] == nil {
        throw GeneratorError(description: "Scripts.txt: expected cursive Arabic-group script '\(name)' not found")
    }

    // 8. Parse confusables.txt
    struct LookalikeEntry {
        let source: UInt32
        let asciiByte: UInt8
        let comment: String
    }

    let droppedNamePrefixes = [
        "FULLWIDTH",
        "MATHEMATICAL",
        "DOUBLE-STRUCK",
        "SCRIPT",
        "OUTLINED",
        "SEGMENTED",
    ]

    var lookalikes: [LookalikeEntry] = []
    var seenSources: Set<UInt32> = []
    let confusablesText = fileContents["confusables.txt"]!
    for (idx, rawLine) in confusablesText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
        let lineStr = String(rawLine)
        let trimmedLine = lineStr.trimmingCharacters(in: .whitespaces)
        if trimmedLine.isEmpty || trimmedLine.hasPrefix("#") { continue }

        guard let hashIdx = lineStr.firstIndex(of: "#") else {
            throw GeneratorError(description: "confusables.txt:\(idx + 1): missing '#' comment")
        }
        let dataPart = String(lineStr[..<hashIdx])
        let commentPart = String(lineStr[lineStr.index(after: hashIdx)...])

        let fields = dataPart.split(separator: ";", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard fields.count >= 3 else { continue }
        guard fields[2] == "MA" else { continue }

        let srcTokens = fields[0].split(whereSeparator: \.isWhitespace)
        let tgtTokens = fields[1].split(whereSeparator: \.isWhitespace)
        guard srcTokens.count == 1, tgtTokens.count == 1 else { continue }

        guard let src = UInt32(srcTokens[0], radix: 16), src > 0x7F, src <= 0x10FFFF else { continue }
        guard let tgt = UInt32(tgtTokens[0], radix: 16) else { continue }
        let isTargetASCIIAlnum = (tgt >= 0x30 && tgt <= 0x39) || (tgt >= 0x41 && tgt <= 0x5A) || (tgt >= 0x61 && tgt <= 0x7A)
        guard isTargetASCIIAlnum else { continue }

        guard let srcScript = scriptOf(src), srcScript != "Common", srcScript != "Inherited" else { continue }
        guard rangesContain(letterRanges, src) else { continue }

        // Extract SOURCE NAME from comment: "( x → y ) SOURCE NAME → TARGET NAME"
        guard let closeParenRange = commentPart.range(of: ") ") else {
            throw GeneratorError(description: "confusables.txt:\(idx + 1): unexpected comment format '\(commentPart)'")
        }
        let afterParen = commentPart[closeParenRange.upperBound...]
        guard let arrowRange = afterParen.range(of: " → ") else {
            throw GeneratorError(description: "confusables.txt:\(idx + 1): missing ' → ' in comment '\(commentPart)'")
        }
        let rawSourceName = String(afterParen[..<arrowRange.lowerBound])
        let sourceName = try sanitizeComment(rawSourceName, file: "confusables.txt:\(idx + 1)")
        if droppedNamePrefixes.contains(where: { sourceName.hasPrefix($0) }) {
            continue
        }

        guard seenSources.insert(src).inserted else { continue }
        let asciiChar = String(UnicodeScalar(tgt)!)
        lookalikes.append(LookalikeEntry(
            source: src,
            asciiByte: UInt8(tgt),
            comment: "\(sourceName) -> \(asciiChar)"
        ))
    }

    lookalikes.sort { $0.source < $1.source }

    // MARK: - Emit Output

    var out: [String] = []
    out.reserveCapacity(mergedScriptRanges.count + lookalikes.count + 200)

    out.append("// Generated by scripts/GenerateUnicodeData.swift from Unicode \(unicodeVersion) data. Do not edit.")
    for filename in requiredFiles {
        out.append("// Input SHA-256: \(filename)=\(fileDigests[filename]!)")
    }
    out.append("")
    out.append("nonisolated enum UnicodeData {")
    out.append("    nonisolated enum UnicodeScript: UInt16, Hashable {")
    for (index, name) in scriptNamesInOrder.enumerated() {
        out.append("        case \(lowerCamelCase(name)) = \(index)")
    }
    out.append("")
    out.append("        var englishName: String {")
    out.append("            switch self {")
    for name in scriptNamesInOrder {
        let english = name.replacingOccurrences(of: "_", with: " ")
        out.append("            case .\(lowerCamelCase(name)): return \"\(english)\"")
    }
    out.append("            }")
    out.append("        }")
    out.append("    }")
    out.append("")
    out.append("    static let version: String = \"\(unicodeVersion)\"")
    out.append("")

    out.append("    static let scriptRanges: [UInt64] = [")
    for r in mergedScriptRanges {
        let id = scriptIDByName[r.scriptName]!
        let packed = (UInt64(r.lower) << 40) | (UInt64(r.upper) << 16) | UInt64(id)
        let loHex = String(format: "%06X", r.lower)
        let hiHex = String(format: "%06X", r.upper)
        let idHex = String(format: "%04X", id)
        _ = packed
        out.append("        0x\(loHex)_\(hiHex)_\(idHex), // \(r.scriptName)")
    }
    out.append("    ]")
    out.append("")

    out.append("    private static let lookalikeEntries: [UInt64] = [")
    for entry in lookalikes {
        let srcHex = String(format: "%06X", entry.source)
        let byteHex = String(format: "%02X", entry.asciiByte)
        out.append("        0x\(srcHex)_\(byteHex), // \(entry.comment)")
    }
    out.append("    ]")
    out.append("")

    out.append("    static let lookalikes: [UInt32: UInt8] = {")
    out.append("        var table: [UInt32: UInt8] = [:]")
    out.append("        table.reserveCapacity(lookalikeEntries.count)")
    out.append("        for entry in lookalikeEntries {")
    out.append("            table[UInt32(entry >> 8)] = UInt8(truncatingIfNeeded: entry)")
    out.append("        }")
    out.append("        return table")
    out.append("    }()")
    out.append("")

    func appendPackedRanges(name: String, ranges: [(UInt32, UInt32)]) {
        out.append("    private static let \(name): [UInt64] = [")
        for (lower, upper) in ranges {
            let loHex = String(format: "%08X", lower)
            let hiHex = String(format: "%08X", upper)
            out.append("        0x\(loHex)_\(hiHex),")
        }
        out.append("    ]")
        out.append("")
    }

    appendPackedRanges(name: "letterRanges", ranges: letterRanges)
    appendPackedRanges(name: "markRanges", ranges: markRanges)
    appendPackedRanges(name: "decimalDigitRanges", ranges: decimalDigitRanges)
    appendPackedRanges(name: "defaultIgnorableRanges", ranges: defaultIgnorableRanges)
    appendPackedRanges(name: "extendedPictographicRanges", ranges: extendedPictographicRanges)
    appendPackedRanges(name: "emojiRanges", ranges: emojiRanges)

    func appendScriptSet(name: String, scripts: [String]) {
        let cases = scripts.sorted().map { ".\(lowerCamelCase($0))" }.joined(separator: ", ")
        out.append("    static let \(name): Set<UnicodeScript> = [\(cases)]")
    }

    appendScriptSet(name: "rtlScripts", scripts: Array(rtlScriptSet))
    appendScriptSet(name: "brahmicScripts", scripts: Array(brahmicScriptSet))
    appendScriptSet(name: "arabicScripts", scripts: arabicScriptNames)
    out.append("")

    out.append("""
        static func script(of scalar: UInt32) -> UnicodeScript? {
            var low = 0
            var high = scriptRanges.count - 1
            while low <= high {
                let mid = low + (high - low) / 2
                let entry = scriptRanges[mid]
                let lower = UInt32(entry >> 40)
                let upper = UInt32((entry >> 16) & 0xFF_FFFF)
                if scalar < lower {
                    high = mid - 1
                } else if scalar > upper {
                    low = mid + 1
                } else {
                    return UnicodeScript(rawValue: UInt16(truncatingIfNeeded: entry))
                }
            }
            return nil
        }

        private static func contains(_ ranges: [UInt64], _ scalar: UInt32) -> Bool {
            var low = 0
            var high = ranges.count - 1
            while low <= high {
                let mid = low + (high - low) / 2
                let entry = ranges[mid]
                let lower = UInt32(entry >> 32)
                let upper = UInt32(truncatingIfNeeded: entry)
                if scalar < lower {
                    high = mid - 1
                } else if scalar > upper {
                    low = mid + 1
                } else {
                    return true
                }
            }
            return false
        }

        static func isLetter(_ scalar: UInt32) -> Bool {
            contains(letterRanges, scalar)
        }

        static func isMark(_ scalar: UInt32) -> Bool {
            contains(markRanges, scalar)
        }

        static func isDecimalDigit(_ scalar: UInt32) -> Bool {
            contains(decimalDigitRanges, scalar)
        }

        static func isDefaultIgnorable(_ scalar: UInt32) -> Bool {
            contains(defaultIgnorableRanges, scalar)
        }

        static func isExtendedPictographic(_ scalar: UInt32) -> Bool {
            contains(extendedPictographicRanges, scalar)
        }

        static func isEmoji(_ scalar: UInt32) -> Bool {
            contains(emojiRanges, scalar)
        }
    }

    typealias UnicodeScript = UnicodeData.UnicodeScript
    """)

    let output = out.joined(separator: "\n") + "\n"
    try output.write(to: outputFileURL, atomically: true, encoding: .utf8)
}

do {
    try run()
} catch {
    fail("\(error)")
}
