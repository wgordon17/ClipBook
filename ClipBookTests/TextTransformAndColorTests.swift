@testable import ClipBook
import Foundation
import Testing

@Suite
enum TextTransformAndColorTests {
    @Suite
    struct TextTransformTests {
        /// One transform applied to one input, and the text it must produce.
        struct Row: Sendable, CustomTestStringConvertible {
            let transform: ClipboardTextTransform
            let input: String
            let expected: String

            init(_ transform: ClipboardTextTransform, _ input: String, _ expected: String) {
                self.transform = transform
                self.input = input
                self.expected = expected
            }

            var testDescription: String { "\(transform) \(input.debugDescription)" }
        }

        private static let trimmingRows = [
            Row(.trimTrailingNewlines, "\n\n  hello world\n\n", "  hello world"),
            Row(.trimTrailingSpaces, "   hello world   \t ", "hello world"),
            Row(.trimLeadingWhitespaces, "   first\n\t\tsecond", "first\nsecond"),
            Row(.trimTrailingSpacesAllLines, "first   \n  second \t ", "first\n  second"),
            Row(.trimSurroundingWhitespaces, " \n  hello \t\n ", "hello"),
        ]

        private static let htmlDecodeRows = [
            Row(.htmlDecode, "&amp;#65;", "&#65;"),
            Row(.htmlDecode, "&amp;#x41;", "&#x41;"),
            Row(.htmlDecode, "&amp;lt;script&amp;gt;", "&lt;script&gt;"),
            Row(.htmlDecode, "&#65;&#x42;&#x63;", "ABc"),
            Row(
                .htmlDecode,
                "Hello&nbsp;World &mdash; 2026 &ndash; &copy; &reg; &trade; &hellip;",
                "Hello\u{00A0}World \u{2014} 2026 \u{2013} \u{00A9} \u{00AE} \u{2122} \u{2026}"
            ),
            Row(
                .htmlDecode,
                "&lsquo;single&rsquo; &amp; &ldquo;double&rdquo; &bull; &quot;q&quot; &apos;a&apos; &#39;s&#39;",
                "\u{2018}single\u{2019} & \u{201C}double\u{201D} \u{2022} \"q\" 'a' 's'"
            ),
            Row(.htmlDecode, "&#38;lt;", "&lt;"),
            Row(.htmlDecode, "&#x26;gt;", "&gt;"),
            Row(.htmlDecode, "&amp;#60;", "&#60;"),
            Row(.htmlDecode, "&amp;amp;", "&amp;"),
            Row(.htmlDecode, "&#38;#65;", "&#65;"),
            Row(.htmlDecode, "&unknown; &#xZZ; &#55296;", "&unknown; &#xZZ; &#55296;"),
        ]

        private static let identifierRows: [Row] = [
            ("HTMLParser", [
                (ClipboardTextTransform.camelCase, "htmlParser"),
                (.pascalCase, "HtmlParser"),
                (.snakeCase, "html_parser"),
                (.kebabCase, "html-parser"),
                (.screamingSnakeCase, "HTML_PARSER"),
                (.dotCase, "html.parser"),
            ]),
            ("XMLHttpRequest", [
                (ClipboardTextTransform.camelCase, "xmlHttpRequest"),
                (.pascalCase, "XmlHttpRequest"),
                (.snakeCase, "xml_http_request"),
                (.kebabCase, "xml-http-request"),
                (.screamingSnakeCase, "XML_HTTP_REQUEST"),
                (.dotCase, "xml.http.request"),
            ]),
        ].flatMap { input, outputs in outputs.map { Row($0.0, input, $0.1) } }

        private static let otherRows = [
            Row(.extractNumbers, "Date: 2026-10-30", "2026\n10\n30"),
            Row(.extractNumbers, "Encoding UTF-8 and ISO-8859-1", "8\n8859\n1"),
            Row(.extractNumbers, "Release v1.2.3", "1.2\n3"),
            Row(.extractNumbers, "Delta -42.5 and +.75 and -0.5", "-42.5\n.75\n-0.5"),
            Row(
                .stripMarkdown,
                "Call `my_function_name` in ~/Library/Preferences with 2 * 3 = 6",
                "Call my_function_name in ~/Library/Preferences with 2 * 3 = 6"
            ),
            Row(
                .stripMarkdown,
                "# Heading\n**Bold** and *italic* and _underlined_ and ~~struck~~ [Link](https://example.com)",
                "Heading\nBold and italic and underlined and struck Link"
            ),
            Row(.normalizeWhitespace, "hello   world\n\tnext", "hello world next"),
            Row(.addBullets, "apples, bananas, cherries", "- apples\n- bananas\n- cherries"),
            Row(.hexDecode, "48656c6c6f", "Hello"),
            Row(.base64Decode, Data("ClipBook".utf8).base64EncodedString(), "ClipBook"),
        ]

