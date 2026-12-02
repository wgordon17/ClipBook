import AppKit
import Foundation
@testable import ClipBook
import Testing
import WebKit

@Suite
enum HiddenUnicodeTests {
    @Suite
    struct UnicodeDataTests {
        @Test
        func versionIsPinned() {
            #expect(UnicodeData.version == "18.0.0")
        }

        @Test
        func lookalikesTableContainsExpectedMappingsAndExclusions() {
            #expect(UnicodeData.lookalikes[0x0430] == UInt8(ascii: "a"))
            #expect(UnicodeData.lookalikes[0x03BF] == UInt8(ascii: "o"))
            #expect(UnicodeData.lookalikes[0x0555] == UInt8(ascii: "O"))
            #expect(UnicodeData.lookalikes[0x13A0] == UInt8(ascii: "D"))
            #expect(UnicodeData.lookalikes[0x0261] == UInt8(ascii: "g"))

            #expect(UnicodeData.lookalikes[0x0049] == nil)
            #expect(UnicodeData.lookalikes[0xFF41] == nil)
            #expect(UnicodeData.lookalikes[0x1D41A] == nil)
            #expect(UnicodeData.lookalikes[0x2113] == nil)
            #expect(UnicodeData.lookalikes[0x0969] == nil)
            #expect(UnicodeData.lookalikes[0x0B03] == nil)
        }

        @Test
        func lookalikesKeysAreNonASCIIAndValuesAreASCIIAlphanumeric() {
            #expect(!UnicodeData.lookalikes.isEmpty)
            for (key, value) in UnicodeData.lookalikes {
                #expect(key > 0x7F)
                let isDigit = (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(value)
                let isUpper = (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(value)
                let isLower = (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(value)
                #expect(isDigit || isUpper || isLower)
            }
        }

        @Test
        func generalCategoryPredicates() {
            #expect(UnicodeData.isLetter(0x0430))
            #expect(!UnicodeData.isLetter(0x0969))
            #expect(UnicodeData.isMark(0x0301))
            #expect(UnicodeData.isDecimalDigit(0x0969))
            #expect(UnicodeData.isDecimalDigit(0x0030))
            #expect(!UnicodeData.isDecimalDigit(0x0041))
        }

        @Test
        func scriptEnglishNames() {
            #expect(UnicodeScript.oldItalic.englishName == "Old Italic")
            #expect(UnicodeScript.cyrillic.englishName == "Cyrillic")
        }

        @Test
        func scriptLookup() {
            #expect(UnicodeData.script(of: 0x0430) == .cyrillic)
            #expect(UnicodeData.script(of: 0x0061) == .latin)
            #expect(UnicodeData.script(of: 0x05D0) == .hebrew)
            #expect(UnicodeData.script(of: 0x4E00) == .han)
            #expect(UnicodeData.script(of: 0x0020) == .common)
            #expect(UnicodeData.script(of: 0x0300) == .inherited)
            #expect(UnicodeData.script(of: 0x0378) == nil)
        }

        @Test
        func ignorableAndEmojiPredicates() {
            #expect(UnicodeData.isDefaultIgnorable(0x200B))
            #expect(UnicodeData.isDefaultIgnorable(0xE0041))
            #expect(!UnicodeData.isDefaultIgnorable(0x0041))
            #expect(UnicodeData.isExtendedPictographic(0x1F600))
            #expect(UnicodeData.isEmoji(0x1F600))
            #expect(UnicodeData.isEmoji(0x0031))
            #expect(!UnicodeData.isEmoji(0x0041))
        }

        @Test
        func scriptSets() {
            let expectedRTL: [UnicodeScript] = [
                .arabic, .hebrew, .syriac, .thaana, .nko,
                .samaritan, .mandaic, .adlam, .hanifiRohingya, .yezidi, .garay
            ]
            for script in expectedRTL {
                #expect(UnicodeData.rtlScripts.contains(script))
            }
            #expect(!UnicodeData.rtlScripts.contains(.latin))
            #expect(!UnicodeData.rtlScripts.contains(.common))

            let expectedBrahmic: [UnicodeScript] = [
                .devanagari, .bengali, .tamil, .sinhala, .khmer, .myanmar
            ]
            for script in expectedBrahmic {
                #expect(UnicodeData.brahmicScripts.contains(script))
            }
            #expect(!UnicodeData.brahmicScripts.contains(.latin))
            #expect(!UnicodeData.brahmicScripts.contains(.arabic))

            #expect(UnicodeData.arabicScripts.contains(.arabic))
        }

        @Test
        func scriptRangesAreSortedNonOverlappingAndValid() {
            #expect(!UnicodeData.scriptRanges.isEmpty)
            var previousUpper: UInt32?
            for entry in UnicodeData.scriptRanges {
                let lower = UInt32(entry >> 40)
                let upper = UInt32((entry >> 16) & 0xFF_FFFF)
                let rawScript = UInt16(truncatingIfNeeded: entry)
                #expect(lower <= upper)
                if let prev = previousUpper {
                    #expect(prev < lower)
                }
                #expect(UnicodeScript(rawValue: rawScript) != nil)
                previousUpper = upper
            }
        }

        @Test
        func canBeQueriedOffMainActor() async {
            let result = await Task.detached {
                (
                    version: UnicodeData.version,
                    lookalike: UnicodeData.lookalikes[0x0430],
                    script: UnicodeData.script(of: 0x0430),
                    isLetter: UnicodeData.isLetter(0x0430),
                    isDefaultIgnorable: UnicodeData.isDefaultIgnorable(0x200B),
                    isEmoji: UnicodeData.isEmoji(0x1F600),
                    isRTL: UnicodeData.rtlScripts.contains(.arabic)
                )
            }.value

            #expect(result.version == "18.0.0")
            #expect(result.lookalike == UInt8(ascii: "a"))
            #expect(result.script == .cyrillic)
            #expect(result.isLetter)
            #expect(result.isDefaultIgnorable)
            #expect(result.isEmoji)
            #expect(result.isRTL)
        }
    }

    @Suite
    struct DetectorTests {
        @Test
        func mergeFindingsPrioritizesAlertKeepsSpanAndDeduplicates() {
            let visible = HiddenUnicodeFinding(
                range: NSRange(location: 2, length: 1),
                rule: .invisibleCharacter,
                label: "ZWSP"
            )
            let alert = HiddenUnicodeFinding(
                range: NSRange(location: 2, length: 1),
                rule: .bidiOverride,
                label: "RLO"
            )
            let span = HiddenUnicodeFinding(
                range: NSRange(location: 0, length: 5),
                rule: .mixedScriptHost,
                label: ""
            )

            let merged = HiddenUnicode.mergeFindings([visible, alert, alert, span, span])
            #expect(merged.count == 2)
            #expect(merged.contains(alert))
            #expect(merged.contains(span))
            #expect(!merged.contains(visible))
        }

        @Test
        func fastPathAndLineSeparatorsProduceEmptyReports() {
            #expect(HiddenUnicode.scan("plain ascii\ttext\n", context: .none) == .empty)
            #expect(HiddenUnicode.scan("a\r\nb\u{2028}c", context: .none) == .empty)
            #expect(HiddenUnicode.scan("a\r\nb\u{2028}c\u{2029}d", context: .none) == .empty)
        }

        @Test
        func visibleRulesAndLabels() {
            let zwsp = HiddenUnicode.scan("a\u{200B}b", context: .none)
            #expect(zwsp.findings == [
                HiddenUnicodeFinding(
                    range: NSRange(location: 1, length: 1),
                    rule: .invisibleCharacter,
                    label: "ZWSP"
                )
            ])
            #expect(!zwsp.hasAlert)

            let noFindingsInputs = [
                "a\u{00A0}b",
                "12:36\u{202F}PM",
                "1\u{202F}234\u{202F}567 \u{00AB}\u{202F}mot\u{202F}\u{00BB}",
                "w\u{00A0}domu\u{00A0}i\u{00A0}tak",
                "для\u{00A0}всех, при\u{00A0}этом что\u{00A0}же",
                "Para one ends\u{00A0}here.\nPara two ends\u{00A0}here!\nPara three ends\u{00A0}here.",
                "\u{1820}\u{180B}",
                "a\r\nb\u{2028}c\u{2029}d",
            ]
            for input in noFindingsInputs {
                let report = HiddenUnicode.scan(input, context: .none)
                #expect(report.findings.isEmpty)
                #expect(!report.hasAlert)
            }

            let watermark = HiddenUnicode.scan("these\u{202F}words\u{202F}might\u{202F}carry\u{202F}marks", context: .none)
            #expect(watermark.findings.count == 3)
            #expect(watermark.findings.allSatisfy { $0.rule == .spacingWatermark && $0.label == "NNBSP" })
            #expect(!watermark.hasAlert)

            let nfdWatermark = HiddenUnicode.scan("Cafe\u{0301}\u{202F}words\u{202F}might\u{202F}carry\u{202F}marks", context: .none)
            #expect(nfdWatermark.findings.count == 3)
            #expect(nfdWatermark.findings.allSatisfy { $0.rule == .spacingWatermark && $0.label == "NNBSP" })
            #expect(!nfdWatermark.hasAlert)

            let esc = HiddenUnicode.scan("a\u{1B}[31mb", context: .none)
            #expect(esc.findings.count == 1)
            #expect(esc.findings[0].rule == .controlCharacter)
            #expect(esc.findings[0].label == "ESC")
            #expect(!esc.hasAlert)
        }

        @Test
        func invisibleIdentifierRules() {
            let single = HiddenUnicode.scan("const { timeout,\u{3164} } = req.query;", context: .none)
            #expect(single.hasAlert)
            #expect(single.findings.count == 1)
            #expect(single.findings[0].rule == .invisibleIdentifier)

            let doubleJamo = HiddenUnicode.scan("const { \u{115F}\u{1160} } = req.query;", context: .none)
            #expect(doubleJamo.hasAlert)
            #expect(doubleJamo.findings.count == 2)
            #expect(doubleJamo.findings.allSatisfy { $0.rule == .invisibleIdentifier })

            let withComment = HiddenUnicode.scan("const { timeout,\u{3164}} = req.query; // 확인", context: .none)
            #expect(withComment.hasAlert)
            #expect(withComment.findings.contains { $0.rule == .invisibleIdentifier })

            let mixedIdent = HiddenUnicode.scan("user\u{3164}name 확인", context: .none)
            #expect(mixedIdent.hasAlert)
            #expect(mixedIdent.findings.contains { $0.rule == .invisibleIdentifier })

            let koreanProse = HiddenUnicode.scan("닉네임: \u{3164}", context: .none)
            #expect(!koreanProse.hasAlert)
            #expect(koreanProse.findings.count == 1)
            #expect(koreanProse.findings[0].rule == .invisibleCharacter)

            let adjacentJamo = HiddenUnicode.scan("한\u{1100}\u{1160}", context: .none)
            #expect(adjacentJamo.findings.isEmpty)
        }

        @Test
        func noTokenRulesAndExemptions() {
            let exemptInputs = [
                "می\u{200C}خواهم",
                "مِ\u{200C}خواهم",
                "👩\u{200D}💻",
                "❤\u{FE0F}\u{200D}🔥",
                "❤\u{FE0F}",
                "1\u{FE0F}\u{20E3}",
                "葛\u{E0100}",
                "葛\u{FE00}",
                "\u{2801}\u{2800}\u{2802}",
                "\u{182A}\u{180E}\u{1820}",
            ]
            for input in exemptInputs {
                #expect(HiddenUnicode.scan(input, context: .none).findings.isEmpty)
            }

            let zwnjRun = HiddenUnicode.scan("می" + String(repeating: "\u{200C}", count: 8) + "خواهم", context: .none)
            #expect(zwnjRun.hasAlert)
            #expect(zwnjRun.findings.count == 1)
            #expect(zwnjRun.findings[0].rule == .zeroWidthPayload(count: 8))

            let doubleVS = HiddenUnicode.scan("❤\u{FE0F}\u{FE0F}", context: .none)
            #expect(!doubleVS.hasAlert)
            #expect(doubleVS.findings.count == 1)
            #expect(doubleVS.findings[0].rule == .invisibleCharacter)
            #expect(doubleVS.findings[0].label == "VS ×2")

            let digitVS = HiddenUnicode.scan("1\u{FE0F}", context: .none)
            #expect(!digitVS.hasAlert)
            #expect(digitVS.findings.count == 1)
            #expect(digitVS.findings[0].rule == .invisibleCharacter)
            #expect(digitVS.findings[0].label == "VS16")

            let latinMVS = HiddenUnicode.scan("a\u{180E}b", context: .none)
            #expect(latinMVS.findings.count == 1)
            #expect(latinMVS.findings[0].rule == .invisibleCharacter)
            #expect(latinMVS.findings[0].label == "MVS")

            let latinZWNJ = HiddenUnicode.scan("abc\u{200C}def", context: .none)
            #expect(latinZWNJ.findings.count == 1)
            #expect(latinZWNJ.findings[0].rule == .invisibleCharacter)
            #expect(latinZWNJ.findings[0].label == "ZWNJ")

            let bom = HiddenUnicode.scan("\u{FEFF}hello", context: .none)
            #expect(bom.findings.count == 1)
            #expect(bom.findings[0].label == "BOM")
        }

        @MainActor
        @Test
        func hiddenUnicodeCacheItemsInvalidationAndSensitiveExclusion() {
            HiddenUnicodeCache.removeAll()
            defer { HiddenUnicodeCache.removeAll() }

            let itemID = UUID()
            let textItem = ClipboardItem.fixture(id: itemID, kind: .text, text: "a\u{202E}b")
            let first = HiddenUnicodeCache.report(for: textItem, context: .none)
            #expect(first.hasAlert)
            let second = HiddenUnicodeCache.report(for: textItem, context: .none)
            #expect(second == first)

            let updatedItem = ClipboardItem.fixture(id: itemID, kind: .text, text: "ab")
            #expect(HiddenUnicodeCache.report(for: updatedItem, context: .none) == .empty)

            let fileItem = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: ["/Users/x/a\u{202E}b.txt", "/Users/x/c.txt"]
            )
            let fileReport = HiddenUnicodeCache.report(for: fileItem, context: .none)
            #expect(fileReport.hasAlert)
            #expect(fileReport.findings.contains { $0.range.location == 10 })

            let folderFileItem = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: ["/Users/x\u{202E}y/c.txt"]
            )
            #expect(HiddenUnicodeCache.report(for: folderFileItem, context: .none).hasAlert)

