import AppKit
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

        // MARK: - Component 2: HTML / RTF / Markdown Engine

        @Test
        func htmlRtfMarkdownTransformsAreIncludedInAllCases() {
            let expected: Set<ClipboardTextTransform> = [
                .convertToMarkdown,
                .markdownToHTML,
                .markdownToRichText,
            ]
            #expect(expected.isSubset(of: ClipboardTextTransform.allCases))
        }

        @Test(arguments: [
            ("<p>hi</p>", true),
            ("<!DOCTYPE html>", true),
            ("<div>", true),
            ("<!-- comment -->", true),
            ("<br/>", true),
            ("<a href=\"https://example.com\">link</a>", true),
            ("• Use Array<Int> and <token>", false),
            ("a < b && c > d", false),
            ("<!-- unclosed", false),
            ("plain text without tags", false),
        ])
        func looksLikeHTMLDetectsHTMLAndRejectsGenerics(input: String, expected: Bool) {
            #expect(ClipboardTextTransform.looksLikeHTML(input) == expected)
        }

        @Test(arguments: [
            ("<h1>H1</h1>", "# H1"),
            ("<h2>H2</h2>", "## H2"),
            ("<h3>H3</h3>", "### H3"),
            ("<h4>H4</h4>", "#### H4"),
            ("<h5>H5</h5>", "##### H5"),
            ("<h6>H6</h6>", "###### H6"),
            ("<strong>bold</strong> and <b>b</b>", "**bold** and **b**"),
            ("<em>italic</em> and <i>i</i>", "*italic* and *i*"),
            ("<del>del</del> <s>s</s> <strike>strike</strike>", "~~del~~ ~~s~~ ~~strike~~"),
            ("Use <code>Array&lt;Int&gt;</code> and <code>&lt;div&gt;</code>", "Use `Array<Int>` and `<div>`"),
            ("<pre><code>let x: Array&lt;Int&gt; = []\n&lt;div&gt;ok&lt;/div&gt;</code></pre>", "```\nlet x: Array<Int> = []\n<div>ok</div>\n```"),
            ("<h1>Array&lt;Int&gt;</h1>", "# Array<Int>"),
            ("<h1>A &amp;lt; B</h1>", "# A &lt; B"),
            ("<a href=\"https://example.com/my path(1)\">click</a>", "[click](https://example.com/my%20path%281%29)"),
            ("<img src=\"https://example.com/a(1) b.png\" alt=\"pic\">", "![pic](https://example.com/a%281%29%20b.png)"),
            ("<ul><li>one</li><li>two</li></ul>", "- one\n- two"),
            ("<ol><li>first</li><li>second</li></ol>", "1. first\n2. second"),
            ("<ul><li><input type=\"checkbox\" checked> Done</li><li><input type=\"checkbox\"> Todo</li></ul>", "- [x] Done\n- [ ] Todo"),
            ("<blockquote><p>First</p>\n<p>Second</p></blockquote>", "> First\n>\n> Second"),
            ("<table><thead><tr><th>A | B</th><th>Code</th></tr></thead><tbody><tr><td><p>x</p><div>y<br>z</div></td><td>&lt;tag&gt;</td></tr></tbody></table>", "| A \\| B | Code |\n| --- | --- |\n| x y z | <tag> |"),
            ("<head><title>Ignored</title><style>body{}</style></head><script>alert(1)</script><!-- hidden --><p>Visible</p>", "Visible"),
            ("<p>a&nbsp;b&NBSP;c\u{00A0}d</p>", "a b c d"),
            ("<span style=\"font-weight: bold; font-style: italic; text-decoration: line-through\">text</span>", "***~~text~~***"),
        ])
        func htmlToMarkdownConvertsElementsAccurately(html: String, expected: String) {
            #expect(ClipboardTextTransform.htmlToMarkdown(html) == expected)
        }

        @Test(arguments: [
            ("<a href=\"javascript:alert(1)\">click</a>", "click"),
            ("<a href=\"JavaScript:alert(1)\">click</a>", "click"),
            ("<a href=\"vbscript:msgbox(1)\">click</a>", "click"),
            ("<a href=\"data:text/html,<script>alert(1)</script>\">click</a>", "click"),
            ("<a href=\"javascript&#X3A;alert(1)\">click</a>", "click"),
            ("<a href=\"&#106;avascript:alert(1)\">click</a>", "click"),
            ("<a href=\"jav&#x09;ascript:alert(1)\">click</a>", "click"),
            ("<img src=\"data:image/svg+xml,<svg/>\" alt=\"badge\">", "badge"),
            ("<img src=\"javascript:alert(1)\" alt=\"img\">", "img"),
        ])
        func htmlToMarkdownSanitizesUnsafeURLs(html: String, expected: String) {
            #expect(ClipboardTextTransform.htmlToMarkdown(html) == expected)
        }

        @Test
        func convertToMarkdownDispatchesHTMLAndNormalizesPlainTextBullets() {
            let htmlResult = ClipboardTextTransform.convertToMarkdown.apply(to: "<p>Hello <strong>world</strong></p>")
            #expect(htmlResult == "Hello **world**")

            let plainInput = "• First\n  ◦ Second\n▪ Third\n•NoSpace"
            let plainResult = ClipboardTextTransform.convertToMarkdown.apply(to: plainInput)
            #expect(plainResult == "- First\n  - Second\n- Third\n•NoSpace")
        }

        @Test
        func htmlToMarkdownHandlesPathologicalInputsInLinearTime() {
            let clock = ContinuousClock()
            let inputs = [
                String(repeating: "<script", count: 20_000),
                String(repeating: "<!--", count: 20_000),
                String(repeating: "<div ", count: 10_000) + "<foo>",
                String(repeating: "<span>", count: 5_000) + "x" + String(repeating: "</span>", count: 5_000),
                String(repeating: "<", count: 10_000) + "a>",
            ]

            for input in inputs {
                var output = ""
                let elapsed = clock.measure {
                    output = ClipboardTextTransform.htmlToMarkdown(input)
                }
                _ = output
                #expect(elapsed < .milliseconds(50))
            }
        }

        @Test(arguments: [
            ("```swift\nlet x = 1\n```", "<pre><code class=\"language-swift\">let x = 1</code></pre>"),
            ("```\nplain\n```", "<pre><code>plain</code></pre>"),
            ("```swift\" onclick=\"alert(1)\ncode\n```", "<pre><code class=\"language-swift\">code</code></pre>"),
            ("# Heading\n\n---\n\n> quote 1\n> quote 2", "<h1>Heading</h1>\n<hr>\n<blockquote><p>quote 1<br>quote 2</p></blockquote>"),
            ("| A | B |\n| --- | --- |\n| 1 | 2 |", "<table><thead><tr><th>A</th><th>B</th></tr></thead><tbody><tr><td>1</td><td>2</td></tr></tbody></table>"),
            ("- [x] Done\n- [ ] Todo", "<ul>\n<li><input type=\"checkbox\" checked disabled> Done</li>\n<li><input type=\"checkbox\" disabled> Todo</li>\n</ul>"),
            ("- one\n- two", "<ul>\n<li>one</li>\n<li>two</li>\n</ul>"),
            ("2. two\n3. three", "<ol start=\"2\">\n<li>two</li>\n<li>three</li>\n</ol>"),
            ("Paragraph text", "<p>Paragraph text</p>"),
            ("Use `Array<Int>` and \\*escaped\\*", "<p>Use <code>Array&lt;Int&gt;</code> and *escaped*</p>"),
            ("[docs](https://example.com/a_b_c~1)", "<p><a href=\"https://example.com/a_b_c~1\">docs</a></p>"),
            ("[*a](https://example.com) *bold*", "<p><a href=\"https://example.com\">*a</a> <em>bold</em></p>"),
            ("***both*** **bold** *italic* ~~strike~~", "<p><strong><em>both</em></strong> <strong>bold</strong> <em>italic</em> <del>strike</del></p>"),
        ])
        func markdownToHTMLRendersBlocksAndInlines(markdown: String, expected: String) {
            #expect(ClipboardTextTransform.markdownToHTML.apply(to: markdown) == expected)
        }

        @Test
        func markdownToHTMLEscapesXSSRejectsUnsafeSchemesAndPreservesSentinels() {
            let xss = "<script>alert(1)</script>"
            let escaped = "&lt;script&gt;alert(1)&lt;/script&gt;"

            #expect(ClipboardTextTransform.markdownToHTML(xss) == "<p>\(escaped)</p>")
            #expect(ClipboardTextTransform.markdownToHTML("# \(xss)") == "<h1>\(escaped)</h1>")
            #expect(
                ClipboardTextTransform.markdownToHTML("[\(xss)](https://example.com)")
                    == "<p><a href=\"https://example.com\">\(escaped)</a></p>"
            )
            #expect(ClipboardTextTransform.markdownToHTML("[\(xss)](javascript:alert(1))") == "<p>\(escaped)</p>")
            #expect(ClipboardTextTransform.markdownToHTML("![\(xss)](javascript:alert(1))") == "<p>\(escaped)</p>")
            #expect(ClipboardTextTransform.markdownToHTML("`\(xss)`") == "<p><code>\(escaped)</code></p>")
            #expect(ClipboardTextTransform.markdownToHTML("```\n\(xss)\n```") == "<pre><code>\(escaped)</code></pre>")

            let unsafeSchemes = [
                "javascript:alert(1)",
                "   java\tscript:alert(1)",
                "vbscript:msgbox(1)",
                "data:text/html,<script>alert(1)</script>",
                "data:image/svg+xml,<svg/>",
                "file:///etc/passwd",
            ]
            for scheme in unsafeSchemes {
                #expect(ClipboardTextTransform.markdownToHTML("[lbl](\(scheme))") == "<p>lbl</p>")
                #expect(ClipboardTextTransform.markdownToHTML("![alt](\(scheme))") == "<p>alt</p>")
            }

            let sentinelLike = "\u{0001}INL0\u{0002}"
            #expect(ClipboardTextTransform.markdownToHTML(sentinelLike) == "<p>\(sentinelLike)</p>")
        }

        @Test
        func markdownToHTMLHandlesPathologicalInputsInLinearTime() {
            let clock = ContinuousClock()
            let inputs = [
                String(repeating: "[a](", count: 10_000),
                String(repeating: "*_~`", count: 5_000),
            ]
            for input in inputs {
                var output = ""
                let elapsed = clock.measure {
                    output = ClipboardTextTransform.markdownToHTML(input)
                }
                #expect(!output.isEmpty)
                #expect(elapsed < .milliseconds(50))
            }
        }

        @Test
        func markdownToRTFDataProducesValidAttributedStringWithExpectedAttributes() throws {
            let md = """
            # Title

            **Bold** *italic* `code` ~~gone~~ [safe](https://example.com) [mail](mailto:hi@example.com) [bad](javascript:alert(1)) [rel](/local)

            ```
            let a = 1
            let b = 2
            ```
            """
            let result = ClipboardTextTransform.markdownToRTFData(md)
            let rtfData = try #require(result.rtfData)
            #expect(!result.plainText.isEmpty)
            #expect(ClipboardTextTransform.markdownToRichText.apply(to: md) == result.plainText)

            let parsed = try #require(NSAttributedString(rtf: rtfData, documentAttributes: nil))
            let fullString = parsed.string as NSString

            // Heading font traits & size (22pt bold)
            let titleRange = fullString.range(of: "Title")
            #expect(titleRange.location != NSNotFound)
            let titleFont = try #require(parsed.attribute(.font, at: titleRange.location, effectiveRange: nil) as? NSFont)
            #expect(titleFont.fontDescriptor.symbolicTraits.contains(.bold))
            #expect(abs(titleFont.pointSize - 22) <= 0.5)

            // Foreground color attribute present
            let fgColor = parsed.attribute(.foregroundColor, at: titleRange.location, effectiveRange: nil) as? NSColor
            #expect(fgColor != nil)

            // Inline bold & italic
            let boldRange = fullString.range(of: "Bold")
            let boldFont = try #require(parsed.attribute(.font, at: boldRange.location, effectiveRange: nil) as? NSFont)
            #expect(boldFont.fontDescriptor.symbolicTraits.contains(.bold))

            let italicRange = fullString.range(of: "italic")
            let italicFont = try #require(parsed.attribute(.font, at: italicRange.location, effectiveRange: nil) as? NSFont)
            #expect(italicFont.fontDescriptor.symbolicTraits.contains(.italic))

            // Monospaced inline code & code block
            let inlineCodeRange = fullString.range(of: "code")
            let inlineCodeFont = try #require(parsed.attribute(.font, at: inlineCodeRange.location, effectiveRange: nil) as? NSFont)
            #expect(inlineCodeFont.fontDescriptor.symbolicTraits.contains(.monoSpace))

            let blockCodeRange = fullString.range(of: "let a = 1")
            let blockCodeFont = try #require(parsed.attribute(.font, at: blockCodeRange.location, effectiveRange: nil) as? NSFont)
            #expect(blockCodeFont.fontDescriptor.symbolicTraits.contains(.monoSpace))

            // Strikethrough
            let strikeRange = fullString.range(of: "gone")
            let strikeVal = (parsed.attribute(.strikethroughStyle, at: strikeRange.location, effectiveRange: nil) as? NSNumber)?.intValue ?? 0
            #expect(strikeVal != 0)

            // Links: http/https/mailto accepted, javascript: and relative rejected
            let safeRange = fullString.range(of: "safe")
            let safeLink = parsed.attribute(.link, at: safeRange.location, effectiveRange: nil)
            #expect((safeLink as? URL)?.absoluteString == "https://example.com")

            let mailRange = fullString.range(of: "mail")
            let mailLink = parsed.attribute(.link, at: mailRange.location, effectiveRange: nil)
            #expect((mailLink as? URL)?.absoluteString == "mailto:hi@example.com")

            let badRange = fullString.range(of: "bad")
            #expect(parsed.attribute(.link, at: badRange.location, effectiveRange: nil) == nil)

            let relRange = fullString.range(of: "rel")
            #expect(parsed.attribute(.link, at: relRange.location, effectiveRange: nil) == nil)

            // Block newline separation
            #expect(parsed.string.contains("Title\n\nBold"))
        }

        @Test
        func rtfToMarkdownRoundTripsRichStructuresAndHandlesInvalidData() throws {
            let cases: [(markdown: String, expected: String)] = [
                ("# H1\n\n## H2\n\n### H3\n\n#### H4", "# H1\n\n## H2\n\n### H3\n\n#### H4"),
                ("```\nline 1\nline 2\n```", "```\nline 1\nline 2\n```"),
                ("Use `code` here", "Use `code` here"),
                ("**bold** *italic* ***both*** ~~strike~~", "**bold** *italic* ***both*** ~~strike~~"),
                ("[ClipBook](https://example.com)", "[ClipBook](https://example.com)"),
                ("- one\n- two", "- one\n- two"),
                ("1. first\n2. second", "1. first\n2. second"),
                ("- [ ] todo\n- [x] done", "- [ ] todo\n- [x] done"),
                ("> quoted one\n> quoted two", "> quoted one\n> quoted two"),
                ("| Name | Note |\n| --- | --- |\n| **Ada** | `ok` |", "| Name | Note |\n| --- | --- |\n| **Ada** | `ok` |"),
                ("Para 1\n\nPara 2", "Para 1\n\nPara 2"),
            ]

            for (markdown, expected) in cases {
                let rtfData = try #require(ClipboardTextTransform.markdownToRTFData(markdown).rtfData)
                let roundTripped = try #require(ClipboardTextTransform.rtfToMarkdown(rtfData))
                #expect(roundTripped == expected)
            }

            #expect(ClipboardTextTransform.rtfToMarkdown(Data()) == nil)
            #expect(ClipboardTextTransform.rtfToMarkdown(Data("not rtf".utf8)) == nil)
        }

        @Test
        func markdownEngineHelpersAreCallableOffMainActor() async throws {
            let result = try await Task.detached { () -> (Bool, String, String, String?) in
                let isHTML = ClipboardTextTransform.looksLikeHTML("<p>hi</p>")
                let fromHTML = ClipboardTextTransform.htmlToMarkdown("<p>hi</p>")
                let toHTML = ClipboardTextTransform.markdownToHTML("# Hi")
                let rtf = ClipboardTextTransform.markdownToRTFData("**Hi**").rtfData
                let back = rtf.flatMap { ClipboardTextTransform.rtfToMarkdown($0) }
                return (isHTML, fromHTML, toHTML, back)
            }.value

            #expect(result.0 == true)
            #expect(result.1 == "hi")
            #expect(result.2 == "<h1>Hi</h1>")
            #expect(result.3 == "**Hi**")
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

    @Suite
    struct CronExpressionTests {
        private static var utcCalendar: Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            return calendar
        }

        private static func utcDate(
            year: Int,
            month: Int,
            day: Int,
            hour: Int = 0,
            minute: Int = 0,
            second: Int = 0
        ) -> Date {
            utcCalendar.date(from: DateComponents(
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: minute,
                second: second
            ))!
        }

        @Test(arguments: [
            (expr: "* * * * *", expectedDescription: "Every minute", expectedFieldCount: 5),
            (expr: "*/15 9-17 * * 1-5", expectedDescription: "Every 15 minutes, between 9:00 AM and 5:59 PM, Monday through Friday", expectedFieldCount: 5),
            (expr: "0,30 9-17 * * 1-5", expectedDescription: "At minute 0 and 30, between 9:00 AM and 5:59 PM, Monday through Friday", expectedFieldCount: 5),
            (expr: "0 0 1,15 * *", expectedDescription: "At 12:00 AM, on days 1 and 15 of the month", expectedFieldCount: 5),
            (expr: "0 9 * JAN-MAR MON-FRI", expectedDescription: "At 9:00 AM, Monday through Friday, January through March", expectedFieldCount: 5),
            (expr: "0 0 * * 7", expectedDescription: "At 12:00 AM, only on Sunday", expectedFieldCount: 5),
            (expr: "0 * * * *", expectedDescription: "Every hour, on the hour", expectedFieldCount: 5),
            (expr: "5 * * * *", expectedDescription: "Every hour, at 5 minutes past the hour", expectedFieldCount: 5),
            (expr: "0 9 * * *", expectedDescription: "Every day at 9:00 AM", expectedFieldCount: 5),
            (expr: "30 14 * * *", expectedDescription: "Every day at 2:30 PM", expectedFieldCount: 5),
            (expr: "0 9 * * 1-5", expectedDescription: "At 9:00 AM, Monday through Friday", expectedFieldCount: 5),
            (expr: "0 9 * * 5-7", expectedDescription: "At 9:00 AM, only on Sunday, Friday, and Saturday", expectedFieldCount: 5),
            (expr: "0 9 * * FRI-SUN", expectedDescription: "At 9:00 AM, only on Sunday, Friday, and Saturday", expectedFieldCount: 5),
        ])
        func parsesStandardPosixAndVixieExpressions(
            expr: String,
            expectedDescription: String,
            expectedFieldCount: Int
        ) throws {
            let cron = try #require(CronExpression(expr))
            #expect(cron.humanDescription == expectedDescription)
            #expect(cron.fields.count == expectedFieldCount)
            #expect(!cron.includesSecondsField)
        }

        @Test(arguments: [
            (macro: "@hourly", expected: "Every hour, on the hour"),
            (macro: "@daily", expected: "Every day at 12:00 AM"),
            (macro: "@midnight", expected: "Every day at 12:00 AM"),
            (macro: "@weekly", expected: "Once a week, at 12:00 AM on Sunday"),
            (macro: "@monthly", expected: "Once a month, at 12:00 AM on day 1"),
            (macro: "@yearly", expected: "Once a year, at 12:00 AM on January 1"),
            (macro: "@YEARLY", expected: "Once a year, at 12:00 AM on January 1"),
            (macro: "@annually", expected: "Once a year, at 12:00 AM on January 1"),
            (macro: "@reboot", expected: "At system startup (reboot)"),
            (macro: "@Reboot", expected: "At system startup (reboot)"),
        ])
        func parsesMacrosCaseInsensitively(macro: String, expected: String) throws {
            let cron = try #require(CronExpression(macro))
            #expect(cron.humanDescription == expected)
            #expect(cron.fields.count == 1)
            #expect(cron.fields[0].kind == .macro)
            #expect(!cron.includesSecondsField)
        }

        @Test
        @MainActor
        func rebootMacroLocalizedNameAndMeaning() throws {
            let cron = try #require(CronExpression("@Reboot"))
            let field = try #require(cron.fields.first)
            #expect(field.isAtStartup)
            #expect(field.kind.localizedName == L10n.string("Macro"))
            #expect(field.localizedMeaning == L10n.string("At startup"))
        }

        @Test(arguments: [
            (expr: "*/10 * * * * *", expected: "Every 10 seconds"),
            (expr: "30 0 9 * * 1-5", expected: "At 9:00:30 AM, Monday through Friday"),
            (expr: "15 30 14 * * *", expected: "Every day at 2:30:15 PM"),
        ])
        func parsesSixFieldWithSeconds(expr: String, expected: String) throws {
            let cron = try #require(CronExpression(expr))
            #expect(cron.includesSecondsField)
            #expect(cron.fields.count == 6)
            #expect(cron.fields.first?.kind == .second)
            #expect(cron.humanDescription == expected)
        }

        @Test(arguments: [
            "0 9 1 1 ? 2027",
            "0 9 15W * * 2027",
            "0 9 1 JAN * 2027",
        ])
        func parsesSixFieldWithYear(expr: String) throws {
            let cron = try #require(CronExpression(expr))
            #expect(!cron.includesSecondsField)
            #expect(cron.fields.count == 6)
            #expect(cron.fields.last?.kind == .year)
        }

        @Test
        func parsesSevenFieldExpression() throws {
            let cron = try #require(CronExpression("0 15 10 ? * MON-FRI 2027"))
            #expect(cron.includesSecondsField)
            #expect(cron.fields.count == 7)
            #expect(cron.fields.first?.kind == .second)
            #expect(cron.fields.last?.kind == .year)
            #expect(cron.humanDescription == "At 10:15 AM, Monday through Friday, in 2027")
        }

        @Test(arguments: [
            "0 0 L * *",
            "0 0 LW * *",
            "0 0 L-3 * *",
            "0 12 15W * *",
            "0 9 ? * 5L",
            "0 9 ? * FRI#3",
            "0 9 ? * L",
        ])
        func parsesQuartzSpecialTokens(expr: String) throws {
            let cron = try #require(CronExpression(expr))
            #expect(!cron.humanDescription.isEmpty)
            #expect(cron.fields.count == 5)
        }

        @Test
        func nextRunsWeekdayScheduleOverWeekend() throws {
            let cron = try #require(CronExpression("0 9 * * 1-5"))
            let fridayAfterNine = Self.utcDate(year: 2026, month: 12, day: 18, hour: 10, minute: 0)
            let runs = cron.nextRuns(after: fridayAfterNine, count: 3, calendar: Self.utcCalendar)
            #expect(runs == [
                Self.utcDate(year: 2026, month: 12, day: 21, hour: 9),
                Self.utcDate(year: 2026, month: 12, day: 22, hour: 9),
                Self.utcDate(year: 2026, month: 12, day: 23, hour: 9),
            ])
        }

        @Test
        func nextRunsLastDayOfFebruaryLeapAndNonLeapYear() throws {
            let cron = try #require(CronExpression("0 0 L 2 *"))
            let leapRuns = cron.nextRuns(
                after: Self.utcDate(year: 2028, month: 1, day: 1),
                count: 1,
                calendar: Self.utcCalendar
            )
            #expect(leapRuns == [Self.utcDate(year: 2028, month: 2, day: 29)])

            let nonLeapRuns = cron.nextRuns(
                after: Self.utcDate(year: 2027, month: 1, day: 1),
                count: 1,
                calendar: Self.utcCalendar
            )
            #expect(nonLeapRuns == [Self.utcDate(year: 2027, month: 2, day: 28)])
        }

        @Test
        func nextRunsNearestWeekdayBoundaries() throws {
            let cron15W = try #require(CronExpression("0 12 15W * *"))
            // August 15, 2026 is Saturday -> Friday August 14
            let augRuns = cron15W.nextRuns(
                after: Self.utcDate(year: 2026, month: 8, day: 1),
                count: 1,
                calendar: Self.utcCalendar
            )
            #expect(augRuns == [Self.utcDate(year: 2026, month: 8, day: 14, hour: 12)])

            // November 15, 2026 is Sunday -> Monday November 16
            let novRuns = cron15W.nextRuns(
                after: Self.utcDate(year: 2026, month: 11, day: 1),
                count: 1,
                calendar: Self.utcCalendar
            )
            #expect(novRuns == [Self.utcDate(year: 2026, month: 11, day: 16, hour: 12)])

            // 1W when 1st is Saturday (August 1, 2026) -> Monday August 3
            let cron1W = try #require(CronExpression("0 0 1W * *"))
            let aug1W = cron1W.nextRuns(
                after: Self.utcDate(year: 2026, month: 7, day: 31),
                count: 1,
                calendar: Self.utcCalendar
            )
            #expect(aug1W == [Self.utcDate(year: 2026, month: 8, day: 3)])

            // 31W when 31st is Sunday (May 31, 2026) -> Friday May 29, and skipped in 30-day June -> July 31 (Friday)
            let cron31W = try #require(CronExpression("0 0 31W * *"))
            let mayAndJuly = cron31W.nextRuns(
                after: Self.utcDate(year: 2026, month: 5, day: 1),
                count: 2,
                calendar: Self.utcCalendar
            )
            #expect(mayAndJuly == [
                Self.utcDate(year: 2026, month: 5, day: 29),
                Self.utcDate(year: 2026, month: 7, day: 31),
            ])
        }

        @Test
        func nextRunsQuartzLastAndNthWeekdays() throws {
            let lw = try #require(CronExpression("0 0 LW * *"))
            // May 31, 2026 is Sunday -> last weekday is Friday May 29
            #expect(lw.nextRuns(after: Self.utcDate(year: 2026, month: 5, day: 1), count: 1, calendar: Self.utcCalendar)
                    == [Self.utcDate(year: 2026, month: 5, day: 29)])

            let lMinus3 = try #require(CronExpression("0 0 L-3 * *"))
            #expect(lMinus3.nextRuns(after: Self.utcDate(year: 2027, month: 2, day: 1), count: 1, calendar: Self.utcCalendar)
                    == [Self.utcDate(year: 2027, month: 2, day: 25)])

            let lastFriday = try #require(CronExpression("0 9 ? * 5L"))
            #expect(lastFriday.nextRuns(after: Self.utcDate(year: 2026, month: 12, day: 1), count: 1, calendar: Self.utcCalendar)
                    == [Self.utcDate(year: 2026, month: 12, day: 25, hour: 9)])

            let thirdFriday = try #require(CronExpression("0 9 ? * FRI#3"))
            #expect(thirdFriday.nextRuns(after: Self.utcDate(year: 2026, month: 12, day: 1), count: 1, calendar: Self.utcCalendar)
                    == [Self.utcDate(year: 2026, month: 12, day: 18, hour: 9)])

            // December 2026 has only 4 Fridays; next 5th Friday is January 29, 2027
            let fifthFriday = try #require(CronExpression("0 9 ? * FRI#5"))
            #expect(fifthFriday.nextRuns(after: Self.utcDate(year: 2026, month: 12, day: 1), count: 1, calendar: Self.utcCalendar)
                    == [Self.utcDate(year: 2027, month: 1, day: 29, hour: 9)])
        }

        @Test
        func nextRunsPosixUnionSemanticsWhenDomAndDowRestricted() throws {
            let cron = try #require(CronExpression("0 9 15 * 1"))
            // December 2026: Mondays are 7, 14, 21, 28; 15th is Tuesday.
            let runs = cron.nextRuns(
                after: Self.utcDate(year: 2026, month: 12, day: 13),
                count: 3,
                calendar: Self.utcCalendar
            )
            #expect(runs == [
                Self.utcDate(year: 2026, month: 12, day: 14, hour: 9),
                Self.utcDate(year: 2026, month: 12, day: 15, hour: 9),
                Self.utcDate(year: 2026, month: 12, day: 21, hour: 9),
            ])
        }

        @Test
        func nextRunsDstSpringForwardAndFallBackSafety() throws {
            var nyCalendar = Calendar(identifier: .gregorian)
            nyCalendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))

            // Spring-forward: 2026-03-08 02:00 EST -> 03:00 EDT (01:30 EST = 06:30 UTC)
            let springStart = Date(timeIntervalSince1970: 1_772_951_400) // 2026-03-08T06:30:00Z
            let skippedHourCron = try #require(CronExpression("30 2 * * *"))
            let skippedRuns = skippedHourCron.nextRuns(after: springStart, count: 5, calendar: nyCalendar)
            #expect(skippedRuns.count == 5)
            #expect(zip(skippedRuns, skippedRuns.dropFirst()).allSatisfy { $0 < $1 })

            let quarterHourWindowCron = try #require(CronExpression("*/15 1-3 * * *"))
            let windowRuns = quarterHourWindowCron.nextRuns(after: springStart, count: 8, calendar: nyCalendar)
            #expect(windowRuns.count == 8)
            #expect(zip(windowRuns, windowRuns.dropFirst()).allSatisfy { $0 < $1 })

            // Fall-back: 2026-11-01 01:15 EST (second occurrence) = 2026-11-01T06:15:00Z
            let fallBackRef = Date(timeIntervalSince1970: 1_793_513_700) // 2026-11-01T06:15:00Z
            let onceAtOneThirty = try #require(CronExpression("30 1 * * *"))
            let fallRuns = onceAtOneThirty.nextRuns(after: fallBackRef, count: 3, calendar: nyCalendar)
            #expect(fallRuns.count == 3)
            #expect(zip(fallRuns, fallRuns.dropFirst()).allSatisfy { $0 < $1 })

            let everyQuarterHour = try #require(CronExpression("*/15 * * * *"))
            let quarterRuns = everyQuarterHour.nextRuns(after: fallBackRef, count: 6, calendar: nyCalendar)
            #expect(quarterRuns.count == 6)
            #expect(zip(quarterRuns, quarterRuns.dropFirst()).allSatisfy { $0 < $1 })

            // 6-field starting at 01:30:01 EST (2026-11-01T06:30:01Z) -> 01:30:30 EST (2026-11-01T06:30:30Z)
            let sixFieldRef = Date(timeIntervalSince1970: 1_793_514_601) // 2026-11-01T06:30:01Z
            let sixFieldCron = try #require(CronExpression("30 30 1 * * *"))
            let sixFieldRuns = sixFieldCron.nextRuns(after: sixFieldRef, count: 3, calendar: nyCalendar)
            #expect(sixFieldRuns.count == 3)
            #expect(sixFieldRuns.first == Date(timeIntervalSince1970: 1_793_514_630))
            #expect(zip(sixFieldRuns, sixFieldRuns.dropFirst()).allSatisfy { $0 < $1 })
        }

        @Test
        func nextRunsEdgeCasesAndImpossibleScheduleBounding() throws {
            let reboot = try #require(CronExpression("@reboot"))
            #expect(reboot.nextRuns(after: .now, count: 3, calendar: Self.utcCalendar).isEmpty)

            let everyMinute = try #require(CronExpression("* * * * *"))
            #expect(everyMinute.nextRuns(after: .now, count: 0, calendar: Self.utcCalendar).isEmpty)
            #expect(everyMinute.nextRuns(after: .now, count: -5, calendar: Self.utcCalendar).isEmpty)
            #expect(everyMinute.nextRuns(after: Date.distantFuture, count: 3, calendar: Self.utcCalendar).isEmpty)

            let clamped = everyMinute.nextRuns(
                after: Self.utcDate(year: 2026, month: 12, day: 1),
                count: 2_000,
                calendar: Self.utcCalendar
            )
            #expect(clamped.count == 1_000)

            let impossible = try #require(CronExpression("0 0 31 2 *"))
            let start = ContinuousClock.now
            let impossibleRuns = impossible.nextRuns(
                after: Self.utcDate(year: 2026, month: 1, day: 1),
                count: 3,
                calendar: Self.utcCalendar
            )
            let elapsed = ContinuousClock.now - start
            #expect(impossibleRuns.isEmpty)
            #expect(elapsed < .milliseconds(50))
        }

        @Test(arguments: [
            "Hello world from ClipBook today",
            "100 200 300 400 500",
            "",
            "   ",
            "* * * *",
            "0 9 * * 1-5\n0 10 * * *",
            "0 9 * * 1-5\r\n0 10 * * *",
            String(repeating: "1,", count: 140) + " * * * *",
            "1,,2 * * * *",
            "*/0 * * * *",
            "5-2 * * * *",
            "? * * * *",
            "0 0 0W * *",
            "0 0 32W * *",
            "0 0 L-0 * *",
            "0 0 L-31 * *",
            "0 9 ? * FRI#0",
            "0 9 ? * FRI#6",
        ])
        func rejectsInvalidAndFalsePositiveInputs(input: String) {
            #expect(CronExpression(input) == nil)
        }

        @Test
        func worksOffMainActorAsSendable() async {
            let count = await Task.detached {
                guard let cron = CronExpression("0 9 * * 1-5") else {
                    return 0
                }
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = TimeZone(secondsFromGMT: 0)!
                return cron.nextRuns(after: Date(timeIntervalSince1970: 1_767_225_600), count: 3, calendar: cal).count
            }.value
            #expect(count == 3)
        }

        @Test
        func cronToHumanReadableTransform() {
            #expect(ClipboardTextTransform.allCases.contains(.cronToHumanReadable))
            #expect(ClipboardTextTransform.cronToHumanReadable.apply(to: "") == "")
            #expect(ClipboardTextTransform.cronToHumanReadable.apply(to: "0 9 * * 1-5") == "At 9:00 AM, Monday through Friday")

            let crontab = """
            # Nightly backup
            0 2 * * *

            not a cron line
            @hourly
            """
            let expected = """
            # Nightly backup
            Every day at 2:00 AM

            not a cron line
            Every hour, on the hour
            """
            #expect(ClipboardTextTransform.cronToHumanReadable.apply(to: crontab) == expected)
        }
    }
}