        private static let markdownRows = [
            // escapeMarkdown
            Row(.escapeMarkdown, "plain text 123", "plain text 123"),
            Row(
                .escapeMarkdown,
                ##"\_*{}[]<>()#+-.!|~`"##,
                ##"\\\_\*\{\}\[\]\<\>\(\)\#\+\-\.\!\|\~\`"##
            ),
            // unescapeMarkdown
            Row(.unescapeMarkdown, #"\\*"#, #"\*"#),
            Row(.unescapeMarkdown, #"trailing\"#, #"trailing\"#),
            Row(.unescapeMarkdown, #"keep \a literal"#, #"keep \a literal"#),
            // csvToMarkdownTable
            Row(
                .csvToMarkdownTable,
                "Name,Age\nAlice,30\nBob,25",
                "| Name | Age |\n| --- | --- |\n| Alice | 30 |\n| Bob | 25 |"
            ),
            Row(
                .csvToMarkdownTable,
                "Name,Bio\n\"Smith, Alice\",\"Said \"\"hi\"\"\"",
                "| Name | Bio |\n| --- | --- |\n| Smith, Alice | Said \"hi\" |"
            ),
            Row(
                .csvToMarkdownTable,
                "Expr,Result\na|b,c|d",
                "| Expr | Result |\n| --- | --- |\n| a\\|b | c\\|d |"
            ),
            Row(
                .csvToMarkdownTable,
                "Col1\tCol2\nval1\tval2",
                "| Col1 | Col2 |\n| --- | --- |\n| val1 | val2 |"
            ),
            Row(
                .csvToMarkdownTable,
                "A,B,C\n1\n2,3",
                "| A | B | C |\n| --- | --- | --- |\n| 1 |  |  |\n| 2 | 3 |  |"
            ),
            Row(
                .csvToMarkdownTable,
                "Only,Header",
                "| Only | Header |\n| --- | --- |"
            ),
            Row(
                .csvToMarkdownTable,
                "A,B\n1,2\n\n   \n",
                "| A | B |\n| --- | --- |\n| 1 | 2 |"
            ),
            Row(.csvToMarkdownTable, "", ""),
            Row(.csvToMarkdownTable, "   \n  ", ""),
            Row(
                .csvToMarkdownTable,
                "A,B\n1,\"unclosed,field",
                "| A | B |\n| --- | --- |\n| 1 | unclosed,field |"
            ),
            // wrapInCodeBlock
            Row(.wrapInCodeBlock, "let x = 1", "```\nlet x = 1\n```"),
            Row(.wrapInCodeBlock, "line1\r\nline2\rline3", "```\nline1\nline2\nline3\n```"),
            Row(.wrapInCodeBlock, "before\n```\ninside\n```\nafter", "````\nbefore\n```\ninside\n```\nafter\n````"),
            Row(.wrapInCodeBlock, "````\ncode\n````", "`````\n````\ncode\n````\n`````"),
            Row(.wrapInCodeBlock, "", "```\n\n```"),
            // wrapInInlineCode
            Row(.wrapInInlineCode, "hello", "`hello`"),
            Row(.wrapInInlineCode, "a\r\nb\rc\nd", "`a b c d`"),
            Row(.wrapInInlineCode, "a`b", "``a`b``"),
            Row(.wrapInInlineCode, "a``b", "`a``b`"),
            Row(.wrapInInlineCode, "`leading", "`` `leading ``"),
            Row(.wrapInInlineCode, "trailing`", "`` trailing` ``"),
            Row(.wrapInInlineCode, " padded", "`  padded `"),
            Row(.wrapInInlineCode, "padded ", "` padded  `"),
            Row(.wrapInInlineCode, "", "``"),
            // markdownBlockquote
            Row(.markdownBlockquote, "first\n\nsecond", "> first\n>\n> second"),
            Row(.markdownBlockquote, "first\r\n\r\nsecond", "> first\n>\n> second"),
            // markdownTaskList
            Row(
                .markdownTaskList,
                "plain\n- dash\n* star\n+ plus\n• bullet\n12. numbered",
                "- [ ] plain\n- [ ] dash\n- [ ] star\n- [ ] plus\n- [ ] bullet\n- [ ] numbered"
            ),
            Row(
                .markdownTaskList,
                "  indented\n\t\ttabbed",
                "  - [ ] indented\n\t\t- [ ] tabbed"
            ),
            Row(
                .markdownTaskList,
                "- [ ] open\n- [x] done\n- [X] upper\n  - [x] nested",
                "- [ ] open\n- [x] done\n- [X] upper\n  - [x] nested"
            ),
            Row(
                .markdownTaskList,
                "first\n\n   \nsecond",
                "- [ ] first\n\n   \n- [ ] second"
            ),
        ]

        @Test(arguments: trimmingRows + htmlDecodeRows + identifierRows + otherRows + markdownRows)
        func transformRewritesTextAsExpected(row: Row) {
            #expect(row.transform.apply(to: row.input) == row.expected)
        }

        @Test
        func everyTransformHasAUniqueTitleAndDescription() {
            let allCases = ClipboardTextTransform.allCases
            #expect(!allCases.isEmpty)
            #expect(ClipboardTextTransform.sortedCases.count == allCases.count)
            #expect(Set(ClipboardTextTransform.sortedCases) == Set(allCases))

            let titles = allCases.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) }
            let descriptions = allCases.map { $0.description.trimmingCharacters(in: .whitespacesAndNewlines) }
            #expect(!titles.contains { $0.isEmpty })
            #expect(!descriptions.contains { $0.isEmpty })
            #expect(Set(titles).count == allCases.count, "transform titles must be unique")
            #expect(Set(descriptions).count == allCases.count, "transform descriptions must be unique")
        }

        /// Random transforms and the extractors, which return nothing when the sample has no match, are covered elsewhere.
        @Test(arguments: ClipboardTextTransform.allCases.filter {
            ![.generateUUID, .shuffleLines, .extractEmails, .extractURLs].contains($0)
        })
        func deterministicTransformsAreRepeatableAndHandleEmptyText(transform: ClipboardTextTransform) {
            let sample = "Hello, World!\nSecond line 123"
            let output = transform.apply(to: sample)
            #expect(output == transform.apply(to: sample), "\(transform) must be deterministic")
            #expect(!output.isEmpty, "\(transform) should produce output for non-empty text")
            _ = transform.apply(to: "")
        }

        @Test
        func generateUUIDProducesAFreshUUIDEachTime() {
            let first = ClipboardTextTransform.generateUUID.apply(to: "ignored")
            let second = ClipboardTextTransform.generateUUID.apply(to: "ignored")
            #expect(UUID(uuidString: first) != nil)
            #expect(UUID(uuidString: second) != nil)
            #expect(first != second)
        }

        @Test
        func shuffleLinesKeepsEveryLine() {
            let shuffled = ClipboardTextTransform.shuffleLines.apply(to: "alpha\nbeta\ngamma")
            #expect(shuffled.components(separatedBy: "\n").sorted() == ["alpha", "beta", "gamma"])
        }

        @Test
        func markdownTransformsAreIncludedInAllCases() {
            let expected: Set<ClipboardTextTransform> = [
                .escapeMarkdown,
                .unescapeMarkdown,
                .csvToMarkdownTable,
                .wrapInCodeBlock,
                .wrapInInlineCode,
                .markdownBlockquote,
                .markdownTaskList,
            ]
            #expect(expected.isSubset(of: ClipboardTextTransform.allCases))
        }

        @Test(arguments: [
            #"\_*{}[]<>()#+-.!|~`"#,
            "Hello *world* [link](https://example.com) & `code`!",
            "plain text without punctuation",
        ])
        func escapeAndUnescapeMarkdownRoundTrip(sample: String) {
            let escaped = ClipboardTextTransform.escapeMarkdown.apply(to: sample)
            let roundTripped = ClipboardTextTransform.unescapeMarkdown.apply(to: escaped)
            #expect(roundTripped == sample)
        }

        @Test
        func csvToMarkdownTableHandlesPathologicalQuotesInLinearTime() {
            let manyQuotes = String(repeating: "\"", count: 10_000)
            let input = "H1,H2\n\(manyQuotes),ok"
            let clock = ContinuousClock()
            var result = ""
            let elapsed = clock.measure {
                result = ClipboardTextTransform.csvToMarkdownTable.apply(to: input)
            }
            #expect(!result.isEmpty)
            #expect(elapsed < .seconds(2))
        }

        @Test
        func csvToMarkdownTableCapsPaddedCellsAbove500k() {
            // 1,001 rows with a max of 600 columns -> 600,600 > 500,000, so columns are capped to 500_000 / 1001 = 499.
            let wideHeader = (0..<600).map { "c\($0)" }.joined(separator: ",")
            let narrowRows = Array(repeating: "x", count: 1_000).joined(separator: "\n")
            let input = "\(wideHeader)\n\(narrowRows)"
            let output = ClipboardTextTransform.csvToMarkdownTable.apply(to: input)
            let outputLines = output.components(separatedBy: "\n")
            // 1 header + 1 separator + 1,000 data rows = 1,002 lines.
            #expect(outputLines.count == 1_002)
            let separatorCells = outputLines[1].components(separatedBy: " | ")
            #expect(separatorCells.count == 499)
        }
    }