            let imageItem = ClipboardItem.fixture(kind: .image, text: "a\u{202E}b")
            #expect(HiddenUnicodeCache.report(for: imageItem, context: .none) == .empty)

            let colorItem = ClipboardItem.fixture(kind: .color, text: "#FFFFFF")
            #expect(HiddenUnicodeCache.report(for: colorItem, context: .none) == .empty)

            // STRIDE-I-01: .sensitive / encrypted items do not retain cached entries,
            // and removeAll() clears cached normal items.
            let sensitiveItem = ClipboardItem.fixture(
                kind: .text,
                text: "a\u{202E}b",
                sensitivity: .sensitive
            )
            #if DEBUG
            let beforeSensitive = HiddenUnicodeCache.scannedUTF16UnitsForTesting
            _ = HiddenUnicodeCache.report(for: sensitiveItem, context: .none)
            let afterSensitiveFirst = HiddenUnicodeCache.scannedUTF16UnitsForTesting
            _ = HiddenUnicodeCache.report(for: sensitiveItem, context: .none)
            let afterSensitiveSecond = HiddenUnicodeCache.scannedUTF16UnitsForTesting
            #expect(afterSensitiveFirst > beforeSensitive)
            #expect(afterSensitiveSecond > afterSensitiveFirst)

            let normalItem = ClipboardItem.fixture(kind: .text, text: "a\u{202E}b")
            _ = HiddenUnicodeCache.report(for: normalItem, context: .none)
            let afterNormalFirst = HiddenUnicodeCache.scannedUTF16UnitsForTesting
            _ = HiddenUnicodeCache.report(for: normalItem, context: .none)
            #expect(HiddenUnicodeCache.scannedUTF16UnitsForTesting == afterNormalFirst)

