import AppKit
import CryptoKit
import Foundation

enum ClipboardTextTransform: CaseIterable {
  case apTitleCase
  case addBullets
  case addLineNumbers
  case base64Decode
  case base64Encode
  case csvToLines
  case camelCase
  case lowerCase
  case upperCase
  case capitalizeWords
  case dotCase
  case doubleSpaceLines
  case escapeNewlines
  case escapeRegex
  case extractEmails
  case extractNumbers
  case extractURLs
  case htmlDecode
  case htmlEncode
  case hexDecode
  case hexEncode
  case generateUUID
  case indentLines
  case joinLines
  case kebabCase
  case linesToCSV
  case md5Hash
  case naturalSortLines
  case naturalSortLinesDescending
  case numberedList
  case pascalCase
  case quoteEachLine
  case removeAccents
  case removeAllSpacing
  case removeDuplicateLines
  case removeExtraSpaces
  case removeWhitespaces
  case reverseWords
  case reverseLines
  case reverseText
  case sha256Hash
  case screamingSnakeCase
  case sentenceCase
  case shuffleLines
  case slugify
  case smartQuotes
  case snakeCase
  case sortLines
  case sortLinesDescending
  case sortLinesByLength
  case sortLinesByLengthDescending
  case spacesToTabs
  case straightQuotes
  case stripHTMLTags
  case stripMarkdown
  case tabsToSpaces
  case titleCase
  case trimTrailingSpacesAllLines
  case trimLeadingWhitespaces
  case trimTrailingNewlines
  case trimTrailingSpaces
  case urlDecode
  case urlEncode
  case unescapeNewlines
  case unindentLines
  case wrapInBrackets
  case wrapInParentheses
  case wrapInQuotes
  case wrapInSingleQuotes
  case cleanTerminalCommand
  case normalizeWhitespace
  case removeLineBreaks
  case removeEmptyLines
  case trimSurroundingWhitespaces
  case escapeMarkdown
  case unescapeMarkdown
  case csvToMarkdownTable
  case wrapInCodeBlock
  case wrapInInlineCode
  case markdownBlockquote
  case markdownTaskList
  case convertToMarkdown
  case markdownToHTML
  case markdownToRichText
  case cronToHumanReadable

  // Menus and the command palette both list the transforms in the order of
  // their names, in whichever language the app is running in.
  static var sortedCases: [ClipboardTextTransform] {
    allCases.sorted {
      $0.title.compare(
        $1.title,
        options: [.caseInsensitive, .diacriticInsensitive],
        range: nil,
        locale: L10n.currentLocale
      ) == .orderedAscending
    }
  }

  var title: String {
    switch self {
    case .apTitleCase:
      return L10n.string("AP Title Case")
    case .addBullets:
      return L10n.string("Add Bullets")
    case .addLineNumbers:
      return L10n.string("Add Line Numbers")
    case .base64Decode:
      return L10n.string("Base64 Decode")
    case .base64Encode:
      return L10n.string("Base64 Encode")
    case .csvToLines:
      return L10n.string("CSV to Lines")
    case .camelCase:
      return L10n.string("Camel Case")
    case .lowerCase:
      return L10n.string("Lowercase")
    case .upperCase:
      return L10n.string("Uppercase")
    case .capitalizeWords:
      return L10n.string("Capitalize words")
    case .dotCase:
      return L10n.string("Dot Case")
    case .doubleSpaceLines:
      return L10n.string("Double Space Lines")
    case .escapeNewlines:
      return L10n.string("Escape Newlines")
    case .escapeRegex:
      return L10n.string("Escape Regex")
    case .extractEmails:
      return L10n.string("Extract Emails")
    case .extractNumbers:
      return L10n.string("Extract Numbers")
    case .extractURLs:
      return L10n.string("Extract URLs")
    case .htmlDecode:
      return L10n.string("HTML Decode")
    case .htmlEncode:
      return L10n.string("HTML Encode")
    case .hexDecode:
      return L10n.string("Hex Decode")
    case .hexEncode:
      return L10n.string("Hex Encode")
    case .generateUUID:
      return L10n.string("Generate UUID")
    case .indentLines:
      return L10n.string("Indent Lines")
    case .joinLines:
      return L10n.string("Join Lines")
    case .kebabCase:
      return L10n.string("Kebab Case")
    case .linesToCSV:
      return L10n.string("Lines to CSV")
    case .md5Hash:
      return L10n.string("MD5 Hash")
    case .naturalSortLines:
      return L10n.string("Natural Sort Lines")
    case .naturalSortLinesDescending:
      return L10n.string("Natural Sort Lines (Z-A)")
    case .numberedList:
      return L10n.string("Numbered List")
    case .pascalCase:
      return L10n.string("Pascal Case")
    case .quoteEachLine:
      return L10n.string("Quote Each Line")
    case .removeAccents:
      return L10n.string("Remove Accents")
    case .removeAllSpacing:
      return L10n.string("Remove All Spacing")
    case .removeDuplicateLines:
      return L10n.string("Remove Duplicate Lines")
    case .removeExtraSpaces:
      return L10n.string("Remove Extra Spaces")
    case .removeWhitespaces:
      return L10n.string("Remove Whitespaces")
    case .reverseWords:
      return L10n.string("Reverse Words")
    case .reverseLines:
      return L10n.string("Reverse Lines")
    case .reverseText:
      return L10n.string("Reverse Text")
    case .sha256Hash:
      return L10n.string("SHA256 Hash")
    case .screamingSnakeCase:
      return L10n.string("Screaming Snake Case")
    case .sentenceCase:
      return L10n.string("Sentence Case")
    case .shuffleLines:
      return L10n.string("Shuffle Lines")
    case .slugify:
      return L10n.string("Slugify")
    case .smartQuotes:
      return L10n.string("Smart Quotes")
    case .snakeCase:
      return L10n.string("Snake Case")
    case .sortLines:
      return L10n.string("Sort Lines")
    case .sortLinesDescending:
      return L10n.string("Sort Lines (Z-A)")
    case .sortLinesByLength:
      return L10n.string("Sort Lines by Length")
    case .sortLinesByLengthDescending:
      return L10n.string("Sort Lines by Length (long first)")
    case .spacesToTabs:
      return L10n.string("Spaces to Tabs")
    case .straightQuotes:
      return L10n.string("Straight Quotes")
    case .stripHTMLTags:
      return L10n.string("Strip HTML Tags")
    case .stripMarkdown:
      return L10n.string("Strip Markdown")
    case .tabsToSpaces:
      return L10n.string("Tabs to Spaces")
    case .titleCase:
      return L10n.string("Title Case")
    case .trimTrailingSpacesAllLines:
      return L10n.string("Trim Trailing Spaces All Lines")
    case .trimLeadingWhitespaces:
      return L10n.string("Trim Leading Whitespaces")
    case .trimTrailingNewlines:
      return L10n.string("Trim Trailing Newlines")
    case .trimTrailingSpaces:
      return L10n.string("Trim Trailing Spaces")
    case .urlDecode:
      return L10n.string("URL Decode")
    case .urlEncode:
      return L10n.string("URL Encode")
    case .unescapeNewlines:
      return L10n.string("Unescape Newlines")
    case .unindentLines:
      return L10n.string("Unindent Lines")
    case .wrapInBrackets:
      return L10n.string("Wrap in Brackets")
    case .wrapInParentheses:
      return L10n.string("Wrap in Parentheses")
    case .wrapInQuotes:
      return L10n.string("Wrap in Quotes")
    case .wrapInSingleQuotes:
      return L10n.string("Wrap in Single Quotes")
    case .cleanTerminalCommand:
      return L10n.string("Clean Terminal Command")
    case .normalizeWhitespace:
      return L10n.string("Normalize Whitespace")
    case .removeLineBreaks:
      return L10n.string("Remove Line Breaks")
    case .removeEmptyLines:
      return L10n.string("Remove Empty Lines")
    case .trimSurroundingWhitespaces:
      return L10n.string("Trim Surrounding Whitespaces")
    case .escapeMarkdown:
      return L10n.string("Escape Markdown")
    case .unescapeMarkdown:
      return L10n.string("Unescape Markdown")
    case .csvToMarkdownTable:
      return L10n.string("CSV to Markdown Table")
    case .wrapInCodeBlock:
      return L10n.string("Wrap in Code Block")
    case .wrapInInlineCode:
      return L10n.string("Wrap in Inline Code")
    case .markdownBlockquote:
      return L10n.string("Markdown Blockquote")
    case .markdownTaskList:
      return L10n.string("Markdown Task List")
    case .convertToMarkdown:
      return L10n.string("Convert to Markdown")
    case .markdownToHTML:
      return L10n.string("Markdown to HTML")
    case .markdownToRichText:
      return L10n.string("Markdown to Rich Text")
    case .cronToHumanReadable:
      return L10n.string("Cron to Human Readable")
    }
  }

  var description: String {
    switch self {
    case .apTitleCase:
      return L10n.string("Title case with lowercase minor words (AP style).")
    case .addBullets:
      return L10n.string("Convert comma-separated or line-separated text to bullet points.")
    case .addLineNumbers:
      return L10n.string("Prefix each line with a number.")
    case .base64Decode:
      return L10n.string("Decode Base64 to text.")
    case .base64Encode:
      return L10n.string("Encode text to Base64.")
    case .csvToLines:
      return L10n.string("Convert comma separated to line separated.")
    case .camelCase:
      return L10n.string("Convert to camelCase.")
    case .lowerCase:
      return L10n.string("Convert all text to lowercase.")
    case .upperCase:
      return L10n.string("Convert all text to uppercase.")
    case .capitalizeWords:
      return L10n.string("Capitalize the first letter of each word.")
    case .dotCase:
      return L10n.string("Convert to dot.case.")
    case .doubleSpaceLines:
      return L10n.string("Add blank line between each line.")
    case .escapeNewlines:
      return L10n.string("Convert newlines to \\n literal.")
    case .escapeRegex:
      return L10n.string("Escape special regex characters.")
    case .extractEmails:
      return L10n.string("Extract all email addresses.")
    case .extractNumbers:
      return L10n.string("Extract all numbers from text.")
    case .extractURLs:
      return L10n.string("Extract all URLs from text.")
    case .htmlDecode:
      return L10n.string("Decode HTML entities to characters.")
    case .htmlEncode:
      return L10n.string("Encode special characters for HTML.")
    case .hexDecode:
      return L10n.string("Convert hexadecimal to text.")
    case .hexEncode:
      return L10n.string("Convert text to hexadecimal.")
    case .generateUUID:
      return L10n.string("Replace text with a new UUID.")
    case .indentLines:
      return L10n.string("Add 4 spaces to the start of each line.")
    case .joinLines:
      return L10n.string("Combine all lines with comma separator.")
    case .kebabCase:
      return L10n.string("Convert to kebab-case.")
    case .linesToCSV:
      return L10n.string("Convert line separated to comma separated.")
    case .md5Hash:
      return L10n.string("Generate MD5 hash of the text.")
    case .naturalSortLines:
      return L10n.string("Sort lines naturally (1, 2, 10 not 1, 10, 2).")
    case .naturalSortLinesDescending:
      return L10n.string("Sort lines naturally in reverse order.")
    case .numberedList:
      return L10n.string("Convert lines to numbered list.")
    case .pascalCase:
      return L10n.string("Convert to PascalCase.")
    case .quoteEachLine:
      return L10n.string("Wrap each line in double quotes.")
    case .removeAccents:
      return L10n.string("Convert accented characters to plain ASCII.")
    case .removeAllSpacing:
      return L10n.string("Collapse all whitespace including line breaks into single space.")
    case .removeDuplicateLines:
      return L10n.string("Keep only unique lines.")
    case .removeExtraSpaces:
      return L10n.string("Collapse multiple spaces into one, preserve line breaks.")
    case .removeWhitespaces:
      return L10n.string("Remove all spaces and whitespace characters.")
    case .reverseWords:
      return L10n.string("Reverse the order of words.")
    case .reverseLines:
      return L10n.string("Reverse the order of lines.")
    case .reverseText:
      return L10n.string("Reverse the entire text.")
    case .sha256Hash:
      return L10n.string("Generate SHA256 hash of the text.")
    case .screamingSnakeCase:
      return L10n.string("Convert to SCREAMING_SNAKE_CASE.")
    case .sentenceCase:
      return L10n.string("Capitalize the first letter of each sentence.")
    case .shuffleLines:
      return L10n.string("Randomize the order of lines.")
    case .slugify:
      return L10n.string("Convert to URL-friendly slug.")
    case .smartQuotes:
      return L10n.string("Convert straight quotes to curly quotes.")
    case .snakeCase:
      return L10n.string("Convert to snake_case.")
    case .sortLines:
      return L10n.string("Sort lines alphabetically.")
    case .sortLinesDescending:
      return L10n.string("Sort lines reverse alphabetically.")
    case .sortLinesByLength:
      return L10n.string("Sort lines from shortest to longest.")
    case .sortLinesByLengthDescending:
      return L10n.string("Sort lines from longest to shortest.")
    case .spacesToTabs:
      return L10n.string("Convert 4 spaces to tabs.")
    case .straightQuotes:
      return L10n.string("Convert smart typography to ASCII equivalents (quotes, dashes, ellipsis).")
    case .stripHTMLTags:
      return L10n.string("Remove all HTML markup.")
    case .stripMarkdown:
      return L10n.string("Remove Markdown formatting.")
    case .tabsToSpaces:
      return L10n.string("Convert tabs to 4 spaces.")
    case .titleCase:
      return L10n.string("Capitalize first letter of each word (proper title case).")
    case .trimTrailingSpacesAllLines:
      return L10n.string("Remove trailing spaces from every line.")
    case .trimLeadingWhitespaces:
      return L10n.string("Remove whitespace from start of each line.")
    case .trimTrailingNewlines:
      return L10n.string("Remove newlines from start and end.")
    case .trimTrailingSpaces:
      return L10n.string("Remove spaces from start and end of text.")
    case .urlDecode:
      return L10n.string("Decode URL-encoded text.")
    case .urlEncode:
      return L10n.string("Encode text for URLs.")
    case .unescapeNewlines:
      return L10n.string("Convert \\n literals to actual newlines.")
    case .unindentLines:
      return L10n.string("Remove leading spaces or tab from each line.")
    case .wrapInBrackets:
      return L10n.string("Surround text with square brackets.")
    case .wrapInParentheses:
      return L10n.string("Surround text with parentheses.")
    case .wrapInQuotes:
      return L10n.string("Surround text with double quotes.")
    case .wrapInSingleQuotes:
      return L10n.string("Surround text with single quotes.")
    case .cleanTerminalCommand:
      return L10n.string("Remove prompts and terminal formatting from commands.")
    case .normalizeWhitespace:
      return L10n.string("Collapse repeated whitespace into single spaces.")
    case .removeLineBreaks:
      return L10n.string("Join lines into a single line of text.")
    case .removeEmptyLines:
      return L10n.string("Collapse consecutive empty lines into one.")
    case .trimSurroundingWhitespaces:
      return L10n.string("Remove whitespace from the beginning and end.")
    case .escapeMarkdown:
      return L10n.string("Escape special Markdown characters with backslashes.")
    case .unescapeMarkdown:
      return L10n.string("Remove backslash escapes from Markdown characters.")
    case .csvToMarkdownTable:
      return L10n.string("Convert CSV or TSV rows into a Markdown table.")
    case .wrapInCodeBlock:
      return L10n.string("Wrap the text in a fenced Markdown code block.")
    case .wrapInInlineCode:
      return L10n.string("Wrap the text in Markdown inline code backticks.")
    case .markdownBlockquote:
      return L10n.string("Add a Markdown blockquote prefix to each line.")
    case .markdownTaskList:
      return L10n.string("Add a Markdown task list checkbox to each line.")
    case .convertToMarkdown:
      return L10n.string("Convert rich text or HTML into Markdown.")
    case .markdownToHTML:
      return L10n.string("Convert Markdown into HTML markup.")
    case .markdownToRichText:
      return L10n.string("Convert Markdown into formatted rich text.")
    case .cronToHumanReadable:
      return L10n.string("Convert a cron schedule expression into human-readable text.")
    }
  }