    @Suite
    struct ColorTextTests {
        /// A color text and the components it must parse to.
        struct Row: Sendable, CustomTestStringConvertible {
            let input: String
            let red: Double
            let green: Double
            let blue: Double
            var alpha = 1.0
            var tolerance = 0.01
            var allowsBareHex = false

            var testDescription: String { input.debugDescription }
        }

        private static let half = 128.0 / 255.0

        private static let parsedRows = [
            Row(input: "#ff8000", red: 1, green: half, blue: 0),
            Row(input: "#ff000080", red: 1, green: 0, blue: 0, alpha: half),
            Row(input: "ff8000", red: 1, green: half, blue: 0, allowsBareHex: true),
            Row(input: "rgb(255, 0, 128)", red: 1, green: 0, blue: half),
            Row(input: "rgba(100%, 50%, 0%, 25%)", red: 1, green: 0.5, blue: 0, alpha: 0.25),
            Row(input: "rgb(255 128 0 / 0.5)", red: 1, green: half, blue: 0, alpha: 0.5),
            Row(input: "rgb(\n  255,\n  0,\n  128\n)", red: 1, green: 0, blue: half),
            Row(input: "hsl(0, 200%, 150%)", red: 1, green: 1, blue: 1),
            Row(input: "hsl(0, 200%, -50%)", red: 0, green: 0, blue: 0),
            Row(input: "hsl(0, 200%, 50%)", red: 1, green: 0, blue: 0),
            Row(input: "hsla(\n  120deg,\n  100%,\n  50%,\n  0.75\n)", red: 0, green: 1, blue: 0, alpha: 0.75),
            Row(input: "hsl(200grad 100% 50%)", red: 0, green: 1, blue: 1),
            Row(input: "hsl(0.5turn 100% 50%)", red: 0, green: 1, blue: 1),
            Row(input: "hsl(\(Double.pi)rad 100% 50%)", red: 0, green: 1, blue: 1),
            Row(input: "hsl(-120deg 100% 50%)", red: 0, green: 0, blue: 1),
            Row(input: "hwb(0 0% 0%)", red: 1, green: 0, blue: 0),
            Row(input: "hwb(0 50% 50%)", red: 0.5, green: 0.5, blue: 0.5),
            Row(input: "lab(100% 0 0)", red: 1, green: 1, blue: 1, tolerance: 0.02),
            Row(input: "lch(0% 0 none)", red: 0, green: 0, blue: 0, tolerance: 0.02),
            Row(input: "oklab(1 0 0)", red: 1, green: 1, blue: 1, tolerance: 0.02),
            Row(input: "oklch(0 0 0deg / 50%)", red: 0, green: 0, blue: 0, alpha: 0.5, tolerance: 0.02),
        ]