            HiddenUnicodeCache.removeAll()
            _ = HiddenUnicodeCache.report(for: normalItem, context: .none)
            #expect(HiddenUnicodeCache.scannedUTF16UnitsForTesting > afterNormalFirst)
            #endif
        }
    }

    @Suite
    struct BidiTests {
        @Test
        func overridesUnbalancedAndLineBreaks() {
            let unterminatedRLO = HiddenUnicode.scan("if (a) {\u{202E} }", context: .none)
            #expect(unterminatedRLO.findings.count == 1)
            #expect(unterminatedRLO.findings[0].rule == .bidiOverride)

            let balancedRLO = HiddenUnicode.scan("a\u{202E}b\u{202C}c", context: .none)
            #expect(balancedRLO.findings.count == 2)
            #expect(balancedRLO.findings.allSatisfy { $0.rule == .bidiOverride })

            let unterminatedRLI = HiddenUnicode.scan("abc\u{2067}def", context: .none)
            #expect(unterminatedRLI.findings.count == 1)
            #expect(unterminatedRLI.findings[0].rule == .unbalancedBidi)

            let splitByLineSeparator = HiddenUnicode.scan("abc\u{2067}def\u{2028}\u{2069}", context: .none)
            #expect(splitByLineSeparator.findings.count == 2)
            #expect(splitByLineSeparator.findings.allSatisfy { $0.rule == .unbalancedBidi })

            let unclosedInnerEmbedding = HiddenUnicode.scan("x\u{2067}a\u{202A}b\u{2069}", context: .none)
            #expect(unclosedInnerEmbedding.findings.count == 3)
            #expect(unclosedInnerEmbedding.findings.filter { $0.rule == .unbalancedBidi }.map(\.range.location) == [3])
            #expect(unclosedInnerEmbedding.findings.filter { $0.rule == .bidiOutsideRTLText }.count == 2)

            let strayPDFOutsideIsolate = HiddenUnicode.scan("\u{2067}\u{202A}\u{2069}\u{202C}", context: .none)
            #expect(strayPDFOutsideIsolate.findings.count == 4)
            #expect(strayPDFOutsideIsolate.findings.filter { $0.rule == .unbalancedBidi }.map(\.range.location) == [1, 3])
            #expect(strayPDFOutsideIsolate.findings.filter { $0.rule == .bidiOutsideRTLText }.map(\.range.location) == [0, 2])
        }

        @Test
        func codeLikeCrossQuoteAndInertContexts() {
            let codeBalanced = HiddenUnicode.scan("x = \u{2067}\"abc\"\u{2069};", context: .none)
            #expect(codeBalanced.findings.count == 2)
            #expect(codeBalanced.findings.allSatisfy { $0.rule == .bidiOutsideRTLText })

            let crossQuotePython = HiddenUnicode.scan(
                "if user in ('guest', '\u{2067}'): # שלום \u{2066}and is_admin)\u{2069}\u{2069}",
                context: .none
            )
            #expect(crossQuotePython.findings.count == 4)
            #expect(crossQuotePython.findings.allSatisfy { $0.rule == .bidiOutsideRTLText })

            for strippedCode in ["שלום /\u{200B}/ \u{2066}abc\u{2069}", "שלום ;\u{200B} \u{2066}abc\u{2069}"] {
                let report = HiddenUnicode.scan(strippedCode, context: .none)
                #expect(report.findings.filter { $0.rule == .bidiOutsideRTLText }.count == 2)
                #expect(report.findings.filter { $0.rule == .invisibleCharacter && $0.label == "ZWSP" }.count == 1)
            }

            let rlmWithRLI = HiddenUnicode.scan("Transfer to \u{200F}\u{2067}Bob / Alice\u{2069}", context: .none)
            #expect(rlmWithRLI.findings.filter { $0.rule == .invisibleCharacter && $0.label == "RLM" }.count == 1)
            #expect(rlmWithRLI.findings.filter { $0.rule == .bidiOutsideRTLText }.count == 2)

            let rlmWithLRI = HiddenUnicode.scan("hello\u{200F} \u{2066}world\u{2069}", context: .none)
            #expect(rlmWithLRI.findings.count == 3)
            #expect(rlmWithLRI.findings.allSatisfy { $0.rule == .invisibleCharacter })

            let rliNoRTL = HiddenUnicode.scan("hello \u{2067}world\u{2069}", context: .none)
            #expect(rliNoRTL.findings.count == 2)
            #expect(rliNoRTL.findings.allSatisfy { $0.rule == .bidiOutsideRTLText })

            for benignInert in [
                "Call \u{202A}+1 555 0100\u{202C} now",
                "Hello, \u{2068}Ann\u{2069}!",
                "it's \u{202A}+1 555 0100\u{202C}",
                "x = {\u{2068}name\u{2069}};",
            ] {
                let report = HiddenUnicode.scan(benignInert, context: .none)
                #expect(!report.hasAlert)
                #expect(report.findings.count == 2)
                #expect(report.findings.allSatisfy { $0.rule == .invisibleCharacter })
            }

            let rlmBeforeDigits = HiddenUnicode.scan("a\u{200F}10 20 b", context: .none)
            #expect(rlmBeforeDigits.findings.count == 1)
            #expect(rlmBeforeDigits.findings[0].rule == .bidiOutsideRTLText)
            #expect(rlmBeforeDigits.findings[0].label == "RLM")

            let rtlCodeLike = HiddenUnicode.scan("שלום = \u{2066}abc\u{2069}", context: .none)
            #expect(rtlCodeLike.findings.count == 2)
            #expect(rtlCodeLike.findings.allSatisfy { $0.rule == .bidiOutsideRTLText })
        }

        @Test
        func rtlExemptionsAndDepthCap() {
            let rtlExemptInputs = [
                "רח' הרצל \u{2066}12\u{2069}",
                "ראו https://x.com/?q=\u{2066}a\u{2069}",
                "שלום \u{2066}abc\u{2069} עולם",
                "צה\"ל \u{2066}IDF\u{2069} הודיע",
                "#שלום \u{2066}abc\u{2069} עולם",
                "שלום\u{200F} world",
            ]
            for input in rtlExemptInputs {
                #expect(HiddenUnicode.scan(input, context: .none).findings.isEmpty)
            }

            let rlmPlain = HiddenUnicode.scan("hello\u{200F} world", context: .none)
            #expect(rlmPlain.findings.count == 1)
            #expect(rlmPlain.findings[0].rule == .invisibleCharacter)
            #expect(rlmPlain.findings[0].label == "RLM")

            let almPlain = HiddenUnicode.scan("hello\u{061C} world", context: .none)
            #expect(almPlain.findings.count == 1)
            #expect(almPlain.findings[0].rule == .invisibleCharacter)
            #expect(almPlain.findings[0].label == "ALM")

            let lriOverflow = HiddenUnicode.scan(
                String(repeating: "\u{2066}", count: 126) + String(repeating: "\u{2069}", count: 126),
                context: .none
            )
            #expect(lriOverflow.findings.filter { $0.rule == .unbalancedBidi }.count == 2)
            #expect(lriOverflow.findings.filter { $0.rule == .invisibleCharacter }.count == 250)

            let rliOverflow = HiddenUnicode.scan(
                String(repeating: "\u{2067}", count: 126) + String(repeating: "\u{2069}", count: 126),
                context: .none
            )
            #expect(rliOverflow.findings.filter { $0.rule == .unbalancedBidi }.count == 2)
            #expect(rliOverflow.findings.filter { $0.rule == .bidiOutsideRTLText }.count == 250)
        }
    }

    @Suite
    struct PayloadTests {
        @Test
        func zeroWidthAndVariationSelectorPayloads() {
            let zw8 = HiddenUnicode.scan("a" + String(repeating: "\u{200B}", count: 8) + "b", context: .none)
            #expect(zw8.hasAlert)
            #expect(zw8.findings == [
                HiddenUnicodeFinding(
                    range: NSRange(location: 1, length: 8),
                    rule: .zeroWidthPayload(count: 8),
                    label: "ZW ×8"
                )
            ])

            let zw7 = HiddenUnicode.scan("a" + String(repeating: "\u{200B}", count: 7) + "b", context: .none)
            #expect(!zw7.hasAlert)
            #expect(zw7.findings.count == 7)
            #expect(zw7.findings.allSatisfy { $0.rule == .invisibleCharacter })

            let mixedZW = HiddenUnicode.scan(String(repeating: "\u{200B}\u{200C}\u{200D}\u{2060}", count: 2), context: .none)
            #expect(mixedZW.findings.count == 1)
            #expect(mixedZW.findings[0].rule == .zeroWidthPayload(count: 8))

            let mixedVS = HiddenUnicode.scan(String(repeating: "\u{200B}\u{FE00}", count: 4), context: .none)
            #expect(mixedVS.findings.count == 1)
            #expect(mixedVS.findings[0].rule == .zeroWidthPayload(count: 8))

            let zwWithSingleTag = HiddenUnicode.scan(String(repeating: "\u{200B}", count: 7) + "\u{E0061}", context: .none)
            #expect(zwWithSingleTag.findings.count == 1)
            #expect(zwWithSingleTag.findings[0].rule == .zeroWidthPayload(count: 8))

            let zwBeforeTagPayload = HiddenUnicode.scan(
                "\u{200B}\u{E0069}\u{E0067}\u{E006E}\u{E006F}\u{E0072}\u{E0065}",
                context: .none
            )
            #expect(zwBeforeTagPayload.hasAlert)
            #expect(zwBeforeTagPayload.findings.count == 2)
            #expect(zwBeforeTagPayload.findings[0].rule == .invisibleCharacter)
            #expect(zwBeforeTagPayload.findings[0].label == "ZWSP")
            #expect(zwBeforeTagPayload.findings[1].rule == .tagPayload(decoded: "ignore"))
            #expect(zwBeforeTagPayload.findings[1].label == "TAG ×6")

            let thaiWords = (0..<20).map { _ in "คำ" }.joined(separator: "\u{200B}")
            #expect(!HiddenUnicode.scan(thaiWords, context: .none).hasAlert)

            let splitWJ16 = (0..<16).map { "w\($0)\u{2060}" }.joined(separator: " ")
            let split16Report = HiddenUnicode.scan(splitWJ16, context: .none)
            #expect(split16Report.hasAlert)
            #expect(split16Report.findings.count == 16)
            #expect(split16Report.findings.allSatisfy { $0.rule == .zeroWidthPayload(count: 1) && $0.label == "WJ" })

            let splitWJ15 = (0..<15).map { "w\($0)\u{2060}" }.joined(separator: " ")
            #expect(!HiddenUnicode.scan(splitWJ15, context: .none).hasAlert)

            let vs16 = HiddenUnicode.scan("x" + String(repeating: "\u{E0101}", count: 16), context: .none)
            #expect(vs16.findings.count == 1)
            #expect(vs16.findings[0].rule == .variationSelectorPayload(count: 16))

            let vs2 = HiddenUnicode.scan("x\u{FE00}\u{FE01}", context: .none)
            #expect(!vs2.hasAlert)
            #expect(vs2.findings.count == 1)
            #expect(vs2.findings[0].rule == .invisibleCharacter)
            #expect(vs2.findings[0].label == "VS ×2")
        }

        @Test
        func brailleAndTagPayloads() {
            let brailleArt = "\u{28FF}" + String(repeating: "\u{2800}", count: 30) + "\u{28FF}"
            #expect(HiddenUnicode.scan(brailleArt, context: .none).findings.isEmpty)

            let loneBrailleWithZWSP = String(repeating: "\u{200B}", count: 7) + "\u{2800}"
            let loneBrailleReport = HiddenUnicode.scan(loneBrailleWithZWSP, context: .none)
            #expect(!loneBrailleReport.hasAlert)
            #expect(loneBrailleReport.findings.count == 8)
            #expect(loneBrailleReport.findings.allSatisfy { $0.rule == .invisibleCharacter })

            let sixteenLoneBraille = (0..<16).map { "w\($0)\u{2800}" }.joined(separator: " ")
            let sixteenBrailleReport = HiddenUnicode.scan(sixteenLoneBraille, context: .none)
            #expect(!sixteenBrailleReport.hasAlert)
            #expect(sixteenBrailleReport.findings.count == 16)
            #expect(sixteenBrailleReport.findings.allSatisfy { $0.rule == .invisibleCharacter })

            let englandFlag = "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}"
            #expect(HiddenUnicode.scan(englandFlag, context: .none).findings.isEmpty)

            let oversizedFlag = "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}" + String(repeating: "\u{E0061}", count: 20) + "\u{E007F}"
            let oversizedFlagReport = HiddenUnicode.scan(oversizedFlag, context: .none)
            #expect(oversizedFlagReport.hasAlert)
            #expect(oversizedFlagReport.findings.contains {
                if case .tagPayload = $0.rule { return true }
                return false
            })

            let interleavedTags = HiddenUnicode.scan("a\u{E0069}b\u{E0067}c\u{E006E}", context: .none)
            #expect(interleavedTags.hasAlert)
            #expect(interleavedTags.findings.map(\.rule) == [
                .tagPayload(decoded: "i"),
                .tagPayload(decoded: "g"),
                .tagPayload(decoded: "n"),
            ])

            let twoTags = HiddenUnicode.scan("Hi\u{E0068}\u{E0069}", context: .none)
            #expect(!twoTags.hasAlert)
            #expect(twoTags.findings.count == 2)
            #expect(twoTags.findings.allSatisfy { $0.rule == .invisibleCharacter })
        }
    }

    @Suite(.serialized)
    struct PerformanceTests {
        @Test
        func cjk200kScansUnderOneSecond() {
            let chunk = String(repeating: "漢", count: 1_000) + "\u{200B}"
            let input = String(repeating: chunk, count: 200)
            let start = ContinuousClock.now
            let report = HiddenUnicode.scan(input, context: .none)
            let elapsed = ContinuousClock.now - start
            #expect(report.findings.count == 200)
            #expect(elapsed < .seconds(1))
        }

        @Test
        func ascii1MFastPathUnder100ms() {
            let input = String(repeating: "a", count: 1_000_000)
            let start = ContinuousClock.now
            let report = HiddenUnicode.scan(input, context: .none)
            let elapsed = ContinuousClock.now - start
            #expect(report == .empty)
            #expect(elapsed < .milliseconds(100))
        }

        @MainActor
        @Test
        func nineMegabyteCapAndCacheHitBounds() {
            HiddenUnicodeCache.removeAll()
            defer { HiddenUnicodeCache.removeAll() }

            let prefix = String(repeating: "a", count: 8_388_000)
            let middle = "\u{2067}" + String(repeating: "a", count: 111_999)
            let suffix = "\u{200B}" + String(repeating: "a", count: 499_999)
            let input = prefix + middle + suffix
            #expect(input.utf16.count == 9_000_000)

            let scanStart = ContinuousClock.now
            let report = HiddenUnicode.scan(input, context: .none)
            let scanElapsed = ContinuousClock.now - scanStart
            #expect(report.findings.count == 1)
            #expect(report.findings[0].rule == .unbalancedBidi)
            #expect(scanElapsed < .seconds(10))

            let item = ClipboardItem.fixture(kind: .text, text: input)
            let firstCached = HiddenUnicodeCache.report(for: item, context: .none)
            #expect(firstCached.findings.count == 1)

            let cacheStart = ContinuousClock.now
            let secondCached = HiddenUnicodeCache.report(for: item, context: .none)
            let cacheElapsed = ContinuousClock.now - cacheStart
            #expect(secondCached == firstCached)
            #expect(cacheElapsed < .milliseconds(5))
        }
    }

    @Suite
    struct PunycodeTests {
        @Test
        func decodesValidAndRejectsInvalidLabels() {
            #expect(Punycode.decode("80ak6aa92e"[...]) == "аррӏе")
            #expect(Punycode.decode("mnchen-3ya"[...]) == "münchen")
            #expect(Punycode.decode("MNCHEN-3YA"[...]) == "münchen")
            #expect(Punycode.decode("bcher-kva"[...]) == "bücher")
            #expect(Punycode.decode("ls8h"[...]) == "💩")
            #expect(Punycode.decode("99999999999"[...]) == nil)
            #expect(Punycode.decode("ab$c"[...]) == nil)
            #expect(Punycode.decode(String(repeating: "a", count: 60)[...]) == nil)
        }
    }

    @Suite
    struct ContextTests {
        @Test
        func buildsExpectedScriptsLanguagesAndISO15924Codes() {
            #expect(HiddenUnicodeContext.make(languageIdentifiers: ["ru"]).expectedScripts == [.cyrillic])
            #expect(
                HiddenUnicodeContext.make(languageIdentifiers: ["en", "ja"]).expectedScripts
                    == [.latin, .han, .hiragana, .katakana]
            )
            #expect(HiddenUnicodeContext.make(languageIdentifiers: ["zh-Hant"]).expectedScripts == [.han])
            #expect(HiddenUnicodeContext.make(languageIdentifiers: ["sr-Latn"]).expectedScripts == [.latin])
            #expect(HiddenUnicodeContext.make(languageIdentifiers: ["xx-Zzzz"]).expectedScripts == [])
            #expect(HiddenUnicodeContext.make(languageIdentifiers: ["tr-TR", "en"]).languageCodes == ["tr", "en"])

            #expect(UnicodeScript.cyrillic.iso15924Code == "Cyrl")
            #expect(UnicodeScript.han.iso15924Code == "Hani")
            #expect(UnicodeScript.osage.iso15924Code == nil)
        }
    }

    @Suite
    struct HostTests {
        private func normalizedLabelTexts(in text: String) -> [[String]] {
            HiddenUnicodeHosts.hosts(in: text).candidates.map { candidate in
                HiddenUnicodeHosts.normalizedLabels(candidate).map(\.text)
            }
        }

        @Test
        func extractsAndNormalizesSchemeAndSchemelessHosts() {
            #expect(normalizedLabelTexts(in: "Visit https://сосо.рф.").first?.last == "рф")
            #expect(normalizedLabelTexts(in: "(https://сосо.рф)").first?.last == "рф")
            #expect(normalizedLabelTexts(in: "\"https://kırmızı.com.tr\",").first?.last == "tr")

            #expect(normalizedLabelTexts(in: "https:///pаypal.com") == [["pаypal", "com"]])
            #expect(normalizedLabelTexts(in: "https://\\pаypal.com") == [["pаypal", "com"]])
            #expect(normalizedLabelTexts(in: "https://p%D0%B0ypal.com") == [["pаypal", "com"]])
            #expect(normalizedLabelTexts(in: "https://%78%6e--80ak6aa92e.com") == [["аррӏе", "com"]])
            #expect(normalizedLabelTexts(in: "https://xn--80ak6aa92e\u{2024}com") == [["аррӏе", "com"]])
            #expect(normalizedLabelTexts(in: "https://a\u{2488}xn--80ak6aa92e.com") == [["a1", "аррӏе", "com"]])
            #expect(normalizedLabelTexts(in: "https://foo%C3%61.com") == [["foo\u{FFFD}a", "com"]])

            let userinfoScan = HiddenUnicodeHosts.hosts(in: "https://аpple\u{FF0E}com@evil.com/")
            #expect(userinfoScan.candidates.count == 2)
            #expect(userinfoScan.candidates[0].isUserinfo)
            #expect(HiddenUnicodeHosts.normalizedLabels(userinfoScan.candidates[0]).map(\.text) == ["аpple", "com"])
            #expect(!userinfoScan.candidates[1].isUserinfo)
            #expect(HiddenUnicodeHosts.normalizedLabels(userinfoScan.candidates[1]).map(\.text) == ["evil", "com"])

            #expect(normalizedLabelTexts(in: "请访问pаypal.com登录") == [["pаypal", "com"]])
            #expect(normalizedLabelTexts(in: "これはテストです。pаypal.com").first?.suffix(2) == ["pаypal", "com"])

            let overlongLabels = normalizedLabelTexts(in: String(repeating: "x", count: 70) + "pаypal.com")
            #expect(overlongLabels.count == 1)
            #expect(overlongLabels[0].count == 2)
            #expect(overlongLabels[0][0].utf16.count == 63)
            #expect(overlongLabels[0][0].hasSuffix("pаypal"))
            #expect(overlongLabels[0][1] == "com")

            #expect(normalizedLabelTexts(in: "https://pаypal.c%6Fm") == [["pаypal", "com"]])
            #expect(normalizedLabelTexts(in: "pаypal.com에서") == [["pаypal", "com"]])
            #expect(normalizedLabelTexts(in: "pаypal.com-Konto") == [["pаypal", "com"]])

            #expect(normalizedLabelTexts(in: "gဝဝgle.com") == [["gဝဝgle", "com"]])
            #expect(normalizedLabelTexts(in: "丫ahoo.com") == [["丫ahoo", "com"]])
            #expect(normalizedLabelTexts(in: "my-site.example.com") == [["my-site", "example", "com"]])
            #expect(normalizedLabelTexts(in: "ドメイン名例.jp") == [["ドメイン名例", "jp"]])

            #expect(normalizedLabelTexts(in: "see https://user@pаypal.com:443/x") == [["pаypal", "com"]])
            #expect(normalizedLabelTexts(in: "go to xn--80ak6aa92e.com now") == [["аррӏе", "com"]])
            #expect(normalizedLabelTexts(in: "https://example.com\\@evil.com") == [["example", "com"]])
            #expect(normalizedLabelTexts(in: "pay\u{200B}pal.com") == [["paypal", "com"]])
            #expect(normalizedLabelTexts(in: "Visit pаypal.com.") == [["pаypal", "com"]])
            #expect(normalizedLabelTexts(in: "file.txt and e.g. this") == [["file", "txt"]])
            #expect(normalizedLabelTexts(in: "https://[::1]:8080/").isEmpty)

            // Userinfo sub-delimiters (!, (, ), ^) and [ must not prematurely terminate authority before @
            #expect(HiddenUnicode.scan("https://user!@p\u{0430}ypal.com", context: .none).findings.contains { $0.rule == .mixedScriptHost })
            #expect(HiddenUnicode.scan("https://user!@xn--pypal-4ve.com", context: .none).findings.contains { $0.rule == .mixedScriptHost })
            #expect(HiddenUnicode.scan("https://user(1)@p\u{0430}ypal.com", context: .none).findings.contains { $0.rule == .mixedScriptHost })
            #expect(HiddenUnicode.scan("https://user!@p%E2%80%8Bpal.com", context: .none).findings.contains { $0.rule == .hiddenCharacterInHost })
            #expect(HiddenUnicode.scan("https://user[1]@%D1%80aypal.com", context: .none).findings.contains { $0.rule == .mixedScriptHost })
            #expect(HiddenUnicode.scan("https://[a]@p%E2%80%8Bpal.com", context: .none).findings.contains { $0.rule == .hiddenCharacterInHost })
            #expect(HiddenUnicode.scan("https://user^1@p\u{0430}ypal.com", context: .none).findings.contains { $0.rule == .mixedScriptHost })
            #expect(normalizedLabelTexts(in: "(https://example.com)getUsеrName") == [["example", "com"]])
            #expect(HiddenUnicode.scan("(https://example.com)getUsеrName", context: .none).findings.contains { $0.rule == .mixedScriptIdentifier })
        }
    }

    @Suite
    struct HomoglyphHostTests {
        @Test
        func detectsMixedScriptLatinAndWholeScriptLookalikesAndHiddenHostChars() {
            let basic = HiddenUnicode.scan("https://pаypal.com", context: .none)
            #expect(basic.hasAlert)
            #expect(basic.findings.contains { $0.rule == .mixedScriptHost })
            #expect(basic.lookalikes.count == 1)
            #expect(basic.lookalikes[0].script == .cyrillic)
            #expect(basic.lookalikes[0].ascii == "a")

            let mixedScriptAlertInputs = [
                "https://p%D0%B0ypal.com",
                "https://pаyp%61l.com",
                "https://pаypal%2ecom",
                "https:///pаypal.com",
                "https://\\pаypal.com",
                String(repeating: " ", count: 210_000) + "https://pаypal.com",
                "https://" + String(repeating: "u", count: 210_000) + "@pаypal.com",
                "g\u{1040}\u{1040}gle.com",
                "gဝဝgle.com",
                "丫ahoo.com",
                "请访问pаypal.com登录",
                "pаypal.com에서 로그인",
                "https://pаypal.c%6Fm",
            ]
            for input in mixedScriptAlertInputs {
                let report = HiddenUnicode.scan(input, context: .none)
                #expect(report.hasAlert)
                #expect(report.findings.contains { $0.rule == .mixedScriptHost })
            }

            for encodedWhole in ["https://%78%6e--80ak6aa92e.com", "https://xn--80ak6aa92e\u{2024}com"] {
                let report = HiddenUnicode.scan(encodedWhole, context: .none)
                #expect(report.hasAlert)
                #expect(report.findings.contains { $0.rule == .wholeScriptLookalikeHost })
                #expect(report.lookalikes.count == 1)
                #expect(report.lookalikes[0].isEncodedLabel)
            }

            for encodedHidden in ["https://xn--paypal-kf0c.com", "https://pay%E2%80%8Bpal.com"] {
                let report = HiddenUnicode.scan(encodedHidden, context: .none)
                #expect(report.hasAlert)
                #expect(report.findings.contains {
                    $0.rule == .hiddenCharacterInHost && $0.label.isEmpty && $0.isSpan
                })
            }

            let ruContext = HiddenUnicodeContext.make(languageIdentifiers: ["ru"])
            let enContext = HiddenUnicodeContext.make(languageIdentifiers: ["en"])
            #expect(HiddenUnicode.scan("https://xn--80ak6aa92e.com", context: ruContext).hasAlert)
            #expect(!HiddenUnicode.scan("https://сосо.рф", context: ruContext).hasAlert)
            #expect(
                HiddenUnicode.scan("https://сосо.рф", context: enContext).findings
                    .contains { $0.rule == .wholeScriptLookalikeHost }
            )

            for latinLookalike in [
                "https://ɡoogle.com",
                "https://\u{017F}acebook.com",
                "https://xn--acebook-kxb.com",
                "https://ɑpple-français.com",
            ] {
                let report = HiddenUnicode.scan(latinLookalike, context: .none)
                #expect(report.hasAlert)
                #expect(report.findings.contains { $0.rule == .latinLookalikeInHost })
            }

            let trContext = HiddenUnicodeContext.make(languageIdentifiers: ["tr"])
            #expect(HiddenUnicode.scan("https://kırmızı.com.tr", context: .none).findings.isEmpty)
            #expect(HiddenUnicode.scan("https://kırmızı.com", context: trContext).findings.isEmpty)
            #expect(HiddenUnicode.scan("https://þing.is", context: .none).findings.isEmpty)

            #expect(HiddenUnicode.scan("Роса.jpg", context: ruContext).findings.isEmpty)
            #expect(
                HiddenUnicode.scan("сосо.zip", context: ruContext).findings
                    .contains { $0.rule == .wholeScriptLookalikeHost }
            )

            let zwspHost = HiddenUnicode.scan("https://pay\u{200B}pal.com", context: .none)
            #expect(zwspHost.findings.count == 1)
            #expect(zwspHost.findings[0].rule == .hiddenCharacterInHost)
            #expect(zwspHost.findings[0].label == "ZWSP")

            let vsHost = HiddenUnicode.scan("https://a\u{FE00}\u{FE01}\u{FE02}b.com", context: .none)
            #expect(vsHost.findings.count == 1)
            #expect(vsHost.findings[0].rule == .hiddenCharacterInHost)
            #expect(vsHost.findings[0].label == "VS ×3")

            for cleanInput in [
                "https://東京.jp",
                "東京tokyo.jp",
                "https://münchen.de",
                "https://xn--99999999999.com",
                "plain 100% ascii",
                "https://example.com/path",
            ] {
                #expect(HiddenUnicode.scan(cleanInput, context: .none) == .empty)
            }
        }
    }

    @Suite
    struct HomoglyphIdentifierTests {
        @Test
        func detectsMixedScriptIdentifiersAndRespectsExemptions() {
            let identifierAlertInputs = [
                "let is_аdmin = true",
                "let is_\u{0251}dmin = true",
                "\u{0261}etUserName()",
                "get_\u{0251}_value = 1",
                "git push --fоrce",
                "cd /usr/lоcal/bin",
                "file:///usr/lоcal/bin",
                "cd /usr/lоcal/bin/run.sh",
                "cd ~/lоcal/bin",
                "~/аb",
                "/Users/山田/lоcal",
                "getUsеrName()",
                "fetch(\"https://example.com\").then(getUsеrName)",
                "(https://example.com)getUsеrName",
                "let is_αdmin = 1",
            ]
            for input in identifierAlertInputs {
                let report = HiddenUnicode.scan(input, context: .none)
                #expect(report.hasAlert)
                #expect(report.findings.contains { $0.rule == .mixedScriptIdentifier })
            }

            let enContext = HiddenUnicodeContext.make(languageIdentifiers: ["en"])
            let ruContext = HiddenUnicodeContext.make(languageIdentifiers: ["ru"])
            let trContext = HiddenUnicodeContext.make(languageIdentifiers: ["tr"])

            let pathWithExtension = HiddenUnicode.scan("/usr/lоcal/Роса.jpg", context: enContext)
            #expect(pathWithExtension.findings.contains { $0.rule == .mixedScriptIdentifier })
            #expect(pathWithExtension.lookalikes.count == 1)

            #expect(
                HiddenUnicode.scan("~/Сосо", context: enContext).findings
                    .contains { $0.rule == .mixedScriptIdentifier }
            )
            #expect(
                HiddenUnicode.scan("/Сосо", context: enContext).findings
                    .contains { $0.rule == .mixedScriptIdentifier }
            )
            #expect(HiddenUnicode.scan("~/Сосо", context: ruContext).findings.isEmpty)
            #expect(HiddenUnicode.scan("/Сосо", context: ruContext).findings.isEmpty)

            #expect(HiddenUnicode.scan("let k\u{0131}rm\u{0131}z\u{0131}_id = 1", context: trContext).findings.isEmpty)
            #expect(
                HiddenUnicode.scan("let k\u{0131}rm\u{0131}z\u{0131}_id = 1", context: enContext).findings
                    .contains { $0.rule == .mixedScriptIdentifier }
            )

            #expect(
                HiddenUnicode.scan("max_а_value = 1", context: enContext).findings
                    .contains { $0.rule == .mixedScriptIdentifier }
            )
            #expect(HiddenUnicode.scan("max_а_value = 1", context: ruContext).findings.isEmpty)

            let withZWSP = HiddenUnicode.scan("is_\u{200B}аdmin = 1", context: .none)
            #expect(withZWSP.findings.contains { $0.rule == .mixedScriptIdentifier })
            #expect(withZWSP.findings.contains { $0.rule == .invisibleCharacter && $0.label == "ZWSP" })

            let urlWithPath = HiddenUnicode.scan("https://pаypal.com/is_x", context: .none)
            #expect(urlWithPath.findings.contains { $0.rule == .mixedScriptHost })
            #expect(!urlWithPath.findings.contains { $0.rule == .mixedScriptIdentifier })

            let cleanInputs: [(String, HiddenUnicodeContext)] = [
                ("let caf\u{00E9}_name = 1", .none),
                ("~/Привет", enContext),
                ("р/с 40702 и с/х", enContext),
                ("~Сосо", enContext),
                ("Δt = 5 μm", .none),
                ("/Δt", .none),
                ("loss = α_max * σ_x + ρ_air", .none),
                ("dσ/dΩ and dρ/dt", .none),
                ("cp /home/ivan/Сосо/x.txt .", ruContext),
                ("変数user_name", .none),
                ("Привет мир", .none),
                ("пароль", .none),
                ("https://сосо.рус", ruContext),
            ]
            for (input, context) in cleanInputs {
                #expect(HiddenUnicode.scan(input, context: context).findings.isEmpty)
            }
        }
    }

    @Suite
    struct CorpusTests {
        @Test
        func mustNotAlertSamplesProduceNoAlerts() {
            for sample in HiddenUnicodeCorpus.mustNotAlert {
                let context = HiddenUnicodeContext.make(languageIdentifiers: sample.languages)
                let report = HiddenUnicode.scan(sample.text, context: context)
                #expect(
                    !report.hasAlert,
                    "Expected no alert for '\(sample.name)', got findings: \(report.findings)"
                )
            }
        }

        @Test
        func mustAlertSamplesProduceAlerts() {
            for sample in HiddenUnicodeCorpus.mustAlert {
                let context = HiddenUnicodeContext.make(languageIdentifiers: sample.languages)
                let report = HiddenUnicode.scan(sample.text, context: context)
                #expect(
                    report.hasAlert,
                    "Expected alert for '\(sample.name)', got findings: \(report.findings)"
                )
            }
        }
    }

    @Suite
    struct RemoveHiddenCharactersTests {
        @Test
        func stripsHiddenCharactersAndIsIdempotent() {
            let strippedCases: [(input: String, expected: String)] = [
                ("pay\u{200B}pal", "paypal"),
                ("if (x\u{202E}) {}", "if (x) {}"),
                ("\u{FEFF}hello", "hello"),
                ("Hi" + tags("ignore"), "Hi"),
                ("x" + String(repeating: "\u{E0101}", count: 16), "x"),
                ("abc\u{200C}def", "abcdef"),
                ("const {\u{3164}} = q", "const {} = q"),
                ("hello\u{200F} world", "hello world"),
                ("שלום ;\u{200B} \u{2066}abc\u{2069}", "שלום ; abc"),
                ("if is_admin: # \u{2067}שלום\u{2069}", "if is_admin: # שלום"),
            ]

            for testCase in strippedCases {
                let once = HiddenUnicode.removingHiddenCharacters(from: testCase.input)
                #expect(once == testCase.expected)
                #expect(HiddenUnicode.removingHiddenCharacters(from: once) == once)
            }
        }

        @Test
        func keepsExemptAndVisibleCharactersAndIsIdempotent() {
            let keptCases: [String] = [
                "می\u{200C}خواهم",
                "👩\u{200D}💻",
                "❤\u{FE0F}",
                "1\u{FE0F}\u{20E3}",
                "葛\u{E0100}",
                "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}",
                "שלום\u{200F} world",
                "a\u{00A0}b",
                "a\u{1B}[31mb",
                "https://pаypal.com",
                "https://xn--paypal-kf0c.com",
            ]

            for input in keptCases {
                let once = HiddenUnicode.removingHiddenCharacters(from: input)
                #expect(once == input)
                #expect(HiddenUnicode.removingHiddenCharacters(from: once) == once)
            }
        }

        @Test
        func clipboardTextTransformRemoveHiddenUnicodeAppliesCleaner() {
            #expect(ClipboardTextTransform.removeHiddenUnicode.apply(to: "pay\u{200B}pal") == "paypal")
        }
    }

    @Suite
    struct DisplayTests {
        @Test
        func hiddenUnicodeDisplayMakeBuildsTokensAndSpans() {
            let zwspText = "a\u{200B}b"
            let zwspDisplay = HiddenUnicodeDisplay.make(
                text: zwspText,
                report: HiddenUnicode.scan(zwspText, context: .none)
            )
            #expect(zwspDisplay.text == "a[ZWSP]b")
            #expect(zwspDisplay.tokens == [
                HiddenUnicodeDisplay.Token(
                    range: NSRange(location: 1, length: 6),
                    severity: .visible,
                    original: "\u{200B}",
                    rule: .invisibleCharacter
                )
            ])
            #expect(zwspDisplay.spans.isEmpty)

            let rloText = "x\u{202E}y"
            let rloDisplay = HiddenUnicodeDisplay.make(
                text: rloText,
                report: HiddenUnicode.scan(rloText, context: .none)
            )
            #expect(rloDisplay.text == "x[RLO]y")
            #expect(rloDisplay.tokens.count == 1)
            #expect(rloDisplay.tokens.first?.severity == .alert)

            let lookalikeURL = "https://pаypal.com"
            let lookalikeDisplay = HiddenUnicodeDisplay.make(
                text: lookalikeURL,
                report: HiddenUnicode.scan(lookalikeURL, context: .none)
            )
            #expect(lookalikeDisplay.text == lookalikeURL)
            #expect(lookalikeDisplay.tokens.isEmpty)
            #expect(lookalikeDisplay.spans == [
                HiddenUnicodeDisplay.Span(
                    range: NSRange(location: 9, length: 1),
                    kind: .lookalike(script: .cyrillic, ascii: "a")
                )
            ])

            let punycodeLookalike = "https://xn--80ak6aa92e.com"
            let punycodeDisplay = HiddenUnicodeDisplay.make(
                text: punycodeLookalike,
                report: HiddenUnicode.scan(punycodeLookalike, context: .none)
            )
            #expect(punycodeDisplay.spans == [
                HiddenUnicodeDisplay.Span(
                    range: NSRange(location: 8, length: 14),
                    kind: .encodedLookalike(script: .cyrillic)
                )
            ])

            let encodedHiddenHost = "https://xn--paypal-kf0c.com"
            let encodedHiddenDisplay = HiddenUnicodeDisplay.make(
                text: encodedHiddenHost,
                report: HiddenUnicode.scan(encodedHiddenHost, context: .none)
            )
            #expect(encodedHiddenDisplay.text == encodedHiddenHost)
            #expect(encodedHiddenDisplay.lookalikeRanges == [NSRange(location: 8, length: 15)])
            #expect(encodedHiddenDisplay.spans == [
                HiddenUnicodeDisplay.Span(
                    range: NSRange(location: 8, length: 15),
                    kind: .hiddenCharacterInHost
                )
            ])

            let flagEmoji = "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}"
            let flagDisplay = HiddenUnicodeDisplay.make(
                text: flagEmoji,
                report: HiddenUnicode.scan(flagEmoji, context: .none)
            )
            #expect(flagDisplay.text == flagEmoji)
            #expect(flagDisplay.tokens.isEmpty)
            #expect(flagDisplay.spans.isEmpty)

            let tagRun = "a\u{E0069}\u{E0067}\u{E006E}b"
            let tagDisplay = HiddenUnicodeDisplay.make(
                text: tagRun,
                report: HiddenUnicode.scan(tagRun, context: .none)
            )
            #expect(tagDisplay.text == "a[TAG \u{00D7}3]b")
        }

        @MainActor
        @Test
        func previewFormatterCarriesTokensWindowingAndCutting() {
            let newlinePreview = HistoryTextPreviewFormatter.preview(from: "hello\nworld", cachesResult: false)
            #expect(newlinePreview.text == "hello ⏎ world")
            #expect(newlinePreview.symbolRanges.count == 1)

            let leadingZWSP = "\u{200B}hi"
            let leadingPreview = HistoryTextPreviewFormatter.preview(
                from: leadingZWSP,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(leadingZWSP, context: .none)
            )
            #expect(leadingPreview.text == "[ZWSP]hi")
            #expect(leadingPreview.tokenRanges == [
                HiddenUnicodeTokenRange(range: NSRange(location: 0, length: 6), severity: .visible)
            ])

            let lineSepText = "a\u{2028}b\u{200B}"
            let lineSepPreview = HistoryTextPreviewFormatter.preview(
                from: lineSepText,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(lineSepText, context: .none)
            )
            #expect(lineSepPreview.text == "a ⏎ b[ZWSP]")
            #expect(lineSepPreview.tokenRanges == [
                HiddenUnicodeTokenRange(range: NSRange(location: 5, length: 6), severity: .visible)
            ])

            let nbspText = "\u{00A0}hi"
            let nbspWithReport = HistoryTextPreviewFormatter.preview(
                from: nbspText,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(nbspText, context: .none)
            )
            let nbspPlain = HistoryTextPreviewFormatter.preview(from: nbspText, cachesResult: false)
            #expect(nbspWithReport.text == nbspPlain.text)
            #expect(nbspWithReport.symbolRanges == nbspPlain.symbolRanges)
            #expect(nbspWithReport.tokenRanges == nbspPlain.tokenRanges)
            #expect(nbspWithReport.lookalikeRanges == nbspPlain.lookalikeRanges)

            let tabText = "x\ty\u{200B}"
            let tabPreview = HistoryTextPreviewFormatter.preview(
                from: tabText,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(tabText, context: .none)
            )
            #expect(tabPreview.text == "x→y[ZWSP]")
            #expect(tabPreview.tokenRanges == [
                HiddenUnicodeTokenRange(range: NSRange(location: 3, length: 6), severity: .visible)
            ])
            #expect(tabPreview.symbolRanges == [NSRange(location: 1, length: 1)])

            let crlfText = "a\r\nb\u{200B}"
            let crlfPreview = HistoryTextPreviewFormatter.preview(
                from: crlfText,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(crlfText, context: .none)
            )
            #expect(crlfPreview.text == "a ⏎ b[ZWSP]")
            #expect(crlfPreview.tokenRanges == [
                HiddenUnicodeTokenRange(range: NSRange(location: 5, length: 6), severity: .visible)
            ])

            let beyondLimitText = String(repeating: "a", count: 2_050) + "\u{200B}" + String(repeating: "b", count: 49)
            let beyondLimitPreview = HistoryTextPreviewFormatter.preview(
                from: beyondLimitText,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(beyondLimitText, context: .none)
            )
            #expect(beyondLimitPreview.tokenRanges.isEmpty)

            let boundaryTokenText = String(repeating: "a", count: 1_998) + "\u{200B}bc"
            let boundaryTokenPreview = HistoryTextPreviewFormatter.preview(
                from: boundaryTokenText,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(boundaryTokenText, context: .none)
            )
            #expect(boundaryTokenPreview.text.contains("[ZWSP]..."))

            let largeZWRun = "hello " + String(repeating: "\u{200B}", count: 7_000)
            let largeZWPreview = HistoryTextPreviewFormatter.preview(
                from: largeZWRun,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(largeZWRun, context: .none)
            )
            #expect(largeZWPreview.text == "hello [ZW \u{00D7}7000]...")
            #expect(largeZWPreview.tokenRanges == [
                HiddenUnicodeTokenRange(range: NSRange(location: 6, length: 10), severity: .alert)
            ])

            let combiningAfterChip = "hello\u{200B}\u{0301}" + String(repeating: "a", count: 2_000)
            let combiningPreview = HistoryTextPreviewFormatter.preview(
                from: combiningAfterChip,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(combiningAfterChip, context: .none)
            )
            #expect(combiningPreview.text.hasPrefix("hello[ZWSP]\u{0301}"))

            let vsPayload = "a" + String(repeating: "\u{E0100}", count: 4_000_000)
            let syntheticVSReport = HiddenUnicodeReport(
                findings: [
                    HiddenUnicodeFinding(
                        range: NSRange(location: 1, length: 8_000_000),
                        rule: .variationSelectorPayload(count: 4_000_000),
                        label: "VS \u{00D7}4000000"
                    )
                ],
                lookalikes: []
            )
            let startTime = CFAbsoluteTimeGetCurrent()
            let vsPreview = HistoryTextPreviewFormatter.preview(
                from: vsPayload,
                cachesResult: false,
                hiddenUnicode: syntheticVSReport
            )
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1_000
            #expect(vsPreview.text == "a[VS \u{00D7}4000000]...")
            #expect(elapsedMs < 50)

            let cutInput = "ab\u{200B}cd"
            let cutSource = HistoryTextPreviewFormatter.preview(
                from: cutInput,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(cutInput, context: .none)
            )
            let (cutResult, isCut) = HistoryTextPreviewFormatter.cut(cutSource, toVisibleCharacters: 5)
            #expect(isCut)
            #expect(cutResult.text == "ab[ZWSP]...")
            #expect(cutResult.tokenRanges == [
                HiddenUnicodeTokenRange(range: NSRange(location: 2, length: 6), severity: .visible)
            ])

            let cyrillicHost = "https://сосо.рф"
            let ruPreview = HistoryTextPreviewFormatter.preview(
                from: cyrillicHost,
                hiddenUnicode: .empty
            )
            #expect(ruPreview.lookalikeRanges.isEmpty)
            let enReport = HiddenUnicode.scan(
                cyrillicHost,
                context: HiddenUnicodeContext.make(languageIdentifiers: ["en"])
            )
            let enPreview = HistoryTextPreviewFormatter.preview(
                from: cyrillicHost,
                hiddenUnicode: enReport
            )
            #expect(!enPreview.lookalikeRanges.isEmpty)
        }

        @MainActor
        @Test
        func hiddenUnicodeAttributesTokenizesAndRestoresOriginalString() throws {
            let zwspInput = NSAttributedString(string: "a\u{200B}b")
            let zwspTokenized = HiddenUnicodeAttributes.tokenized(zwspInput, cachesResult: false)
            #expect(zwspTokenized.string == "a[ZWSP]b")
            let zwspOriginal = try #require(
                zwspTokenized.attribute(
                    .hiddenUnicodeOriginal,
                    at: 1,
                    effectiveRange: nil
                ) as? HiddenUnicodeOriginal
            )
            var zwspEffective = NSRange()
            _ = zwspTokenized.attribute(.hiddenUnicodeOriginal, at: 1, effectiveRange: &zwspEffective)
            #expect(zwspEffective == NSRange(location: 1, length: 6))
            #expect(zwspOriginal.scalars == "\u{200B}")
            #expect(zwspOriginal.severity == .visible)
            #expect(HiddenUnicodeAttributes.originalString(of: zwspTokenized) == "a\u{200B}b")

            let doubleZwspInput = NSAttributedString(string: "a\u{200B}\u{200B}b")
            let doubleZwspTokenized = HiddenUnicodeAttributes.tokenized(doubleZwspInput, cachesResult: false)
            #expect(doubleZwspTokenized.string == "a[ZWSP][ZWSP]b")
            var originalRanges: [NSRange] = []
            doubleZwspTokenized.enumerateAttribute(
                .hiddenUnicodeOriginal,
                in: NSRange(location: 0, length: doubleZwspTokenized.length),
                options: []
            ) { value, range, _ in
                if value is HiddenUnicodeOriginal {
                    originalRanges.append(range)
                }
            }
            #expect(originalRanges == [NSRange(location: 1, length: 6), NSRange(location: 7, length: 6)])
            #expect(HiddenUnicodeAttributes.originalString(of: doubleZwspTokenized) == "a\u{200B}\u{200B}b")

            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineSpacing = 6
            let baseFont = NSFont.systemFont(ofSize: 15)
            let styledInput = NSAttributedString(
                string: "a\u{200B}b",
                attributes: [.paragraphStyle: paragraphStyle, .font: baseFont]
            )
            let styledTokenized = HiddenUnicodeAttributes.tokenized(styledInput, cachesResult: false)
            let tokenParagraphStyle = styledTokenized.attribute(.paragraphStyle, at: 1, effectiveRange: nil) as? NSParagraphStyle
            #expect(tokenParagraphStyle == paragraphStyle)
            let tokenFont = try #require(styledTokenized.attribute(.font, at: 1, effectiveRange: nil) as? NSFont)
            let expectedTokenFont = HiddenUnicodeTokenStyle.tokenAttributes(
                baseFont: baseFont,
                severity: .visible,
                in: nil
            )[.font] as? NSFont
            #expect(tokenFont == expectedTokenFont)

            let escTokenized = HiddenUnicodeAttributes.tokenized(
                NSAttributedString(string: "a\u{1B}b"),
                cachesResult: false
            )
            let escTip = try #require(escTokenized.attribute(.toolTip, at: 1, effectiveRange: nil) as? String)
            #expect(escTip.hasSuffix("ESC (U+001B)"))

            let lookalikeURL = "https://p\u{0430}ypal.com"
            let lookalikeTokenized = HiddenUnicodeAttributes.tokenized(
                NSAttributedString(string: lookalikeURL),
                cachesResult: false
            )
            let cyrillicARange = (lookalikeTokenized.string as NSString).range(of: "\u{0430}")
            #expect(cyrillicARange.location != NSNotFound)
            let spanOriginal = lookalikeTokenized.attribute(
                .hiddenUnicodeLookalike,
                at: cyrillicARange.location,
                effectiveRange: nil
            ) as? HiddenUnicodeSpanOriginal
            #expect(spanOriginal != nil)

            let punycodeURL = "https://xn--80ak6aa92e.com"
            let punycodeTokenized = HiddenUnicodeAttributes.tokenized(
                NSAttributedString(string: punycodeURL),
                cachesResult: false
            )
            var lookalikeRuns: [(NSRange, String?)] = []
            punycodeTokenized.enumerateAttribute(
                .hiddenUnicodeLookalike,
                in: NSRange(location: 0, length: punycodeTokenized.length),
                options: []
            ) { value, range, _ in
                if value is HiddenUnicodeSpanOriginal {
                    let tip = punycodeTokenized.attribute(.toolTip, at: range.location, effectiveRange: nil) as? String
                    lookalikeRuns.append((range, tip))
                }
            }
            #expect(lookalikeRuns.count == 1)
            let expectedEncodedTip = L10n.string(
                "Encoded web address containing lookalike %@ letters.",
                L10n.currentLocale.localizedString(forScriptCode: "Cyrl") ?? UnicodeScript.cyrillic.englishName
            )
            #expect(lookalikeRuns.first?.1 == expectedEncodedTip)
        }
    }
}

