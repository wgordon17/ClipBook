@testable import ClipBook
import Testing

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
}
