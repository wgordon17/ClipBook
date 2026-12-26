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
            Row(
                .csvToMarkdownTable,
                "Name,Note\nAlice,\"line 1\nline 2, \"\"x\"\"|y\"\nBob,ok",
                "| Name | Note |\n| --- | --- |\n| Alice | line 1 <br>line 2, \"x\"\\|y |\n| Bob | ok |"
            ),
            Row(
                .csvToMarkdownTable,
                "\"First\r\nName\",B\r\n\"a\r\n\r\nb\",2\r\n",
                "| First <br>Name | B |\n| --- | --- |\n| a <br> <br>b | 2 |"
            ),
            Row(
                .csvToMarkdownTable,
                "A,B\n1,\"unclosed,field\n3,4",
                "| A | B |\n| --- | --- |\n| 1 | unclosed,field |\n| 3 | 4 |"
            ),
            Row(
                .csvToMarkdownTable,
                "A,B\n1,\"open\n3,\"\"",
                "| A | B |\n| --- | --- |\n| 1 | open |\n| 3 |  |"
            ),
            Row(
                .csvToMarkdownTable,
                "A,B\n1,\"open\n2,\"ok\"",
                "| A | B |\n| --- | --- |\n| 1 | open |\n| 2 | ok |"
            ),
            Row(
                .csvToMarkdownTable,
                "A,B\n1,\"x\ty\nz\"",
                "| A | B |\n| --- | --- |\n| 1 | x\ty <br>z |"
            ),
            Row(
                .csvToMarkdownTable,
                "\"open\tB\n1,2",
                "| \"open | B |\n| --- | --- |\n| 1,2 |  |"
            ),
            Row(
                .csvToMarkdownTable,
                "\"A\tB\" (draft)",
                "| \"A | B\" (draft) |\n| --- | --- |"
            ),
            Row(
                .csvToMarkdownTable,
                "A,B\n1,\"x\\\ny\"",
                "| A | B |\n| --- | --- |\n| 1 | x\\ <br>y |"
            ),
            Row(
                .csvToMarkdownTable,
                "Name\tNote\nAlice\t\"line 1\n\nline\t2, \"\"x\"\"\"\n\t\nBob\t\"ok\"",
                "| Name | Note |\n| --- | --- |\n| Alice | line 1 <br> <br>line\t2, \"x\" |\n| Bob | ok |"
            ),
            Row(
                .csvToMarkdownTable,
                "\"First\nName\"\t\"B\"\n1\t2",
                "| First <br>Name | B |\n| --- | --- |\n| 1 | 2 |"
            ),
            Row(
                .csvToMarkdownTable,
                "A\tB\n\"open\t5\" pipe\n\"x\" y\t\"",
                "| A | B |\n| --- | --- |\n| \"open | 5\" pipe |\n| \"x\" y | \" |"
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
            Row(.wrapInInlineCode, " ", "` `"),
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
                "- [ ] open\n- [x] done\n- [X] upper\n  - [x] nested\n* [ ] star task\n+ [x] plus done",
                "- [ ] open\n- [x] done\n- [X] upper\n  - [x] nested\n* [ ] star task\n+ [x] plus done"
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

        // MARK: - HTML / RTF / Markdown Engine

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
            ("<div>hello</div>", true),
            ("<!-- comment -->", true),
            ("<br/>", true),
            ("<a href=\"https://example.com\">link</a>", true),
            ("• Use Array<Int> and <token>", false),
            ("Optional<B>", false),
            ("Box<A>", false),
            ("Result<S>", false),
            ("if x <a && b> 0", false),
            ("• Use `<div>` here", false),
            ("Tips\n\nUse <div> for layout", false),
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
            ("<ol start=\"5\"><li>five</li><li>six</li></ol>", "5. five\n6. six"),
            ("<ol start=\"0\"><li>zero</li><li>one</li></ol>", "0. zero\n1. one"),
            ("<ol start=\"&#53;\"><li>five</li></ol>", "5. five"),
            ("<ol start=\"999999999\"><li>a</li><li>b</li></ol>", "999999999. a\n999999999. b"),
            ("<ol start=\"1000000000\"><li>first</li></ol>", "1. first"),
            ("<ol start=\" 7 \"><li>seven</li></ol>", "7. seven"),
            ("<ol start=\"-3\"><li>first</li></ol>", "1. first"),
            ("<ol start=\"abc\"><li>first</li></ol>", "1. first"),
            ("<ul><li><input type=\"checkbox\" checked> Done</li><li><input type=\"checkbox\"> Todo</li></ul>", "- [x] Done\n- [ ] Todo"),
            ("<blockquote><p>First</p>\n<p>Second</p></blockquote>", "> First\n>\n> Second"),
            ("<table><thead><tr><th>A | B</th><th>Code</th></tr></thead><tbody><tr><td><p>x</p><div>y<br>z</div></td><td>&lt;tag&gt;</td></tr></tbody></table>", "| A \\| B | Code |\n| --- | --- |\n| x y z | <tag> |"),
            ("<head><title>Ignored</title><style>body{}</style></head><script>alert(1)</script><!-- hidden --><p>Visible</p>", "Visible"),
            ("<p>a&nbsp;b&NBSP;c\u{00A0}d</p>", "a b c d"),
            ("<span style=\"font-weight: bold; font-style: italic; text-decoration: line-through\">text</span>", "***~~text~~***"),
            ("<p>if a < b && c > d</p>", "if a < b && c > d"),
            ("<a title=\"see href=https://evil.com\" href=\"https://good.com\">link</a>", "[link](https://good.com)"),
            ("<ul><li><input type=\"checkbox\" title=\"is checked now\"> Task</li></ul>", "- [ ] Task"),
            ("<p><strong>Hello </strong>world</p>", "**Hello** world"),
            ("<p><strong></strong></p>", ""),
            ("<b><b>Hello</b></b>", "**Hello**"),
            ("<h1>\n  Hello\n  World\n</h1>", "# Hello World"),
            ("<blockquote><h2>Title</h2><p>Body</p></blockquote>", "> ## Title\n>\n> Body"),
            ("<table><thead><tr><th>Code</th><th>Multi</th></tr></thead><tbody><tr><td><code>a | b</code></td><td><pre>a\nb</pre></td></tr><tr><td>Val</td><th>RowHeader</th></tr></tbody></table>", "| Code | Multi |\n| --- | --- |\n| `a \\| b` | ``` a b ``` |\n| Val | RowHeader |"),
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
            ("<a href=\"javascript&colon;alert(1)\">click</a>", "click"),
            ("<img src=\"data:image/svg+xml,<svg/>\" alt=\"badge\">", "badge"),
            ("<img src=\"javascript:alert(1)\" alt=\"img\">", "img"),
            ("<img src=\"data:image/png;base64,iVBORw0KGgo=\" alt=\"dot\">", "![dot](data:image/png;base64,iVBORw0KGgo=)"),
        ])
        func htmlToMarkdownSanitizesUnsafeURLs(html: String, expected: String) {
            #expect(ClipboardTextTransform.htmlToMarkdown(html) == expected)
        }

        @Test
        func htmlToMarkdownPreventsDoubleEntityDecodingBypassAndPreservesSafeURLs() {
            let doubleEncodedLink = ClipboardTextTransform.htmlToMarkdown(
                "<a href=\"javascript&amp;#58;alert&amp;#40;1&amp;#41;\">click</a>"
            )
            #expect(doubleEncodedLink == "click")

            let doubleEncodedColonLink = ClipboardTextTransform.htmlToMarkdown(
                "<a href=\"javascript&amp;colon;alert&amp;#40;1&amp;#41;\">click</a>"
            )
            #expect(doubleEncodedColonLink == "click")

            let doubleEncodedImage = ClipboardTextTransform.htmlToMarkdown(
                "<img src=\"data&amp;#58;image/svg+xml,<svg/>\" alt=\"x\">"
            )
            #expect(doubleEncodedImage == "x")

            let encodedControls = ClipboardTextTransform.htmlToMarkdown(
                "<a href=\"https://example.com/a&amp;#10;b&amp;#41;\">ok</a>"
            )
            #expect(!encodedControls.contains("\n"))
            #expect(encodedControls == "ok")

            let benignEntityInURL = ClipboardTextTransform.htmlToMarkdown(
                "<a href=\"https://example.com/?x=&amp;lt;\">lit</a>"
            )
            #expect(benignEntityInURL == "[lit](https://example.com/?x=\\&lt;)")

            let safeQuery = ClipboardTextTransform.htmlToMarkdown(
                "<a href=\"https://example.com/?a=1&amp;b=2&lt;3&nbsp;4\">safe</a>"
            )
            #expect(safeQuery == "[safe](https://example.com/?a=1&b=2<3%204)")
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
                String(repeating: "<p \"", count: 10_000),
            ]

            for input in inputs {
                var output = ""
                let elapsed = clock.measure {
                    output = ClipboardTextTransform.htmlToMarkdown(input)
                }
                _ = output
                #expect(elapsed < .milliseconds(500))
            }

            let nestedBoldItalic = String(repeating: "<b><i>", count: 5_000) + "x" + String(repeating: "</i></b>", count: 5_000)
            let nestedElapsed = clock.measure {
                _ = ClipboardTextTransform.htmlToMarkdown(nestedBoldItalic)
            }
            #expect(nestedElapsed < .milliseconds(500))

            let unclosedAttr = String(repeating: "<p \"", count: 10_000)
            let looksElapsed = clock.measure {
                _ = ClipboardTextTransform.looksLikeHTML(unclosedAttr)
            }
            #expect(looksElapsed < .milliseconds(500))

            let repeatedUnclosedTag = String(repeating: "<a>", count: 10_000)
            var looksUnclosedResult = true
            let looksUnclosedElapsed = clock.measure {
                looksUnclosedResult = ClipboardTextTransform.looksLikeHTML(repeatedUnclosedTag)
            }
            #expect(looksUnclosedResult == false)
            #expect(looksUnclosedElapsed < .milliseconds(500))
        }

        @Test(arguments: [
            ("```swift\nlet x = 1\n```", "<pre><code class=\"language-swift\">let x = 1</code></pre>"),
            ("```\nplain\n```", "<pre><code>plain</code></pre>"),
            ("```swift\" onclick=\"alert(1)\ncode\n```", "<pre><code class=\"language-swift\">code</code></pre>"),
            ("# Heading\n\n---\n\n> quote 1\n> quote 2", "<h1>Heading</h1>\n<hr>\n<blockquote><p>quote 1<br>quote 2</p></blockquote>"),
            ("| A | B |\n| --- | --- |\n| 1 | 2 |", "<table><thead><tr><th>A</th><th>B</th></tr></thead><tbody><tr><td>1</td><td>2</td></tr></tbody></table>"),
            ("| A | B |\n| --- | --- |\n| 1 | x<br>**y<br>z** `<br>` |", "<table><thead><tr><th>A</th><th>B</th></tr></thead><tbody><tr><td>1</td><td>x<br><strong>y<br>z</strong> <code>&lt;br&gt;</code></td></tr></tbody></table>"),
            ("| x <br>y |\n| --- |", "<table><thead><tr><th>x<br>y</th></tr></thead></table>"),
            ("a<br>b", "<p>a&lt;br&gt;b</p>"),
            ("- [x] Done\n- [ ] Todo", "<ul>\n<li><input type=\"checkbox\" checked disabled> Done</li>\n<li><input type=\"checkbox\" disabled> Todo</li>\n</ul>"),
            ("- one\n- two", "<ul>\n<li>one</li>\n<li>two</li>\n</ul>"),
            ("2. two\n3. three", "<ol start=\"2\">\n<li>two</li>\n<li>three</li>\n</ol>"),
            ("Paragraph text", "<p>Paragraph text</p>"),
            ("Use `Array<Int>` and \\*escaped\\*", "<p>Use <code>Array&lt;Int&gt;</code> and *escaped*</p>"),
            ("[docs](https://example.com/a_b_c~1)", "<p><a href=\"https://example.com/a_b_c~1\">docs</a></p>"),
            ("[*a](https://example.com) *bold*", "<p><a href=\"https://example.com\">*a</a> <em>bold</em></p>"),
            ("***both*** **bold** *italic* ~~strike~~", "<p><strong><em>both</em></strong> <strong>bold</strong> <em>italic</em> <del>strike</del></p>"),
            ("`\\`", "<p><code>\\</code></p>"),
            ("`C:\\Users\\`", "<p><code>C:\\Users\\</code></p>"),
            ("`a\\` and `b`", "<p><code>a\\</code> and <code>b</code></p>"),
            ("*a **b** c*", "<p><em>a <strong>b</strong> c</em></p>"),
            ("**bold *and italic***", "<p><strong>bold <em>and italic</em></strong></p>"),
            ("*italic **and bold***", "<p><em>italic <strong>and bold</strong></em></p>"),
            ("**foo *bar*", "<p>**foo <em>bar</em></p>"),
            ("*see [link](https://example.com/a*b) now*", "<p><em>see <a href=\"https://example.com/a*b\">link</a> now</em></p>"),
            ("_see [docs](https://example.com/a_b_) now_", "<p><em>see <a href=\"https://example.com/a_b_\">docs</a> now</em></p>"),
            ("![alt](https://example.com/a.png)", "<p><img src=\"https://example.com/a.png\" alt=\"alt\"></p>"),
            ("![dot](data:image/png;base64,iVBORw0KGgo=)", "<p><img src=\"data:image/png;base64,iVBORw0KGgo=\" alt=\"dot\"></p>"),
            ("~~~swift\nlet y = 2\n~~~", "<pre><code class=\"language-swift\">let y = 2</code></pre>"),
            ("```python\nprint(1)", "<pre><code class=\"language-python\">print(1)</code></pre>"),
            ("1. first\n2. second", "<ol>\n<li>first</li>\n<li>second</li>\n</ol>"),
            ("[rel](/local) ![pic](/images/a.png)", "<p><a href=\"/local\">rel</a> <img src=\"/images/a.png\" alt=\"pic\"></p>"),
            ("| A | B |\n| --- | --- |\n| 1 |\n| 2 | 3 | 4 |", "<table><thead><tr><th>A</th><th>B</th></tr></thead><tbody><tr><td>1</td><td></td></tr><tr><td>2</td><td>3</td></tr></tbody></table>"),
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
                String(repeating: "[a](", count: 10_000) + String(repeating: ")", count: 10_000),
                String(repeating: "*_~`", count: 5_000),
                String(repeating: "*a ", count: 10_000),
            ]
            for input in inputs {
                var output = ""
                let elapsed = clock.measure {
                    output = ClipboardTextTransform.markdownToHTML(input)
                }
                #expect(!output.isEmpty)
                #expect(elapsed < .milliseconds(500))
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

            // Linked image carries .link; strikethrough image carries .strikethroughStyle
            let linkedImageRTF = try #require(
                ClipboardTextTransform.markdownToRTFData("[![badge](https://example.com/b.png)](https://example.com)").rtfData
            )
            let linkedImageAttr = try #require(NSAttributedString(rtf: linkedImageRTF, documentAttributes: nil))
            let linkedBadgeRange = (linkedImageAttr.string as NSString).range(of: "badge")
            #expect(linkedBadgeRange.location != NSNotFound)
            let badgeLink = linkedImageAttr.attribute(.link, at: linkedBadgeRange.location, effectiveRange: nil) as? URL
            #expect(badgeLink?.absoluteString == "https://example.com")

            let struckImageRTF = try #require(
                ClipboardTextTransform.markdownToRTFData("~~![badge](https://example.com/b.png)~~").rtfData
            )
            let struckImageAttr = try #require(NSAttributedString(rtf: struckImageRTF, documentAttributes: nil))
            let struckBadgeRange = (struckImageAttr.string as NSString).range(of: "badge")
            #expect(struckBadgeRange.location != NSNotFound)
            let struckStyle = (struckImageAttr.attribute(.strikethroughStyle, at: struckBadgeRange.location, effectiveRange: nil) as? NSNumber)?.intValue ?? 0
            #expect(struckStyle != 0)
        }

        @Test
        func markdownToRTFDataAndPlainTextHandleHorizontalRuleEmptyAndFullParity() throws {
            let emptyResult = ClipboardTextTransform.markdownToRTFData("")
            #expect(emptyResult.rtfData == nil)
            #expect(emptyResult.plainText == "")

            let whitespaceResult = ClipboardTextTransform.markdownToRTFData("   \n  ")
            #expect(whitespaceResult.rtfData == nil)
            #expect(whitespaceResult.plainText == "")
            #expect(ClipboardTextTransform.markdownToRichText.apply(to: "") == "")
            #expect(ClipboardTextTransform.markdownToRichText.apply(to: "   \n  ") == "   \n  ")

            let hrResult = ClipboardTextTransform.markdownToRTFData("---")
            let hrRTF = try #require(hrResult.rtfData)
            #expect(hrResult.plainText == "---")
            #expect(try #require(NSAttributedString(rtf: hrRTF, documentAttributes: nil)).string == "---")

            let fullMarkdown = """
            # Heading

            Paragraph with **bold**, *italic*, ***both***, `code`, ~~strike~~, [link](https://example.com), and ![alt](https://example.com/a.png).

            ---

            > Quote line 1
            >
            > Quote line 2

            | Col 1 | Col 2 |
            | --- | --- |
            | **A** | `B` |

            - [x] Done
            - [ ] Todo

            - Bullet 1
            - Bullet 2

            3. Third
            4. Fourth

            ```swift
            let x = 1
            ```
            """
            let rtfPlain = ClipboardTextTransform.markdownToRTFData(fullMarkdown).plainText
            #expect(ClipboardTextTransform.markdownToPlainText(fullMarkdown) == rtfPlain)
            #expect(ClipboardTextTransform.markdownToRichText.apply(to: fullMarkdown) == rtfPlain)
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
                ("# Use `Array<Int>`", "# Use `Array<Int>`"),
                ("Para 1\n\nPara 2", "Para 1\n\nPara 2"),
            ]

            for (markdown, expected) in cases {
                let rtfData = try #require(ClipboardTextTransform.markdownToRTFData(markdown).rtfData)
                let roundTripped = try #require(ClipboardTextTransform.rtfToMarkdown(rtfData))
                #expect(roundTripped == expected)
            }

            let indentedBulletRTF = try #require(
                NSAttributedString(string: "  • item").rtf(from: NSRange(location: 0, length: 8), documentAttributes: [:])
            )
            #expect(ClipboardTextTransform.rtfToMarkdown(indentedBulletRTF) == "  - item")

            let tabBulletText = "\t•\tFirst\n\t•\tSecond"
            let tabBulletRTF = try #require(
                NSAttributedString(string: tabBulletText).rtf(from: NSRange(location: 0, length: (tabBulletText as NSString).length), documentAttributes: [:])
            )
            let tabBulletMarkdown = try #require(ClipboardTextTransform.rtfToMarkdown(tabBulletRTF))
            #expect(tabBulletMarkdown == "\t- First\n\t- Second")
            #expect(!tabBulletMarkdown.contains("| --- |"))

            let monoAttr = NSAttributedString(
                string: "let x = 1",
                attributes: [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)]
            )
            let monoRTF = try #require(
                monoAttr.rtf(from: NSRange(location: 0, length: monoAttr.length), documentAttributes: [:])
            )
            #expect(ClipboardTextTransform.rtfToMarkdown(monoRTF) == "`let x = 1`")

            let unsafeLinksAttr = NSMutableAttributedString(string: "Click js or data")
            unsafeLinksAttr.addAttribute(.link, value: "javascript:alert(1)", range: NSRange(location: 6, length: 2))
            unsafeLinksAttr.addAttribute(.link, value: "data:text/html,<script>alert(1)</script>", range: NSRange(location: 12, length: 4))
            let unsafeLinksRTF = try #require(
                unsafeLinksAttr.rtf(from: NSRange(location: 0, length: unsafeLinksAttr.length), documentAttributes: [:])
            )
            let sanitizedRTFMarkdown = try #require(ClipboardTextTransform.rtfToMarkdown(unsafeLinksRTF))
            #expect(sanitizedRTFMarkdown == "Click js or data")
            #expect(!sanitizedRTFMarkdown.contains("javascript:"))
            #expect(!sanitizedRTFMarkdown.contains("data:"))

            #expect(ClipboardTextTransform.rtfToMarkdown(Data()) == nil)
            #expect(ClipboardTextTransform.rtfToMarkdown(Data("not rtf".utf8)) == nil)
            #expect(ClipboardTextTransform.rtfToMarkdown(Data("{\\rtf1}".utf8)) == nil)
        }

        @Test
        func markdownEngineHelpersAreCallableOffMainActor() async {
            let result = await Task.detached { () -> (Bool, String, String, String?) in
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

        @Test
        func orderedListOverflowAndCommonMarkNineDigitLimit() {
            let input = "9223372036854775807. first\n1. second"
            let rtfResult = ClipboardTextTransform.markdownToRTFData(input)
            #expect(rtfResult.plainText.contains("first"))
            #expect(rtfResult.plainText.contains("second"))
            let rich = ClipboardTextTransform.markdownToRichText.apply(to: input)
            #expect(rich.contains("first"))
            #expect(rich.contains("second"))

            let maxNine = "999999999. ninth\n1. tenth"
            let maxNinePlain = ClipboardTextTransform.markdownToRTFData(maxNine).plainText
            #expect(maxNinePlain == "999999999. ninth\n1000000000. tenth")
        }

        @Test
        func tableCellLineBreaksStayInTheirRowAsPlainText() {
            let markdown = "| A | B |\n| --- | --- |\n| 1 | x<br>y |"
            #expect(ClipboardTextTransform.markdownToPlainText(markdown) == "A\tB\n1\tx y")
            #expect(ClipboardTextTransform.markdownToRTFData(markdown).plainText == "A\tB\n1\tx y")
        }

        @Test
        func csvCellBackslashBeforeLineBreakSurvivesRendering() {
            let markdown = ClipboardTextTransform.csvToMarkdownTable("A,B\n1,\"x\\\ny\"")
            #expect(ClipboardTextTransform.markdownToHTML(markdown).contains("<td>x\\<br>y</td>"))
        }

        @Test(arguments: [",", "\t"])
        func secretBeforeLineBreakInQuotedCellIsStillDetected(delimiter: String) {
            let value = ["hunt", "er22"].joined()
            let table = ClipboardTextTransform.csvToMarkdownTable("A\(delimiter)B\n1\(delimiter)\"password: \(value)\nfoo\"")
            #expect(table == "| A | B |\n| --- | --- |\n| 1 | password: \(value) <br>foo |")
            let secrets = SensitiveContentDetector.secrets(in: table, detectsPasswordLikeText: false)
            #expect(secrets.map { (table as NSString).substring(with: $0.range) } == [value])
            #expect(ClipboardTextTransform.markdownToPlainText(table) == "A\tB\n1\tpassword: \(value) foo")
        }

        @Test(arguments: [
            (cell: "&lt;br&gt;", markdown: "\\<br>", html: "&lt;br&gt;"),
            (cell: "<code>&lt;br&gt;</code>", markdown: "`<br>`", html: "<code>&lt;br&gt;</code>"),
            (cell: "`&lt;br&gt;`", markdown: "`<br>`", html: "<code>&lt;br&gt;</code>"),
            (cell: "`&lt;br&gt;", markdown: "`\\<br>", html: "`&lt;br&gt;"),
            (cell: "\\&lt;br&gt;", markdown: "\\<br>", html: "&lt;br&gt;"),
            (
                cell: "<a href=\"https://example.com\">&lt;br&gt;</a>",
                markdown: "[\\<br>](https://example.com)",
                html: ">&lt;br&gt;</a>"
            ),
        ])
        func literalBreakTagTextSurvivesHTMLTableRoundTrip(cell: String, markdown: String, html: String) {
            let table = ClipboardTextTransform.htmlToMarkdown("<table><tr><td>\(cell)</td></tr></table>")
            #expect(table == "| \(markdown) |\n| --- |")
            #expect(ClipboardTextTransform.markdownToHTML(table).contains(html))
        }

        @Test
        func literalBreakTagTextSurvivesRTFTableConversion() {
            let rtf = Data("{\\rtf1\\ansi A\\tab B\\par 1\\tab <br>\\par}".utf8)
            #expect(ClipboardTextTransform.rtfToMarkdown(rtf) == "| A | B |\n| --- | --- |\n| 1 | \\<br> |")
        }

        @Test
        func tableCellDoubleEntityDecodingAndCodePreservation() {
            let html = """
            <table>
              <tr>
                <td><code>&lt;div&gt;</code></td>
                <td><code>Array&lt;Int&gt;</code></td>
                <td><code>&amp;lt;div&amp;gt;</code></td>
                <td><a href="javascript&amp;#58;alert(1)">click</a></td>
                <td><img src="data&amp;#58;image/svg+xml,<svg/>" alt="x"></td>
              </tr>
            </table>
            """
            let md = ClipboardTextTransform.htmlToMarkdown(html)
            #expect(md.contains("`<div>`"))
            #expect(md.contains("`Array<Int>`"))
            #expect(md.contains("`&lt;div&gt;`"))
            #expect(!md.contains("javascript:alert(1)"))
            #expect(!md.contains("data:image/svg+xml"))
        }

        @Test
        func pathologicalHTMLCommentsAndUnclosedTableCellsAreLinearTime() {
            let comments = String(repeating: "<!--", count: 10_000) + "x>"
            let commentStart = ContinuousClock.now
            #expect(ClipboardTextTransform.looksLikeHTML(comments) == false)
            #expect(ContinuousClock.now - commentStart < .milliseconds(500))

            let cells = "<table><tr>" + String(repeating: "<td>x", count: 5_000) + "</tr></table>"
            let cellStart = ContinuousClock.now
            _ = ClipboardTextTransform.htmlToMarkdown(cells)
            #expect(ContinuousClock.now - cellStart < .milliseconds(500))
        }

        @Test
        func inlineHTMLElementsPerSubtreeBudgetPreservesLateFormattingAndCapsDepth() {
            let siblings = String(repeating: "<span>a</span>", count: 128)
            let lateBold = "<span><span style=\"font-weight:bold\">KEPT</span></span>"
            let md = ClipboardTextTransform.htmlToMarkdown(siblings + lateBold)
            #expect(md.hasSuffix("**KEPT**"))

            let deep = String(repeating: "<b><i>", count: 2_500) + "x" + String(repeating: "</i></b>", count: 2_500)
            let start = ContinuousClock.now
            let deepMD = ClipboardTextTransform.htmlToMarkdown(deep)
            #expect(deepMD.contains("x"))
            #expect(ContinuousClock.now - start < .milliseconds(250))
        }

        @Test
        func selfClosingNonVoidTagsAndRawTextScriptStyle() {
            #expect(ClipboardTextTransform.htmlToMarkdown("<script src=\"a.js\"/><script>alert(1)</script><p>ok</p>") == "ok")
            #expect(ClipboardTextTransform.htmlToMarkdown("<b/><b>bold</b>") == "**bold**")
            #expect(ClipboardTextTransform.htmlToMarkdown("<script>if (a<b) { s = 'it\\'s ok'; }</script><p>It's a great day</p>") == "It's a great day")
        }

        @Test
        func imageAltAndLinkLabelEscapeBracketsAndPreserveGenerics() {
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<img src=\"https://example.com/x.png\" alt=\"Array<Int>\">")
                == "![Array<Int>](https://example.com/x.png)"
            )
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<a href=\"https://trusted.com\">click](https://evil.com/phish)[</a>")
                == "[click\\](https://evil.com/phish)\\[](https://trusted.com)"
            )
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<img src=\"https://example.com/x.png\" alt=\"pic&#93;(https://evil.com/x.png)\">")
                == "![pic\\](https://evil.com/x.png)](https://example.com/x.png)"
            )
        }

        @Test
        func html5OptionalEndTagsUnclosedInlineTagsWrapperSpansAndMultilineLinks() {
            // Optional </li> end tags
            #expect(ClipboardTextTransform.htmlToMarkdown("<ul><li>One<li>Two<li>Three</ul>") == "- One\n- Two\n- Three")
            #expect(ClipboardTextTransform.htmlToMarkdown("<ul><li>One<li>Two</li><li>Three</li></ul>") == "- One\n- Two\n- Three")

            // Optional </td>, </th>, </tr> end tags
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<table><tr><th>A<th>B<tr><td>C<td>D</table>")
                == "| A | B |\n| --- | --- |\n| C | D |"
            )
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<table><tr><td>A<td>B</td></tr></table>")
                == "| A | B |\n| --- | --- |"
            )

            // Earlier unclosed <b> does not suppress later properly closed <b>
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<div><p>Intro <b>oops</p></div><p>Next <b>real bold</b></p>")
                == "Intro oops\n\nNext **real bold**"
            )

            // Wrapper <span> containing >32 styled child spans preserves formatting on all children
            let wrappedChildren = "<span>"
                + (1...40).map { "<span><span style=\"font-weight:bold\">w\($0)</span></span>" }.joined(separator: " ")
                + "</span>"
            let wrappedMD = ClipboardTextTransform.htmlToMarkdown(wrappedChildren)
            #expect(wrappedMD.contains("**w1**"))
            #expect(wrappedMD.contains("**w40**"))

            // Multiline <a> labels and <br> inside <a> flatten cleanly inside headings and inline text
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<h1>\n  <a href=\"https://example.com\">\n    Section Title\n  </a>\n</h1>")
                == "# [Section Title](https://example.com)"
            )
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<a href=\"https://example.com\">Hello<br>World</a>")
                == "[Hello World](https://example.com)"
            )

            // Depth-16 inline nesting preserves link bracket escaping and single-line headings
            let deepLink = "<a href=\"https://trusted.com\">"
                + String(repeating: "<span>", count: 16)
                + "click](https://evil.com/phish)["
                + String(repeating: "</span>", count: 16)
                + "</a>"
            #expect(
                ClipboardTextTransform.htmlToMarkdown(deepLink)
                == "[click\\](https://evil.com/phish)\\[](https://trusted.com)"
            )

            let deepHeading = "<h1>"
                + String(repeating: "<span>", count: 16)
                + "Line 1\nLine 2"
                + String(repeating: "</span>", count: 16)
                + "</h1>"
            #expect(ClipboardTextTransform.htmlToMarkdown(deepHeading) == "# Line 1 Line 2")

            // Tag-like substrings inside quoted attributes of child/sibling tags do not split or close outer elements
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<b><span title=\"</b>\">Important</span></b>")
                == "**Important**"
            )
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<a href=\"https://trusted.com\"><span title=\"</a>\">Click</span></a>")
                == "[Click](https://trusted.com)"
            )
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<ul><li><span title=\"<li>\">Item 1</span></li><li>Item 2</li></ul>")
                == "- Item 1\n- Item 2"
            )
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<ul><li><span title=\"<ul>\">Item 1</span></li><li>Item 2</li></ul>")
                == "- Item 1\n- Item 2"
            )
        }

        @Test
        func rtfToMarkdownEscapesLinkBracketsStripsUnicodeLineSeparatorsAndPreservesOrderedLists() throws {
            // Link bracket injection and trailing backslash escaping
            let phishAttr = NSMutableAttributedString(string: "click](https://evil.com/phish)[")
            phishAttr.addAttribute(
                .link,
                value: try #require(URL(string: "https://trusted.com")),
                range: NSRange(location: 0, length: phishAttr.length)
            )
            let phishRTF = try #require(phishAttr.rtf(from: NSRange(location: 0, length: phishAttr.length), documentAttributes: [:]))
            #expect(
                ClipboardTextTransform.rtfToMarkdown(phishRTF)
                == "[click\\](https://evil.com/phish)\\[](https://trusted.com)"
            )

            let backslashAttr = NSMutableAttributedString(string: #"C:\dir\"#)
            backslashAttr.addAttribute(
                .link,
                value: try #require(URL(string: "https://trusted.com")),
                range: NSRange(location: 0, length: backslashAttr.length)
            )
            let backslashRTF = try #require(backslashAttr.rtf(from: NSRange(location: 0, length: backslashAttr.length), documentAttributes: [:]))
            #expect(
                ClipboardTextTransform.rtfToMarkdown(backslashRTF)
                == #"[C:\dir\\](https://trusted.com)"#
            )

            // RTF \line (U+2028) stripped cleanly
            let softBreakRTF = Data("{\\rtf1\\ansi {\\b Hello\\line World}}".utf8)
            let softBreakMD = try #require(ClipboardTextTransform.rtfToMarkdown(softBreakRTF))
            #expect(!softBreakMD.contains("\u{2028}"))
            #expect(softBreakMD == "**Hello**\n**World**")

            // Cocoa ordered lists and tab-indented lines are not misclassified as Markdown tables
            let orderedText = "\t1.\tFirst\n\t2.\tSecond"
            let orderedRTF = try #require(
                NSAttributedString(string: orderedText).rtf(from: NSRange(location: 0, length: (orderedText as NSString).length), documentAttributes: [:])
            )
            let orderedMD = try #require(ClipboardTextTransform.rtfToMarkdown(orderedRTF))
            #expect(orderedMD == "\t1. First\n\t2. Second")
            #expect(!orderedMD.contains("| --- |"))

            let indentedText = "\tFirst line\n\tSecond line"
            let indentedRTF = try #require(
                NSAttributedString(string: indentedText).rtf(from: NSRange(location: 0, length: (indentedText as NSString).length), documentAttributes: [:])
            )
            let indentedMD = try #require(ClipboardTextTransform.rtfToMarkdown(indentedRTF))
            #expect(indentedMD == "\tFirst line\n\tSecond line")
            #expect(!indentedMD.contains("| --- |"))
        }

        @Test
        func looksLikeHTMLBacktickScanIsLinearTimeAndImageAltUnescapesBackslashes() {
            let pathologicalBackticks = (1...400).map { String(repeating: "`", count: $0) }.joined(separator: " ")
                + String(repeating: "x", count: 100_000)
                + "<>"
            let clock = ContinuousClock()
            var detected = true
            let elapsed = clock.measure {
                detected = ClipboardTextTransform.looksLikeHTML(pathologicalBackticks)
            }
            #expect(detected == false)
            #expect(elapsed < .milliseconds(500))

            #expect(
                ClipboardTextTransform.markdownToHTML(#"![hello \[world\]](https://example.com/a.png)"#)
                == #"<p><img src="https://example.com/a.png" alt="hello [world]"></p>"#
            )
            let escapedImgMD = ClipboardTextTransform.htmlToMarkdown(
                #"<img src="https://trusted.com/x.png" alt="pic\](https://evil.com/phish)[">"#
            )
            #expect(
                ClipboardTextTransform.markdownToHTML(escapedImgMD)
                == #"<p><img src="https://trusted.com/x.png" alt="pic\](https://evil.com/phish)["></p>"#
            )
        }

        @Test
        func looksLikeHTMLDetectsInlineTagsAfterIdentifiersWithoutBreakingGenerics() {
            #expect(ClipboardTextTransform.looksLikeHTML("Line 1<br>Line 2") == true)
            #expect(ClipboardTextTransform.looksLikeHTML("Hello<b>world</b>") == true)
            #expect(ClipboardTextTransform.looksLikeHTML("H<sub>2</sub>O") == true)
            #expect(ClipboardTextTransform.looksLikeHTML("Click<a href=\"https://example.com\">here</a>") == true)

            #expect(ClipboardTextTransform.looksLikeHTML("Array<Int>") == false)
            #expect(ClipboardTextTransform.looksLikeHTML("Optional<B>") == false)
            #expect(ClipboardTextTransform.looksLikeHTML("Box<A>") == false)
            #expect(ClipboardTextTransform.looksLikeHTML("Result<S>") == false)
            #expect(ClipboardTextTransform.looksLikeHTML("Type<HR>") == false)
            #expect(ClipboardTextTransform.looksLikeHTML("if x <a && b> 0") == false)
            #expect(ClipboardTextTransform.looksLikeHTML("• Use `<div>` here") == false)
            #expect(ClipboardTextTransform.looksLikeHTML("Tips\n\nUse <div> for layout") == false)
        }

        @Test
        func markdownEmphasisDoesNotCrossLinkBoundaries() {
            #expect(
                ClipboardTextTransform.markdownToHTML("*before [a*](https://example.com) after*")
                == "<p><em>before <a href=\"https://example.com\">a*</a> after</em></p>"
            )
            #expect(
                ClipboardTextTransform.markdownToHTML("[*See ![badge](https://example.com/a*b.png) now*](https://example.com)")
                == "<p><a href=\"https://example.com\"><em>See <img src=\"https://example.com/a*b.png\" alt=\"badge\"> now</em></a></p>"
            )
            #expect(
                ClipboardTextTransform.markdownToHTML("[*See ![a*](https://example.com/x.png) now*](https://example.com)")
                == "<p><a href=\"https://example.com\"><em>See <img src=\"https://example.com/x.png\" alt=\"a*\"> now</em></a></p>"
            )
        }

        @Test
        func escapingMarkdownBracketsDoublesTrailingAndPrecedingBackslashes() {
            let linkMD = ClipboardTextTransform.htmlToMarkdown("<a href=\"https://trusted.com\">click\\](https://evil.com/phish)[</a>")
            #expect(linkMD == "[click\\\\\\](https://evil.com/phish)\\[](https://trusted.com)")
            let roundTrippedLink = ClipboardTextTransform.markdownToHTML(linkMD)
            #expect(roundTrippedLink.contains("href=\"https://trusted.com\""))
            #expect(!roundTrippedLink.contains("href=\"https://evil.com/phish\""))

            let imgMD = ClipboardTextTransform.htmlToMarkdown("<img src=\"https://trusted.com/x.png\" alt=\"pic\\](https://evil.com/phish)[\">")
            #expect(imgMD == "![pic\\\\\\](https://evil.com/phish)\\[](https://trusted.com/x.png)")

            let dirMD = ClipboardTextTransform.htmlToMarkdown("<a href=\"https://example.com\">C:\\dir\\</a>")
            #expect(dirMD == "[C:\\dir\\\\](https://example.com)")
            #expect(ClipboardTextTransform.markdownToHTML(dirMD) == "<p><a href=\"https://example.com\">C:\\dir\\</a></p>")
        }

        @Test
        func restorePlaceholdersHandlesDeeplyNestedInlineElementsWithoutLeakingSentinels() {
            let html = String(repeating: "<span style=\"font-weight:bold\">", count: 16)
                + "<code>deep</code>"
                + String(repeating: "</span>", count: 16)
            let md = ClipboardTextTransform.htmlToMarkdown(html)
            #expect(!md.contains("CBMD_"))
            #expect(md.contains("`deep`"))
        }

        @Test
        func looksLikeHTMLRejectsPascalCaseGenericsAndDetectsVoidTags() {
            #expect(ClipboardTextTransform.looksLikeHTML("Array<Input>") == false)
            #expect(ClipboardTextTransform.looksLikeHTML("Publisher<Input>") == false)
            #expect(ClipboardTextTransform.looksLikeHTML("Optional<Img>") == false)
            #expect(ClipboardTextTransform.looksLikeHTML("Wrapper<Br>") == false)
            #expect(ClipboardTextTransform.looksLikeHTML("Type<HR>") == false)

            #expect(ClipboardTextTransform.looksLikeHTML("Line 1<br>Line 2") == true)
            #expect(ClipboardTextTransform.looksLikeHTML("Line 1<BR/>Line 2") == true)
            #expect(ClipboardTextTransform.looksLikeHTML("foo<input type=\"text\">") == true)
            #expect(ClipboardTextTransform.looksLikeHTML("foo<img src=\"https://example.com/x.png\">") == true)
        }

        @Test
        func htmlToMarkdownDoesNotTreatUnquotedURLTrailingSlashAsSelfClosing() {
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<a href=https://example.com/>Click here</a>")
                == "[Click here](https://example.com/)"
            )
            #expect(
                ClipboardTextTransform.htmlToMarkdown("<script src=https://example.com/>alert(1)</script><p>ok</p>")
                == "ok"
            )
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
            (expr: "0 9 15 * 1", expectedDescription: "At 9:00 AM, on day 15 of the month or on Monday", expectedFieldCount: 5),
            (expr: "0 9 1,15 JAN 1-5", expectedDescription: "At 9:00 AM, on days 1 and 15 of the month or Monday through Friday, only in January", expectedFieldCount: 5),
            (expr: "0 9 L * 5L", expectedDescription: "At 9:00 AM, on the last day of the month or on the last Friday of the month", expectedFieldCount: 5),
            (expr: "0 9 LW * FRI#3", expectedDescription: "At 9:00 AM, on the last weekday of the month or on the 3rd Friday of the month", expectedFieldCount: 5),
            (expr: "0 9 15W * MON,WED", expectedDescription: "At 9:00 AM, on the weekday nearest day 15 of the month or on Monday and Wednesday", expectedFieldCount: 5),
            (expr: "0 9 */10 * 1", expectedDescription: "At 9:00 AM, on days 1, 11, 21, and 31 of the month, only on Monday", expectedFieldCount: 5),
            (expr: "0 9 15 * */3", expectedDescription: "At 9:00 AM, on day 15 of the month, only on Sunday, Wednesday, and Saturday", expectedFieldCount: 5),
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

            let nonMacroKinds: [CronExpression.FieldKind] = [
                .second, .minute, .hour, .dayOfMonth, .month, .dayOfWeek, .year
            ]
            for kind in nonMacroKinds {
                #expect(!kind.localizedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            #expect(Set(nonMacroKinds.map(\.localizedName)).count == nonMacroKinds.count)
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
            "*/15 */5 * * * *",
            "* */5 * * * *",
        ])
        func sixFieldMultiSecondAndMinuteStepDescriptionsIncludeSeconds(expr: String) throws {
            let cron = try #require(CronExpression(expr))
            #expect(cron.includesSecondsField)
            #expect(cron.humanDescription.localizedCaseInsensitiveContains("second"))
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

            let runs = cron.nextRuns(
                after: Self.utcDate(year: 2027, month: 1, day: 1),
                count: 2,
                calendar: Self.utcCalendar
            )
            #expect(runs == [
                Self.utcDate(year: 2027, month: 1, day: 1, hour: 10, minute: 15),
                Self.utcDate(year: 2027, month: 1, day: 4, hour: 10, minute: 15),
            ])
        }

        @Test
        func fieldBreakdownSummariesCoverAllFieldTypesAndEdgeCases() throws {
            let weekdayStep = try #require(CronExpression("*/15 9-17 * * 1-5"))
            #expect(weekdayStep.fields == [
                CronExpression.FieldSummary(kind: .minute, rawToken: "*/15", meaning: "Every 15 minutes", isAtStartup: false),
                CronExpression.FieldSummary(kind: .hour, rawToken: "9-17", meaning: "9:00 AM–5:00 PM", isAtStartup: false),
                CronExpression.FieldSummary(kind: .dayOfMonth, rawToken: "*", meaning: "Every day", isAtStartup: false),
                CronExpression.FieldSummary(kind: .month, rawToken: "*", meaning: "Every month", isAtStartup: false),
                CronExpression.FieldSummary(kind: .dayOfWeek, rawToken: "1-5", meaning: "Monday–Friday", isAtStartup: false),
            ])

            let truncatedSeven = try #require(
                CronExpression("5 0,2,4,6,8,10,12 1,3,5,7,9 ? 1,3,5,7,9 MON,WED 2027,2029,2031,2033,2035")
            )
            #expect(truncatedSeven.fields == [
                CronExpression.FieldSummary(kind: .second, rawToken: "5", meaning: "Second 5", isAtStartup: false),
                CronExpression.FieldSummary(kind: .minute, rawToken: "0,2,4,6,8,10,12", meaning: "Minutes 0, 2, 4, 6, 8, 10…", isAtStartup: false),
                CronExpression.FieldSummary(kind: .hour, rawToken: "1,3,5,7,9", meaning: "1:00 AM, 3:00 AM, 5:00 AM, 7:00 AM…", isAtStartup: false),
                CronExpression.FieldSummary(kind: .dayOfMonth, rawToken: "?", meaning: "Any (unspecified)", isAtStartup: false),
                CronExpression.FieldSummary(kind: .month, rawToken: "1,3,5,7,9", meaning: "January, March, May, July…", isAtStartup: false),
                CronExpression.FieldSummary(kind: .dayOfWeek, rawToken: "MON,WED", meaning: "Monday, Wednesday", isAtStartup: false),
                CronExpression.FieldSummary(kind: .year, rawToken: "2027,2029,2031,2033,2035", meaning: "2027, 2029, 2031, 2033…", isAtStartup: false),
            ])

            let quartzWithYear = try #require(CronExpression("0 9 1-5,L,LW,L-2,15W JAN-MAR ? 2027-2030"))
            #expect(quartzWithYear.fields == [
                CronExpression.FieldSummary(kind: .minute, rawToken: "0", meaning: "Minute 0", isAtStartup: false),
                CronExpression.FieldSummary(kind: .hour, rawToken: "9", meaning: "9:00 AM", isAtStartup: false),
                CronExpression.FieldSummary(
                    kind: .dayOfMonth,
                    rawToken: "1-5,L,LW,L-2,15W",
                    meaning: "Days 1–5, Last day, Last weekday, 2 days before last day, Nearest weekday to day 15",
                    isAtStartup: false
                ),
                CronExpression.FieldSummary(kind: .month, rawToken: "JAN-MAR", meaning: "January–March", isAtStartup: false),
                CronExpression.FieldSummary(kind: .dayOfWeek, rawToken: "?", meaning: "Any (unspecified)", isAtStartup: false),
                CronExpression.FieldSummary(kind: .year, rawToken: "2027-2030", meaning: "2027–2030", isAtStartup: false),
            ])

            let quartzDOW = try #require(CronExpression("0 9 ? * 5L,FRI#3"))
            #expect(quartzDOW.fields[4] == CronExpression.FieldSummary(
                kind: .dayOfWeek,
                rawToken: "5L,FRI#3",
                meaning: "Last Friday, 3rd Friday",
                isAtStartup: false
            ))

            let truncatedDOMAndMonthStep = try #require(CronExpression("0 0 1,3,5,7,9,11,13 */3 *"))
            #expect(truncatedDOMAndMonthStep.fields[2].meaning == "Days 1, 3, 5, 7, 9, 11…")
            #expect(truncatedDOMAndMonthStep.fields[3].meaning == "Every 3 months")
        }

        @Test
        func nextRunsSteppedRangesAndStartSteps() throws {
            let rangeStep = try #require(CronExpression("0-30/10 * * * *"))
            let base = Self.utcDate(year: 2026, month: 12, day: 1, hour: 9, minute: 0)
            #expect(rangeStep.nextRuns(after: base, count: 4, calendar: Self.utcCalendar) == [
                Self.utcDate(year: 2026, month: 12, day: 1, hour: 9, minute: 10),
                Self.utcDate(year: 2026, month: 12, day: 1, hour: 9, minute: 20),
                Self.utcDate(year: 2026, month: 12, day: 1, hour: 9, minute: 30),
                Self.utcDate(year: 2026, month: 12, day: 1, hour: 10, minute: 0),
            ])

            let weekdayStep = try #require(CronExpression("0 9 * * MON-FRI/2"))
            // 2026-12-20 is Sunday -> Mon (21), Wed (23), Fri (25)
            #expect(weekdayStep.nextRuns(after: Self.utcDate(year: 2026, month: 12, day: 20), count: 3, calendar: Self.utcCalendar) == [
                Self.utcDate(year: 2026, month: 12, day: 21, hour: 9),
                Self.utcDate(year: 2026, month: 12, day: 23, hour: 9),
                Self.utcDate(year: 2026, month: 12, day: 25, hour: 9),
            ])

            let startStep = try #require(CronExpression("15/20 * * * *"))
            #expect(startStep.nextRuns(after: base, count: 4, calendar: Self.utcCalendar) == [
                Self.utcDate(year: 2026, month: 12, day: 1, hour: 9, minute: 15),
                Self.utcDate(year: 2026, month: 12, day: 1, hour: 9, minute: 35),
                Self.utcDate(year: 2026, month: 12, day: 1, hour: 9, minute: 55),
                Self.utcDate(year: 2026, month: 12, day: 1, hour: 10, minute: 15),
            ])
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

        @Test(arguments: [
            // December 2026: Mondays are 7, 14, 21, 28; Fridays are 4, 11, 18, 25; the 31st is a Thursday.
            (expr: "0 9 */2 * 1", days: [7, 21]),
            (expr: "0 9 */1 * 1", days: [7, 14]),
            (expr: "0 9 20-31 * */5", days: [20, 25]),
            (expr: "0 9 L * FRI#3", days: [18, 31]),
        ])
        func nextRunsCombineBothDayFieldsAsCronDoes(expr: String, days: [Int]) throws {
            let runs = try #require(CronExpression(expr)).nextRuns(
                after: Self.utcDate(year: 2026, month: 12, day: 1),
                count: days.count,
                calendar: Self.utcCalendar
            )
            #expect(runs == days.map { Self.utcDate(year: 2026, month: 12, day: $0, hour: 9) })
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
            #expect(elapsed < .milliseconds(500))

            let farFutureYear = try #require(CronExpression("0 9 1 1 * 2035"))
            let farRuns = farFutureYear.nextRuns(
                after: Self.utcDate(year: 2026, month: 1, day: 1),
                count: 2,
                calendar: Self.utcCalendar
            )
            #expect(farRuns == [Self.utcDate(year: 2035, month: 1, day: 1, hour: 9)])

            let leapDay = try #require(CronExpression("0 0 29 2 *"))
            let leapRuns = leapDay.nextRuns(
                after: Self.utcDate(year: 2026, month: 1, day: 1),
                count: 3,
                calendar: Self.utcCalendar
            )
            #expect(leapRuns == [
                Self.utcDate(year: 2028, month: 2, day: 29),
                Self.utcDate(year: 2032, month: 2, day: 29),
                Self.utcDate(year: 2036, month: 2, day: 29),
            ])

            let dailyNine = try #require(CronExpression("0 9 * * *"))
            let tokyoTZ = try #require(TimeZone(identifier: "Asia/Tokyo"))
            for identifier in [Calendar.Identifier.buddhist, .japanese] {
                var nonGregorian = Calendar(identifier: identifier)
                nonGregorian.timeZone = tokyoTZ
                let ref = Self.utcDate(year: 2026, month: 12, day: 19, hour: 0, minute: 0) // 09:00 JST
                let runs = dailyNine.nextRuns(after: ref, count: 2, calendar: nonGregorian)
                #expect(runs.count == 2)
                var gregTokyo = Calendar(identifier: .gregorian)
                gregTokyo.timeZone = tokyoTZ
                #expect(runs[0] == gregTokyo.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9)))
                #expect(runs[1] == gregTokyo.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9)))
            }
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

        @Test
        func midnightDSTSpringForwardDoesNotDropNextValidMidnight() throws {
            let daily = try #require(CronExpression("@daily"))
            let havanaTZ = try #require(TimeZone(identifier: "America/Havana"))
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = havanaTZ

            let after = Self.utcDate(year: 2026, month: 3, day: 7, hour: 12)
            let runs = daily.nextRuns(after: after, count: 3, calendar: cal)
            let expectedNextValidMidnight = try #require(cal.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 0, minute: 0, second: 0)))
            #expect(runs.contains(expectedNextValidMidnight))
        }

        @Test
        func wildcardSecondsDescriptionIsConcise() throws {
            let cron = try #require(CronExpression("* 0 9 * * *"))
            #expect(!cron.humanDescription.contains("0, 1, 2"))
            #expect(cron.humanDescription.localizedCaseInsensitiveContains("every second"))
        }
    }
}