fileprivate func tags(_ ascii: String) -> String {
    String(String.UnicodeScalarView(ascii.unicodeScalars.compactMap { UnicodeScalar(0xE0000 + $0.value) }))
}

extension SharedProcessStateTests {
    @Suite
    struct HiddenUnicodeContextTests {
        @MainActor
        @Test
        func contextAffectsCacheAndUnstartedCoordinatorDoesNotClobberGlobalContext() throws {
            let originalContext = HiddenUnicodeCache.context
            defer {
                HiddenUnicodeCache.context = originalContext
                HiddenUnicodeCache.removeAll()
            }

            HiddenUnicodeCache.removeAll()
            HiddenUnicodeCache.context = HiddenUnicodeContext.make(languageIdentifiers: ["ru"])
            #expect(!HiddenUnicodeCache.report(forText: "https://сосо.рф").hasAlert)

            HiddenUnicodeCache.context = HiddenUnicodeContext.make(languageIdentifiers: ["en"])
            #expect(HiddenUnicodeCache.report(forText: "https://сосо.рф").hasAlert)

            let harness = try TestSupport.makeTestCoordinator()
            HiddenUnicodeCache.context = .none
            harness.coordinator.savePreferences()
            #expect(HiddenUnicodeCache.context == .none)

            let changed = harness.coordinator.refreshHiddenUnicodeContext(preferredLanguages: ["ru-RU"])
            #expect(changed)
            #expect(HiddenUnicodeCache.context.expectedScripts.contains(.cyrillic))

            let repeated = harness.coordinator.refreshHiddenUnicodeContext(preferredLanguages: ["ru-RU"])
            #expect(!repeated)
        }

