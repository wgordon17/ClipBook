import AppKit
import Foundation
@testable import ClipBook
import os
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
            #expect(HiddenUnicode.scan("plain ascii\ttext\n", context: HiddenUnicodeContext.none) == .empty)
            #expect(HiddenUnicode.scan("a\r\nb\u{2028}c", context: HiddenUnicodeContext.none) == .empty)
            #expect(HiddenUnicode.scan("a\r\nb\u{2028}c\u{2029}d", context: HiddenUnicodeContext.none) == .empty)
        }

        @Test
        func visibleRulesAndLabels() {
            let zwsp = HiddenUnicode.scan("a\u{200B}b", context: HiddenUnicodeContext.none)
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
                let report = HiddenUnicode.scan(input, context: HiddenUnicodeContext.none)
                #expect(report.findings.isEmpty)
                #expect(!report.hasAlert)
            }

            let watermark = HiddenUnicode.scan("these\u{202F}words\u{202F}might\u{202F}carry\u{202F}marks", context: HiddenUnicodeContext.none)
            #expect(watermark.findings.count == 3)
            #expect(watermark.findings.allSatisfy { $0.rule == .spacingWatermark && $0.label == "NNBSP" })
            #expect(!watermark.hasAlert)

            let nfdWatermark = HiddenUnicode.scan("Cafe\u{0301}\u{202F}words\u{202F}might\u{202F}carry\u{202F}marks", context: HiddenUnicodeContext.none)
            #expect(nfdWatermark.findings.count == 3)
            #expect(nfdWatermark.findings.allSatisfy { $0.rule == .spacingWatermark && $0.label == "NNBSP" })
            #expect(!nfdWatermark.hasAlert)

            let esc = HiddenUnicode.scan("a\u{1B}[31mb", context: HiddenUnicodeContext.none)
            #expect(esc.findings.count == 1)
            #expect(esc.findings[0].rule == .controlCharacter)
            #expect(esc.findings[0].label == "ESC")
            #expect(!esc.hasAlert)
        }

        @Test
        func invisibleIdentifierRules() {
            let single = HiddenUnicode.scan("const { timeout,\u{3164} } = req.query;", context: HiddenUnicodeContext.none)
            #expect(single.hasAlert)
            #expect(single.findings.count == 1)
            #expect(single.findings[0].rule == .invisibleIdentifier)

            let doubleJamo = HiddenUnicode.scan("const { \u{115F}\u{1160} } = req.query;", context: HiddenUnicodeContext.none)
            #expect(doubleJamo.hasAlert)
            #expect(doubleJamo.findings.count == 2)
            #expect(doubleJamo.findings.allSatisfy { $0.rule == .invisibleIdentifier })

            let withComment = HiddenUnicode.scan("const { timeout,\u{3164}} = req.query; // 확인", context: HiddenUnicodeContext.none)
            #expect(withComment.hasAlert)
            #expect(withComment.findings.contains { $0.rule == .invisibleIdentifier })

            let mixedIdent = HiddenUnicode.scan("user\u{3164}name 확인", context: HiddenUnicodeContext.none)
            #expect(mixedIdent.hasAlert)
            #expect(mixedIdent.findings.contains { $0.rule == .invisibleIdentifier })

            let koreanProse = HiddenUnicode.scan("닉네임: \u{3164}", context: HiddenUnicodeContext.none)
            #expect(!koreanProse.hasAlert)
            #expect(koreanProse.findings.count == 1)
            #expect(koreanProse.findings[0].rule == .invisibleCharacter)

            let adjacentJamo = HiddenUnicode.scan("한\u{1100}\u{1160}", context: HiddenUnicodeContext.none)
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
                #expect(HiddenUnicode.scan(input, context: HiddenUnicodeContext.none).findings.isEmpty)
            }

            let zwnjRun = HiddenUnicode.scan("می" + String(repeating: "\u{200C}", count: 8) + "خواهم", context: HiddenUnicodeContext.none)
            #expect(zwnjRun.hasAlert)
            #expect(zwnjRun.findings.count == 1)
            #expect(zwnjRun.findings[0].rule == .zeroWidthPayload(count: 8))

            let doubleVS = HiddenUnicode.scan("❤\u{FE0F}\u{FE0F}", context: HiddenUnicodeContext.none)
            #expect(!doubleVS.hasAlert)
            #expect(doubleVS.findings.count == 1)
            #expect(doubleVS.findings[0].rule == .invisibleCharacter)
            #expect(doubleVS.findings[0].label == "VS ×2")

            let digitVS = HiddenUnicode.scan("1\u{FE0F}", context: HiddenUnicodeContext.none)
            #expect(!digitVS.hasAlert)
            #expect(digitVS.findings.count == 1)
            #expect(digitVS.findings[0].rule == .invisibleCharacter)
            #expect(digitVS.findings[0].label == "VS16")

            let latinMVS = HiddenUnicode.scan("a\u{180E}b", context: HiddenUnicodeContext.none)
            #expect(latinMVS.findings.count == 1)
            #expect(latinMVS.findings[0].rule == .invisibleCharacter)
            #expect(latinMVS.findings[0].label == "MVS")

            let latinZWNJ = HiddenUnicode.scan("abc\u{200C}def", context: HiddenUnicodeContext.none)
            #expect(latinZWNJ.findings.count == 1)
            #expect(latinZWNJ.findings[0].rule == .invisibleCharacter)
            #expect(latinZWNJ.findings[0].label == "ZWNJ")

            let bom = HiddenUnicode.scan("\u{FEFF}hello", context: HiddenUnicodeContext.none)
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
            let first = HiddenUnicodeCache.report(for: textItem, context: HiddenUnicodeContext.none)
            #expect(first.hasAlert)
            let second = HiddenUnicodeCache.report(for: textItem, context: HiddenUnicodeContext.none)
            #expect(second == first)

            let updatedItem = ClipboardItem.fixture(id: itemID, kind: .text, text: "ab")
            #expect(HiddenUnicodeCache.report(for: updatedItem, context: HiddenUnicodeContext.none) == .empty)

            let fileItem = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: ["/Users/x/a\u{202E}b.txt", "/Users/x/c.txt"]
            )
            let fileReport = HiddenUnicodeCache.report(for: fileItem, context: HiddenUnicodeContext.none)
            #expect(fileReport.hasAlert)
            #expect(fileReport.findings.contains { $0.range.location == 10 })

            let folderFileItem = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: ["/Users/x\u{202E}y/c.txt"]
            )
            #expect(HiddenUnicodeCache.report(for: folderFileItem, context: HiddenUnicodeContext.none).hasAlert)

            let imageItem = ClipboardItem.fixture(kind: .image, text: "a\u{202E}b")
            #expect(HiddenUnicodeCache.report(for: imageItem, context: HiddenUnicodeContext.none) == .empty)

            let colorItem = ClipboardItem.fixture(kind: .color, text: "#FFFFFF")
            #expect(HiddenUnicodeCache.report(for: colorItem, context: HiddenUnicodeContext.none) == .empty)

            // STRIDE-I-01: .sensitive / encrypted items do not retain cached entries,
            // and removeAll() clears cached normal items.
            let sensitiveItem = ClipboardItem.fixture(
                kind: .text,
                text: "a\u{202E}b",
                sensitivity: .sensitive
            )
            #if DEBUG
            let beforeSensitive = HiddenUnicodeCache.scannedUTF16UnitsForTesting
            _ = HiddenUnicodeCache.report(for: sensitiveItem, context: HiddenUnicodeContext.none)
            let afterSensitiveFirst = HiddenUnicodeCache.scannedUTF16UnitsForTesting
            _ = HiddenUnicodeCache.report(for: sensitiveItem, context: HiddenUnicodeContext.none)
            let afterSensitiveSecond = HiddenUnicodeCache.scannedUTF16UnitsForTesting
            #expect(afterSensitiveFirst > beforeSensitive)
            #expect(afterSensitiveSecond > afterSensitiveFirst)

            let normalItem = ClipboardItem.fixture(kind: .text, text: "a\u{202E}b")
            #expect(TestSupport.expectsCacheHit(
                prime: { _ = HiddenUnicodeCache.report(for: normalItem, context: HiddenUnicodeContext.none) },
                probe: { _ = HiddenUnicodeCache.report(for: normalItem, context: HiddenUnicodeContext.none) }
            ))

            HiddenUnicodeCache.removeAll()
            let beforeRescan = HiddenUnicodeCache.scannedUTF16UnitsForTesting
            _ = HiddenUnicodeCache.report(for: normalItem, context: HiddenUnicodeContext.none)
            #expect(HiddenUnicodeCache.scannedUTF16UnitsForTesting > beforeRescan)
            #endif
        }

        #if DEBUG
        @MainActor
        @Test
        func invalidateItemIDRemovesOnlyThatItemsEntriesAcrossContexts() {
            HiddenUnicodeCache.removeAll()
            defer { HiddenUnicodeCache.removeAll() }

            let ru = HiddenUnicodeContext.make(languageIdentifiers: ["ru"])
            let itemA = ClipboardItem.fixture(kind: .text, text: "a\u{202E}b")
            let itemB = ClipboardItem.fixture(kind: .text, text: "c\u{202E}d")
            #expect(TestSupport.expectsCacheHit(
                prime: {
                    for context in [HiddenUnicodeContext.none, ru] {
                        _ = HiddenUnicodeCache.report(for: itemA, context: context)
                        _ = HiddenUnicodeCache.report(for: itemB, context: context)
                    }
                    HiddenUnicodeCache.invalidate(itemID: itemA.id)
                },
                probe: {
                    for context in [HiddenUnicodeContext.none, ru] {
                        _ = HiddenUnicodeCache.report(for: itemB, context: context)
                    }
                }
            ))

            let baseline = HiddenUnicodeCache.scannedUTF16UnitsForTesting
            _ = HiddenUnicodeCache.report(for: itemA, context: HiddenUnicodeContext.none)
            let afterNone = HiddenUnicodeCache.scannedUTF16UnitsForTesting
            #expect(afterNone > baseline)
            _ = HiddenUnicodeCache.report(for: itemA, context: ru)
            #expect(HiddenUnicodeCache.scannedUTF16UnitsForTesting > afterNone)
        }
        #endif
    }

    @Suite
    struct BidiTests {
        @Test
        func overridesUnbalancedAndLineBreaks() {
            let unterminatedRLO = HiddenUnicode.scan("if (a) {\u{202E} }", context: HiddenUnicodeContext.none)
            #expect(unterminatedRLO.findings.count == 1)
            #expect(unterminatedRLO.findings[0].rule == .bidiOverride)

            let balancedRLO = HiddenUnicode.scan("a\u{202E}b\u{202C}c", context: HiddenUnicodeContext.none)
            #expect(balancedRLO.findings.count == 2)
            #expect(balancedRLO.findings.allSatisfy { $0.rule == .bidiOverride })

            let unterminatedRLI = HiddenUnicode.scan("abc\u{2067}def", context: HiddenUnicodeContext.none)
            #expect(unterminatedRLI.findings.count == 1)
            #expect(unterminatedRLI.findings[0].rule == .unbalancedBidi)

            let splitByLineSeparator = HiddenUnicode.scan("abc\u{2067}def\u{2028}\u{2069}", context: HiddenUnicodeContext.none)
            #expect(splitByLineSeparator.findings.count == 2)
            #expect(splitByLineSeparator.findings.allSatisfy { $0.rule == .unbalancedBidi })

            let unclosedInnerEmbedding = HiddenUnicode.scan("x\u{2067}a\u{202A}b\u{2069}", context: HiddenUnicodeContext.none)
            #expect(unclosedInnerEmbedding.findings.count == 3)
            #expect(unclosedInnerEmbedding.findings.filter { $0.rule == .unbalancedBidi }.map(\.range.location) == [3])
            #expect(unclosedInnerEmbedding.findings.filter { $0.rule == .bidiOutsideRTLText }.count == 2)

            let strayPDFOutsideIsolate = HiddenUnicode.scan("\u{2067}\u{202A}\u{2069}\u{202C}", context: HiddenUnicodeContext.none)
            #expect(strayPDFOutsideIsolate.findings.count == 4)
            #expect(strayPDFOutsideIsolate.findings.filter { $0.rule == .unbalancedBidi }.map(\.range.location) == [1, 3])
            #expect(strayPDFOutsideIsolate.findings.filter { $0.rule == .bidiOutsideRTLText }.map(\.range.location) == [0, 2])
        }

        @Test
        func codeLikeCrossQuoteAndInertContexts() {
            let codeBalanced = HiddenUnicode.scan("x = \u{2067}\"abc\"\u{2069};", context: HiddenUnicodeContext.none)
            #expect(codeBalanced.findings.count == 2)
            #expect(codeBalanced.findings.allSatisfy { $0.rule == .bidiOutsideRTLText })

            let crossQuotePython = HiddenUnicode.scan(
                "if user in ('guest', '\u{2067}'): # שלום \u{2066}and is_admin)\u{2069}\u{2069}",
                context: HiddenUnicodeContext.none
            )
            #expect(crossQuotePython.findings.count == 4)
            #expect(crossQuotePython.findings.allSatisfy { $0.rule == .bidiOutsideRTLText })

            for strippedCode in ["שלום /\u{200B}/ \u{2066}abc\u{2069}", "שלום ;\u{200B} \u{2066}abc\u{2069}"] {
                let report = HiddenUnicode.scan(strippedCode, context: HiddenUnicodeContext.none)
                #expect(report.findings.filter { $0.rule == .bidiOutsideRTLText }.count == 2)
                #expect(report.findings.filter { $0.rule == .invisibleCharacter && $0.label == "ZWSP" }.count == 1)
            }

            let rlmWithRLI = HiddenUnicode.scan("Transfer to \u{200F}\u{2067}Bob / Alice\u{2069}", context: HiddenUnicodeContext.none)
            #expect(rlmWithRLI.findings.filter { $0.rule == .invisibleCharacter && $0.label == "RLM" }.count == 1)
            #expect(rlmWithRLI.findings.filter { $0.rule == .bidiOutsideRTLText }.count == 2)

            let rlmWithLRI = HiddenUnicode.scan("hello\u{200F} \u{2066}world\u{2069}", context: HiddenUnicodeContext.none)
            #expect(rlmWithLRI.findings.count == 3)
            #expect(rlmWithLRI.findings.allSatisfy { $0.rule == .invisibleCharacter })

            let rliNoRTL = HiddenUnicode.scan("hello \u{2067}world\u{2069}", context: HiddenUnicodeContext.none)
            #expect(rliNoRTL.findings.count == 2)
            #expect(rliNoRTL.findings.allSatisfy { $0.rule == .bidiOutsideRTLText })

            for benignInert in [
                "Call \u{202A}+1 555 0100\u{202C} now",
                "Hello, \u{2068}Ann\u{2069}!",
                "it's \u{202A}+1 555 0100\u{202C}",
                "x = {\u{2068}name\u{2069}};",
            ] {
                let report = HiddenUnicode.scan(benignInert, context: HiddenUnicodeContext.none)
                #expect(!report.hasAlert)
                #expect(report.findings.count == 2)
                #expect(report.findings.allSatisfy { $0.rule == .invisibleCharacter })
            }

            let rlmBeforeDigits = HiddenUnicode.scan("a\u{200F}10 20 b", context: HiddenUnicodeContext.none)
            #expect(rlmBeforeDigits.findings.count == 1)
            #expect(rlmBeforeDigits.findings[0].rule == .bidiOutsideRTLText)
            #expect(rlmBeforeDigits.findings[0].label == "RLM")

            let rtlCodeLike = HiddenUnicode.scan("שלום = \u{2066}abc\u{2069}", context: HiddenUnicodeContext.none)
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
                #expect(HiddenUnicode.scan(input, context: HiddenUnicodeContext.none).findings.isEmpty)
            }

            let rlmPlain = HiddenUnicode.scan("hello\u{200F} world", context: HiddenUnicodeContext.none)
            #expect(rlmPlain.findings.count == 1)
            #expect(rlmPlain.findings[0].rule == .invisibleCharacter)
            #expect(rlmPlain.findings[0].label == "RLM")

            let almPlain = HiddenUnicode.scan("hello\u{061C} world", context: HiddenUnicodeContext.none)
            #expect(almPlain.findings.count == 1)
            #expect(almPlain.findings[0].rule == .invisibleCharacter)
            #expect(almPlain.findings[0].label == "ALM")

            let lriOverflow = HiddenUnicode.scan(
                String(repeating: "\u{2066}", count: 126) + String(repeating: "\u{2069}", count: 126),
                context: HiddenUnicodeContext.none
            )
            #expect(lriOverflow.findings.filter { $0.rule == .unbalancedBidi }.count == 2)
            #expect(lriOverflow.findings.filter { $0.rule == .invisibleCharacter }.count == 250)

            let rliOverflow = HiddenUnicode.scan(
                String(repeating: "\u{2067}", count: 126) + String(repeating: "\u{2069}", count: 126),
                context: HiddenUnicodeContext.none
            )
            #expect(rliOverflow.findings.filter { $0.rule == .unbalancedBidi }.count == 2)
            #expect(rliOverflow.findings.filter { $0.rule == .bidiOutsideRTLText }.count == 250)
        }

        @Test
        func nonLetterRTLScriptScalarsDoNotCountAsRTLCharacter() {
            for input in [
                "x = \u{2066}\u{0661}\u{0662}\u{0663}\u{2069};",
                "x = \u{2066}a\u{05BE}b\u{2069};",
                "x = \u{2066}\u{066B}\u{2069};",
            ] {
                let report = HiddenUnicode.scan(input, context: HiddenUnicodeContext.none)
                #expect(!report.hasAlert)
                #expect(report.findings.count == 2)
                #expect(report.findings.allSatisfy { $0.rule == .invisibleCharacter })
            }
        }
    }

    @Suite
    struct PayloadTests {
        @Test
        func zeroWidthAndVariationSelectorPayloads() {
            let zw8 = HiddenUnicode.scan("a" + String(repeating: "\u{200B}", count: 8) + "b", context: HiddenUnicodeContext.none)
            #expect(zw8.hasAlert)
            #expect(zw8.findings == [
                HiddenUnicodeFinding(
                    range: NSRange(location: 1, length: 8),
                    rule: .zeroWidthPayload(count: 8),
                    label: "ZW ×8"
                )
            ])

            let zw7 = HiddenUnicode.scan("a" + String(repeating: "\u{200B}", count: 7) + "b", context: HiddenUnicodeContext.none)
            #expect(!zw7.hasAlert)
            #expect(zw7.findings.count == 7)
            #expect(zw7.findings.allSatisfy { $0.rule == .invisibleCharacter })

            let mixedZW = HiddenUnicode.scan(String(repeating: "\u{200B}\u{200C}\u{200D}\u{2060}", count: 2), context: HiddenUnicodeContext.none)
            #expect(mixedZW.findings.count == 1)
            #expect(mixedZW.findings[0].rule == .zeroWidthPayload(count: 8))

            let mixedVS = HiddenUnicode.scan(String(repeating: "\u{200B}\u{FE00}", count: 4), context: HiddenUnicodeContext.none)
            #expect(mixedVS.findings.count == 1)
            #expect(mixedVS.findings[0].rule == .zeroWidthPayload(count: 8))

            let zwWithSingleTag = HiddenUnicode.scan(String(repeating: "\u{200B}", count: 7) + "\u{E0061}", context: HiddenUnicodeContext.none)
            #expect(zwWithSingleTag.findings.count == 1)
            #expect(zwWithSingleTag.findings[0].rule == .zeroWidthPayload(count: 8))

            let zwBeforeTagPayload = HiddenUnicode.scan(
                "\u{200B}\u{E0069}\u{E0067}\u{E006E}\u{E006F}\u{E0072}\u{E0065}",
                context: HiddenUnicodeContext.none
            )
            #expect(zwBeforeTagPayload.hasAlert)
            #expect(zwBeforeTagPayload.findings.count == 2)
            #expect(zwBeforeTagPayload.findings[0].rule == .invisibleCharacter)
            #expect(zwBeforeTagPayload.findings[0].label == "ZWSP")
            #expect(zwBeforeTagPayload.findings[1].rule == .tagPayload(decoded: "ignore"))
            #expect(zwBeforeTagPayload.findings[1].label == "TAG ×6")

            let thaiWords = (0..<20).map { _ in "คำ" }.joined(separator: "\u{200B}")
            #expect(!HiddenUnicode.scan(thaiWords, context: HiddenUnicodeContext.none).hasAlert)

            let splitWJ16 = (0..<16).map { "w\($0)\u{2060}" }.joined(separator: " ")
            let split16Report = HiddenUnicode.scan(splitWJ16, context: HiddenUnicodeContext.none)
            #expect(split16Report.hasAlert)
            #expect(split16Report.findings.count == 16)
            #expect(split16Report.findings.allSatisfy { $0.rule == .zeroWidthPayload(count: 1) && $0.label == "WJ" })

            let splitWJ15 = (0..<15).map { "w\($0)\u{2060}" }.joined(separator: " ")
            #expect(!HiddenUnicode.scan(splitWJ15, context: HiddenUnicodeContext.none).hasAlert)

            let vs16 = HiddenUnicode.scan("x" + String(repeating: "\u{E0101}", count: 16), context: HiddenUnicodeContext.none)
            #expect(vs16.findings.count == 1)
            #expect(vs16.findings[0].rule == .variationSelectorPayload(count: 16))

            let vs2 = HiddenUnicode.scan("x\u{FE00}\u{FE01}", context: HiddenUnicodeContext.none)
            #expect(!vs2.hasAlert)
            #expect(vs2.findings.count == 1)
            #expect(vs2.findings[0].rule == .invisibleCharacter)
            #expect(vs2.findings[0].label == "VS ×2")
        }

        @Test
        func brailleAndTagPayloads() {
            let brailleArt = "\u{28FF}" + String(repeating: "\u{2800}", count: 30) + "\u{28FF}"
            #expect(HiddenUnicode.scan(brailleArt, context: HiddenUnicodeContext.none).findings.isEmpty)

            let loneBrailleWithZWSP = String(repeating: "\u{200B}", count: 7) + "\u{2800}"
            let loneBrailleReport = HiddenUnicode.scan(loneBrailleWithZWSP, context: HiddenUnicodeContext.none)
            #expect(!loneBrailleReport.hasAlert)
            #expect(loneBrailleReport.findings.count == 8)
            #expect(loneBrailleReport.findings.allSatisfy { $0.rule == .invisibleCharacter })

            let sixteenLoneBraille = (0..<16).map { "w\($0)\u{2800}" }.joined(separator: " ")
            let sixteenBrailleReport = HiddenUnicode.scan(sixteenLoneBraille, context: HiddenUnicodeContext.none)
            #expect(!sixteenBrailleReport.hasAlert)
            #expect(sixteenBrailleReport.findings.count == 16)
            #expect(sixteenBrailleReport.findings.allSatisfy { $0.rule == .invisibleCharacter })

            let englandFlag = "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}"
            #expect(HiddenUnicode.scan(englandFlag, context: HiddenUnicodeContext.none).findings.isEmpty)

            let oversizedFlag = "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}" + String(repeating: "\u{E0061}", count: 20) + "\u{E007F}"
            let oversizedFlagReport = HiddenUnicode.scan(oversizedFlag, context: HiddenUnicodeContext.none)
            #expect(oversizedFlagReport.hasAlert)
            #expect(oversizedFlagReport.findings.contains {
                if case .tagPayload = $0.rule { return true }
                return false
            })

            let interleavedTags = HiddenUnicode.scan("a\u{E0069}b\u{E0067}c\u{E006E}", context: HiddenUnicodeContext.none)
            #expect(interleavedTags.hasAlert)
            #expect(interleavedTags.findings.map(\.rule) == [
                .tagPayload(decoded: "i"),
                .tagPayload(decoded: "g"),
                .tagPayload(decoded: "n"),
            ])

            let twoTags = HiddenUnicode.scan("Hi\u{E0068}\u{E0069}", context: HiddenUnicodeContext.none)
            #expect(!twoTags.hasAlert)
            #expect(twoTags.findings.count == 2)
            #expect(twoTags.findings.allSatisfy { $0.rule == .invisibleCharacter })
        }
    }

    @Suite(.serialized)
    nonisolated struct PerformanceTests {
        private static func seconds(_ duration: Duration) -> Double {
            Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        }

        /// Minimum over several runs; robust against scheduling spikes on shared CI runners.
        private static func bestElapsed(runs: Int, _ body: () -> Void) -> Duration {
            var best = Duration.seconds(3_600)
            for _ in 0..<runs {
                let start = ContinuousClock.now
                body()
                best = min(best, ContinuousClock.now - start)
            }
            return best
        }

        /// Ratio of time(4N)/time(N). Linear scanning gives about 4 (about 3.7 for the capped 9M case),
        /// quadratic about 14-16; 10 separates them while staying independent of runner speed.
        private static let maxLinearityRatio = 10.0

        private static func cjkInput(chunks: Int) -> String {
            String(repeating: String(repeating: "漢", count: 1_000) + "\u{200B}", count: chunks)
        }

        @Test
        @concurrent
        func cjkScanScalesLinearly() async {
            // 100k vs 400k units keeps the small side well above the 1 ms ratio floor.
            let small = Self.cjkInput(chunks: 100)
            let large = Self.cjkInput(chunks: 400)
            var smallCount = 0
            var largeCount = 0
            let smallTime = Self.bestElapsed(runs: 3) {
                smallCount = HiddenUnicode.scan(small, context: HiddenUnicodeContext.none).findings.count
            }
            let largeTime = Self.bestElapsed(runs: 2) {
                largeCount = HiddenUnicode.scan(large, context: HiddenUnicodeContext.none).findings.count
            }
            #expect(smallCount == 100)
            #expect(largeCount == 400)
            let ratio = Self.seconds(largeTime) / max(Self.seconds(smallTime), 0.001)
            #expect(ratio < Self.maxLinearityRatio, "4x input took \(ratio)x longer")
            #expect(largeTime < .seconds(30))
        }

        @Test
        func ascii1MStaysOnFastPath() {
            let input = String(repeating: "a", count: 1_000_000)
            var report = HiddenUnicodeReport.empty
            // The ASCII fast path is near-instant; falling through to the full scan costs seconds on CI.
            let elapsed = Self.bestElapsed(runs: 3) {
                report = HiddenUnicode.scan(input, context: HiddenUnicodeContext.none)
            }
            #expect(report == .empty)
            #expect(elapsed < .milliseconds(500))
        }

        @Test
        @concurrent
        func nineMegabyteCapScalesLinearly() async {
            let prefix = String(repeating: "a", count: 8_388_000)
            let middle = "\u{2067}" + String(repeating: "a", count: 111_999)
            let suffix = "\u{200B}" + String(repeating: "a", count: 499_999)
            let input = prefix + middle + suffix
            #expect(input.utf16.count == 9_000_000)

            // Same shape at 1/4 scale (2,250,000 units, entirely within the scan cap).
            let quarter = String(repeating: "a", count: 2_097_000)
                + "\u{2067}" + String(repeating: "a", count: 27_999)
                + "\u{200B}" + String(repeating: "a", count: 124_999)
            #expect(quarter.utf16.count == 2_250_000)

            var quarterReport = HiddenUnicodeReport.empty
            let quarterElapsed = Self.bestElapsed(runs: 2) {
                quarterReport = HiddenUnicode.scan(quarter, context: HiddenUnicodeContext.none)
            }
            #expect(!quarterReport.findings.isEmpty)

            var report = HiddenUnicodeReport.empty
            let scanElapsed = Self.bestElapsed(runs: 2) {
                report = HiddenUnicode.scan(input, context: HiddenUnicodeContext.none)
            }
            #expect(report.findings.count == 1)
            #expect(report.findings[0].rule == .unbalancedBidi)

            // The cap (8,388,608 units) bounds the large scan to about 3.7x the quarter scan when linear.
            let ratio = Self.seconds(scanElapsed) / max(Self.seconds(quarterElapsed), 0.001)
            #expect(ratio < Self.maxLinearityRatio, "4x input took \(ratio)x longer")
        }

        @MainActor
        @Test
        func largeItemCacheHitDoesNotRescan() {
            HiddenUnicodeCache.removeAll()
            defer { HiddenUnicodeCache.removeAll() }

            // Past the 262,144 units above which a report is kept in the cache for large items.
            let input = String(repeating: "a", count: 300_000) + "\u{200B}"
            let item = ClipboardItem.fixture(kind: .text, text: input)
            #if DEBUG
            let beforeFirst = HiddenUnicodeCache.scannedUTF16UnitsForTesting
            #endif
            let firstCached = HiddenUnicodeCache.report(for: item, context: HiddenUnicodeContext.none)
            #expect(firstCached.findings.count == 1)
            #if DEBUG
            #expect(HiddenUnicodeCache.scannedUTF16UnitsForTesting > beforeFirst)

            var secondCached = HiddenUnicodeReport.empty
            #expect(TestSupport.expectsCacheHit(
                prime: { _ = HiddenUnicodeCache.report(for: item, context: HiddenUnicodeContext.none) },
                probe: { secondCached = HiddenUnicodeCache.report(for: item, context: HiddenUnicodeContext.none) }
            ))
            #expect(secondCached == firstCached)
            #else
            let secondCached = HiddenUnicodeCache.report(for: item, context: HiddenUnicodeContext.none)
            #expect(secondCached == firstCached)
            #endif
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

        @Test
        func decodeBoundaryAndGuardCases() {
            // Empty and dash-only labels: no encoded part, basic code points pass through (current behavior).
            #expect(Punycode.decode(""[...]) == "")
            #expect(Punycode.decode("-"[...]) == "")
            #expect(Punycode.decode("abc-"[...]) == "abc")

            // Truncated variable-length integer: continuation digit with no following byte.
            #expect(Punycode.decode("9"[...]) == nil)
            #expect(Punycode.decode("abc-9"[...]) == nil)

            // Decoded scalar in the surrogate range (U+D800) is rejected.
            #expect(Punycode.decode("ib9b"[...]) == nil)

            // Decoded scalar just above U+10FFFF is rejected; U+10FFFF itself is accepted.
            #expect(Punycode.decode("en32g"[...]) == nil)
            #expect(Punycode.decode("dn32g"[...]) == "\u{10FFFF}")

            // Input length cap: 59 bytes accepted (59 x U+0080), 60 rejected.
            #expect(Punycode.decode(String(repeating: "a", count: 59)[...]) == String(repeating: "\u{80}", count: 59))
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

        @Test
        func cacheSignatureIsOrderIndependentAndStable() {
            let first = HiddenUnicodeContext(expectedScripts: [.latin, .cyrillic], languageCodes: ["ru", "en"])
            let second = HiddenUnicodeContext(expectedScripts: [.cyrillic, .latin], languageCodes: ["en", "ru"])
            #expect(first == second)
            #expect(first.cacheSignature == second.cacheSignature)
            #expect(first.cacheSignature != HiddenUnicodeContext.none.cacheSignature)
            #expect(HiddenUnicodeContext.none.cacheSignature == "|")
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
            #expect(HiddenUnicode.scan("https://user!@p\u{0430}ypal.com", context: HiddenUnicodeContext.none).findings.contains { $0.rule == .mixedScriptHost })
            #expect(HiddenUnicode.scan("https://user!@xn--pypal-4ve.com", context: HiddenUnicodeContext.none).findings.contains { $0.rule == .mixedScriptHost })
            #expect(HiddenUnicode.scan("https://user(1)@p\u{0430}ypal.com", context: HiddenUnicodeContext.none).findings.contains { $0.rule == .mixedScriptHost })
            #expect(HiddenUnicode.scan("https://user!@p%E2%80%8Bpal.com", context: HiddenUnicodeContext.none).findings.contains { $0.rule == .hiddenCharacterInHost })
            #expect(HiddenUnicode.scan("https://user[1]@%D1%80aypal.com", context: HiddenUnicodeContext.none).findings.contains { $0.rule == .mixedScriptHost })
            #expect(HiddenUnicode.scan("https://[a]@p%E2%80%8Bpal.com", context: HiddenUnicodeContext.none).findings.contains { $0.rule == .hiddenCharacterInHost })
            #expect(HiddenUnicode.scan("https://user^1@p\u{0430}ypal.com", context: HiddenUnicodeContext.none).findings.contains { $0.rule == .mixedScriptHost })
            #expect(normalizedLabelTexts(in: "(https://example.com)getUsеrName") == [["example", "com"]])
            #expect(HiddenUnicode.scan("(https://example.com)getUsеrName", context: HiddenUnicodeContext.none).findings.contains { $0.rule == .mixedScriptIdentifier })
        }

        @Test
        func schemeStartsAtFirstLetterAfterLeadingSchemeCharacters() {
            #expect(normalizedLabelTexts(in: "...https://p%D0%B0ypal.com") == [["pаypal", "com"]])
            for input in [
                "...https://p%D0%B0ypal.com",
                "-https://p%D0%B0ypal.com",
                "1+https://p%D0%B0ypal.com",
            ] {
                let report = HiddenUnicode.scan(input, context: HiddenUnicodeContext.none)
                #expect(report.hasAlert)
                #expect(report.findings.contains { $0.rule == .mixedScriptHost })
            }
        }

        @Test
        func asciiHostCandidatesNormalizeLikeTheGeneralPath() {
            #expect(normalizedLabelTexts(in: "see MyHost.Example.COM and self.value") == [["myhost", "example", "com"], ["self", "value"]])
            #expect(normalizedLabelTexts(in: "https://XN--80AK6AA92E.com") == [["аррӏе", "com"]])
            #expect(normalizedLabelTexts(in: "https://Example.COM.") == [["example", "com"]])
        }
    }

    @Suite
    struct HomoglyphHostTests {
        @Test
        func detectsMixedScriptLatinAndWholeScriptLookalikesAndHiddenHostChars() {
            let basic = HiddenUnicode.scan("https://pаypal.com", context: HiddenUnicodeContext.none)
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
                let report = HiddenUnicode.scan(input, context: HiddenUnicodeContext.none)
                #expect(report.hasAlert)
                #expect(report.findings.contains { $0.rule == .mixedScriptHost })
            }

            for encodedWhole in ["https://%78%6e--80ak6aa92e.com", "https://xn--80ak6aa92e\u{2024}com"] {
                let report = HiddenUnicode.scan(encodedWhole, context: HiddenUnicodeContext.none)
                #expect(report.hasAlert)
                #expect(report.findings.contains { $0.rule == .wholeScriptLookalikeHost })
                #expect(report.lookalikes.count == 1)
                #expect(report.lookalikes[0].isEncodedLabel)
            }

            for encodedHidden in ["https://xn--paypal-kf0c.com", "https://pay%E2%80%8Bpal.com"] {
                let report = HiddenUnicode.scan(encodedHidden, context: HiddenUnicodeContext.none)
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
                let report = HiddenUnicode.scan(latinLookalike, context: HiddenUnicodeContext.none)
                #expect(report.hasAlert)
                #expect(report.findings.contains { $0.rule == .latinLookalikeInHost })
            }

            let trContext = HiddenUnicodeContext.make(languageIdentifiers: ["tr"])
            #expect(HiddenUnicode.scan("https://kırmızı.com.tr", context: HiddenUnicodeContext.none).findings.isEmpty)
            #expect(HiddenUnicode.scan("https://kırmızı.com", context: trContext).findings.isEmpty)
            #expect(HiddenUnicode.scan("https://þing.is", context: HiddenUnicodeContext.none).findings.isEmpty)

            #expect(HiddenUnicode.scan("Роса.jpg", context: ruContext).findings.isEmpty)
            #expect(
                HiddenUnicode.scan("сосо.zip", context: ruContext).findings
                    .contains { $0.rule == .wholeScriptLookalikeHost }
            )

            let zwspHost = HiddenUnicode.scan("https://pay\u{200B}pal.com", context: HiddenUnicodeContext.none)
            #expect(zwspHost.findings.count == 1)
            #expect(zwspHost.findings[0].rule == .hiddenCharacterInHost)
            #expect(zwspHost.findings[0].label == "ZWSP")

            let vsHost = HiddenUnicode.scan("https://a\u{FE00}\u{FE01}\u{FE02}b.com", context: HiddenUnicodeContext.none)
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
                #expect(HiddenUnicode.scan(cleanInput, context: HiddenUnicodeContext.none) == .empty)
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
                let report = HiddenUnicode.scan(input, context: HiddenUnicodeContext.none)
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

            let withZWSP = HiddenUnicode.scan("is_\u{200B}аdmin = 1", context: HiddenUnicodeContext.none)
            #expect(withZWSP.findings.contains { $0.rule == .mixedScriptIdentifier })
            #expect(withZWSP.findings.contains { $0.rule == .invisibleCharacter && $0.label == "ZWSP" })

            let urlWithPath = HiddenUnicode.scan("https://pаypal.com/is_x", context: HiddenUnicodeContext.none)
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
                report: HiddenUnicode.scan(zwspText, context: HiddenUnicodeContext.none)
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
                report: HiddenUnicode.scan(rloText, context: HiddenUnicodeContext.none)
            )
            #expect(rloDisplay.text == "x[RLO]y")
            #expect(rloDisplay.tokens.count == 1)
            #expect(rloDisplay.tokens.first?.severity == .alert)

            let lookalikeURL = "https://pаypal.com"
            let lookalikeDisplay = HiddenUnicodeDisplay.make(
                text: lookalikeURL,
                report: HiddenUnicode.scan(lookalikeURL, context: HiddenUnicodeContext.none)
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
                report: HiddenUnicode.scan(punycodeLookalike, context: HiddenUnicodeContext.none)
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
                report: HiddenUnicode.scan(encodedHiddenHost, context: HiddenUnicodeContext.none)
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
                report: HiddenUnicode.scan(flagEmoji, context: HiddenUnicodeContext.none)
            )
            #expect(flagDisplay.text == flagEmoji)
            #expect(flagDisplay.tokens.isEmpty)
            #expect(flagDisplay.spans.isEmpty)

            let tagRun = "a\u{E0069}\u{E0067}\u{E006E}b"
            let tagDisplay = HiddenUnicodeDisplay.make(
                text: tagRun,
                report: HiddenUnicode.scan(tagRun, context: HiddenUnicodeContext.none)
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
                hiddenUnicode: HiddenUnicode.scan(leadingZWSP, context: HiddenUnicodeContext.none)
            )
            #expect(leadingPreview.text == "[ZWSP]hi")
            #expect(leadingPreview.tokenRanges == [
                HiddenUnicodeTokenRange(range: NSRange(location: 0, length: 6), severity: .visible)
            ])

            let lineSepText = "a\u{2028}b\u{200B}"
            let lineSepPreview = HistoryTextPreviewFormatter.preview(
                from: lineSepText,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(lineSepText, context: HiddenUnicodeContext.none)
            )
            #expect(lineSepPreview.text == "a ⏎ b[ZWSP]")
            #expect(lineSepPreview.tokenRanges == [
                HiddenUnicodeTokenRange(range: NSRange(location: 5, length: 6), severity: .visible)
            ])

            let nbspText = "\u{00A0}hi"
            let nbspWithReport = HistoryTextPreviewFormatter.preview(
                from: nbspText,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(nbspText, context: HiddenUnicodeContext.none)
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
                hiddenUnicode: HiddenUnicode.scan(tabText, context: HiddenUnicodeContext.none)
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
                hiddenUnicode: HiddenUnicode.scan(crlfText, context: HiddenUnicodeContext.none)
            )
            #expect(crlfPreview.text == "a ⏎ b[ZWSP]")
            #expect(crlfPreview.tokenRanges == [
                HiddenUnicodeTokenRange(range: NSRange(location: 5, length: 6), severity: .visible)
            ])

            let beyondLimitText = String(repeating: "a", count: 2_050) + "\u{200B}" + String(repeating: "b", count: 49)
            let beyondLimitPreview = HistoryTextPreviewFormatter.preview(
                from: beyondLimitText,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(beyondLimitText, context: HiddenUnicodeContext.none)
            )
            #expect(beyondLimitPreview.tokenRanges.isEmpty)

            let boundaryTokenText = String(repeating: "a", count: 1_998) + "\u{200B}bc"
            let boundaryTokenPreview = HistoryTextPreviewFormatter.preview(
                from: boundaryTokenText,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(boundaryTokenText, context: HiddenUnicodeContext.none)
            )
            #expect(boundaryTokenPreview.text.contains("[ZWSP]..."))

            let largeZWRun = "hello " + String(repeating: "\u{200B}", count: 7_000)
            let largeZWPreview = HistoryTextPreviewFormatter.preview(
                from: largeZWRun,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(largeZWRun, context: HiddenUnicodeContext.none)
            )
            #expect(largeZWPreview.text == "hello [ZW \u{00D7}7000]...")
            #expect(largeZWPreview.tokenRanges == [
                HiddenUnicodeTokenRange(range: NSRange(location: 6, length: 10), severity: .alert)
            ])

            let combiningAfterChip = "hello\u{200B}\u{0301}" + String(repeating: "a", count: 2_000)
            let combiningPreview = HistoryTextPreviewFormatter.preview(
                from: combiningAfterChip,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(combiningAfterChip, context: HiddenUnicodeContext.none)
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
            // Generous bound: still catches an unbounded per-scalar walk (seconds) without flaking on slow CI runners.
            #expect(elapsedMs < 1_000)

            let cutInput = "ab\u{200B}cd"
            let cutSource = HistoryTextPreviewFormatter.preview(
                from: cutInput,
                cachesResult: false,
                hiddenUnicode: HiddenUnicode.scan(cutInput, context: HiddenUnicodeContext.none)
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

        @Test
        func backgroundScannerMatchesInPlaceScanAndSkipsCancelledTasks() async {
            let text = "if (x\u{202E}) {} https://p\u{0430}ypal.com a\u{200B}b"
            let context = HiddenUnicodeContext.none
            let expected = HiddenUnicode.scan(text, context: context)
            #expect(expected.hasAlert)

            let result = await HiddenUnicodeBackgroundScanner.shared.scan(text, context: context)
            #expect(result?.text == text)
            #expect(result?.context == context)
            #expect(result?.report == expected)

            // Text bridged from an NSString gives the same UTF-16 ranges.
            let bridged = NSMutableString(string: text) as String
            let bridgedResult = await HiddenUnicodeBackgroundScanner.shared.scan(bridged, context: context)
            #expect(bridgedResult?.report == expected)

            let cancelledTask = Task { () -> HiddenUnicodeScanResult? in
                withUnsafeCurrentTask { $0?.cancel() }
                return await HiddenUnicodeBackgroundScanner.shared.scan(text, context: context)
            }
            #expect(await cancelledTask.value == nil)
        }

        #if DEBUG
        @Test
        func backgroundScannerSharesOneScanBetweenCallersOfTheSameText() async {
            let context = HiddenUnicodeContext.none
            // A long scan ahead in line keeps both callers below queued together.
            let blocker = String(repeating: "\u{0430}", count: 400_000) + UUID().uuidString
            let text = String(repeating: "\u{0431}", count: 100_000) + "\u{202E}" + UUID().uuidString
            let scanner = HiddenUnicodeBackgroundScanner.shared

            async let blocked = scanner.scan(blocker, context: context)
            async let first = scanner.scan(text, context: context)
            async let second = scanner.scan(text, context: context)
            let results = await (blocked, first, second)

            #expect(results.0 != nil)
            #expect(results.1?.report == results.2?.report)
            #expect(results.1?.report.hasAlert == true)
            let runs = HiddenUnicodeBackgroundScanner.runCountsForTesting.withLock { $0[text.hashValue] ?? 0 }
            #expect(runs == 1)
        }
        #endif

        @Test
        func backgroundScannerReleasesCancelledCallersAndRestartsDroppedJobs() async {
            let context = HiddenUnicodeContext.none
            let scanner = HiddenUnicodeBackgroundScanner.shared
            let blocker = String(repeating: "\u{0430}", count: 400_000) + UUID().uuidString
            let text = "a\u{202E}b" + UUID().uuidString

            async let blocked = scanner.scan(blocker, context: context)
            // A caller cancelled while its job waits behind the long scan returns nil
            // without waiting for its turn.
            let cancelled = Task { await scanner.scan(text, context: context) }
            cancelled.cancel()
            #expect(await cancelled.value == nil)

            // Its job was dropped, so a new caller of the same text gets a fresh scan.
            let fresh = await scanner.scan(text, context: context)
            #expect(fresh?.report.hasAlert == true)
            #expect(await blocked != nil)
        }

        @Test
        func backgroundScannerKeepsTextsThatAreOnlyCanonicallyEquivalentApart() async {
            let context = HiddenUnicodeContext.none
            let suffix = UUID().uuidString
            let composed = "\u{00E9}\u{200B}" + suffix
            let decomposed = "e\u{0301}\u{200B}" + suffix
            #expect(composed == decomposed)
            #expect(!composed.hasSameUTF8(as: decomposed))
            #expect("\u{212A}" == "K")
            #expect(!"\u{212A}".hasSameUTF8(as: "K"))

            let scanner = HiddenUnicodeBackgroundScanner.shared
            async let composedResult = scanner.scan(composed, context: context)
            async let decomposedResult = scanner.scan(decomposed, context: context)
            let results = await (composedResult, decomposedResult)
            #expect(results.0?.report.findings.first?.range.location == 1)
            #expect(results.1?.report.findings.first?.range.location == 2)
        }

        @MainActor
        @Test
        func cacheKeepsTextsThatAreOnlyCanonicallyEquivalentApart() {
            let context = HiddenUnicodeContext.none
            let cacheID = UUID().uuidString
            let composed = "\u{00E9}\u{200B}x"
            let decomposed = "e\u{0301}\u{200B}x"

            let composedReport = HiddenUnicodeCache.report(forText: composed, cacheID: cacheID, context: context)
            #expect(composedReport.findings.first?.range.location == 1)
            #expect(HiddenUnicodeCache.hasCachedReport(forText: composed, cacheID: cacheID, context: context))
            #expect(!HiddenUnicodeCache.hasCachedReport(forText: decomposed, cacheID: cacheID, context: context))
            let decomposedReport = HiddenUnicodeCache.report(forText: decomposed, cacheID: cacheID, context: context)
            #expect(decomposedReport.findings.first?.range.location == 2)

            // A precomputed result is used only for the exact text it was made from.
            let composedScan = HiddenUnicodeScanResult(text: composed, context: context, report: composedReport)
            let uncached = HiddenUnicodeCache.report(
                forText: decomposed,
                cacheID: UUID().uuidString,
                context: context,
                cachesResult: false,
                precomputed: composedScan
            )
            #expect(uncached.findings.first?.range.location == 2)
        }

        @Test
        func backgroundScannerCopiesOnlyTheTextItCanRead() {
            let short = "a\u{200B}b"
            #expect(HiddenUnicodeBackgroundScanner.scannedPrefix(of: short) == short)

            // The bound covers leading whitespace and a scanned span of
            // `maxScanUTF16Units` each, plus a margin for lookahead.
            let limit = HiddenUnicodeBackgroundScanner.scannedPrefixUTF16Limit
            #expect(limit == 2 * HiddenUnicode.maxScanUTF16Units + 1_048_576)
            let long = String(repeating: "a", count: limit - 1) + "\u{1F600}" + "b"
            let prefix = HiddenUnicodeBackgroundScanner.scannedPrefix(of: long)
            #expect(prefix.utf16.count == limit - 1)
            #expect(prefix.unicodeScalars.allSatisfy { $0 == "a" })
        }

        @MainActor
        @Test
        func tokenizedOnePassMatchesReverseReplacement() {
            TestSupport.ensureAppKitInitialized()
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineSpacing = 4
            let input = NSMutableAttributedString()
            input.append(NSAttributedString(
                string: "\u{200B}a\u{200B}\u{200B}b ",
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                    .foregroundColor: NSColor.labelColor
                ]
            ))
            input.append(NSAttributedString(
                string: "x\u{1B}y https://p\u{0430}ypal.com ",
                attributes: [
                    .font: NSFont.boldSystemFont(ofSize: 15),
                    .foregroundColor: NSColor.systemBlue,
                    .paragraphStyle: paragraphStyle
                ]
            ))
            input.append(NSAttributedString(string: "end\u{200B}", attributes: [.backgroundColor: NSColor.yellow]))

            let report = HiddenUnicode.scan(input.string, context: HiddenUnicodeContext.none)
            #expect(report.characterFindings.count >= 5)
            #expect(!report.lookalikes.isEmpty)

            let onePass = HiddenUnicodeAttributes.tokenized(input, report: report)
            let reference = Self.reverseReplacementTokenized(input, report: report)
            #expect(onePass.string == reference.string)
            #expect(onePass.length == reference.length)
            for index in 0..<min(onePass.length, reference.length) {
                #expect(
                    Self.normalized(onePass.attributes(at: index, effectiveRange: nil))
                        == Self.normalized(reference.attributes(at: index, effectiveRange: nil)),
                    "attributes differ at \(index)"
                )
            }
            #expect(HiddenUnicodeAttributes.originalString(of: onePass) == input.string)
        }

        // Reference implementation for the equivalence check: replaces each finding
        // in place, last first. Tooltips are left out, as their builder is private
        // and `normalized` ignores them.
        @MainActor
        private static func reverseReplacementTokenized(
            _ attributedText: NSAttributedString,
            report: HiddenUnicodeReport
        ) -> NSAttributedString {
            let display = HiddenUnicodeDisplay.make(text: attributedText.string, report: report)
            guard !display.tokens.isEmpty || !display.spans.isEmpty else {
                return attributedText
            }

            let result = NSMutableAttributedString(attributedString: attributedText)
            let charFindings = report.characterFindings.sorted { $0.range.location < $1.range.location }

            result.beginEditing()
            for (finding, token) in zip(charFindings, display.tokens).reversed() {
                let location = max(0, min(finding.range.location, result.length))
                let end = max(location, min(NSMaxRange(finding.range), result.length))
                let origRange = NSRange(location: location, length: end - location)

                var attrs: [NSAttributedString.Key: Any] = if location < result.length {
                    result.attributes(at: location, effectiveRange: nil)
                } else if result.length > 0 {
                    result.attributes(at: result.length - 1, effectiveRange: nil)
                } else {
                    [:]
                }

                let savedFont = attrs[.font] as? NSFont
                let savedForeground = attrs[.foregroundColor] as? NSColor
                let savedBackground = attrs[.backgroundColor] as? NSColor
                let baseFont = savedFont ?? NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)

                for (key, value) in HiddenUnicodeTokenStyle.tokenAttributes(
                    baseFont: baseFont,
                    severity: token.severity,
                    in: nil
                ) {
                    attrs[key] = value
                }
                attrs[.hiddenUnicodeOriginal] = HiddenUnicodeOriginal(
                    scalars: token.original,
                    severity: token.severity,
                    font: savedFont,
                    foregroundColor: savedForeground,
                    backgroundColor: savedBackground
                )

                let replacement = "[\(finding.label)]"
                result.replaceCharacters(in: origRange, with: NSAttributedString(string: replacement, attributes: attrs))
            }

            let lookalikeAttrs = HiddenUnicodeTokenStyle.lookalikeAttributes(in: nil)
            for span in display.spans {
                guard span.range.location >= 0, NSMaxRange(span.range) <= result.length else {
                    continue
                }
                var subRuns: [(NSRange, [NSAttributedString.Key: Any])] = []
                result.enumerateAttributes(in: span.range, options: []) { attrs, subRange, _ in
                    subRuns.append((subRange, attrs))
                }
                for (subRange, attrs) in subRuns {
                    if attrs[.hiddenUnicodeLookalike] == nil {
                        let saved = HiddenUnicodeSpanOriginal(
                            foregroundColor: attrs[.foregroundColor] as? NSColor,
                            underlineStyle: attrs[.underlineStyle]
                        )
                        result.addAttribute(.hiddenUnicodeLookalike, value: saved, range: subRange)
                    }
                    result.addAttributes(lookalikeAttrs, range: subRange)
                }
            }
            result.endEditing()
            return result
        }

        // The marker objects are compared by their fields, since each tokenizing
        // pass makes new instances; tooltips are left out.
        @MainActor
        private static func normalized(_ attributes: [NSAttributedString.Key: Any]) -> NSDictionary {
            var result: [String: Any] = [:]
            for (key, value) in attributes where key != .toolTip {
                switch value {
                case let original as HiddenUnicodeOriginal:
                    result[key.rawValue] = [
                        original.scalars,
                        "\(original.severity)",
                        original.font ?? NSNull(),
                        original.foregroundColor ?? NSNull(),
                        original.backgroundColor ?? NSNull()
                    ] as NSArray
                case let span as HiddenUnicodeSpanOriginal:
                    result[key.rawValue] = [
                        span.foregroundColor ?? NSNull(),
                        span.underlineStyle ?? NSNull()
                    ] as NSArray
                default:
                    result[key.rawValue] = value
                }
            }
            return result as NSDictionary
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

        // Calls the locale-change handler directly: posting the real notification would also
        // reach coordinators started by tests running in parallel and race on the global context.
        @MainActor
        @Test
        func localeChangeRefreshesContextOnlyForManagingCoordinator() throws {
            let originalContext = HiddenUnicodeCache.context
            defer {
                HiddenUnicodeCache.context = originalContext
                HiddenUnicodeCache.removeAll()
            }
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            // Guaranteed to differ from any real machine locale.
            let sentinel = HiddenUnicodeContext(expectedScripts: [.cyrillic, .greek], languageCodes: ["zz-test"])

            // Not managing: the global context and the revision stay as they are.
            HiddenUnicodeCache.context = sentinel
            let revisionBefore = harness.model.localizationRevision
            harness.coordinator.handleLocaleChange()
            #expect(HiddenUnicodeCache.context == sentinel)
            #expect(harness.model.localizationRevision == revisionBefore)

            // Managing: the context is rebuilt for the current locale and the revision changes.
            harness.coordinator.managesProcessUnicodeContext = true
            harness.coordinator.handleLocaleChange()
            #expect(HiddenUnicodeCache.context != sentinel)
            #expect(harness.model.localizationRevision != revisionBefore)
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

            // Both texts are past the 262,144 units above which a report is kept in the cache for large items.
            let largeText = String(repeating: "a", count: 250_000) + "\u{200B}" + String(repeating: "b", count: 49_999)
            let largeItem = ClipboardItem.fixture(kind: .text, text: largeText)
            #expect(TestSupport.expectsCacheHit(
                prime: { row.configureForTest(item: largeItem) },
                probe: { row.configureForTest(item: largeItem) }
            ))

            let vsItem = ClipboardItem.fixture(
                kind: .text,
                text: "a" + String(repeating: "\u{E0100}", count: 150_000)
            )
            #expect(TestSupport.expectsCacheHit(
                prime: { row.configureForTest(item: vsItem) },
                probe: { row.configureForTest(item: vsItem) }
            ))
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
        @concurrent
        func leadingWhitespacePaddingDoesNotBypassHomoglyphOrLinkURLCap() async {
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
        @concurrent
        func schemeFormHostsBeyondHomoglyphWindowAreScannedUpToCap() async {
            let enContext = HiddenUnicodeContext.make(languageIdentifiers: ["en"])
            let filler = String(repeating: "a", count: 250_000)

            let beyondWindow = filler + " https://p\u{0430}ypal.com"
            let report = HiddenUnicode.scan(beyondWindow, context: enContext)
            #expect(report.hasAlert)
            #expect(report.findings.contains { $0.rule == .mixedScriptHost })
            #expect(report.lookalikes.count == 1)

            let beyondCap = String(repeating: "a", count: HiddenUnicode.maxScanUTF16Units) + " https://p\u{0430}ypal.com"
            #expect(!HiddenUnicode.scan(beyondCap, context: enContext).hasAlert)

            // Plain-ASCII decoys cannot use up the out-of-window authority cap.
            let plainDecoys = filler
                + String(repeating: " a://example.com", count: HiddenUnicodeHosts.maxOutOfWindowAuthorities + 88)
                + " https://p\u{0430}ypal.com"
            #expect(HiddenUnicode.scan(plainDecoys, context: enContext).hasAlert)

            // A Punycode userinfo piece after ':' is still checked beyond the window.
            let punycodeUserinfo = filler + " https://u:xn--80ak6aa92e.com@example.com"
            let inWindowUserinfo = HiddenUnicode.scan(" https://u:xn--80ak6aa92e.com@example.com", context: enContext)
            #expect(HiddenUnicode.scan(punycodeUserinfo, context: enContext).hasAlert == inWindowUserinfo.hasAlert)
            #expect(inWindowUserinfo.hasAlert)

            // Hosts that cannot raise a finding are dropped and cannot end the pass:
            // `%`-escaped ASCII, benign Punycode and single-script IDNs, in any number.
            let benignDecoys: [(decoy: String, count: Int)] = [
                (" https://%61.de", 600),
                (" https://ex%61mple.com", 600),
                (" https://xn--mnchen-3ya.de", 600),
                (" https://m\u{00FC}nchen.de", 600),
                (" https://m\u{00FC}nchen.de", 16_400),
            ]
            for (decoy, count) in benignDecoys {
                #expect(!HiddenUnicode.scan(decoy, context: enContext).hasAlert, "\(decoy)")
                let decoyed = filler + String(repeating: decoy, count: count) + " https://p\u{0430}ypal.com"
                #expect(HiddenUnicode.scan(decoyed, context: enContext).hasAlert, "\(decoy) x \(count)")
            }

            // Hidden characters in a host past the window still become host findings.
            for host in ["pay\u{034F}pal.com", "a\u{FE00}b.com"] {
                let padded = filler + " https://" + host
                let paddedReport = HiddenUnicode.scan(padded, context: enContext)
                #expect(paddedReport.hasAlert, "\(host)")
                #expect(paddedReport.findings.contains { $0.rule == .hiddenCharacterInHost }, "\(host)")
            }

            // A fullwidth `xn--` label is judged after NFKC folding, as the host rules do.
            let fullwidthPunycode = " https://\u{FF58}\u{FF4E}--80ak6aa92e.com"
            #expect(HiddenUnicode.scan(fullwidthPunycode, context: enContext).hasAlert)
            #expect(HiddenUnicode.scan(filler + fullwidthPunycode, context: enContext).hasAlert)

            // Hosts that can raise a finding count toward the cap even when they raise
            // none, such as a lookalike thorn under the Icelandic TLD that exempts it.
            let exemptLookalikeDecoys = filler
                + String(repeating: " https://\u{00FE}ing.is", count: HiddenUnicodeHosts.maxOutOfWindowAuthorities + 88)
                + " https://p\u{0430}ypal.com"
            #expect(!HiddenUnicode.scan(" https://\u{00FE}ing.is", context: enContext).hasAlert)
            #expect(!HiddenUnicode.scan(exemptLookalikeDecoys, context: enContext).hasAlert)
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

        @MainActor
        @Test
        func precomputedScanIsUsedAndCachedOnlyForMatchingText() {
            HiddenUnicodeCache.removeAll()
            defer { HiddenUnicodeCache.removeAll() }

            let text = "a\u{202E}b"
            let item = ClipboardItem.fixture(kind: .text, text: text)

            // A deliberately wrong report proves the precomputed result is used
            // as is, and then served from the cache.
            let fake = HiddenUnicodeScanResult(text: text, context: HiddenUnicodeContext.none, report: .empty)
            #expect(HiddenUnicodeCache.report(for: item, context: HiddenUnicodeContext.none, precomputed: fake) == .empty)
            #expect(HiddenUnicodeCache.hasCachedReport(forText: text, cacheID: item.id.uuidString, context: HiddenUnicodeContext.none))
            #expect(HiddenUnicodeCache.report(for: item, context: HiddenUnicodeContext.none) == .empty)

            // A result for other text is ignored and the item is scanned.
            HiddenUnicodeCache.removeAll()
            #expect(!HiddenUnicodeCache.hasCachedReport(forText: text, cacheID: item.id.uuidString, context: HiddenUnicodeContext.none))
            let mismatched = HiddenUnicodeScanResult(text: "other", context: HiddenUnicodeContext.none, report: .empty)
            #expect(HiddenUnicodeCache.report(for: item, context: HiddenUnicodeContext.none, precomputed: mismatched).hasAlert)

            // A sensitive item never keeps its report, precomputed or not.
            let sensitiveItem = ClipboardItem.fixture(kind: .text, text: text, sensitivity: .sensitive)
            let sensitiveScan = HiddenUnicodeScanResult(
                text: text,
                context: HiddenUnicodeContext.none,
                report: HiddenUnicode.scan(text, context: HiddenUnicodeContext.none)
            )
            #expect(HiddenUnicodeCache.report(for: sensitiveItem, context: HiddenUnicodeContext.none, precomputed: sensitiveScan).hasAlert)
            #expect(!HiddenUnicodeCache.hasCachedReport(
                forText: text,
                cacheID: sensitiveItem.id.uuidString,
                context: HiddenUnicodeContext.none
            ))
        }

        @Test
        func makeTextPreviewPreservesLeadingVerticalTab() {
            let preview = ClipboardItem.makeTextPreview(from: "\u{000B}hello")
            #expect(preview == "\u{000B}hello")
        }

        @Test
        func leadingNonASCIIWhitespaceAlignsWithScanWindowBudget() {
            let padded = String(repeating: "\u{00A0}", count: HiddenUnicode.maxScanUTF16Units) + "https://ex\u{200B}ample.com"
            let report = HiddenUnicode.scan(padded, context: HiddenUnicodeContext.none)
            #expect(report.hasAlert)
            #expect(report.findings.contains { $0.rule == .hiddenCharacterInHost })
        }
    }
}