        @Test(arguments: parsedRows)
        func parsesColorText(row: Row) throws {
            let color = try #require(ColorText(row.input, allowsBareHex: row.allowsBareHex))
            #expect(abs(color.red - row.red) <= row.tolerance)
            #expect(abs(color.green - row.green) <= row.tolerance)
            #expect(abs(color.blue - row.blue) <= row.tolerance)
            #expect(abs(color.alpha - row.alpha) <= row.tolerance)
        }

        @Test(arguments: [
            (input: "ff8000", allowsBareHex: false),
            (input: "#fff", allowsBareHex: true),
            (input: "#gggggg", allowsBareHex: true),
            (input: "oklch(0.7, 0.2, 120deg)", allowsBareHex: false),
            (input: "rgb(255, 0, none)", allowsBareHex: false),
            (input: "unknown(1, 2, 3)", allowsBareHex: false),
        ])
        func rejectsTextThatIsNotAColor(input: String, allowsBareHex: Bool) {
            #expect(ColorText(input, allowsBareHex: allowsBareHex) == nil)
        }

        @Test
        func outOfGamutColorsAreClampedIntoRange() throws {
            let wide = try #require(ColorText("oklch(0.7 0.35 145deg)", allowsBareHex: false))
            #expect((0.0...1.0).contains(wide.red))
            #expect((0.0...1.0).contains(wide.green))
            #expect((0.0...1.0).contains(wide.blue))
        }
    }
}