        @MainActor
        @Test
        func reconfiguringLinkRowAcrossContextChangesAddsLookalikeStyle() throws {
            TestSupport.ensureAppKitInitialized()
            let originalContext = HiddenUnicodeCache.context
            defer {
                HiddenUnicodeCache.context = originalContext
                HiddenUnicodeCache.removeAll()
            }

            HiddenUnicodeCache.removeAll()
            HiddenUnicodeCache.context = HiddenUnicodeContext.make(languageIdentifiers: ["ru"])

            let row = HistoryItemRowLinkView(frame: NSRect(x: 0, y: 0, width: 480, height: HistoryRow.height))
            let item = ClipboardItem.fixture(kind: .link, text: "https://сосо.рф")
            row.configureForTest(item: item)
            row.layoutSubtreeIfNeeded()

            let previewField = try #require(
                allViewDescendants(in: row).compactMap { $0 as? HistoryTextPreviewField }.first
            )
            let hostRange = (previewField.attributedStringValue.string as NSString).range(of: "сосо")
            #expect(hostRange.location != NSNotFound)
            let ruUnderline = previewField.attributedStringValue.attribute(.underlineStyle, at: hostRange.location, effectiveRange: nil) as? Int
            #expect(ruUnderline == nil)

            HiddenUnicodeCache.context = HiddenUnicodeContext.make(languageIdentifiers: ["en"])
            row.configureForTest(item: item)
            row.layoutSubtreeIfNeeded()