  func apply(to text: String) -> String {
    switch self {
    case .apTitleCase:
      return Self.apTitleCase(text)
    case .addBullets:
      return Self.listItems(from: text).map { "- \($0)" }.joined(separator: "\n")
    case .addLineNumbers:
      return Self.lines(in: text).enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    case .base64Decode:
      return Self.base64Decoded(text)
    case .base64Encode:
      return Data(text.utf8).base64EncodedString()
    case .csvToLines:
      return Self.commaSeparatedItems(from: text).joined(separator: "\n")
    case .camelCase:
      return Self.camelCase(text)
    case .lowerCase:
      return text.localizedLowercase
    case .upperCase:
      return text.localizedUppercase
    case .capitalizeWords:
      return Self.words(in: text).map { Self.capitalizedWord($0) }.joined(separator: " ")
    case .dotCase:
      return Self.words(in: text).map { $0.localizedLowercase }.joined(separator: ".")
    case .doubleSpaceLines:
      return Self.lines(in: text).joined(separator: "\n\n")
    case .escapeNewlines:
      return text.replacingOccurrences(of: "\n", with: "\\n")
    case .escapeRegex:
      return Self.escapeRegex(text)
    case .extractEmails:
      return Self.matches(in: text, pattern: #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, options: [.caseInsensitive])
        .joined(separator: "\n")
    case .extractNumbers:
      return Self.matches(in: text, pattern: #"(?:(?<![\p{L}\p{N}.-])-)?(?:\d+(?:\.\d+)?|(?<![\p{N}.])\.\d+)"#)
        .joined(separator: "\n")
    case .extractURLs:
      return Self.matches(in: text, pattern: #"https?://[^\s<>"']+|www\.[^\s<>"']+"#, options: [.caseInsensitive])
        .joined(separator: "\n")
    case .htmlDecode:
      return Self.decodeHTMLEntities(text)
    case .htmlEncode:
      return Self.htmlEncoded(text)
    case .hexDecode:
      return Self.hexDecoded(text)
    case .hexEncode:
      return Data(text.utf8).map { String(format: "%02x", $0) }.joined()
    case .generateUUID:
      return UUID().uuidString
    case .indentLines:
      return Self.lines(in: text).map { "    \($0)" }.joined(separator: "\n")
    case .joinLines:
      return Self.lines(in: text).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
    case .kebabCase:
      return Self.words(in: text).map { $0.localizedLowercase }.joined(separator: "-")
    case .linesToCSV:
      return Self.lines(in: text).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
    case .md5Hash:
      return Self.md5Hash(text)
    case .naturalSortLines:
      return Self.lines(in: text).sorted { $0.localizedStandardCompare($1) == .orderedAscending }.joined(separator: "\n")
    case .naturalSortLinesDescending:
      return Self.lines(in: text).sorted { $0.localizedStandardCompare($1) == .orderedDescending }.joined(separator: "\n")
    case .numberedList:
      return Self.lines(in: text).enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    case .pascalCase:
      return Self.words(in: text).map { Self.capitalizedWord($0) }.joined()
    case .quoteEachLine:
      return Self.lines(in: text).map { "\"\($0)\"" }.joined(separator: "\n")
    case .removeAccents:
      return Self.removingAccents(from: text)
    case .removeAllSpacing:
      return Self.collapsingWhitespace(in: text).trimmingCharacters(in: .whitespacesAndNewlines)
    case .removeDuplicateLines:
      return Self.removingDuplicateLines(from: text)
    case .removeExtraSpaces:
      return Self.removingExtraSpaces(from: text)
    case .removeWhitespaces:
      return String(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
    case .reverseWords:
      return text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.reversed().joined(separator: " ")
    case .reverseLines:
      return Self.lines(in: text).reversed().joined(separator: "\n")
    case .reverseText:
      return String(text.reversed())
    case .sha256Hash:
      return Self.sha256Hash(text)
    case .screamingSnakeCase:
      return Self.words(in: text).map { $0.localizedUppercase }.joined(separator: "_")
    case .sentenceCase:
      return Self.sentenceCase(text)
    case .shuffleLines:
      return Self.lines(in: text).shuffled().joined(separator: "\n")
    case .slugify:
      return Self.slugify(text)
    case .smartQuotes:
      return Self.smartQuotes(text)
    case .snakeCase:
      return Self.words(in: text).map { $0.localizedLowercase }.joined(separator: "_")
    case .sortLines:
      return Self.lines(in: text).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.joined(separator: "\n")
    case .sortLinesDescending:
      return Self.lines(in: text).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedDescending }.joined(separator: "\n")
    case .sortLinesByLength:
      return Self.lines(in: text).sorted { $0.count == $1.count ? $0 < $1 : $0.count < $1.count }.joined(separator: "\n")
    case .sortLinesByLengthDescending:
      return Self.lines(in: text).sorted { $0.count == $1.count ? $0 > $1 : $0.count > $1.count }.joined(separator: "\n")
    case .spacesToTabs:
      return text.replacingOccurrences(of: "    ", with: "\t")
    case .straightQuotes:
      return Self.straightQuotes(text)
    case .stripHTMLTags:
      return Self.replacingMatches(in: text, pattern: #"<[^>]+>"#, with: "")
    case .stripMarkdown:
      return Self.stripMarkdown(text)
    case .tabsToSpaces:
      return text.replacingOccurrences(of: "\t", with: "    ")
    case .titleCase:
      return Self.words(in: text).map { Self.capitalizedWord($0) }.joined(separator: " ")
    case .trimTrailingSpacesAllLines:
      return Self.lines(in: text).map { Self.trimmingTrailingWhitespaces(from: $0) }.joined(separator: "\n")
    case .trimLeadingWhitespaces:
      return Self.lines(in: text).map { Self.trimmingLeadingWhitespaces(from: $0) }.joined(separator: "\n")
    case .trimTrailingNewlines:
      return text.trimmingCharacters(in: .newlines)
    case .trimTrailingSpaces:
      return text.trimmingCharacters(in: .whitespaces)
    case .urlDecode:
      return text.removingPercentEncoding ?? text
    case .urlEncode:
      return text.addingPercentEncoding(withAllowedCharacters: Self.urlAllowedCharacters) ?? text
    case .unescapeNewlines:
      return text.replacingOccurrences(of: "\\n", with: "\n")
    case .unindentLines:
      return Self.lines(in: text).map { Self.unindentedLine($0) }.joined(separator: "\n")
    case .wrapInBrackets:
      return "[\(text)]"
    case .wrapInParentheses:
      return "(\(text))"
    case .wrapInQuotes:
      return "\"\(text)\""
    case .wrapInSingleQuotes:
      return "'\(text)'"
    case .cleanTerminalCommand:
      return Self.cleanTerminalCommand(text)
    case .normalizeWhitespace:
      return Self.collapsingWhitespace(in: text).trimmingCharacters(in: .whitespacesAndNewlines)
    case .removeLineBreaks:
      return Self.removeLineBreaks(from: text)
    case .removeEmptyLines:
      return Self.collapsingEmptyLines(in: text)
    case .trimSurroundingWhitespaces:
      return text.trimmingCharacters(in: .whitespacesAndNewlines)
    case .escapeMarkdown:
      return Self.escapeMarkdown(text)
    case .unescapeMarkdown:
      return Self.unescapeMarkdown(text)
    case .csvToMarkdownTable:
      return Self.csvToMarkdownTable(text)
    case .wrapInCodeBlock:
      return Self.wrapInCodeBlock(text)
    case .wrapInInlineCode:
      return Self.wrapInInlineCode(text)
    case .markdownBlockquote:
      return Self.markdownBlockquote(text)
    case .markdownTaskList:
      return Self.markdownTaskList(text)
    case .convertToMarkdown:
      return Self.convertToMarkdown(text)
    case .markdownToHTML:
      return Self.markdownToHTML(text)
    case .markdownToRichText:
      let plainText = Self.markdownToRTFData(text).plainText
      return plainText.isEmpty ? Self.stripMarkdown(text) : plainText
    case .cronToHumanReadable:
      return Self.cronToHumanReadable(text)
    }
  }

  private static let urlAllowedCharacters: CharacterSet = {
    var characters = CharacterSet.alphanumerics
    characters.insert(charactersIn: "-._~")
    return characters
  }()

  private nonisolated static func lines(in text: String) -> [String] {
    text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .components(separatedBy: "\n")
  }

  private static func listItems(from text: String) -> [String] {
    lines(in: text)
      .flatMap { commaSeparatedItems(from: $0) }
      .filter { !$0.isEmpty }
  }

  private static func commaSeparatedItems(from text: String) -> [String] {
    text
      .components(separatedBy: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  private static func words(in text: String) -> [String] {
    let separatedAcronyms = text.replacingOccurrences(
      of: #"([\p{Lu}]+)([\p{Lu}][\p{Ll}])"#,
      with: "$1 $2",
      options: .regularExpression
    )
    let separatedCamelCase = separatedAcronyms.replacingOccurrences(
      of: #"([\p{Ll}\p{Nd}])([\p{Lu}])"#,
      with: "$1 $2",
      options: .regularExpression
    )

    return matches(in: separatedCamelCase, pattern: #"[\p{L}\p{N}]+"#)
  }

  private static func capitalizedWord(_ word: String) -> String {
    guard let first = word.first else {
      return word
    }

    return String(first).localizedUppercase + word.dropFirst().localizedLowercase
  }

  private static func camelCase(_ text: String) -> String {
    let tokens = words(in: text)
    guard let first = tokens.first else {
      return ""
    }

    return first.localizedLowercase + tokens.dropFirst().map { Self.capitalizedWord($0) }.joined()
  }

  private static func apTitleCase(_ text: String) -> String {
    let minorWords: Set<String> = [
      "a", "an", "and", "as", "at", "but", "by", "for", "in", "nor", "of", "on", "or", "per", "the", "to", "vs", "via"
    ]
    let tokens = words(in: text)

    return tokens.enumerated().map { index, word in
      let lowercased = word.localizedLowercase
      if index > 0, index < tokens.count - 1, minorWords.contains(lowercased) {
        return lowercased
      }

      return capitalizedWord(word)
    }
    .joined(separator: " ")
  }

  private static func base64Decoded(_ text: String) -> String {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let data = Data(base64Encoded: trimmed, options: [.ignoreUnknownCharacters]),
          let decoded = String(data: data, encoding: .utf8) else {
      return text
    }

    return decoded
  }

  private static func hexDecoded(_ text: String) -> String {
    let hexCharacters = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
    let cleaned = String(text.unicodeScalars.filter { hexCharacters.contains($0) })
    guard !cleaned.isEmpty, cleaned.count.isMultiple(of: 2) else {
      return text
    }

    var bytes: [UInt8] = []
    var index = cleaned.startIndex
    while index < cleaned.endIndex {
      let nextIndex = cleaned.index(index, offsetBy: 2)
      guard let byte = UInt8(cleaned[index..<nextIndex], radix: 16) else {
        return text
      }

      bytes.append(byte)
      index = nextIndex
    }

    return String(data: Data(bytes), encoding: .utf8) ?? text
  }

  private static func md5Hash(_ text: String) -> String {
    Insecure.MD5.hash(data: Data(text.utf8))
      .map { String(format: "%02x", $0) }
      .joined()
  }

  private static func sha256Hash(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8))
      .map { String(format: "%02x", $0) }
      .joined()
  }

  private static func removingAccents(from text: String) -> String {
    text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
  }

  private static func slugify(_ text: String) -> String {
    let ascii = removingAccents(from: text).localizedLowercase
    let slug = replacingMatches(in: ascii, pattern: #"[^a-z0-9]+"#, with: "-")
    return slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
  }

  private static func removingDuplicateLines(from text: String) -> String {
    var seen = Set<String>()
    return lines(in: text).filter { seen.insert($0).inserted }.joined(separator: "\n")
  }

  private static func removingExtraSpaces(from text: String) -> String {
    lines(in: text)
      .map { replacingMatches(in: $0, pattern: #"[ \t]+"#, with: " ").trimmingCharacters(in: .whitespaces) }
      .joined(separator: "\n")
  }

  private static func trimmingLeadingWhitespaces(from line: String) -> String {
    var result = line
    while let first = result.unicodeScalars.first, CharacterSet.whitespaces.contains(first) {
      result.removeFirst()
    }

    return result
  }

  private nonisolated static func trimmingTrailingWhitespaces(from line: String) -> String {
    var result = line
    while let last = result.unicodeScalars.last, CharacterSet.whitespaces.contains(last) {
      result.removeLast()
    }

    return result
  }

  private static func collapsingEmptyLines(in text: String) -> String {
    var previousLineWasEmpty = false
    var result: [String] = []

    for line in lines(in: text) {
      let isEmpty = line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      if isEmpty, previousLineWasEmpty {
        continue
      }

      result.append(isEmpty ? "" : line)
      previousLineWasEmpty = isEmpty
    }

    return result.joined(separator: "\n")
  }

  private static func escapeRegex(_ text: String) -> String {
    var result = ""
    let specialCharacters = Set("\\.^$*+?()[]{}|")

    for character in text {
      if specialCharacters.contains(character) {
        result.append("\\")
      }

      result.append(character)
    }

    return result
  }

  private nonisolated static func htmlEncoded(_ text: String) -> String {
    text
      .replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "\"", with: "&quot;")
      .replacingOccurrences(of: "'", with: "&#39;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
  }

  private nonisolated static let htmlNamedEntities: [String: String] = [
    "nbsp": "\u{00A0}",
    "mdash": "—",
    "ndash": "–",
    "hellip": "…",
    "copy": "©",
    "reg": "®",
    "trade": "™",
    "lsquo": "‘",
    "rsquo": "’",
    "ldquo": "“",
    "rdquo": "”",
    "bull": "•",
    "quot": "\"",
    "apos": "'",
    "lt": "<",
    "gt": ">",
    "amp": "&",
    "colon": ":",
    "Tab": "\t",
    "tab": "\t",
    "NewLine": "\n",
    "newline": "\n"
  ]

  private nonisolated static let htmlEntityRegex: NSRegularExpression? = try? NSRegularExpression(
    pattern: #"&(?:#([0-9]+)|#[xX]([0-9a-fA-F]+)|([A-Za-z][A-Za-z0-9]*));"#
  )

  nonisolated static func decodeHTMLEntities(_ text: String) -> String {
    // Single pass: every entity is decoded exactly once, so the output of one
    // decode (e.g. the "&lt;" in "&#38;lt;") is never decoded again.
    guard text.contains("&"),
          let regex = htmlEntityRegex else {
      return text
    }

    let nsText = text as NSString
    var result = ""
    var cursor = 0
    for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
      let replacement: String?
      if match.range(at: 1).location != NSNotFound {
        replacement = htmlEntityScalar(nsText.substring(with: match.range(at: 1)), radix: 10)
      } else if match.range(at: 2).location != NSNotFound {
        replacement = htmlEntityScalar(nsText.substring(with: match.range(at: 2)), radix: 16)
      } else {
        replacement = htmlNamedEntities[nsText.substring(with: match.range(at: 3))]
      }

      guard let replacement else {
        continue
      }

      result += nsText.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
      result += replacement
      cursor = match.range.location + match.range.length
    }

    result += nsText.substring(from: cursor)
    return result
  }

  private nonisolated static func htmlEntityScalar(_ digits: String, radix: Int) -> String? {
    guard let value = UInt32(digits, radix: radix), let scalar = UnicodeScalar(value) else {
      return nil
    }

    return String(scalar)
  }

  private static func smartQuotes(_ text: String) -> String {
    var result = ""
    var nextDoubleQuoteIsOpening = true
    var nextSingleQuoteIsOpening = true

    for character in text {
      switch character {
      case "\"":
        result.append(nextDoubleQuoteIsOpening ? "“" : "”")
        nextDoubleQuoteIsOpening.toggle()
      case "'":
        result.append(nextSingleQuoteIsOpening ? "‘" : "’")
        nextSingleQuoteIsOpening.toggle()
      default:
        result.append(character)
      }
    }

    return result
  }

  private static func straightQuotes(_ text: String) -> String {
    text
      .replacingOccurrences(of: "“", with: "\"")
      .replacingOccurrences(of: "”", with: "\"")
      .replacingOccurrences(of: "„", with: "\"")
      .replacingOccurrences(of: "«", with: "\"")
      .replacingOccurrences(of: "»", with: "\"")
      .replacingOccurrences(of: "‘", with: "'")
      .replacingOccurrences(of: "’", with: "'")
      .replacingOccurrences(of: "‚", with: "'")
      .replacingOccurrences(of: "–", with: "-")
      .replacingOccurrences(of: "—", with: "-")
      .replacingOccurrences(of: "…", with: "...")
  }

  private nonisolated static func stripMarkdown(_ text: String) -> String {
    var result = text
    result = replacingMatches(in: result, pattern: #"!\[([^\]]*)\]\([^)]+\)"#, with: "$1")
    result = replacingMatches(in: result, pattern: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1")
    result = replacingMatches(in: result, pattern: #"(?m)^\s{0,3}#{1,6}\s*"#, with: "")
    result = replacingMatches(in: result, pattern: #"(?m)^\s*>\s?"#, with: "")
    result = replacingMatches(in: result, pattern: #"(?m)^\s*[-*+]\s+"#, with: "")
    result = replacingMatches(in: result, pattern: #"(?m)^\s*\d+\.\s+"#, with: "")
    result = replacingMatches(in: result, pattern: #"`{1,3}"#, with: "")
    result = replacingMatches(in: result, pattern: #"\*{1,3}([^\n*]+?)\*{1,3}"#, with: "$1")
    result = replacingMatches(in: result, pattern: #"(?<![\p{L}\p{N}])_{1,3}([^\n_]+?)_{1,3}(?![\p{L}\p{N}])"#, with: "$1")
    result = replacingMatches(in: result, pattern: #"~~([^\n~]+?)~~"#, with: "$1")
    return result
  }

  private static func unindentedLine(_ line: String) -> String {
    if line.hasPrefix("    ") {
      return String(line.dropFirst(4))
    }

    if line.hasPrefix("\t") || line.hasPrefix(" ") {
      return String(line.dropFirst())
    }

    return line
  }

  private static func matches(in text: String, pattern: String, options: NSRegularExpression.Options = []) -> [String] {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
      return []
    }

    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    return regex.matches(in: text, range: range).compactMap { match in
      guard let range = Range(match.range, in: text) else {
        return nil
      }

      return String(text[range])
    }
  }

  private nonisolated static func replacingMatches(in text: String, pattern: String, with replacement: String) -> String {
    guard let regex = try? NSRegularExpression(pattern: pattern) else {
      return text
    }

    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    return regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
  }

  private static func sentenceCase(_ text: String) -> String {
    var result = ""
    var shouldCapitalizeNextLetter = true

    for character in text.localizedLowercase {
      let string = String(character)
      if shouldCapitalizeNextLetter, string.rangeOfCharacter(from: .letters) != nil {
        result += string.localizedUppercase
        shouldCapitalizeNextLetter = false
      } else {
        result += string
      }

      if ".!?\n".contains(character) {
        shouldCapitalizeNextLetter = true
      }
    }

    return result
  }

  private static func cleanTerminalCommand(_ text: String) -> String {
    let normalizedText = text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let lines = removingANSIEscapeSequences(from: normalizedText)
      .components(separatedBy: "\n")

    let segments = lines.compactMap { rawLine -> String? in
      var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
      line = removingTerminalGutter(from: line)
      line = removingShellPrompt(from: line)
      line = line.trimmingCharacters(in: .whitespacesAndNewlines)

      guard !line.isEmpty else {
        return nil
      }

      if line.hasSuffix("\\") {
        line.removeLast()
        line = line.trimmingCharacters(in: .whitespacesAndNewlines)
      }

      return line.isEmpty ? nil : line
    }

    return collapsingWhitespace(in: segments.joined(separator: " "))
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func removeLineBreaks(from text: String) -> String {
    text
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .joined(separator: " ")
  }

  private nonisolated static func collapsingWhitespace(in text: String) -> String {
    text
      .components(separatedBy: .whitespacesAndNewlines)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
  }

  private static func removingTerminalGutter(from line: String) -> String {
    var result = line
    while let first = result.first, "│┃║▏▎▌▐>".contains(first) {
      result.removeFirst()
      result = result.trimmingCharacters(in: .whitespaces)
    }
    return result
  }

  private static func removingShellPrompt(from line: String) -> String {
    let patterns = [
      #"^\s*(?:[$#%❯➜])\s+(.+)$"#,
      #"^\s*[^ \t\n]+@[^ \t\n]+\s+.+?[$#%]\s+(.+)$"#,
      #"^\s*[^ \t\n]+(?:\s+[^ \t\n]+)?\s+[$#%]\s+(.+)$"#
    ]

    for pattern in patterns {
      if let match = firstCapture(in: line, pattern: pattern) {
        return match
      }
    }

    return line
  }

  private static func removingANSIEscapeSequences(from text: String) -> String {
    text.replacingOccurrences(
      of: "\u{001B}\\[[0-?]*[ -/]*[@-~]",
      with: "",
      options: .regularExpression
    )
  }

  private static func firstCapture(in text: String, pattern: String) -> String? {
    guard let regex = try? NSRegularExpression(pattern: pattern) else {
      return nil
    }

    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    guard let match = regex.firstMatch(in: text, range: range),
          match.numberOfRanges > 1,
          let captureRange = Range(match.range(at: 1), in: text) else {
      return nil
    }

    return String(text[captureRange])
  }

  private nonisolated static let markdownEscapableCharacters: Set<Character> = Set(#"\`*_{}[]<>()#+-.!|~"#)

  nonisolated static func backtickRunLengths(in text: String) -> Set<Int> {
    var lengths: Set<Int> = []
    var currentRun = 0
    for character in text {
      if character == "`" {
        currentRun += 1
      } else if currentRun > 0 {
        lengths.insert(currentRun)
        currentRun = 0
      }
    }
    if currentRun > 0 {
      lengths.insert(currentRun)
    }
    return lengths
  }

  nonisolated static func formatMarkdownTable(rows: [[String]]) -> String {
    let maxColumns = rows.map(\.count).max() ?? 0
    guard maxColumns > 0 else {
      return ""
    }

    let cappedColumns = rows.count * maxColumns > 500_000
      ? max(1, 500_000 / rows.count)
      : maxColumns

    func formattedRow(_ row: [String]) -> String {
      var cells: [String] = []
      cells.reserveCapacity(cappedColumns)
      for columnIndex in 0..<cappedColumns {
        let rawCell = columnIndex < row.count ? row[columnIndex] : ""
        let normalizedCell = rawCell
          .replacingOccurrences(of: "\r\n", with: " ")
          .replacingOccurrences(of: "\r", with: " ")
          .replacingOccurrences(of: "\n", with: " ")
          .replacingOccurrences(of: "|", with: "\\|")
        cells.append(normalizedCell)
      }
      return "| " + cells.joined(separator: " | ") + " |"
    }

    let headerLine = formattedRow(rows[0])
    let separatorLine = "| " + Array(repeating: "---", count: cappedColumns).joined(separator: " | ") + " |"
    var outputLines = [headerLine, separatorLine]
    outputLines.reserveCapacity(rows.count + 1)
    for row in rows.dropFirst() {
      outputLines.append(formattedRow(row))
    }
    return outputLines.joined(separator: "\n")
  }

  private nonisolated static func escapeMarkdown(_ text: String) -> String {
    var result = ""
    result.reserveCapacity(text.count)
    for character in text {
      if markdownEscapableCharacters.contains(character) {
        result.append("\\")
      }
      result.append(character)
    }
    return result
  }

  private nonisolated static func unescapeMarkdown(_ text: String) -> String {
    var result = ""
    result.reserveCapacity(text.count)
    var index = text.startIndex
    while index < text.endIndex {
      let character = text[index]
      if character == "\\" {
        let nextIndex = text.index(after: index)
        if nextIndex < text.endIndex, markdownEscapableCharacters.contains(text[nextIndex]) {
          result.append(text[nextIndex])
          index = text.index(after: nextIndex)
          continue
        }
      }
      result.append(character)
      index = text.index(after: index)
    }
    return result
  }

  private nonisolated static func csvToMarkdownTable(_ text: String) -> String {
    let nonEmptyLines = lines(in: text).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    guard !nonEmptyLines.isEmpty else {
      return ""
    }

    let isTSV = nonEmptyLines.contains { $0.contains("\t") }
    let rows: [[String]]
    if isTSV {
      rows = nonEmptyLines.map {
        $0.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
      }
    } else {
      rows = nonEmptyLines.map { parseCSVRow($0) }
    }

    return formatMarkdownTable(rows: rows)
  }

  private nonisolated static func parseCSVRow(_ line: String) -> [String] {
    var fields: [String] = []
    var current = ""
    var inQuotes = false
    var atFieldStart = true
    var closedQuotedField = false
    var index = line.startIndex

    while index < line.endIndex {
      let character = line[index]
      if inQuotes {
        if character == "\"" {
          let nextIndex = line.index(after: index)
          if nextIndex < line.endIndex, line[nextIndex] == "\"" {
            current.append("\"")
            index = line.index(after: nextIndex)
            continue
          } else {
            inQuotes = false
            closedQuotedField = true
          }
        } else {
          current.append(character)
        }
      } else {
        if character == "\"", atFieldStart, !closedQuotedField {
          current.removeAll(keepingCapacity: true)
          inQuotes = true
          atFieldStart = false
        } else if character == "," {
          fields.append(current.trimmingCharacters(in: .whitespaces))
          current.removeAll(keepingCapacity: true)
          atFieldStart = true
          closedQuotedField = false
        } else {
          if !character.unicodeScalars.allSatisfy(CharacterSet.whitespaces.contains) {
            atFieldStart = false
          }
          current.append(character)
        }
      }
      index = line.index(after: index)
    }

    fields.append(current.trimmingCharacters(in: .whitespaces))
    return fields
  }

  private nonisolated static func wrapInCodeBlock(_ text: String) -> String {
    let normalized = lines(in: text).joined(separator: "\n")
    let maxRun = backtickRunLengths(in: normalized).max() ?? 0
    let fence = String(repeating: "`", count: max(3, maxRun + 1))
    return "\(fence)\n\(normalized)\n\(fence)"
  }

  private nonisolated static func wrapInInlineCode(_ text: String) -> String {
    let normalized = lines(in: text).joined(separator: " ")
    guard !normalized.isEmpty else {
      return "``"
    }

    let runLengths = backtickRunLengths(in: normalized)
    var tickCount = 1
    while runLengths.contains(tickCount) {
      tickCount += 1
    }
    let delimiter = String(repeating: "`", count: tickCount)

    let hasNonSpace = normalized.contains(where: { $0 != " " })
    let needsPadding = normalized.first == "`"
      || normalized.last == "`"
      || (hasNonSpace && (normalized.first == " " || normalized.last == " "))
    if needsPadding {
      return "\(delimiter) \(normalized) \(delimiter)"
    }
    return "\(delimiter)\(normalized)\(delimiter)"
  }

  private nonisolated static func markdownBlockquote(_ text: String) -> String {
    lines(in: text)
      .map { $0.isEmpty ? ">" : "> \($0)" }
      .joined(separator: "\n")
  }

  private nonisolated static func markdownTaskList(_ text: String) -> String {
    lines(in: text).map { line in
      guard !line.trimmingCharacters(in: .whitespaces).isEmpty else {
        return line
      }

      let indentEnd = line.firstIndex(where: { $0 != " " && $0 != "\t" }) ?? line.endIndex
      let indent = String(line[..<indentEnd])
      let content = String(line[indentEnd...])

      if content.hasPrefix("- ") || content.hasPrefix("* ") || content.hasPrefix("+ ") {
        let afterBullet = content.dropFirst(2)
        if afterBullet.hasPrefix("[ ] ") || afterBullet.hasPrefix("[x] ") || afterBullet.hasPrefix("[X] ") {
          return line
        }
      }

      let stripped = stripListPrefix(from: content)
      return "\(indent)- [ ] \(stripped)"
    }
    .joined(separator: "\n")
  }

  private nonisolated static func stripListPrefix(from content: String) -> String {
    for prefix in ["- ", "* ", "+ ", "• "] {
      if content.hasPrefix(prefix) {
        return String(content.dropFirst(prefix.count))
      }
    }

    var index = content.startIndex
    while index < content.endIndex, content[index].isASCII, content[index].isNumber {
      index = content.index(after: index)
    }
    if index > content.startIndex, index < content.endIndex, content[index] == "." {
      let afterDot = content.index(after: index)
      var wsEnd = afterDot
      while wsEnd < content.endIndex, (content[wsEnd] == " " || content[wsEnd] == "\t") {
        wsEnd = content.index(after: wsEnd)
      }
      if wsEnd > afterDot {
        return String(content[wsEnd...])
      }
    }

    return content
  }

  private nonisolated static func decodeHTMLText(_ text: String) -> String {
    var result = text
    if result.utf8.contains(0x26) { // '&'
      result = result.replacingOccurrences(
        of: "&nbsp;",
        with: " ",
        options: .caseInsensitive
      )
      result = decodeHTMLEntities(result)
    }
    if result.utf8.contains(0xC2) { // first UTF-8 byte of U+00A0
      result = result.replacingOccurrences(of: "\u{00A0}", with: " ")
    }
    return result
  }

  private nonisolated enum URLSanitizationContext {
    case htmlLink
    case htmlImage
    case markdownLink
    case markdownImage
    case rtfLink
  }

  private nonisolated static func sanitizedURL(
    _ rawURL: String,
    context: URLSanitizationContext,
    decodeEntities: Bool = false
  ) -> String? {
    let entityDecoded = decodeEntities ? decodeHTMLEntities(rawURL) : rawURL
    let trimmed = entityDecoded.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n"))
    guard !trimmed.isEmpty else {
      return nil
    }

    for scalar in trimmed.unicodeScalars where scalar.value <= 0x1F || scalar.value == 0x7F {
      return nil
    }

    let inspection = String(trimmed.unicodeScalars.filter { $0.value > 0x20 && $0.value != 0x7F })
    guard !inspection.isEmpty else {
      return nil
    }

    let delimiterIndex = inspection.firstIndex(where: { $0 == ":" || $0 == "/" || $0 == "?" || $0 == "#" })
    let hasScheme = delimiterIndex.map { inspection[$0] == ":" } ?? false

    if !hasScheme {
      if context == .rtfLink {
        return nil
      }
    } else if let colonIndex = delimiterIndex {
      let scheme = inspection[..<colonIndex].lowercased()
      switch context {
      case .htmlLink, .markdownLink, .rtfLink:
        guard scheme == "http" || scheme == "https" || scheme == "mailto" else {
          return nil
        }
        if context == .rtfLink, URL(string: trimmed) == nil {
          return nil
        }
      case .htmlImage, .markdownImage:
        if scheme == "http" || scheme == "https" {
          break
        }
        guard scheme == "data", isAllowedRasterDataURI(inspection) else {
          return nil
        }
      }
    }

    if context == .markdownLink || context == .markdownImage {
      return trimmed
        .replacingOccurrences(of: " ", with: "%20")
        .replacingOccurrences(of: "\u{00A0}", with: "%20")
        .replacingOccurrences(of: "(", with: "%28")
        .replacingOccurrences(of: ")", with: "%29")
        .replacingOccurrences(of: "|", with: "%7C")
    }

    return trimmed
  }

  private nonisolated static func isAllowedRasterDataURI(_ inspection: String) -> Bool {
    let lowercased = inspection.lowercased()
    let allowedPrefixes = [
      "data:image/png;base64,",
      "data:image/jpeg;base64,",
      "data:image/gif;base64,",
      "data:image/webp;base64,"
    ]
    guard let matchedPrefix = allowedPrefixes.first(where: { lowercased.hasPrefix($0) }) else {
      return false
    }
    let payload = inspection.dropFirst(matchedPrefix.count)
    guard !payload.isEmpty else {
      return false
    }
    return payload.unicodeScalars.allSatisfy { scalar in
      (scalar.value >= 65 && scalar.value <= 90)
        || (scalar.value >= 97 && scalar.value <= 122)
        || (scalar.value >= 48 && scalar.value <= 57)
        || scalar == "+" || scalar == "/" || scalar == "="
    }
  }

  private nonisolated static func font(_ base: NSFont, addingTraits traits: NSFontDescriptor.SymbolicTraits) -> NSFont {
    let combined = base.fontDescriptor.symbolicTraits.union(traits)
    let descriptor = base.fontDescriptor.withSymbolicTraits(combined)
    return NSFont(descriptor: descriptor, size: base.pointSize) ?? base
  }

  // MARK: - Shared Markdown IR

  private nonisolated enum MarkdownBlock: Sendable {
    case codeBlock(language: String?, code: String)
    case heading(level: Int, inlines: [MarkdownInline])
    case horizontalRule
    case blockquote(lines: [[MarkdownInline]])
    case table(headers: [[MarkdownInline]], rows: [[[MarkdownInline]]])
    case taskList(items: [(checked: Bool, inlines: [MarkdownInline])])
    case unorderedList(items: [[MarkdownInline]])
    case orderedList(start: Int, items: [[MarkdownInline]])
    case paragraph(inlines: [MarkdownInline])
  }

  private nonisolated enum MarkdownInline: Sendable {
    case text(String)
    case code(String)
    case image(alt: String, source: String)
    case link(label: [MarkdownInline], destination: String)
    case boldItalic([MarkdownInline])
    case bold([MarkdownInline])
    case italic([MarkdownInline])
    case strikethrough([MarkdownInline])
  }

  private nonisolated static func parseMarkdownBlocks(_ markdown: String) -> [MarkdownBlock] {
    let allLines = lines(in: markdown)
    var blocks: [MarkdownBlock] = []
    var index = 0

    while index < allLines.count {
      let line = allLines[index]
      if line.trimmingCharacters(in: .whitespaces).isEmpty {
        index += 1
        continue
      }

      if let fence = parseFenceOpener(line) {
        var codeLines: [String] = []
        index += 1
        while index < allLines.count {
          if isFenceCloser(allLines[index], character: fence.character, minLength: fence.length) {
            index += 1
            break
          }
          codeLines.append(allLines[index])
          index += 1
        }
        blocks.append(.codeBlock(language: fence.language, code: codeLines.joined(separator: "\n")))
        continue
      }

      if isHorizontalRule(line) {
        blocks.append(.horizontalRule)
        index += 1
        continue
      }

      if let heading = parseATXHeading(line) {
        blocks.append(.heading(level: heading.level, inlines: parseMarkdownInlines(heading.content)))
        index += 1
        continue
      }

      if isBlockquoteLine(line) {
        var quoteLines: [[MarkdownInline]] = []
        while index < allLines.count, isBlockquoteLine(allLines[index]) {
          quoteLines.append(parseMarkdownInlines(strippingBlockquotePrefix(allLines[index])))
          index += 1
        }
        blocks.append(.blockquote(lines: quoteLines))
        continue
      }

      if index + 1 < allLines.count,
         line.contains("|"),
         let separatorCount = tableSeparatorColumnCount(allLines[index + 1]) {
        let headerCells = splitTableRow(line)
        if headerCells.count == separatorCount, !headerCells.isEmpty {
          index += 2
          var bodyRows: [[[MarkdownInline]]] = []
          while index < allLines.count {
            let rowLine = allLines[index]
            if rowLine.trimmingCharacters(in: .whitespaces).isEmpty
              || !rowLine.contains("|")
              || parseFenceOpener(rowLine) != nil
              || parseATXHeading(rowLine) != nil
              || isBlockquoteLine(rowLine)
              || isHorizontalRule(rowLine) {
              break
            }
            var cells = splitTableRow(rowLine)
            if cells.count < headerCells.count {
              cells.append(contentsOf: Array(repeating: "", count: headerCells.count - cells.count))
            } else if cells.count > headerCells.count {
              cells = Array(cells.prefix(headerCells.count))
            }
            bodyRows.append(cells.map { parseMarkdownInlines($0) })
            index += 1
          }
          blocks.append(.table(
            headers: headerCells.map { parseMarkdownInlines($0) },
            rows: bodyRows
          ))
          continue
        }
      }

      if parseTaskListItem(line) != nil {
        var items: [(checked: Bool, inlines: [MarkdownInline])] = []
        while index < allLines.count, let item = parseTaskListItem(allLines[index]) {
          items.append((checked: item.checked, inlines: parseMarkdownInlines(item.content)))
          index += 1
        }
        blocks.append(.taskList(items: items))
        continue
      }

      if parseUnorderedListItem(line) != nil {
        var items: [[MarkdownInline]] = []
        while index < allLines.count,
              parseTaskListItem(allLines[index]) == nil,
              let content = parseUnorderedListItem(allLines[index]) {
          items.append(parseMarkdownInlines(content))
          index += 1
        }
        blocks.append(.unorderedList(items: items))
        continue
      }

      if let firstOrdered = parseOrderedListItem(line) {
        var items: [[MarkdownInline]] = []
        while index < allLines.count, let item = parseOrderedListItem(allLines[index]) {
          items.append(parseMarkdownInlines(item.content))
          index += 1
        }
        blocks.append(.orderedList(start: firstOrdered.number, items: items))
        continue
      }

      var paragraphLines: [String] = [line]
      index += 1
      while index < allLines.count {
        let nextLine = allLines[index]
        if nextLine.trimmingCharacters(in: .whitespaces).isEmpty
          || parseFenceOpener(nextLine) != nil
          || isHorizontalRule(nextLine)
          || parseATXHeading(nextLine) != nil
          || isBlockquoteLine(nextLine)
          || parseTaskListItem(nextLine) != nil
          || parseUnorderedListItem(nextLine) != nil
          || parseOrderedListItem(nextLine) != nil {
          break
        }
        if index + 1 < allLines.count,
           nextLine.contains("|"),
           tableSeparatorColumnCount(allLines[index + 1]) != nil {
          break
        }
        paragraphLines.append(nextLine)
        index += 1
      }
      blocks.append(.paragraph(inlines: parseMarkdownInlines(paragraphLines.joined(separator: "\n"))))
    }

    return blocks
  }

  private nonisolated static func parseFenceOpener(_ line: String) -> (character: Character, length: Int, language: String?)? {
    let trimmedLeading = dropUpToThreeLeadingSpaces(line)
    guard let first = trimmedLeading.first, first == "`" || first == "~" else {
      return nil
    }
    var count = 0
    var cursor = trimmedLeading.startIndex
    while cursor < trimmedLeading.endIndex, trimmedLeading[cursor] == first {
      count += 1
      cursor = trimmedLeading.index(after: cursor)
    }
    guard count >= 3 else {
      return nil
    }
    let info = String(trimmedLeading[cursor...]).trimmingCharacters(in: .whitespaces)
    if first == "`", info.contains("`") {
      return nil
    }
    let rawToken = info.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? ""
    let sanitized = sanitizeCodeLanguage(rawToken)
    return (first, count, sanitized)
  }

  private nonisolated static func sanitizeCodeLanguage(_ raw: String) -> String? {
    guard !raw.isEmpty else {
      return nil
    }
    var result = ""
    for scalar in raw.unicodeScalars {
      let isAllowed = (scalar.value >= 65 && scalar.value <= 90)
        || (scalar.value >= 97 && scalar.value <= 122)
        || (scalar.value >= 48 && scalar.value <= 57)
        || scalar == "_" || scalar == "-"
      guard isAllowed else {
        break
      }
      result.unicodeScalars.append(scalar)
      if result.count == 64 {
        break
      }
    }
    return result.isEmpty ? nil : result
  }

  private nonisolated static func isFenceCloser(_ line: String, character: Character, minLength: Int) -> Bool {
    let trimmedLeading = dropUpToThreeLeadingSpaces(line)
    var count = 0
    var cursor = trimmedLeading.startIndex
    while cursor < trimmedLeading.endIndex, trimmedLeading[cursor] == character {
      count += 1
      cursor = trimmedLeading.index(after: cursor)
    }
    guard count >= minLength else {
      return false
    }
    return trimmedLeading[cursor...].trimmingCharacters(in: .whitespaces).isEmpty
  }

  private nonisolated static func dropUpToThreeLeadingSpaces(_ line: String) -> Substring {
    var cursor = line.startIndex
    var spaces = 0
    while cursor < line.endIndex, line[cursor] == " ", spaces < 3 {
      spaces += 1
      cursor = line.index(after: cursor)
    }
    return line[cursor...]
  }

  private nonisolated static func isHorizontalRule(_ line: String) -> Bool {
    let trimmed = dropUpToThreeLeadingSpaces(line)
    let compact = trimmed.filter { $0 != " " && $0 != "\t" }
    guard compact.count >= 3, let marker = compact.first, marker == "-" || marker == "*" || marker == "_" else {
      return false
    }
    return compact.allSatisfy { $0 == marker }
  }

  private nonisolated static func parseATXHeading(_ line: String) -> (level: Int, content: String)? {
    let trimmed = dropUpToThreeLeadingSpaces(line)
    var level = 0
    var cursor = trimmed.startIndex
    while cursor < trimmed.endIndex, trimmed[cursor] == "#", level < 7 {
      level += 1
      cursor = trimmed.index(after: cursor)
    }
    guard level >= 1, level <= 6 else {
      return nil
    }
    if cursor < trimmed.endIndex, trimmed[cursor] != " ", trimmed[cursor] != "\t" {
      return nil
    }
    var content = String(trimmed[cursor...]).trimmingCharacters(in: .whitespaces)
    if let lastNonHash = content.lastIndex(where: { $0 != "#" }) {
      let trailing = content[content.index(after: lastNonHash)...]
      if !trailing.isEmpty, content[lastNonHash] == " " || content[lastNonHash] == "\t" {
        content = String(content[...lastNonHash]).trimmingCharacters(in: .whitespaces)
      }
    } else if !content.isEmpty {
      content = ""
    }
    return (level, content)
  }

  private nonisolated static func isBlockquoteLine(_ line: String) -> Bool {
    dropUpToThreeLeadingSpaces(line).first == ">"
  }

  private nonisolated static func strippingBlockquotePrefix(_ line: String) -> String {
    let trimmed = dropUpToThreeLeadingSpaces(line)
    guard trimmed.first == ">" else {
      return line
    }
    let afterGreater = trimmed.dropFirst()
    if afterGreater.first == " " {
      return String(afterGreater.dropFirst())
    }
    return String(afterGreater)
  }

  private nonisolated static func splitTableRow(_ line: String) -> [String] {
    var trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.hasPrefix("|") {
      trimmed.removeFirst()
    }
    if trimmed.hasSuffix("|"), !trimmed.hasSuffix("\\|") {
      trimmed.removeLast()
    }
    var cells: [String] = []
    var current = ""
    var index = trimmed.startIndex
    while index < trimmed.endIndex {
      let ch = trimmed[index]
      if ch == "\\" {
        let next = trimmed.index(after: index)
        if next < trimmed.endIndex, trimmed[next] == "|" {
          current.append("|")
          index = trimmed.index(after: next)
          continue
        }
      }
      if ch == "|" {
        cells.append(current.trimmingCharacters(in: .whitespaces))
        current.removeAll(keepingCapacity: true)
      } else {
        current.append(ch)
      }
      index = trimmed.index(after: index)
    }
    cells.append(current.trimmingCharacters(in: .whitespaces))
    return cells
  }

  private nonisolated static func tableSeparatorColumnCount(_ line: String) -> Int? {
    guard line.contains("|") else {
      return nil
    }
    let cells = splitTableRow(line)
    guard !cells.isEmpty else {
      return nil
    }
    for cell in cells {
      guard !cell.isEmpty else {
        return nil
      }
      var slice = cell[...]
      if slice.first == ":" {
        slice = slice.dropFirst()
      }
      if slice.last == ":" {
        slice = slice.dropLast()
      }
      guard !slice.isEmpty, slice.allSatisfy({ $0 == "-" }) else {
        return nil
      }
    }
    return cells.count
  }

  private nonisolated static func parseTaskListItem(_ line: String) -> (checked: Bool, content: String)? {
    let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
    guard let bullet = trimmed.first, bullet == "-" || bullet == "*" || bullet == "+" else {
      return nil
    }
    let afterBullet = trimmed.dropFirst()
    guard afterBullet.hasPrefix(" [ ] ") || afterBullet.hasPrefix(" [x] ") || afterBullet.hasPrefix(" [X] ") else {
      return nil
    }
    let checked = afterBullet.dropFirst(2).first != " "
    let content = String(afterBullet.dropFirst(5))
    return (checked, content)
  }

  private nonisolated static func parseUnorderedListItem(_ line: String) -> String? {
    let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
    guard let bullet = trimmed.first, bullet == "-" || bullet == "*" || bullet == "+" else {
      return nil
    }
    let afterBullet = trimmed.dropFirst()
    guard afterBullet.first == " " || afterBullet.first == "\t" else {
      return nil
    }
    return String(afterBullet.drop(while: { $0 == " " || $0 == "\t" }))
  }

  private nonisolated static func parseOrderedListItem(_ line: String) -> (number: Int, content: String)? {
    let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
    var cursor = trimmed.startIndex
    var digitCount = 0
    while cursor < trimmed.endIndex, trimmed[cursor].isASCII, trimmed[cursor].isNumber {
      digitCount += 1
      if digitCount > 9 {
        return nil
      }
      cursor = trimmed.index(after: cursor)
    }
    guard cursor > trimmed.startIndex, cursor < trimmed.endIndex, trimmed[cursor] == "." else {
      return nil
    }
    let afterDot = trimmed.index(after: cursor)
    guard afterDot < trimmed.endIndex, trimmed[afterDot] == " " || trimmed[afterDot] == "\t" else {
      return nil
    }
    let number = min(max(Int(trimmed[..<cursor]) ?? 1, 0), 999_999_999)
    let content = String(trimmed[afterDot...].drop(while: { $0 == " " || $0 == "\t" }))
    return (number, content)
  }

  // MARK: - Linear O(N) Inline Parser

  private nonisolated struct LinkMatch {
    let closeBracket: Int
    let closeParen: Int
  }

  private nonisolated struct DelimiterOpener {
    let start: Int
    var remaining: Int
    let origLen: Int
  }

  private nonisolated struct DelimiterMatch {
    let marker: Character
    let closePos: Int
    let length: Int
  }

  private nonisolated static func extractLinkDestination(
    chars: [Character],
    openParen: Int,
    closeParen: Int
  ) -> String {
    var dest = ""
    var cursor = openParen + 1
    while cursor < closeParen {
      let ch = chars[cursor]
      if ch == "\\", cursor + 1 < closeParen {
        dest.append(chars[cursor + 1])
        cursor += 2
        continue
      }
      dest.append(ch)
      cursor += 1
    }
    return dest
  }

  private nonisolated static func parseMarkdownInlines(_ text: String, allowLinks: Bool = true) -> [MarkdownInline] {
    guard !text.isEmpty else {
      return []
    }
    let chars = Array(text)
    let count = chars.count

    // Precompute matching backtick spans in O(N), tracking odd-backslash escapes
    var backtickRunLengthAt = [Int: Int]()
    var backtickRuns: [(start: Int, length: Int, isEscaped: Bool)] = []
    var scan = 0
    var consecutiveBackslashes = 0
    while scan < count {
      if chars[scan] == "\\" {
        consecutiveBackslashes += 1
        scan += 1
        continue
      }
      if chars[scan] == "`" {
        let isEscaped = (consecutiveBackslashes % 2) == 1
        consecutiveBackslashes = 0
        let start = scan
        while scan < count, chars[scan] == "`" {
          scan += 1
        }
        let length = scan - start
        backtickRunLengthAt[start] = length
        backtickRuns.append((start, length, isEscaped))
      } else {
        consecutiveBackslashes = 0
        scan += 1
      }
    }

    var matchingBacktickClose = [Int: Int]()
    var nextRunByLength = [Int: Int]()
    for runIndex in stride(from: backtickRuns.count - 1, through: 0, by: -1) {
      let run = backtickRuns[runIndex]
      if !run.isEscaped, let closeStart = nextRunByLength[run.length] {
        matchingBacktickClose[run.start] = closeStart
      }
      nextRunByLength[run.length] = run.start
    }

    // Precompute link/image ranges in O(N)
    var bracketStack: [Int] = []
    var matchingCloseBracket = [Int: Int]()
    scan = 0
    while scan < count {
      if chars[scan] == "\\" {
        scan += 2
        continue
      }
      if let runLength = backtickRunLengthAt[scan], let closeStart = matchingBacktickClose[scan] {
        scan = closeStart + runLength
        continue
      }
      if chars[scan] == "[" {
        bracketStack.append(scan)
      } else if chars[scan] == "]", let open = bracketStack.popLast() {
        matchingCloseBracket[open] = scan
      }
      scan += 1
    }

    // Precompute matching parentheses in O(N) (respecting escapes, clearing on newline)
    var parenStack: [Int] = []
    var matchingCloseParen = [Int: Int]()
    scan = 0
    while scan < count {
      let ch = chars[scan]
      if ch == "\\" {
        scan += 2
        continue
      }
      if ch == "\n" {
        parenStack.removeAll(keepingCapacity: true)
        scan += 1
        continue
      }
      if ch == "(" {
        parenStack.append(scan)
      } else if ch == ")", let openParen = parenStack.popLast() {
        matchingCloseParen[openParen] = scan
      }
      scan += 1
    }

    var linkMatches = [Int: LinkMatch]()
    var linkDestSkipEnd = [Int: Int]()
    for (openBracket, closeBracket) in matchingCloseBracket {
      let parenStart = closeBracket + 1
      guard parenStart < count, chars[parenStart] == "(",
            let closeParen = matchingCloseParen[parenStart] else {
        continue
      }
      linkMatches[openBracket] = LinkMatch(
        closeBracket: closeBracket,
        closeParen: closeParen
      )
      linkDestSkipEnd[parenStart] = closeParen + 1
    }

    // Precompute matched emphasis/strikethrough delimiters in O(N) using delimiter stacks
    func computeMatchedDelimiters(in rangeStart: Int, to rangeEnd: Int, skippingLinks: Bool) -> [Int: DelimiterMatch] {
      var starOpeners: [DelimiterOpener] = []
      var underscoreOpeners: [DelimiterOpener] = []
      var tildeOpeners: [DelimiterOpener] = []
      var matchedDelimiters = [Int: DelimiterMatch]()

      func processDelimiterRun(
        openers: inout [DelimiterOpener],
        marker ch: Character,
        scan: Int,
        runLen: Int,
        canOpen: Bool,
        canClose: Bool
      ) {
        var closeCursor = scan
        var closeRemaining = runLen

        if canClose && !openers.isEmpty {
          while closeRemaining > 0, !openers.isEmpty {
            let lastIdx = openers.count - 1
            let opener = openers[lastIdx]
            let use: Int
            if ch == "~" {
              use = 2
            } else if opener.remaining == 3 && closeRemaining == 3 && opener.origLen == 3 && runLen == 3 {
              use = 3
            } else {
              use = min(2, min(opener.remaining, closeRemaining))
            }
            let openPos = opener.start + (opener.remaining - use)
            matchedDelimiters[openPos] = DelimiterMatch(marker: ch, closePos: closeCursor, length: use)
            let remaining = opener.remaining - use
            if remaining == 0 {
              openers.removeLast()
            } else {
              openers[lastIdx].remaining = remaining
            }
            closeCursor += use
            closeRemaining -= use
          }
        }

        if closeRemaining > 0 && canOpen {
          openers.append(DelimiterOpener(start: closeCursor, remaining: closeRemaining, origLen: closeRemaining))
        }
      }

      var scanPos = rangeStart
      while scanPos < rangeEnd {
        if chars[scanPos] == "\\" {
          scanPos += 2
          continue
        }
        if let runLength = backtickRunLengthAt[scanPos], let closeStart = matchingBacktickClose[scanPos], closeStart + runLength <= rangeEnd {
          scanPos = closeStart + runLength
          continue
        }
        if chars[scanPos] == "!", scanPos + 1 < rangeEnd, chars[scanPos + 1] == "[",
           let match = linkMatches[scanPos + 1], match.closeParen < rangeEnd {
          scanPos = match.closeParen + 1
          continue
        }
        if skippingLinks {
          if chars[scanPos] == "[", let match = linkMatches[scanPos], match.closeParen < rangeEnd {
            scanPos = match.closeParen + 1
            continue
          }
          if let skipEnd = linkDestSkipEnd[scanPos], skipEnd <= rangeEnd {
            scanPos = skipEnd
            continue
          }
        }
        let ch = chars[scanPos]
        if ch == "*" || ch == "_" || ch == "~" {
          let runEnd = skipSameChar(chars, from: scanPos, limit: rangeEnd, target: ch)
          let runLen = runEnd - scanPos
          if ch == "~" && runLen != 2 {
            scanPos = runEnd
            continue
          }
          let isUnderscore = (ch == "_")
          let canOpen = canOpenDelimiterRun(chars, start: scanPos, end: runEnd, limit: rangeEnd, isUnderscore: isUnderscore)
          let canClose = canCloseDelimiterRun(chars, start: scanPos, end: runEnd, limit: rangeEnd, isUnderscore: isUnderscore)

          switch ch {
          case "*":
            processDelimiterRun(openers: &starOpeners, marker: ch, scan: scanPos, runLen: runLen, canOpen: canOpen, canClose: canClose)
          case "_":
            processDelimiterRun(openers: &underscoreOpeners, marker: ch, scan: scanPos, runLen: runLen, canOpen: canOpen, canClose: canClose)
          case "~":
            processDelimiterRun(openers: &tildeOpeners, marker: ch, scan: scanPos, runLen: runLen, canOpen: canOpen, canClose: canClose)
          default:
            break
          }
          scanPos = runEnd
          continue
        }
        scanPos += 1
      }

      return matchedDelimiters
    }

    let outerMatchedDelimiters = computeMatchedDelimiters(in: 0, to: count, skippingLinks: allowLinks)

    func parseRange(
      _ start: Int,
      _ end: Int,
      allowLinksRange: Bool,
      depth: Int,
      activeDelimiters: [Int: DelimiterMatch]
    ) -> [MarkdownInline] {
      guard depth < 32 else {
        return start < end ? [.text(String(chars[start..<end]))] : []
      }

      var result: [MarkdownInline] = []
      var plainBuffer = ""

      func flushPlain() {
        if !plainBuffer.isEmpty {
          result.append(.text(plainBuffer))
          plainBuffer.removeAll(keepingCapacity: true)
        }
      }

      var i = start
      while i < end {
        let ch = chars[i]

        // Backslash escape
        if ch == "\\", i + 1 < end, markdownEscapableCharacters.contains(chars[i + 1]) {
          plainBuffer.append(chars[i + 1])
          i += 2
          continue
        }

        // Inline code
        if ch == "`",
           let runLength = backtickRunLengthAt[i],
           let closeStart = matchingBacktickClose[i],
           closeStart + runLength <= end {
          flushPlain()
          var codeText = String(chars[(i + runLength)..<closeStart])
          if codeText.count >= 2,
             codeText.first == " ",
             codeText.last == " ",
             codeText.contains(where: { $0 != " " }) {
            codeText = String(codeText.dropFirst().dropLast())
          }
          result.append(.code(codeText))
          i = closeStart + runLength
          continue
        }

        // Image ![alt](src)
        if ch == "!", i + 1 < end, chars[i + 1] == "[",
           let match = linkMatches[i + 1], match.closeParen < end {
          flushPlain()
          let altText = String(chars[(i + 2)..<match.closeBracket])
          let source = extractLinkDestination(chars: chars, openParen: match.closeBracket + 1, closeParen: match.closeParen)
          result.append(.image(alt: altText, source: source))
          i = match.closeParen + 1
          continue
        }

        // Link [label](dest)
        if allowLinksRange, ch == "[",
           let match = linkMatches[i], match.closeParen < end {
          flushPlain()
          let labelDelimiters = computeMatchedDelimiters(in: i + 1, to: match.closeBracket, skippingLinks: false)
          let labelInlines = parseRange(
            i + 1,
            match.closeBracket,
            allowLinksRange: false,
            depth: depth + 1,
            activeDelimiters: labelDelimiters
          )
          let destination = extractLinkDestination(chars: chars, openParen: match.closeBracket + 1, closeParen: match.closeParen)
          result.append(.link(label: labelInlines, destination: destination))
          i = match.closeParen + 1
          continue
        }

        // Matched emphasis / strikethrough delimiter
        if (ch == "*" || ch == "_" || ch == "~"),
           let match = activeDelimiters[i],
           match.closePos + match.length <= end {
          flushPlain()
          let inner = parseRange(
            i + match.length,
            match.closePos,
            allowLinksRange: allowLinksRange,
            depth: depth + 1,
            activeDelimiters: activeDelimiters
          )
          if match.marker == "~" {
            result.append(.strikethrough(inner))
          } else {
            switch match.length {
            case 3:
              result.append(.boldItalic(inner))
            case 2:
              result.append(.bold(inner))
            default:
              result.append(.italic(inner))
            }
          }
          i = match.closePos + match.length
          continue
        }

        plainBuffer.append(ch)
        i += 1
      }

      flushPlain()
      return result
    }

    return parseRange(0, count, allowLinksRange: allowLinks, depth: 0, activeDelimiters: outerMatchedDelimiters)
  }

  private nonisolated static func skipSameChar(_ chars: [Character], from start: Int, limit: Int, target: Character) -> Int {
    var idx = start
    while idx < limit, chars[idx] == target {
      idx += 1
    }
    return idx
  }

  private nonisolated static func isWordCharacter(_ ch: Character) -> Bool {
    ch.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "_" }
  }

  private nonisolated static func canOpenDelimiterRun(
    _ chars: [Character],
    start: Int,
    end: Int,
    limit: Int,
    isUnderscore: Bool
  ) -> Bool {
    guard end < limit else {
      return false
    }
    let next = chars[end]
    guard !next.isWhitespace && !next.isNewline else {
      return false
    }
    if isUnderscore, start > 0, isWordCharacter(chars[start - 1]) {
      return false
    }
    return true
  }

  private nonisolated static func canCloseDelimiterRun(
    _ chars: [Character],
    start: Int,
    end: Int,
    limit: Int,
    isUnderscore: Bool
  ) -> Bool {
    guard start > 0 else {
      return false
    }
    let prev = chars[start - 1]
    guard !prev.isWhitespace && !prev.isNewline else {
      return false
    }
    if isUnderscore, end < limit, isWordCharacter(chars[end]) {
      return false
    }
    return true
  }

  // MARK: - Markdown to HTML

  nonisolated static func markdownToHTML(_ markdown: String) -> String {
    let blocks = parseMarkdownBlocks(markdown)
    return blocks.map { renderHTMLBlock($0) }.joined(separator: "\n")
  }

  private nonisolated static func renderHTMLBlock(_ block: MarkdownBlock) -> String {
    switch block {
    case let .codeBlock(language, code):
      if let language {
        return "<pre><code class=\"language-\(htmlEncoded(language))\">\(htmlEncoded(code))</code></pre>"
      }
      return "<pre><code>\(htmlEncoded(code))</code></pre>"
    case let .heading(level, inlines):
      return "<h\(level)>\(renderHTMLInlines(inlines))</h\(level)>"
    case .horizontalRule:
      return "<hr>"
    case let .blockquote(lines):
      let body = lines.map { renderHTMLInlines($0) }.joined(separator: "<br>")
      return "<blockquote><p>\(body)</p></blockquote>"
    case let .table(headers, rows):
      let headerHTML = headers.map { "<th>\(renderHTMLInlines($0))</th>" }.joined()
      var html = "<table><thead><tr>\(headerHTML)</tr></thead>"
      if !rows.isEmpty {
        let rowsHTML = rows.map { row in
          let cells = row.map { "<td>\(renderHTMLInlines($0))</td>" }.joined()
          return "<tr>\(cells)</tr>"
        }.joined()
        html += "<tbody>\(rowsHTML)</tbody>"
      }
      html += "</table>"
      return html
    case let .taskList(items):
      let lis = items.map { item in
        let checkbox = item.checked ? "<input type=\"checkbox\" checked disabled>" : "<input type=\"checkbox\" disabled>"
        return "<li>\(checkbox) \(renderHTMLInlines(item.inlines))</li>"
      }.joined(separator: "\n")
      return "<ul>\n\(lis)\n</ul>"
    case let .unorderedList(items):
      let lis = items.map { "<li>\(renderHTMLInlines($0))</li>" }.joined(separator: "\n")
      return "<ul>\n\(lis)\n</ul>"
    case let .orderedList(start, items):
      let startAttr = start == 1 ? "" : " start=\"\(start)\""
      let lis = items.map { "<li>\(renderHTMLInlines($0))</li>" }.joined(separator: "\n")
      return "<ol\(startAttr)>\n\(lis)\n</ol>"
    case let .paragraph(inlines):
      return "<p>\(renderHTMLInlines(inlines))</p>"
    }
  }

  private nonisolated static func renderHTMLInlines(_ inlines: [MarkdownInline]) -> String {
    var result = ""
    for inline in inlines {
      switch inline {
      case let .text(text):
        result += htmlEncoded(text)
      case let .code(code):
        result += "<code>\(htmlEncoded(code))</code>"
      case let .image(alt, source):
        if let safeSource = sanitizedURL(source, context: .htmlImage) {
          result += "<img src=\"\(htmlEncoded(safeSource))\" alt=\"\(htmlEncoded(alt))\">"
        } else {
          result += htmlEncoded(alt)
        }
      case let .link(label, destination):
        let labelHTML = renderHTMLInlines(label)
        if let safeDestination = sanitizedURL(destination, context: .htmlLink) {
          result += "<a href=\"\(htmlEncoded(safeDestination))\">\(labelHTML)</a>"
        } else {
          result += labelHTML
        }
      case let .boldItalic(children):
        result += "<strong><em>\(renderHTMLInlines(children))</em></strong>"
      case let .bold(children):
        result += "<strong>\(renderHTMLInlines(children))</strong>"
      case let .italic(children):
        result += "<em>\(renderHTMLInlines(children))</em>"
      case let .strikethrough(children):
        result += "<del>\(renderHTMLInlines(children))</del>"
      }
    }
    return result
  }

  // MARK: - Markdown to RTF Data

  nonisolated static func markdownToRTFData(_ markdown: String) -> (rtfData: Data?, plainText: String) {
    let blocks = parseMarkdownBlocks(markdown)
    guard !blocks.isEmpty else {
      return (nil, "")
    }

    let baseFont = NSFont.systemFont(ofSize: 13, weight: .regular)
    let codeFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    let headingSizes: [CGFloat] = [22, 18, 16, 14, 13, 12]
    let output = NSMutableAttributedString()

    func appendText(_ string: String, attributes: [NSAttributedString.Key: Any]) {
      output.append(NSAttributedString(string: string, attributes: attributes))
    }

    func appendInlines(
      _ inlines: [MarkdownInline],
      currentFont: NSFont,
      isStrike: Bool = false,
      linkURL: URL? = nil,
      paragraphStyle: NSParagraphStyle? = nil
    ) {
      func appendStyled(_ string: String, font: NSFont) {
        var attrs: [NSAttributedString.Key: Any] = [
          .font: font,
          .foregroundColor: NSColor.labelColor
        ]
        if isStrike {
          attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        if let linkURL {
          attrs[.link] = linkURL
        }
        if let paragraphStyle {
          attrs[.paragraphStyle] = paragraphStyle
        }
        appendText(string, attributes: attrs)
      }

      for inline in inlines {
        switch inline {
        case let .text(text):
          appendStyled(text, font: currentFont)
        case let .code(code):
          appendStyled(code, font: codeFont)
        case let .image(alt, _):
          appendStyled(alt, font: currentFont)
        case let .link(label, destination):
          let safeURL = sanitizedURL(destination, context: .rtfLink).flatMap { URL(string: $0) }
          appendInlines(
            label,
            currentFont: currentFont,
            isStrike: isStrike,
            linkURL: safeURL ?? linkURL,
            paragraphStyle: paragraphStyle
          )
        case let .boldItalic(children):
          let boldItalicFont = font(currentFont, addingTraits: [.bold, .italic])
          appendInlines(children, currentFont: boldItalicFont, isStrike: isStrike, linkURL: linkURL, paragraphStyle: paragraphStyle)
        case let .bold(children):
          let boldFont = font(currentFont, addingTraits: .bold)
          appendInlines(children, currentFont: boldFont, isStrike: isStrike, linkURL: linkURL, paragraphStyle: paragraphStyle)
        case let .italic(children):
          let italicFont = font(currentFont, addingTraits: .italic)
          appendInlines(children, currentFont: italicFont, isStrike: isStrike, linkURL: linkURL, paragraphStyle: paragraphStyle)
        case let .strikethrough(children):
          appendInlines(children, currentFont: currentFont, isStrike: true, linkURL: linkURL, paragraphStyle: paragraphStyle)
        }
      }
    }

    let baseAttributes: [NSAttributedString.Key: Any] = [
      .font: baseFont,
      .foregroundColor: NSColor.labelColor
    ]

    for (blockIndex, block) in blocks.enumerated() {
      if blockIndex > 0 {
        appendText("\n\n", attributes: baseAttributes)
      }

      switch block {
      case let .codeBlock(_, code):
        appendText(code, attributes: [
          .font: codeFont,
          .foregroundColor: NSColor.labelColor
        ])
      case let .heading(level, inlines):
        let size = headingSizes[min(max(level - 1, 0), headingSizes.count - 1)]
        let headingFont = NSFont.systemFont(ofSize: size, weight: .bold)
        appendInlines(inlines, currentFont: headingFont)
      case .horizontalRule:
        appendText("---", attributes: baseAttributes)
      case let .blockquote(quoteLines):
        let style = NSMutableParagraphStyle()
        style.headIndent = 16
        style.firstLineHeadIndent = 16
        let quoteAttrs: [NSAttributedString.Key: Any] = [
          .font: baseFont,
          .foregroundColor: NSColor.labelColor,
          .paragraphStyle: style
        ]
        for (lineIndex, lineInlines) in quoteLines.enumerated() {
          if lineIndex > 0 {
            appendText("\n", attributes: quoteAttrs)
          }
          if lineInlines.isEmpty {
            appendText("", attributes: quoteAttrs)
          } else {
            appendInlines(lineInlines, currentFont: baseFont, paragraphStyle: style)
          }
        }
      case let .table(headers, rows):
        let allRows = [headers] + rows
        for (rowIndex, row) in allRows.enumerated() {
          if rowIndex > 0 {
            appendText("\n", attributes: baseAttributes)
          }
          for (cellIndex, cell) in row.enumerated() {
            if cellIndex > 0 {
              appendText("\t", attributes: baseAttributes)
            }
            appendInlines(cell, currentFont: baseFont)
          }
        }
      case let .taskList(items):
        for (itemIndex, item) in items.enumerated() {
          if itemIndex > 0 {
            appendText("\n", attributes: baseAttributes)
          }
          appendText(item.checked ? "☑ " : "☐ ", attributes: baseAttributes)
          appendInlines(item.inlines, currentFont: baseFont)
        }
      case let .unorderedList(items):
        for (itemIndex, item) in items.enumerated() {
          if itemIndex > 0 {
            appendText("\n", attributes: baseAttributes)
          }
          appendText("• ", attributes: baseAttributes)
          appendInlines(item, currentFont: baseFont)
        }
      case let .orderedList(start, items):
        for (itemIndex, item) in items.enumerated() {
          if itemIndex > 0 {
            appendText("\n", attributes: baseAttributes)
          }
          let (num, overflow) = start.addingReportingOverflow(itemIndex)
          let displayNum = overflow ? Int.max : num
          appendText("\(displayNum). ", attributes: baseAttributes)
          appendInlines(item, currentFont: baseFont)
        }
      case let .paragraph(inlines):
        appendInlines(inlines, currentFont: baseFont)
      }
    }

    let rtfData = output.rtf(
      from: NSRange(location: 0, length: output.length),
      documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
    )
    return (rtfData, output.string)
  }

  // MARK: - HTML & RTF to Markdown

  private nonisolated static let recognizedHTMLTags: Set<String> = [
    "!doctype", "html", "head", "body", "div", "span", "p", "br", "hr",
    "h1", "h2", "h3", "h4", "h5", "h6",
    "ul", "ol", "li", "table", "thead", "tbody", "tfoot", "tr", "th", "td",
    "pre", "code", "blockquote", "strong", "b", "em", "i", "del", "s", "strike", "u",
    "a", "img", "input", "section", "article", "header", "footer", "nav", "main",
    "figure", "figcaption", "dl", "dt", "dd", "sup", "sub", "mark", "small", "details", "summary"
  ]

  private nonisolated static let voidOrDoctypeHTMLTags: Set<String> = [
    "!doctype", "br", "hr", "img", "input"
  ]

  private nonisolated static let singleLetterHTMLTags: Set<String> = [
    "a", "b", "i", "p", "s", "u"
  ]

  nonisolated static func looksLikeHTML(_ text: String) -> Bool {
    let bytes = Array(text.utf8)
    let count = bytes.count
    guard count >= 3 else {
      return false
    }

    return bytes.withUnsafeBufferPointer { buf in
      guard let ptr = buf.baseAddress else { return false }
      var hasLT = false
      var hasGT = false
      for idx in 0..<count {
        let b = ptr[idx]
        if b == 0x3C { hasLT = true }
        else if b == 0x3E { hasGT = true }
        if hasLT && hasGT { break }
      }
      guard hasLT && hasGT else {
        return false
      }

      var cursor = 0
      var consecutiveBackslashes = 0
      var noClosingDoubleQuote = false
      var noClosingSingleQuote = false
      var noCommentClose = false
      var openTags = Set<String>()

      while cursor < count {
        let b = ptr[cursor]
        if b == 0x5C { // '\'
          consecutiveBackslashes += 1
          cursor += 1
          continue
        }
        if b == 0x60 { // '`'
          let isEscaped = (consecutiveBackslashes % 2) == 1
          consecutiveBackslashes = 0
          let tickStart = cursor
          while cursor < count && ptr[cursor] == 0x60 {
            cursor += 1
          }
          let tickLen = cursor - tickStart
          if !isEscaped {
            var scan = cursor
            while scan < count {
              if ptr[scan] == 0x60 {
                let closeStart = scan
                while scan < count && ptr[scan] == 0x60 {
                  scan += 1
                }
                if scan - closeStart == tickLen {
                  cursor = scan
                  break
                }
              } else {
                scan += 1
              }
            }
          }
          continue
        }
        consecutiveBackslashes = 0

        guard b == 0x3C else {
          cursor += 1
          continue
        }

        // Check for complete HTML comment <!-- ... -->
        if cursor + 3 < count && ptr[cursor + 1] == 0x21 && ptr[cursor + 2] == 0x2D && ptr[cursor + 3] == 0x2D {
          if !noCommentClose {
            var j = cursor + 4
            while j + 2 < count {
              if ptr[j] == 0x2D && ptr[j + 1] == 0x2D && ptr[j + 2] == 0x3E {
                return true
              }
              j += 1
            }
            noCommentClose = true
          }
          cursor += 4
          continue
        }

        let nameStart = cursor + 1
        // Check closing tag '</tag>' against previously opened recognized non-void tags
        // before the identifier-prefixed '<' generic check (e.g. "hi</p>" has 'i' before '<').
        if nameStart < count && ptr[nameStart] == 0x2F {
          let closeNameStart = nameStart + 1
          var closeNameEnd = closeNameStart
          while closeNameEnd < count {
            let nb = ptr[closeNameEnd]
            if isASCIIAlphaNum(nb) || nb == 0x21 {
              closeNameEnd += 1
            } else {
              break
            }
          }
          if closeNameEnd > closeNameStart && closeNameEnd < count && isHTMLTagDelimiter(ptr[closeNameEnd], allowSlash: false) {
            let nameLen = closeNameEnd - closeNameStart
            if nameLen <= 10 {
              var lowerBytes = [UInt8](repeating: 0, count: nameLen)
              for k in 0..<nameLen {
                lowerBytes[k] = asciiLowercased(ptr[closeNameStart + k])
              }
              let tagName = String(decoding: lowerBytes, as: UTF8.self)
              if openTags.contains(tagName) {
                var j = closeNameEnd
                while j < count && ptr[j] != 0x3E && ptr[j] != 0x3C {
                  j += 1
                }
                if j < count && ptr[j] == 0x3E {
                  return true
                }
                if j < count && ptr[j] == 0x3C {
                  cursor = j
                  continue
                }
                return false
              }
            }
          }
          cursor = closeNameEnd > closeNameStart ? closeNameEnd : closeNameStart
          continue
        }

        let precededByIdentifier = cursor > 0 && (isASCIIAlphaNum(ptr[cursor - 1]) || ptr[cursor - 1] == 0x5F)

        var nameEnd = nameStart
        while nameEnd < count {
          let nb = ptr[nameEnd]
          if isASCIIAlphaNum(nb) || nb == 0x21 {
            nameEnd += 1
          } else {
            break
          }
        }

        if nameEnd > nameStart && nameEnd < count && isHTMLTagDelimiter(ptr[nameEnd], allowSlash: true) {
          let nameLen = nameEnd - nameStart
          if nameLen <= 10 {
            var lowerBytes = [UInt8](repeating: 0, count: nameLen)
            for k in 0..<nameLen {
              lowerBytes[k] = asciiLowercased(ptr[nameStart + k])
            }
            let tagName = String(decoding: lowerBytes, as: UTF8.self)
            if recognizedHTMLTags.contains(tagName) {
              switch scanHTMLTagEnd(
                in: ptr,
                count: count,
                from: nameEnd,
                noClosingDoubleQuote: &noClosingDoubleQuote,
                noClosingSingleQuote: &noClosingSingleQuote
              ) {
              case .found(let closeGT):
                if voidOrDoctypeHTMLTags.contains(tagName) {
                  let isSelfClosing = closeGT > nameEnd && ptr[closeGT - 1] == 0x2F
                  if precededByIdentifier && tagName != "!doctype" && !isSelfClosing && !hasQuotedHTMLAttribute(in: ptr, from: nameEnd, to: closeGT) {
                    let startsUppercase = ptr[nameStart] >= 0x41 && ptr[nameStart] <= 0x5A
                    if startsUppercase {
                      cursor = closeGT + 1
                      continue
                    }
                  }
                  return true
                }
                if !singleLetterHTMLTags.contains(tagName) {
                  let isSelfClosing = closeGT > nameEnd && ptr[closeGT - 1] == 0x2F
                  if isSelfClosing || hasQuotedHTMLAttribute(in: ptr, from: nameEnd, to: closeGT) {
                    return true
                  }
                }
                openTags.insert(tagName)
                cursor = closeGT + 1
                continue
              case .interrupted(let nextLT):
                cursor = nextLT
                continue
              case .eof(inQuote: false):
                return false
              case .eof(inQuote: true):
                cursor = nameEnd
                continue
              }
            }
          }
        }

        cursor = nameEnd > cursor + 1 ? nameEnd : cursor + 1
      }

      return false
    }
  }

  private nonisolated static func hasQuotedHTMLAttribute(
    in ptr: UnsafePointer<UInt8>,
    from start: Int,
    to end: Int
  ) -> Bool {
    var i = start
    while i < end {
      if ptr[i] == 0x3D { // '='
        var j = i + 1
        while j < end && (ptr[j] == 0x20 || ptr[j] == 0x09 || ptr[j] == 0x0A || ptr[j] == 0x0D) {
          j += 1
        }
        if j < end && (ptr[j] == 0x22 || ptr[j] == 0x27) {
          let quote = ptr[j]
          var k = j + 1
          while k < end {
            if ptr[k] == quote {
              return true
            }
            k += 1
          }
        }
      }
      i += 1
    }
    return false
  }

  nonisolated static func convertToMarkdown(_ text: String) -> String {
    if looksLikeHTML(text) {
      return htmlToMarkdown(text)
    }
    return normalizeUnicodeBullets(text)
  }

  private nonisolated static func normalizeUnicodeBullets(_ text: String) -> String {
    lines(in: text).map { line in
      let indentEnd = line.firstIndex(where: { $0 != " " && $0 != "\t" }) ?? line.endIndex
      let rest = line[indentEnd...]
      if let first = rest.first, first == "•" || first == "◦" || first == "▪" {
        let afterBullet = rest.dropFirst()
        if afterBullet.first == " " || afterBullet.first == "\t" {
          let content = afterBullet.drop(while: { $0 == " " || $0 == "\t" })
          return "\(line[..<indentEnd])- \(content)"
        }
      }
      return line
    }
    .joined(separator: "\n")
  }

  private nonisolated struct HTMLTagMask: OptionSet {
    let rawValue: UInt64
    static let comment    = HTMLTagMask(rawValue: 1 << 0)
    static let head       = HTMLTagMask(rawValue: 1 << 1)
    static let style      = HTMLTagMask(rawValue: 1 << 2)
    static let script     = HTMLTagMask(rawValue: 1 << 3)
    static let pre        = HTMLTagMask(rawValue: 1 << 4)
    static let code       = HTMLTagMask(rawValue: 1 << 5)
    static let table      = HTMLTagMask(rawValue: 1 << 6)
    static let ul         = HTMLTagMask(rawValue: 1 << 7)
    static let ol         = HTMLTagMask(rawValue: 1 << 8)
    static let blockquote = HTMLTagMask(rawValue: 1 << 9)
    static let h1         = HTMLTagMask(rawValue: 1 << 10)
    static let h2         = HTMLTagMask(rawValue: 1 << 11)
    static let h3         = HTMLTagMask(rawValue: 1 << 12)
    static let h4         = HTMLTagMask(rawValue: 1 << 13)
    static let h5         = HTMLTagMask(rawValue: 1 << 14)
    static let h6         = HTMLTagMask(rawValue: 1 << 15)
    static let hr         = HTMLTagMask(rawValue: 1 << 16)
    static let br         = HTMLTagMask(rawValue: 1 << 17)
    static let p          = HTMLTagMask(rawValue: 1 << 18)
    static let div        = HTMLTagMask(rawValue: 1 << 19)
    static let img        = HTMLTagMask(rawValue: 1 << 20)
    static let a          = HTMLTagMask(rawValue: 1 << 21)
    static let strong     = HTMLTagMask(rawValue: 1 << 22)
    static let b          = HTMLTagMask(rawValue: 1 << 23)
    static let em         = HTMLTagMask(rawValue: 1 << 24)
    static let i          = HTMLTagMask(rawValue: 1 << 25)
    static let del        = HTMLTagMask(rawValue: 1 << 26)
    static let s          = HTMLTagMask(rawValue: 1 << 27)
    static let strike     = HTMLTagMask(rawValue: 1 << 28)
    static let span       = HTMLTagMask(rawValue: 1 << 29)

    static let inlineMask: HTMLTagMask = [.img, .a, .strong, .b, .em, .i, .del, .s, .strike, .span]
  }

  @inline(__always)
  private nonisolated static func asciiLowercased(_ byte: UInt8) -> UInt8 {
    (byte >= 0x41 && byte <= 0x5A) ? (byte | 0x20) : byte
  }

  private nonisolated static func isASCIIAlpha(_ byte: UInt8) -> Bool {
    (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
  }

  private nonisolated static func isASCIIAlphaNum(_ byte: UInt8) -> Bool {
    isASCIIAlpha(byte) || (byte >= 0x30 && byte <= 0x39)
  }

  private nonisolated static func isHTMLTagDelimiter(_ byte: UInt8, allowSlash: Bool) -> Bool {
    byte == 0x3E || (allowSlash && byte == 0x2F)
      || byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C
  }

  @inline(__always)
  private nonisolated static func matchesASCIICaseInsensitive(
    _ ptr: UnsafePointer<UInt8>,
    _ lowerPattern: UnsafePointer<UInt8>,
    count: Int
  ) -> Bool {
    var k = 0
    while k < count {
      if asciiLowercased(ptr[k]) != lowerPattern[k] {
        return false
      }
      k += 1
    }
    return true
  }

  @inline(__always)
  private nonisolated static func matchesASCIICaseInsensitive(
    _ ptr: UnsafePointer<UInt8>,
    _ lowerPattern: [UInt8]
  ) -> Bool {
    lowerPattern.withUnsafeBufferPointer { buf in
      guard let base = buf.baseAddress else { return true }
      return matchesASCIICaseInsensitive(ptr, base, count: buf.count)
    }
  }

  private nonisolated enum HTMLTagScanResult {
    case found(Int)
    case interrupted(Int)
    case eof(inQuote: Bool)
  }

  private nonisolated static func scanHTMLTagEnd(
    in ptr: UnsafePointer<UInt8>,
    count: Int,
    from start: Int,
    noClosingDoubleQuote: inout Bool,
    noClosingSingleQuote: inout Bool
  ) -> HTMLTagScanResult {
    var i = start
    var quote: UInt8 = 0
    while i < count {
      let b = ptr[i]
      if quote == 0 {
        if b == 0x3E {
          return .found(i)
        }
        if b == 0x3C {
          return .interrupted(i)
        }
        if b == 0x22 && !noClosingDoubleQuote {
          quote = b
        } else if b == 0x27 && !noClosingSingleQuote {
          quote = b
        }
      } else if b == quote {
        quote = 0
      }
      i += 1
    }
    if quote == 0x22 {
      noClosingDoubleQuote = true
    } else if quote == 0x27 {
      noClosingSingleQuote = true
    }
    return .eof(inQuote: quote != 0)
  }

  private nonisolated static func htmlTagMask(in html: String) -> HTMLTagMask {
    let bytes = Array(html.utf8)
    let count = bytes.count
    var mask: HTMLTagMask = []
    bytes.withUnsafeBufferPointer { buf in
      guard let ptr = buf.baseAddress else { return }
      var i = 0
      while i < count {
        guard let match = memchr(ptr + i, 0x3C, count - i) else { break }
        i = UnsafeRawPointer(match).assumingMemoryBound(to: UInt8.self) - ptr + 1
        guard i < count else { break }

        if i + 2 < count && ptr[i] == 0x21 && ptr[i + 1] == 0x2D && ptr[i + 2] == 0x2D {
          mask.insert(.comment)
          i += 3
          continue
        }

        if ptr[i] == 0x2F {
          i += 1
          guard i < count else { break }
        }

        let nameStart = i
        while i < count {
          let b = ptr[i]
          if (b >= 0x61 && b <= 0x7A) || (b >= 0x41 && b <= 0x5A) || (b >= 0x30 && b <= 0x39) {
            i += 1
          } else {
            break
          }
        }
        let len = i - nameStart
        guard len >= 1, len <= 10 else { continue }
        if i < count {
          let d = ptr[i]
          guard d == 0x3E || d == 0x2F || d == 0x20 || d == 0x09 || d == 0x0A || d == 0x0D || d == 0x0C else {
            continue
          }
        }

        let raw0 = ptr[nameStart]
        let b0 = (raw0 >= 0x41 && raw0 <= 0x5A) ? (raw0 | 0x20) : raw0
        switch len {
        case 1:
          switch b0 {
          case 0x61: mask.insert(.a)      // a
          case 0x62: mask.insert(.b)      // b
          case 0x69: mask.insert(.i)      // i
          case 0x70: mask.insert(.p)      // p
          case 0x73: mask.insert(.s)      // s
          default: break
          }
        case 2:
          let raw1 = ptr[nameStart + 1]
          let b1 = (raw1 >= 0x41 && raw1 <= 0x5A) ? (raw1 | 0x20) : raw1
          if b0 == 0x68 { // h1..h6, hr
            switch b1 {
            case 0x31: mask.insert(.h1)
            case 0x32: mask.insert(.h2)
            case 0x33: mask.insert(.h3)
            case 0x34: mask.insert(.h4)
            case 0x35: mask.insert(.h5)
            case 0x36: mask.insert(.h6)
            case 0x72: mask.insert(.hr)
            default: break
            }
          } else if b0 == 0x62 && b1 == 0x72 { mask.insert(.br) }
          else if b0 == 0x65 && b1 == 0x6D { mask.insert(.em) }
          else if b0 == 0x6F && b1 == 0x6C { mask.insert(.ol) }
          else if b0 == 0x75 && b1 == 0x6C { mask.insert(.ul) }
        case 3:
          let b1 = asciiLowercased(ptr[nameStart + 1])
          let b2 = asciiLowercased(ptr[nameStart + 2])
          if b0 == 0x64 && b1 == 0x65 && b2 == 0x6C { mask.insert(.del) }
          else if b0 == 0x64 && b1 == 0x69 && b2 == 0x76 { mask.insert(.div) }
          else if b0 == 0x69 && b1 == 0x6D && b2 == 0x67 { mask.insert(.img) }
          else if b0 == 0x70 && b1 == 0x72 && b2 == 0x65 { mask.insert(.pre) }
        case 4:
          let b1 = asciiLowercased(ptr[nameStart + 1])
          let b2 = asciiLowercased(ptr[nameStart + 2])
          let b3 = asciiLowercased(ptr[nameStart + 3])
          if b0 == 0x63 && b1 == 0x6F && b2 == 0x64 && b3 == 0x65 { mask.insert(.code) }
          else if b0 == 0x68 && b1 == 0x65 && b2 == 0x61 && b3 == 0x64 { mask.insert(.head) }
          else if b0 == 0x73 && b1 == 0x70 && b2 == 0x61 && b3 == 0x6E { mask.insert(.span) }
        case 5:
          let b1 = asciiLowercased(ptr[nameStart + 1])
          let b2 = asciiLowercased(ptr[nameStart + 2])
          let b3 = asciiLowercased(ptr[nameStart + 3])
          let b4 = asciiLowercased(ptr[nameStart + 4])
          if b0 == 0x73 && b1 == 0x74 && b2 == 0x79 && b3 == 0x6C && b4 == 0x65 { mask.insert(.style) }
          else if b0 == 0x74 && b1 == 0x61 && b2 == 0x62 && b3 == 0x6C && b4 == 0x65 { mask.insert(.table) }
        case 6:
          let b1 = asciiLowercased(ptr[nameStart + 1])
          let b2 = asciiLowercased(ptr[nameStart + 2])
          let b3 = asciiLowercased(ptr[nameStart + 3])
          let b4 = asciiLowercased(ptr[nameStart + 4])
          let b5 = asciiLowercased(ptr[nameStart + 5])
          if b0 == 0x73 && b1 == 0x63 && b2 == 0x72 && b3 == 0x69 && b4 == 0x70 && b5 == 0x74 { mask.insert(.script) }
          else if b0 == 0x73 && b1 == 0x74 && b2 == 0x72 && b3 == 0x69 && b4 == 0x6B && b5 == 0x65 { mask.insert(.strike) }
          else if b0 == 0x73 && b1 == 0x74 && b2 == 0x72 && b3 == 0x6F && b4 == 0x6E && b5 == 0x67 { mask.insert(.strong) }
        case 10:
          if b0 == 0x62
              && asciiLowercased(ptr[nameStart + 1]) == 0x6C
              && asciiLowercased(ptr[nameStart + 2]) == 0x6F
              && asciiLowercased(ptr[nameStart + 3]) == 0x63
              && asciiLowercased(ptr[nameStart + 4]) == 0x6B
              && asciiLowercased(ptr[nameStart + 5]) == 0x71
              && asciiLowercased(ptr[nameStart + 6]) == 0x75
              && asciiLowercased(ptr[nameStart + 7]) == 0x6F
              && asciiLowercased(ptr[nameStart + 8]) == 0x74
              && asciiLowercased(ptr[nameStart + 9]) == 0x65 {
            mask.insert(.blockquote)
          }
        default:
          break
        }
      }
    }
    return mask
  }

  nonisolated static func htmlToMarkdown(_ html: String) -> String {
    var sentinelPrefix = "CBMD_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))_"
    while html.contains(sentinelPrefix) {
      sentinelPrefix = "CBMD_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))_"
    }

    var placeholders: [String] = []
    func makePlaceholder(_ value: String) -> String {
      let idx = placeholders.count
      placeholders.append(value)
      return "\(sentinelPrefix)\(idx)_END"
    }
    func resolvePlaceholders(_ text: String) -> String {
      placeholders.isEmpty ? text : restorePlaceholders(in: text, prefix: sentinelPrefix, placeholders: placeholders)
    }

    let mask = htmlTagMask(in: html)
    var result = mask.contains(.comment) ? removingHTMLComments(from: html) : html
    if mask.contains(.head) {
      result = removingHTMLElements(named: "head", in: result)
    }
    if mask.contains(.style) {
      result = removingHTMLElements(named: "style", in: result, rawText: true)
    }
    if mask.contains(.script) {
      result = removingHTMLElements(named: "script", in: result, rawText: true)
    }

    // Extract <pre> blocks (including <pre><code>...</code></pre>)
    if mask.contains(.pre) {
      result = replacingHTMLElements(named: "pre", in: result) { _, inner in
        let withNewlines = replacingVoidTag(named: "br", in: inner, with: "\n")
        let plain = decodeHTMLText(strippingHTMLTagsLinearly(withNewlines))
        return "\n\n\(makePlaceholder(wrapInCodeBlock(plain)))\n\n"
      }
    }

    // Extract inline <code>...</code>
    if mask.contains(.code) {
      result = replacingHTMLElements(named: "code", in: result) { _, inner in
        let plain = decodeHTMLText(strippingHTMLTagsLinearly(inner))
        return makePlaceholder(wrapInInlineCode(plain))
      }
    }

    // Convert tables before block/paragraph tags
    if mask.contains(.table) {
      result = replacingHTMLElements(named: "table", in: result) { _, inner in
        let tableMD = convertHTMLTable(inner, makePlaceholder: makePlaceholder, resolvePlaceholders: resolvePlaceholders)
        return tableMD.isEmpty ? "" : "\n\n\(makePlaceholder(tableMD))\n\n"
      }
    }

    // Convert lists
    if mask.contains(.ul) {
      result = replacingHTMLElements(named: "ul", in: result) { _, inner in
        let itemsMD = convertHTMLListItems(inner, ordered: false, makePlaceholder: makePlaceholder)
        return itemsMD.isEmpty ? "" : "\n\n\(itemsMD)\n\n"
      }
    }
    if mask.contains(.ol) {
      result = replacingHTMLElements(named: "ol", in: result) { _, inner in
        let itemsMD = convertHTMLListItems(inner, ordered: true, makePlaceholder: makePlaceholder)
        return itemsMD.isEmpty ? "" : "\n\n\(itemsMD)\n\n"
      }
    }

    // Convert headings h1..h6 before blockquotes so headings inside blockquotes are preserved
    let headingSpecs: [(HTMLTagMask, String, String)] = [
      (.h1, "h1", "#"),
      (.h2, "h2", "##"),
      (.h3, "h3", "###"),
      (.h4, "h4", "####"),
      (.h5, "h5", "#####"),
      (.h6, "h6", "######"),
    ]
    for (headingMask, tagName, hashes) in headingSpecs where mask.contains(headingMask) {
      result = replacingHTMLElements(named: tagName, in: result) { _, inner in
        var text = convertInlineHTMLElements(inner, makePlaceholder: makePlaceholder)
        text = flatteningBlockAndBreakTags(in: text)
        text = collapsingWhitespace(in: strippingHTMLTagsLinearly(text))
          .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "" : "\n\n\(hashes) \(text)\n\n"
      }
    }

    // Convert blockquotes
    if mask.contains(.blockquote) {
      result = replacingHTMLElements(named: "blockquote", in: result) { _, inner in
        var body = convertInlineHTMLElements(inner, makePlaceholder: makePlaceholder)
        body = replacingVoidTag(named: "br", in: body, with: "\n")
        body = replacingClosingTag(named: "p", in: body, with: "\n\n")
        body = replacingClosingTag(named: "div", in: body, with: "\n\n")
        body = strippingHTMLTagsLinearly(body)
        while body.contains("\n\n\n") {
          body = body.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        var quoteLines = lines(in: body)
        while let first = quoteLines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
          quoteLines.removeFirst()
        }
        while let last = quoteLines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
          quoteLines.removeLast()
        }
        guard !quoteLines.isEmpty else {
          return ""
        }
        let formatted = quoteLines.map { line in
          let trimmed = line.trimmingCharacters(in: .whitespaces)
          return trimmed.isEmpty ? ">" : "> \(trimmed)"
        }.joined(separator: "\n")
        return "\n\n\(formatted)\n\n"
      }
    }

    // Convert <hr>
    if mask.contains(.hr) {
      result = replacingVoidTag(named: "hr", in: result, with: "\n\n---\n\n")
    }

    // Convert inline elements
    if !mask.isDisjoint(with: .inlineMask) {
      result = convertInlineHTMLElements(result, makePlaceholder: makePlaceholder)
    }

    // Line breaks and block endings
    if mask.contains(.br) {
      result = replacingVoidTag(named: "br", in: result, with: "\n")
    }
    if mask.contains(.p) {
      result = replacingClosingTag(named: "p", in: result, with: "\n\n")
    }
    if mask.contains(.div) {
      result = replacingClosingTag(named: "div", in: result, with: "\n\n")
    }

    // Strip remaining HTML tags linearly and decode entities
    result = decodeHTMLText(strippingHTMLTagsLinearly(result))

    // Trim trailing spaces on each line and collapse 3+ newlines
    result = lines(in: result)
      .map { trimmingTrailingWhitespaces(from: $0) }
      .joined(separator: "\n")
    while result.contains("\n\n\n") {
      result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
    }
    result = result.trimmingCharacters(in: .whitespacesAndNewlines)

    // Restore placeholders in a single linear forward pass
    if !placeholders.isEmpty {
      result = restorePlaceholders(in: result, prefix: sentinelPrefix, placeholders: placeholders)
    }

    return result
  }

  private nonisolated static func escapingMarkdownBrackets(_ text: String) -> String {
    guard text.contains("[") || text.contains("]") || text.hasSuffix("\\") else {
      return text
    }
    var escaped = ""
    escaped.reserveCapacity(text.count + 4)
    var pendingBackslashes = 0
    for ch in text {
      if ch == "\\" {
        pendingBackslashes += 1
      } else if ch == "[" || ch == "]" {
        if pendingBackslashes > 0 {
          escaped.append(String(repeating: "\\", count: pendingBackslashes * 2))
          pendingBackslashes = 0
        }
        escaped.append("\\")
        escaped.append(ch)
      } else {
        if pendingBackslashes > 0 {
          escaped.append(String(repeating: "\\", count: pendingBackslashes))
          pendingBackslashes = 0
        }
        escaped.append(ch)
      }
    }
    if pendingBackslashes > 0 {
      escaped.append(String(repeating: "\\", count: pendingBackslashes * 2))
    }
    return escaped
  }

  private nonisolated static func convertInlineHTMLElements(
    _ html: String,
    makePlaceholder: (String) -> String
  ) -> String {
    var unusedBudget = 32
    return convertInlineHTMLElements(
      html,
      depth: 0,
      remainingInSubtree: &unusedBudget,
      maskHint: nil,
      makePlaceholder: makePlaceholder
    )
  }

  private nonisolated static func convertInlineHTMLElements(
    _ html: String,
    depth: Int,
    remainingInSubtree: inout Int,
    maskHint: HTMLTagMask?,
    makePlaceholder: (String) -> String
  ) -> String {
    guard html.utf8.contains(0x3C), depth < 16 else {
      return html
    }
    if depth > 0 {
      guard remainingInSubtree > 0 else {
        return html
      }
      remainingInSubtree -= 1
    }

    let mask: HTMLTagMask
    if let maskHint, maskHint.rawValue.nonzeroBitCount <= 1 {
      mask = maskHint
    } else {
      mask = htmlTagMask(in: html)
    }
    let inlineMask = mask.intersection(.inlineMask)
    guard !inlineMask.isEmpty else {
      return html
    }

    var result = html
    if inlineMask.contains(.img) {
      result = replacingVoidTagWithAttributes(named: "img", in: result) { attrs in
        let rawSrc = htmlAttribute("src", in: attrs) ?? ""
        let rawAlt = htmlAttribute("alt", in: attrs) ?? ""
        let decodedAlt = decodeHTMLText(rawAlt)
          .replacingOccurrences(of: "\r\n", with: " ")
          .replacingOccurrences(of: "\n", with: " ")
          .replacingOccurrences(of: "\r", with: " ")
        let escapedAlt = escapingMarkdownBrackets(decodedAlt)
        if let safeSrc = sanitizedURL(rawSrc, context: .markdownImage, decodeEntities: true) {
          return makePlaceholder("![\(escapedAlt)](\(safeSrc))")
        }
        return makePlaceholder(escapedAlt)
      }
    }

    if inlineMask.contains(.a) {
      result = replacingHTMLElements(named: "a", in: result) { attrs, inner in
        let innerConverted: String
        if !inner.utf8.contains(0x3C) {
          innerConverted = inner
        } else if depth == 0 {
          var childBudget = 32
          innerConverted = convertInlineHTMLElements(
            inner,
            depth: 1,
            remainingInSubtree: &childBudget,
            maskHint: inlineMask,
            makePlaceholder: makePlaceholder
          )
        } else {
          innerConverted = convertInlineHTMLElements(
            inner,
            depth: depth + 1,
            remainingInSubtree: &remainingInSubtree,
            maskHint: inlineMask,
            makePlaceholder: makePlaceholder
          )
        }
        let rawHref = htmlAttribute("href", in: attrs) ?? ""
        if let safeHref = sanitizedURL(rawHref, context: .markdownLink, decodeEntities: true) {
          let labelText = decodeHTMLText(strippingHTMLTagsLinearly(innerConverted))
          let escapedLabel = escapingMarkdownBrackets(labelText)
          return makePlaceholder("[\(escapedLabel)](\(safeHref))")
        }
        return innerConverted
      }
    }

    for (tagMask, tag) in [(HTMLTagMask.strong, "strong"), (.b, "b")] where inlineMask.contains(tagMask) {
      result = replacingHTMLElements(named: tag, in: result) { _, inner in
        let converted: String
        if !inner.utf8.contains(0x3C) {
          converted = inner
        } else if depth == 0 {
          var childBudget = 32
          converted = convertInlineHTMLElements(
            inner,
            depth: 1,
            remainingInSubtree: &childBudget,
            maskHint: inlineMask,
            makePlaceholder: makePlaceholder
          )
        } else {
          converted = convertInlineHTMLElements(
            inner,
            depth: depth + 1,
            remainingInSubtree: &remainingInSubtree,
            maskHint: inlineMask,
            makePlaceholder: makePlaceholder
          )
        }
        return wrapInlineMarkdown(converted, marker: "**")
      }
    }
    for (tagMask, tag) in [(HTMLTagMask.em, "em"), (.i, "i")] where inlineMask.contains(tagMask) {
      result = replacingHTMLElements(named: tag, in: result) { _, inner in
        let converted: String
        if !inner.utf8.contains(0x3C) {
          converted = inner
        } else if depth == 0 {
          var childBudget = 32
          converted = convertInlineHTMLElements(
            inner,
            depth: 1,
            remainingInSubtree: &childBudget,
            maskHint: inlineMask,
            makePlaceholder: makePlaceholder
          )
        } else {
          converted = convertInlineHTMLElements(
            inner,
            depth: depth + 1,
            remainingInSubtree: &remainingInSubtree,
            maskHint: inlineMask,
            makePlaceholder: makePlaceholder
          )
        }
        return wrapInlineMarkdown(converted, marker: "*")
      }
    }
    for (tagMask, tag) in [(HTMLTagMask.del, "del"), (.s, "s"), (.strike, "strike")] where inlineMask.contains(tagMask) {
      result = replacingHTMLElements(named: tag, in: result) { _, inner in
        let converted: String
        if !inner.utf8.contains(0x3C) {
          converted = inner
        } else if depth == 0 {
          var childBudget = 32
          converted = convertInlineHTMLElements(
            inner,
            depth: 1,
            remainingInSubtree: &childBudget,
            maskHint: inlineMask,
            makePlaceholder: makePlaceholder
          )
        } else {
          converted = convertInlineHTMLElements(
            inner,
            depth: depth + 1,
            remainingInSubtree: &remainingInSubtree,
            maskHint: inlineMask,
            makePlaceholder: makePlaceholder
          )
        }
        return wrapInlineMarkdown(converted, marker: "~~")
      }
    }

    if inlineMask.contains(.span) {
      result = replacingHTMLElements(named: "span", in: result) { attrs, inner in
        var content: String
        if !inner.utf8.contains(0x3C) {
          content = inner
        } else if depth == 0 {
          var childBudget = 32
          content = convertInlineHTMLElements(
            inner,
            depth: 1,
            remainingInSubtree: &childBudget,
            maskHint: inlineMask,
            makePlaceholder: makePlaceholder
          )
        } else {
          content = convertInlineHTMLElements(
            inner,
            depth: depth + 1,
            remainingInSubtree: &remainingInSubtree,
            maskHint: inlineMask,
            makePlaceholder: makePlaceholder
          )
        }
        guard let style = htmlAttribute("style", in: attrs)?.lowercased() else {
          return content
        }
        if isStrikeStyle(style) {
          content = wrapInlineMarkdown(content, marker: "~~")
        }
        if isItalicStyle(style) {
          content = wrapInlineMarkdown(content, marker: "*")
        }
        if isBoldStyle(style) {
          content = wrapInlineMarkdown(content, marker: "**")
        }
        return content
      }
    }

    return result
  }

  private nonisolated static func wrapInlineMarkdown(_ content: String, marker: String) -> String {
    guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return ""
    }
    let leadingWS = String(content.prefix(while: { $0.isWhitespace }))
    let afterLeading = content.dropFirst(leadingWS.count)
    let trailingWS = String(afterLeading.reversed().prefix(while: { $0.isWhitespace }).reversed())
    let core = String(afterLeading.dropLast(trailingWS.count))
    guard !core.isEmpty else {
      return ""
    }
    if core.hasPrefix(marker) && core.hasSuffix(marker) && core.count >= marker.count * 2 {
      let middle = core.dropFirst(marker.count).dropLast(marker.count)
      if !middle.contains(marker) {
        return "\(leadingWS)\(core)\(trailingWS)"
      }
    }
    return "\(leadingWS)\(marker)\(core)\(marker)\(trailingWS)"
  }

  private nonisolated static func isBoldStyle(_ style: String) -> Bool {
    guard let range = style.range(of: "font-weight") else {
      return false
    }
    let after = style[range.upperBound...]
    let value = after.drop(while: { $0 == ":" || $0.isWhitespace }).prefix(while: { $0 != ";" && !$0.isWhitespace })
    if value == "bold" {
      return true
    }
    if let weight = Int(value), weight >= 600 {
      return true
    }
    return false
  }

  private nonisolated static func isItalicStyle(_ style: String) -> Bool {
    guard let range = style.range(of: "font-style") else {
      return false
    }
    let after = style[range.upperBound...]
    let value = after.drop(while: { $0 == ":" || $0.isWhitespace }).prefix(while: { $0 != ";" && !$0.isWhitespace })
    return value == "italic"
  }

  private nonisolated static func isStrikeStyle(_ style: String) -> Bool {
    for prop in ["text-decoration-line", "text-decoration"] {
      if let range = style.range(of: prop) {
        let after = style[range.upperBound...]
        let value = after.drop(while: { $0 == ":" || $0.isWhitespace }).prefix(while: { $0 != ";" })
        if value.contains("line-through") {
          return true
        }
      }
    }
    return false
  }

  private nonisolated static func convertHTMLTable(
    _ tableHTML: String,
    makePlaceholder: (String) -> String,
    resolvePlaceholders: (String) -> String
  ) -> String {
    var rows: [[String]] = []
    _ = replacingHTMLElements(named: "tr", in: tableHTML) { _, trInner in
      let cells = extractTableCells(
        from: trInner,
        makePlaceholder: makePlaceholder,
        resolvePlaceholders: resolvePlaceholders
      )
      if !cells.isEmpty {
        rows.append(cells)
      }
      return ""
    }
    return formatMarkdownTable(rows: rows)
  }

  private nonisolated static func extractTableCells(
    from trInner: String,
    makePlaceholder: (String) -> String,
    resolvePlaceholders: (String) -> String
  ) -> [String] {
    let bytes = Array(trInner.utf8)
    let count = bytes.count
    guard count >= 4 else {
      return []
    }
    let thBytes: [UInt8] = [0x74, 0x68] // "th"
    let tdBytes: [UInt8] = [0x74, 0x64] // "td"

    return bytes.withUnsafeBufferPointer { buf in
      guard let ptr = buf.baseAddress else { return [] }
      var cells: [String] = []
      var searchFrom = 0
      var noClosingDoubleQuote = false
      var noClosingSingleQuote = false
      var noCloseTD = false
      var noCloseTH = false

      while searchFrom + 3 <= count {
        guard let match = memchr(ptr + searchFrom, 0x3C, count - searchFrom) else { break }
        searchFrom = UnsafeRawPointer(match).assumingMemoryBound(to: UInt8.self) - ptr
        let nameStart = searchFrom + 1
        let nameEnd = nameStart + 2
        guard nameEnd <= count else { break }

        let b0 = asciiLowercased(ptr[nameStart])
        let b1 = asciiLowercased(ptr[nameStart + 1])
        let isTH: Bool
        let tagBytes: [UInt8]
        if b0 == 0x74 && b1 == 0x68 { // "th"
          if noCloseTH {
            if noCloseTD { break }
            searchFrom = nameEnd
            continue
          }
          isTH = true
          tagBytes = thBytes
        } else if b0 == 0x74 && b1 == 0x64 { // "td"
          if noCloseTD {
            if noCloseTH { break }
            searchFrom = nameEnd
            continue
          }
          isTH = false
          tagBytes = tdBytes
        } else {
          searchFrom += 1
          continue
        }

        if nameEnd < count && !isHTMLTagDelimiter(ptr[nameEnd], allowSlash: true) {
          searchFrom = nameEnd
          continue
        }

        let openEnd: Int
        if nameEnd < count && ptr[nameEnd] == 0x3E {
          openEnd = nameEnd
        } else {
          switch scanHTMLTagEnd(
            in: ptr,
            count: count,
            from: nameEnd,
            noClosingDoubleQuote: &noClosingDoubleQuote,
            noClosingSingleQuote: &noClosingSingleQuote
          ) {
          case .found(let gt):
            openEnd = gt
          case .interrupted(let nextLT):
            searchFrom = nextLT
            continue
          case .eof(inQuote: false):
            searchFrom = count
            continue
          case .eof(inQuote: true):
            searchFrom = nameEnd
            continue
          }
        }

        guard let close = findMatchingCloseTag(
          nameBytes: tagBytes,
          in: ptr,
          count: count,
          startingAt: openEnd + 1
        ) else {
          if isTH { noCloseTH = true } else { noCloseTD = true }
          if noCloseTH && noCloseTD { break }
          searchFrom = openEnd + 1
          continue
        }

        let inner = String(decoding: UnsafeBufferPointer(start: ptr + openEnd + 1, count: close.lowerBound - (openEnd + 1)), as: UTF8.self)
        cells.append(flattenTableCell(inner, makePlaceholder: makePlaceholder, resolvePlaceholders: resolvePlaceholders))
        searchFrom = close.upperBound
      }

      return cells
    }
  }

  private nonisolated static func flatteningBlockAndBreakTags(in html: String) -> String {
    var result = replacingVoidTag(named: "br", in: html, with: " ")
    result = replacingClosingTag(named: "p", in: result, with: " ")
    return replacingClosingTag(named: "div", in: result, with: " ")
  }

  private nonisolated static func flattenTableCell(
    _ html: String,
    makePlaceholder: (String) -> String,
    resolvePlaceholders: (String) -> String
  ) -> String {
    var cell = convertInlineHTMLElements(html, makePlaceholder: makePlaceholder)
    cell = flatteningBlockAndBreakTags(in: cell)
    cell = decodeHTMLText(strippingHTMLTagsLinearly(cell))
    cell = resolvePlaceholders(cell)
    return collapsingWhitespace(in: cell).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private nonisolated static func convertHTMLListItems(
    _ listHTML: String,
    ordered: Bool,
    makePlaceholder: (String) -> String
  ) -> String {
    var items: [String] = []
    var itemNumber = 1
    _ = replacingHTMLElements(named: "li", in: listHTML) { _, inner in
      var checkboxPrefix = ""
      var itemHTML = replacingVoidTagWithAttributes(named: "input", in: inner) { attrs in
        let typeAttr = htmlAttribute("type", in: attrs)?.lowercased()
        if typeAttr == "checkbox", checkboxPrefix.isEmpty {
          checkboxPrefix = hasHTMLAttribute("checked", in: attrs) ? "[x] " : "[ ] "
        }
        return ""
      }
      itemHTML = convertInlineHTMLElements(itemHTML, makePlaceholder: makePlaceholder)
      itemHTML = flatteningBlockAndBreakTags(in: itemHTML)
      let text = collapsingWhitespace(in: strippingHTMLTagsLinearly(itemHTML))
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if ordered {
        items.append("\(itemNumber). \(checkboxPrefix)\(text)")
        itemNumber += 1
      } else {
        items.append("- \(checkboxPrefix)\(text)")
      }
      return ""
    }
    return items.joined(separator: "\n")
  }

  private nonisolated static func removingHTMLComments(from html: String) -> String {
    let bytes = Array(html.utf8)
    let count = bytes.count
    guard count >= 7 else {
      return html
    }

    return bytes.withUnsafeBufferPointer { buf in
      guard let ptr = buf.baseAddress else { return html }
      var output: [UInt8] = []
      var copiedUpTo = 0
      var i = 0

      while i + 3 < count {
        if ptr[i] == 0x3C && ptr[i + 1] == 0x21 && ptr[i + 2] == 0x2D && ptr[i + 3] == 0x2D {
          var j = i + 4
          var closeStart: Int?
          while j + 2 < count {
            if ptr[j] == 0x2D && ptr[j + 1] == 0x2D && ptr[j + 2] == 0x3E {
              closeStart = j
              break
            }
            j += 1
          }
          guard let close = closeStart else {
            break
          }
          if output.isEmpty {
            output.reserveCapacity(count)
          }
          output.append(contentsOf: bytes[copiedUpTo..<i])
          copiedUpTo = close + 3
          i = copiedUpTo
        } else {
          i += 1
        }
      }

      if copiedUpTo == 0 {
        return html
      }
      output.append(contentsOf: bytes[copiedUpTo..<count])
      return String(decoding: output, as: UTF8.self)
    }
  }

  private nonisolated static func removingHTMLElements(named name: String, in html: String, rawText: Bool = false) -> String {
    replacingHTMLElements(named: name, in: html, rawText: rawText) { _, _ in "" }
  }

  private nonisolated static func replacingHTMLElements(
    named name: String,
    in html: String,
    rawText: Bool = false,
    with replacement: (_ attributes: String, _ innerHTML: String) -> String
  ) -> String {
    let nameBytes = Array(name.lowercased().utf8)
    let nameCount = nameBytes.count
    let bytes = Array(html.utf8)
    let count = bytes.count
    guard count >= nameCount + 2, nameCount > 0 else {
      return html
    }

    return bytes.withUnsafeBufferPointer { buf in
      guard let ptr = buf.baseAddress else { return html }
      var output: [UInt8] = []
      var copiedUpTo = 0
      var searchFrom = 0
      var noClosingDoubleQuote = false
      var noClosingSingleQuote = false

      while searchFrom + 1 + nameCount <= count {
        guard let match = memchr(ptr + searchFrom, 0x3C, count - searchFrom) else { break }
        searchFrom = UnsafeRawPointer(match).assumingMemoryBound(to: UInt8.self) - ptr
        let nameStart = searchFrom + 1
        let nameEnd = nameStart + nameCount
        guard nameEnd <= count else { break }
        guard matchesASCIICaseInsensitive(ptr + nameStart, nameBytes) else {
          searchFrom += 1
          continue
        }
        if nameEnd < count {
          let d = ptr[nameEnd]
          guard d == 0x3E || d == 0x2F || d == 0x20 || d == 0x09 || d == 0x0A || d == 0x0D || d == 0x0C else {
            searchFrom = nameEnd
            continue
          }
        }

        let openEnd: Int
        if nameEnd < count && ptr[nameEnd] == 0x3E {
          openEnd = nameEnd
        } else {
          switch scanHTMLTagEnd(
            in: ptr,
            count: count,
            from: nameEnd,
            noClosingDoubleQuote: &noClosingDoubleQuote,
            noClosingSingleQuote: &noClosingSingleQuote
          ) {
          case .found(let gt):
            openEnd = gt
          case .interrupted(let nextLT):
            searchFrom = nextLT
            continue
          case .eof(inQuote: false):
            searchFrom = count
            continue
          case .eof(inQuote: true):
            searchFrom = nameEnd
            continue
          }
        }

        let isSelfClosing = isSelfClosingHTMLTag(ptr: ptr, nameEnd: nameEnd, openEnd: openEnd)
        if isSelfClosing {
          let attrEnd = openEnd - 1
          let attributes = attrEnd <= nameEnd
            ? ""
            : String(decoding: UnsafeBufferPointer(start: ptr + nameEnd, count: attrEnd - nameEnd), as: UTF8.self)
          if output.isEmpty {
            output.reserveCapacity(count)
          }
          output.append(contentsOf: bytes[copiedUpTo..<searchFrom])
          output.append(contentsOf: replacement(attributes, "").utf8)
          copiedUpTo = openEnd + 1
          searchFrom = openEnd + 1
          continue
        }

        guard let close = findMatchingCloseTag(
          nameBytes: nameBytes,
          in: ptr,
          count: count,
          startingAt: openEnd + 1,
          rawText: rawText
        ) else {
          break
        }

        let attributes = openEnd == nameEnd
          ? ""
          : String(decoding: UnsafeBufferPointer(start: ptr + nameEnd, count: openEnd - nameEnd), as: UTF8.self)
        let inner = String(decoding: UnsafeBufferPointer(start: ptr + openEnd + 1, count: close.lowerBound - (openEnd + 1)), as: UTF8.self)
        if output.isEmpty {
          output.reserveCapacity(count)
        }
        output.append(contentsOf: bytes[copiedUpTo..<searchFrom])
        output.append(contentsOf: replacement(attributes, inner).utf8)
        copiedUpTo = close.upperBound
        searchFrom = close.upperBound
      }

      if copiedUpTo == 0 {
        return html
      }
      output.append(contentsOf: bytes[copiedUpTo..<count])
      return String(decoding: output, as: UTF8.self)
    }
  }

  private nonisolated static func findMatchingCloseTag(
    nameBytes: [UInt8],
    in ptr: UnsafePointer<UInt8>,
    count: Int,
    startingAt start: Int,
    rawText: Bool = false
  ) -> Range<Int>? {
    let nameCount = nameBytes.count
    guard nameCount > 0 else { return nil }
    return nameBytes.withUnsafeBufferPointer { nameBuf in
      guard let namePtr = nameBuf.baseAddress else { return nil }
      var depth = 1
      var i = start
      var noClosingDoubleQuote = false
      var noClosingSingleQuote = false

      while i < count {
        guard let match = memchr(ptr + i, 0x3C, count - i) else { break }
        let tagStart = UnsafeRawPointer(match).assumingMemoryBound(to: UInt8.self) - ptr
        i = tagStart + 1
        guard i < count else { break }

        if ptr[i] == 0x2F { // '</'
          let nameStart = i + 1
          let nameEnd = nameStart + nameCount
          if nameEnd <= count && matchesASCIICaseInsensitive(ptr + nameStart, namePtr, count: nameCount) {
            if nameEnd < count && ptr[nameEnd] == 0x3E {
              depth -= 1
              if depth == 0 {
                return tagStart..<(nameEnd + 1)
              }
              i = nameEnd + 1
              continue
            }
            if nameEnd == count || isHTMLTagDelimiter(ptr[nameEnd], allowSlash: false) {
              var j = nameEnd
              while j < count && ptr[j] != 0x3E {
                j += 1
              }
              guard j < count else {
                return nil
              }
              depth -= 1
              if depth == 0 {
                return tagStart..<(j + 1)
              }
              i = j + 1
              continue
            }
          }
        } else if !rawText {
          let nameStart = i
          let nameEnd = nameStart + nameCount
          if nameEnd <= count && matchesASCIICaseInsensitive(ptr + nameStart, namePtr, count: nameCount) {
            if nameEnd < count && ptr[nameEnd] == 0x3E {
              depth += 1
              i = nameEnd + 1
              continue
            }
            if nameEnd == count || isHTMLTagDelimiter(ptr[nameEnd], allowSlash: true) {
              switch scanHTMLTagEnd(
                in: ptr,
                count: count,
                from: nameEnd,
                noClosingDoubleQuote: &noClosingDoubleQuote,
                noClosingSingleQuote: &noClosingSingleQuote
              ) {
              case .found(let closeGT):
                let isSelfClosing = isSelfClosingHTMLTag(ptr: ptr, nameEnd: nameEnd, openEnd: closeGT)
                if !isSelfClosing {
                  depth += 1
                }
                i = closeGT + 1
                continue
              case .interrupted(let nextLT):
                i = nextLT
                continue
              case .eof(inQuote: false):
                return nil
              case .eof(inQuote: true):
                i = nameEnd
                continue
              }
            }
          }
          let b = ptr[i]
          if (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) {
            switch scanHTMLTagEnd(
              in: ptr,
              count: count,
              from: i + 1,
              noClosingDoubleQuote: &noClosingDoubleQuote,
              noClosingSingleQuote: &noClosingSingleQuote
            ) {
            case .found(let closeGT):
              i = closeGT + 1
              continue
            case .interrupted(let nextLT):
              i = nextLT
              continue
            case .eof(inQuote: false):
              return nil
            case .eof(inQuote: true):
              break
            }
          }
        }
      }

      return nil
    }
  }

  private nonisolated static func replacingVoidTag(named name: String, in html: String, with replacement: String) -> String {
    replacingVoidTagWithAttributes(named: name, in: html) { _ in replacement }
  }

  private nonisolated static func replacingVoidTagWithAttributes(
    named name: String,
    in html: String,
    with replacement: (String) -> String
  ) -> String {
    let nameBytes = Array(name.lowercased().utf8)
    let nameCount = nameBytes.count
    let bytes = Array(html.utf8)
    let count = bytes.count
    guard count >= nameCount + 2 else {
      return html
    }

    return bytes.withUnsafeBufferPointer { buf in
      guard let ptr = buf.baseAddress else { return html }
      var output: [UInt8] = []
      var copiedUpTo = 0
      var searchFrom = 0
      var noClosingDoubleQuote = false
      var noClosingSingleQuote = false

      while searchFrom + 1 + nameCount <= count {
        guard ptr[searchFrom] == 0x3C else {
          searchFrom += 1
          continue
        }
        let nameStart = searchFrom + 1
        let nameEnd = nameStart + nameCount
        guard nameEnd <= count, matchesASCIICaseInsensitive(ptr + nameStart, nameBytes) else {
          searchFrom += 1
          continue
        }
        if nameEnd < count && !isHTMLTagDelimiter(ptr[nameEnd], allowSlash: true) {
          searchFrom = nameEnd
          continue
        }

        switch scanHTMLTagEnd(
          in: ptr,
          count: count,
          from: nameEnd,
          noClosingDoubleQuote: &noClosingDoubleQuote,
          noClosingSingleQuote: &noClosingSingleQuote
        ) {
        case .found(let closeGT):
          let inside = String(decoding: UnsafeBufferPointer(start: ptr + nameEnd, count: closeGT - nameEnd), as: UTF8.self)
          if output.isEmpty {
            output.reserveCapacity(count)
          }
          output.append(contentsOf: bytes[copiedUpTo..<searchFrom])
          output.append(contentsOf: replacement(inside).utf8)
          copiedUpTo = closeGT + 1
          searchFrom = closeGT + 1
        case .interrupted(let nextLT):
          searchFrom = nextLT
        case .eof(inQuote: false):
          searchFrom = count
        case .eof(inQuote: true):
          searchFrom = nameEnd
        }
      }

      if copiedUpTo == 0 {
        return html
      }
      output.append(contentsOf: bytes[copiedUpTo..<count])
      return String(decoding: output, as: UTF8.self)
    }
  }

  private nonisolated static func replacingClosingTag(named name: String, in html: String, with replacement: String) -> String {
    let nameBytes = Array(name.lowercased().utf8)
    let nameCount = nameBytes.count
    let bytes = Array(html.utf8)
    let count = bytes.count
    guard count >= nameCount + 3 else {
      return html
    }

    return bytes.withUnsafeBufferPointer { buf in
      guard let ptr = buf.baseAddress else { return html }
      var output: [UInt8] = []
      var copiedUpTo = 0
      var searchFrom = 0
      let replacementBytes = Array(replacement.utf8)

      while searchFrom + 2 + nameCount <= count {
        guard ptr[searchFrom] == 0x3C && ptr[searchFrom + 1] == 0x2F else {
          searchFrom += 1
          continue
        }
        let nameStart = searchFrom + 2
        let nameEnd = nameStart + nameCount
        guard nameEnd <= count, matchesASCIICaseInsensitive(ptr + nameStart, nameBytes) else {
          searchFrom += 2
          continue
        }
        if nameEnd < count && !isHTMLTagDelimiter(ptr[nameEnd], allowSlash: false) {
          searchFrom = nameEnd
          continue
        }
        var j = nameEnd
        while j < count && ptr[j] != 0x3E {
          j += 1
        }
        guard j < count else {
          break
        }
        if output.isEmpty {
          output.reserveCapacity(count)
        }
        output.append(contentsOf: bytes[copiedUpTo..<searchFrom])
        output.append(contentsOf: replacementBytes)
        copiedUpTo = j + 1
        searchFrom = j + 1
      }

      if copiedUpTo == 0 {
        return html
      }
      output.append(contentsOf: bytes[copiedUpTo..<count])
      return String(decoding: output, as: UTF8.self)
    }
  }

  private nonisolated static func strippingHTMLTagsLinearly(_ html: String) -> String {
    let bytes = Array(html.utf8)
    let count = bytes.count
    guard count >= 2 else {
      return html
    }

    return bytes.withUnsafeBufferPointer { buf in
      guard let ptr = buf.baseAddress else { return html }
      var output: [UInt8] = []
      var copiedUpTo = 0
      var searchFrom = 0
      var noClosingDoubleQuote = false
      var noClosingSingleQuote = false

      while searchFrom < count {
        guard let match = memchr(ptr + searchFrom, 0x3C, count - searchFrom) else { break }
        searchFrom = UnsafeRawPointer(match).assumingMemoryBound(to: UInt8.self) - ptr
        guard searchFrom + 1 < count else { break }
        let nextByte = ptr[searchFrom + 1]
        guard isASCIIAlpha(nextByte) || nextByte == 0x2F || nextByte == 0x21 || nextByte == 0x3F else {
          searchFrom += 1
          continue
        }

        switch scanHTMLTagEnd(
          in: ptr,
          count: count,
          from: searchFrom + 1,
          noClosingDoubleQuote: &noClosingDoubleQuote,
          noClosingSingleQuote: &noClosingSingleQuote
        ) {
        case .found(let closeGT):
          if output.isEmpty {
            output.reserveCapacity(count)
          }
          output.append(contentsOf: bytes[copiedUpTo..<searchFrom])
          copiedUpTo = closeGT + 1
          searchFrom = closeGT + 1
        case .interrupted(let nextLT):
          searchFrom = nextLT
        case .eof(inQuote: false):
          searchFrom = count
        case .eof(inQuote: true):
          searchFrom += 1
        }
      }

      if copiedUpTo == 0 {
        return html
      }
      output.append(contentsOf: bytes[copiedUpTo..<count])
      return String(decoding: output, as: UTF8.self)
    }
  }

  private nonisolated static func findHTMLAttribute(
    _ name: String,
    in attributes: String
  ) -> (found: Bool, value: String?) {
    let target = name.lowercased()
    var cursor = attributes.startIndex

    while cursor < attributes.endIndex {
      while cursor < attributes.endIndex,
            attributes[cursor].isWhitespace || attributes[cursor] == "/" {
        cursor = attributes.index(after: cursor)
      }
      guard cursor < attributes.endIndex, attributes[cursor] != ">" else {
        break
      }

      let nameStart = cursor
      while cursor < attributes.endIndex,
            !attributes[cursor].isWhitespace,
            attributes[cursor] != "=",
            attributes[cursor] != "/",
            attributes[cursor] != ">" {
        cursor = attributes.index(after: cursor)
      }
      let attrName = attributes[nameStart..<cursor].lowercased()

      while cursor < attributes.endIndex, attributes[cursor].isWhitespace {
        cursor = attributes.index(after: cursor)
      }

      var attrValue: String?
      if cursor < attributes.endIndex, attributes[cursor] == "=" {
        cursor = attributes.index(after: cursor)
        while cursor < attributes.endIndex, attributes[cursor].isWhitespace {
          cursor = attributes.index(after: cursor)
        }
        if cursor < attributes.endIndex {
          let quote = attributes[cursor]
          if quote == "\"" || quote == "'" {
            let valueStart = attributes.index(after: cursor)
            if let valueEnd = attributes[valueStart...].firstIndex(of: quote) {
              attrValue = String(attributes[valueStart..<valueEnd])
              cursor = attributes.index(after: valueEnd)
            } else {
              attrValue = String(attributes[valueStart...])
              cursor = attributes.endIndex
            }
          } else {
            let valueStart = cursor
            while cursor < attributes.endIndex,
                  !attributes[cursor].isWhitespace,
                  attributes[cursor] != ">" {
              cursor = attributes.index(after: cursor)
            }
            attrValue = String(attributes[valueStart..<cursor])
          }
        } else {
          attrValue = ""
        }
      }

      if !attrName.isEmpty, attrName == target {
        return (true, attrValue)
      }
    }

    return (false, nil)
  }

  private nonisolated static func htmlAttribute(_ name: String, in attributes: String) -> String? {
    findHTMLAttribute(name, in: attributes).value
  }

  private nonisolated static func hasHTMLAttribute(_ name: String, in attributes: String) -> Bool {
    findHTMLAttribute(name, in: attributes).found
  }

  private nonisolated static func isSelfClosingHTMLTag(
    ptr: UnsafePointer<UInt8>,
    nameEnd: Int,
    openEnd: Int
  ) -> Bool {
    guard openEnd > nameEnd, ptr[openEnd - 1] == 0x2F else {
      return false
    }
    if openEnd - 1 == nameEnd {
      return true
    }
    let prev = ptr[openEnd - 2]
    return prev == 0x20 || prev == 0x09 || prev == 0x0A || prev == 0x0D || prev == 0x0C || prev == 0x22 || prev == 0x27
  }

  private nonisolated static func restorePlaceholders(
    in text: String,
    prefix: String,
    placeholders: [String]
  ) -> String {
    var current = text
    for _ in 0..<24 {
      guard current.contains(prefix) else { break }
      let next = restorePlaceholdersOnce(in: current, prefix: prefix, placeholders: placeholders)
      if next == current { break }
      current = next
    }
    return current
  }

  private nonisolated static func restorePlaceholdersOnce(
    in text: String,
    prefix: String,
    placeholders: [String]
  ) -> String {
    var result = ""
    var copiedUpTo = text.startIndex
    var searchFrom = text.startIndex

    while let prefixRange = text.range(of: prefix, range: searchFrom..<text.endIndex) {
      var digitEnd = prefixRange.upperBound
      while digitEnd < text.endIndex, text[digitEnd].isASCII, text[digitEnd].isNumber {
        digitEnd = text.index(after: digitEnd)
      }
      if digitEnd > prefixRange.upperBound,
         text[digitEnd...].hasPrefix("_END"),
         let idx = Int(text[prefixRange.upperBound..<digitEnd]),
         idx >= 0, idx < placeholders.count {
        let tokenEnd = text.index(digitEnd, offsetBy: 4)
        result += text[copiedUpTo..<prefixRange.lowerBound]
        result += placeholders[idx]
        copiedUpTo = tokenEnd
        searchFrom = tokenEnd
      } else {
        searchFrom = prefixRange.upperBound
      }
    }

    return result + text[copiedUpTo...]
  }

  // MARK: - RTF to Markdown

  private nonisolated struct RTFRunStyle: Equatable {
    let isMono: Bool
    let isBold: Bool
    let isItalic: Bool
    let isStrike: Bool
    let linkURL: String?
    let fontSize: CGFloat
  }

  private nonisolated enum RTFLineKind {
    case empty
    case code(String)
    case table([String])
    case formatted(String)
  }

  nonisolated static func rtfToMarkdown(_ rtfData: Data) -> String? {
    guard let attributed = NSAttributedString(rtf: rtfData, documentAttributes: nil) else {
      return nil
    }

    let nsString = attributed.string as NSString
    let totalLength = nsString.length
    guard totalLength > 0 else {
      return nil
    }

    var parsedLines: [RTFLineKind] = []
    var location = 0
    while location < totalLength {
      let fullLineRange = nsString.lineRange(for: NSRange(location: location, length: 0))
      var contentLength = fullLineRange.length
      while contentLength > 0 {
        let ch = nsString.character(at: fullLineRange.location + contentLength - 1)
        if ch == 10 || ch == 13 {
          contentLength -= 1
        } else {
          break
        }
      }
      let contentRange = NSRange(location: fullLineRange.location, length: contentLength)
      parsedLines.append(convertRTFLine(attributed: attributed, nsString: nsString, range: contentRange))
      location = NSMaxRange(fullLineRange)
    }

    // Group 2+ consecutive code lines or 2+ consecutive table lines
    var outputChunks: [String] = []
    var idx = 0
    while idx < parsedLines.count {
      switch parsedLines[idx] {
      case .empty:
        outputChunks.append("")
        idx += 1
      case .code:
        var codeLines: [String] = []
        while idx < parsedLines.count, case let .code(lineText) = parsedLines[idx] {
          codeLines.append(lineText)
          idx += 1
        }
        if codeLines.count >= 2 {
          outputChunks.append(wrapInCodeBlock(codeLines.joined(separator: "\n")))
        } else {
          // Single-line monospaced: render as inline code
          let lineText = codeLines[0]
          outputChunks.append(lineText.trimmingCharacters(in: .whitespaces).isEmpty ? "" : wrapInInlineCode(lineText))
        }
      case .table:
        var tableRows: [[String]] = []
        while idx < parsedLines.count, case let .table(cells) = parsedLines[idx] {
          tableRows.append(cells)
          idx += 1
        }
        if tableRows.count >= 2 {
          outputChunks.append(formatMarkdownTable(rows: tableRows))
        } else {
          outputChunks.append(tableRows[0].joined(separator: "\t"))
        }
      case let .formatted(text):
        outputChunks.append(text)
        idx += 1
      }
    }

    var result = outputChunks.joined(separator: "\n")
    while result.contains("\n\n\n") {
      result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
    }
    return result.trimmingCharacters(in: .newlines)
  }

  private nonisolated static func convertRTFLine(
    attributed: NSAttributedString,
    nsString: NSString,
    range: NSRange
  ) -> RTFLineKind {
    guard range.length > 0 else {
      return .empty
    }

    let rawLine = nsString.substring(with: range)
    if rawLine.trimmingCharacters(in: .whitespaces).isEmpty {
      return .empty
    }

    let paragraphStyle = attributed.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
    let isBlockquote = (paragraphStyle?.headIndent ?? 0) >= 12 || (paragraphStyle?.firstLineHeadIndent ?? 0) >= 12

    // Inspect runs
    var runs: [(text: String, style: RTFRunStyle)] = []
    attributed.enumerateAttributes(in: range, options: []) { attrs, subrange, _ in
      let text = nsString.substring(with: subrange)
      let font = attrs[.font] as? NSFont
      let traits = font?.fontDescriptor.symbolicTraits ?? []
      let fontName = font?.fontName.lowercased() ?? ""
      let isMono = traits.contains(.monoSpace)
        || fontName.contains("mono")
        || fontName.contains("menlo")
        || fontName.contains("courier")
      let isBold = traits.contains(.bold)
      let isItalic = traits.contains(.italic)
      let strikeVal = (attrs[.strikethroughStyle] as? NSNumber)?.intValue ?? 0
      let isStrike = strikeVal != 0
      let rawLink: String? = (attrs[.link] as? URL)?.absoluteString ?? (attrs[.link] as? String)
      let safeLink = rawLink.flatMap { sanitizedURL($0, context: .markdownLink) }
      let roundedFontSize = ((font?.pointSize ?? 13) * 10).rounded() / 10
      let style = RTFRunStyle(
        isMono: isMono,
        isBold: isBold,
        isItalic: isItalic,
        isStrike: isStrike,
        linkURL: safeLink,
        fontSize: roundedFontSize
      )
      if let last = runs.last, last.style == style {
        runs[runs.count - 1].text += text
      } else {
        runs.append((text, style))
      }
    }

    // Check if all non-whitespace runs are monospaced
    let nonWhitespaceRuns = runs.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    if !isBlockquote, !nonWhitespaceRuns.isEmpty, nonWhitespaceRuns.allSatisfy({ $0.style.isMono }) {
      return .code(rawLine)
    }

    // Check list / checkbox prefix (supports optional leading indentation and space/tab separator)
    var listPrefix = ""
    var trimPrefixCount = 0
    var isListBulletLine = false
    let indentEnd = rawLine.firstIndex(where: { $0 != " " && $0 != "\t" }) ?? rawLine.endIndex
    let indent = String(rawLine[..<indentEnd])
    let afterIndent = rawLine[indentEnd...]
    if let bulletChar = afterIndent.first,
       bulletChar == "☐" || bulletChar == "☑" || bulletChar == "•" || bulletChar == "◦" || bulletChar == "▪" {
      let afterBullet = afterIndent.dropFirst()
      let wsCount = afterBullet.prefix(while: { $0 == " " || $0 == "\t" }).count
      if wsCount >= 1 {
        isListBulletLine = true
        let marker = bulletChar == "☐" ? "- [ ] " : (bulletChar == "☑" ? "- [x] " : "- ")
        listPrefix = "\(indent)\(marker)"
        trimPrefixCount = indent.count + 1 + wsCount
      }
    }

    // Check if line is a tab-separated table row
    if !isBlockquote, !isListBulletLine, rawLine.contains("\t") {
      var cells: [String] = []
      var currentCell = ""
      for run in runs {
        let parts = run.text.components(separatedBy: "\t")
        for (partIndex, part) in parts.enumerated() {
          if partIndex > 0 {
            cells.append(currentCell.trimmingCharacters(in: .whitespaces))
            currentCell.removeAll(keepingCapacity: true)
          }
          currentCell += formatRTFRun(
            part,
            isMono: run.style.isMono,
            isBold: run.style.isBold,
            isItalic: run.style.isItalic,
            isStrike: run.style.isStrike,
            linkURL: run.style.linkURL
          )
        }
      }
      cells.append(currentCell.trimmingCharacters(in: .whitespaces))
      return .table(cells)
    }

    // Check bold heading (require non-code non-whitespace runs, all bold, using min fontSize)
    var headingPrefix = ""
    let nonCodeNonWhitespaceRuns = nonWhitespaceRuns.filter { !$0.style.isMono }
    if !isBlockquote,
       !nonCodeNonWhitespaceRuns.isEmpty,
       nonCodeNonWhitespaceRuns.allSatisfy({ $0.style.isBold }) {
      let minSize = nonCodeNonWhitespaceRuns.map(\.style.fontSize).min() ?? 13
      if minSize >= 21 {
        headingPrefix = "# "
      } else if minSize >= 17.5 {
        headingPrefix = "## "
      } else if minSize >= 15.5 {
        headingPrefix = "### "
      } else if minSize >= 13.8 {
        headingPrefix = "#### "
      }
    }

    var remainingToSkip = trimPrefixCount
    var body = ""
    for run in runs {
      var text = run.text
      if remainingToSkip > 0 {
        if text.count <= remainingToSkip {
          remainingToSkip -= text.count
          continue
        }
        text = String(text.dropFirst(remainingToSkip))
        remainingToSkip = 0
      }

      let effectiveBold = headingPrefix.isEmpty ? run.style.isBold : false
      body += formatRTFRun(
        text,
        isMono: run.style.isMono,
        isBold: effectiveBold,
        isItalic: run.style.isItalic,
        isStrike: run.style.isStrike,
        linkURL: run.style.linkURL
      )
    }

    let lineContent = "\(headingPrefix)\(listPrefix)\(body)"
    if isBlockquote {
      return .formatted("> \(lineContent)")
    }
    return .formatted(lineContent)
  }

  private nonisolated static func formatRTFRun(
    _ text: String,
    isMono: Bool,
    isBold: Bool,
    isItalic: Bool,
    isStrike: Bool,
    linkURL: String?
  ) -> String {
    guard !text.isEmpty else {
      return ""
    }
    let hasFormatting = isMono || isBold || isItalic || isStrike || linkURL != nil
    guard hasFormatting else {
      return text
    }

    let leadingWS = String(text.prefix(while: { $0 == " " || $0 == "\t" }))
    let afterLeading = text.dropFirst(leadingWS.count)
    let trailingWS = String(afterLeading.reversed().prefix(while: { $0 == " " || $0 == "\t" }).reversed())
    let core = String(afterLeading.dropLast(trailingWS.count))

    guard !core.isEmpty else {
      return text
    }

    var formatted = isMono ? wrapInInlineCode(core) : core
    if isBold && isItalic {
      formatted = "***\(formatted)***"
    } else if isBold {
      formatted = "**\(formatted)**"
    } else if isItalic {
      formatted = "*\(formatted)*"
    }
    if isStrike {
      formatted = "~~\(formatted)~~"
    }
    if let linkURL {
      formatted = "[\(formatted)](\(linkURL))"
    }
    return "\(leadingWS)\(formatted)\(trailingWS)"
  }

  nonisolated static func cronToHumanReadable(_ text: String) -> String {
    if let cron = CronExpression(text) {
      return cron.humanDescription
    }
    return Self.lines(in: text).map { line in
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.isEmpty || trimmed.hasPrefix("#") {
        return line
      }
      if let cron = CronExpression(line) {
        return cron.humanDescription
      }
      return line
    }.joined(separator: "\n")
  }
}