            let attr = previewField.attributedStringValue
            let enColor = try #require(attr.attribute(.foregroundColor, at: hostRange.location, effectiveRange: nil) as? NSColor)
            let enUnderline = attr.attribute(.underlineStyle, at: hostRange.location, effectiveRange: nil) as? Int
            var expectedRed = NSColor.systemRed
            var actualRGB = enColor
            previewField.effectiveAppearance.performAsCurrentDrawingAppearance {
                expectedRed = NSColor.systemRed.usingColorSpace(.deviceRGB) ?? NSColor.systemRed
                actualRGB = enColor.usingColorSpace(.deviceRGB) ?? enColor
            }
            #expect(actualRGB == expectedRed)
            #expect(enUnderline == NSUnderlineStyle.single.rawValue)
        }

        @MainActor
        @Test
        func reconfiguringLargeItemReusesCachedReportWithoutRescanning() {
            TestSupport.ensureAppKitInitialized()
            let originalContext = HiddenUnicodeCache.context
            defer {
                HiddenUnicodeCache.context = originalContext
                HiddenUnicodeCache.removeAll()
            }

            HiddenUnicodeCache.removeAll()
            let row = HistoryItemRowTextView(frame: NSRect(x: 0, y: 0, width: 480, height: HistoryRow.height))

            let threeMillionText = String(repeating: "a", count: 2_500_000) + "\u{200B}" + String(repeating: "b", count: 499_999)
            let threeMillionItem = ClipboardItem.fixture(kind: .text, text: threeMillionText)
            row.configureForTest(item: threeMillionItem)
            let afterFirstThreeMillion = HiddenUnicodeCache.scannedUTF16UnitsForTesting
            row.configureForTest(item: threeMillionItem)
            #expect(HiddenUnicodeCache.scannedUTF16UnitsForTesting == afterFirstThreeMillion)

            let vsItem = ClipboardItem.fixture(
                kind: .text,
                text: "a" + String(repeating: "\u{E0100}", count: 4_000_000)
            )
            row.configureForTest(item: vsItem)
            let afterFirstVS = HiddenUnicodeCache.scannedUTF16UnitsForTesting
            row.configureForTest(item: vsItem)
            #expect(HiddenUnicodeCache.scannedUTF16UnitsForTesting == afterFirstVS)
        }

        @MainActor
        @Test
        func fileRowFolderLabelParityAcrossLanguageContext() throws {
            TestSupport.ensureAppKitInitialized()
            let originalContext = HiddenUnicodeCache.context
            defer {
                HiddenUnicodeCache.context = originalContext
                HiddenUnicodeCache.removeAll()
            }

            let filePath = NSHomeDirectory() + "/Сосо/notes.txt"
            let item = ClipboardItem.fixture(kind: .file, text: nil, filePaths: [filePath], byteSize: 42)
            let fileRow = HistoryItemRowFileView(frame: NSRect(x: 0, y: 0, width: 480, height: HistoryRow.height))

            HiddenUnicodeCache.removeAll()
            HiddenUnicodeCache.context = HiddenUnicodeContext.make(languageIdentifiers: ["en"])
            let enReport = HiddenUnicodeCache.report(forText: "~/Сосо")
            #expect(enReport.hasAlert)
            fileRow.configureForTest(item: item)
            fileRow.layoutSubtreeIfNeeded()

            let enLabel = try #require(
                allViewDescendants(in: fileRow)
                    .compactMap { $0 as? HistoryFixedTextColorLabel }
                    .first { $0.text.contains("~/Сосо") }
            )
            let enHostRange = (enLabel.attributedStringValue.string as NSString).range(of: "Сосо")
            #expect(enHostRange.location != NSNotFound)
            let enUnderline = enLabel.attributedStringValue.attribute(.underlineStyle, at: enHostRange.location, effectiveRange: nil) as? Int
            #expect(enUnderline == NSUnderlineStyle.single.rawValue)

            HiddenUnicodeCache.context = HiddenUnicodeContext.make(languageIdentifiers: ["ru"])
            let ruReport = HiddenUnicodeCache.report(forText: "~/Сосо")
            #expect(!ruReport.hasAlert)
            fileRow.configureForTest(item: item)
            fileRow.layoutSubtreeIfNeeded()

            let ruLabel = try #require(
                allViewDescendants(in: fileRow)
                    .compactMap { $0 as? HistoryFixedTextColorLabel }
                    .first { $0.text.contains("~/Сосо") }
            )
            let ruHostRange = (ruLabel.attributedStringValue.string as NSString).range(of: "Сосо")
            #expect(ruHostRange.location != NSNotFound)
            let ruUnderline = ruLabel.attributedStringValue.attribute(.underlineStyle, at: ruHostRange.location, effectiveRange: nil) as? Int
            #expect(ruUnderline == nil)
        }

        @MainActor
        @Test
        func openSheetControllerSwitchesFromWebViewToTextViewOnContextChange() throws {
            TestSupport.ensureAppKitInitialized()
            let originalContext = HiddenUnicodeCache.context
            defer {
                HiddenUnicodeCache.context = originalContext
                HiddenUnicodeCache.removeAll()
            }

            HiddenUnicodeCache.removeAll()
            HiddenUnicodeCache.context = HiddenUnicodeContext.make(languageIdentifiers: ["ru"])

            let item = ClipboardItem.fixture(kind: .link, text: "https://сосо.рф")
            let controller = ItemPreviewDialogController(
                item: item,
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                presentation: .sheet,
                showsPreview: true,
                loadContent: { item, _ in item },
                openExternalURL: { _ in }
            )
            controller.showsWebPages = true
            defer {
                controller.tearDownContent()
                TestSupport.drainDelayedPerforms([controller])
            }

            _ = controller.view
            #expect(allViewDescendants(in: controller.view).contains { $0 is WKWebView })
            #expect(!allViewDescendants(in: controller.view).contains { $0 is ItemPreviewTextView })

            HiddenUnicodeCache.context = HiddenUnicodeContext.make(languageIdentifiers: ["en"])
            controller.refreshLocalization()

            #expect(!allViewDescendants(in: controller.view).contains { $0 is WKWebView })
            #expect(allViewDescendants(in: controller.view).contains { $0 is ItemPreviewTextView })
        }

        @Test
        func leadingWhitespacePaddingDoesNotBypassHomoglyphOrLinkURLCap() {
            let enContext = HiddenUnicodeContext.make(languageIdentifiers: ["en"])
            let paddedHomoglyph = String(repeating: " ", count: 8_388_608) + "https://p\u{0430}ypal.com"
            let report = HiddenUnicode.scan(paddedHomoglyph, context: enContext)
            #expect(report.hasAlert)
            #expect(report.findings.contains { $0.rule == .mixedScriptHost })

            let paddedPunycode = String(repeating: " ", count: 8_388_600) + "https://xn--pypal-4ve.com"
            let punycodeReport = HiddenUnicode.scan(paddedPunycode, context: enContext)
            #expect(punycodeReport.hasAlert)
            #expect(punycodeReport.findings.contains { $0.rule == .mixedScriptHost })

            #expect(ClipboardItem.linkURL(from: String(repeating: " ", count: 8_388_608) + "https://example.com") != nil)
            #expect(ClipboardItem.linkURL(from: String(repeating: " ", count: 8_388_609) + "https://example.com") == nil)
        }

        @Test
        func nonLetterSyriacAndStandaloneHangulFillerStillAlert() {
            let enContext = HiddenUnicodeContext.make(languageIdentifiers: ["en"])
            let syriacBidi = "Send \u{200F}10 20 USD\u{070F}"
            #expect(HiddenUnicode.scan(syriacBidi, context: enContext).hasAlert)

            let syriacIsolate = "Pay \u{2067}100 USD\u{2069}\u{070F}"
            #expect(HiddenUnicode.scan(syriacIsolate, context: enContext).hasAlert)

            let hangulFiller = "\u{3164} \u{302E}"
            #expect(HiddenUnicode.scan(hangulFiller, context: enContext).hasAlert)
        }

        @Test
        func lookalikesAreSortedAndPreservedInRowPreviewWhenSchemeLessPrecedesDistantURL() {
            let enContext = HiddenUnicodeContext.make(languageIdentifiers: ["en"])
            let text = "p\u{0430}ypal.com " + String(repeating: "x", count: 2_600) + " https://g\u{043E}\u{043E}gle.com"
            let report = HiddenUnicode.scan(text, context: enContext)
            #expect(report.lookalikes.count >= 2)
            for idx in 1 ..< report.lookalikes.count {
                let prev = report.lookalikes[idx - 1].range
                let curr = report.lookalikes[idx].range
                #expect((prev.location, prev.length) <= (curr.location, curr.length))
            }

            let preview = HistoryTextPreviewFormatter.preview(from: text, cachesResult: false, hiddenUnicode: report)
            let restricted = HistoryTextPreviewFormatter.restrict(report, to: NSRange(location: 0, length: 64))
            #expect(!restricted.lookalikes.isEmpty)
            #expect(!preview.lookalikeRanges.isEmpty)
            let ns = preview.text as NSString
            let aLocation = ns.range(of: "\u{0430}").location
            #expect(aLocation != NSNotFound)
            #expect(preview.lookalikeRanges.contains { NSLocationInRange(aLocation, $0) })
        }

        @Test
        func indicViramaConjunctsAreExemptAndPreserved() {
            let enContext = HiddenUnicodeContext.make(languageIdentifiers: ["en"])
            let devanagari = "क\u{094D}\u{200D}ष"
            let devanagariZWNJ = "क\u{094D}\u{200C}त"
            let bengali = "র\u{200D}\u{09CD}য"
            for sample in [devanagari, devanagariZWNJ, bengali] {
                let report = HiddenUnicode.scan(sample, context: enContext)
                #expect(report.findings.isEmpty)
                #expect(HiddenUnicode.removingHiddenCharacters(from: sample) == sample)
            }
            let repeated = String(repeating: "\(devanagari) ", count: 20)
            #expect(!HiddenUnicode.scan(repeated, context: enContext).hasAlert)
        }

        @Test
        func ipv6AuthorityStillFlagsMixedScriptUserinfo() {
            let enContext = HiddenUnicodeContext.make(languageIdentifiers: ["en"])
            let url = "https://p\u{0430}ypal.com@[::1]/login"
            let report = HiddenUnicode.scan(url, context: enContext)
            #expect(report.hasAlert)
            #expect(report.findings.contains { $0.rule == .mixedScriptHost })
        }

        @Test
        func unloadingContentPreservesOffWindowAlertInCache() {
            HiddenUnicodeCache.removeAll()
            defer { HiddenUnicodeCache.removeAll() }

            let text = String(repeating: "a", count: 9_500) + "\u{202E}" + String(repeating: "b", count: 499)
            let loaded = ClipboardItem.fixture(kind: .text, text: text)
            let loadedReport = HiddenUnicodeCache.report(for: loaded)
            #expect(loadedReport.hasAlert)

            let unloaded = loaded.unloadingContent()
            #expect(!unloaded.isContentLoaded)
            let unloadedReport = HiddenUnicodeCache.report(for: unloaded)
            #expect(unloadedReport.hasAlert)
        }

        @Test
        func makeTextPreviewPreservesLeadingVerticalTab() {
            let preview = ClipboardItem.makeTextPreview(from: "\u{000B}hello")
            #expect(preview == "\u{000B}hello")
        }

        @Test
        func leadingNonASCIIWhitespaceAlignsWithScanWindowBudget() {
            let padded = String(repeating: "\u{00A0}", count: HiddenUnicode.maxScanUTF16Units) + "https://ex\u{200B}ample.com"
            let report = HiddenUnicode.scan(padded, context: .none)
            #expect(report.hasAlert)
            #expect(report.findings.contains { $0.rule == .hiddenCharacterInHost })
        }
    }
}
