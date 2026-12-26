import AppKit
import Foundation

extension ClipboardTextTransform {
  private nonisolated static let markdownEscapableCharacters: Set<Character> = Set(#"\`*_{}[]<>()#+-.!|~"#)

  private nonisolated static func backtickRunLengths(in text: String) -> Set<Int> {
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

  nonisolated static func escapeMarkdown(_ text: String) -> String {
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

  nonisolated static func unescapeMarkdown(_ text: String) -> String {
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

  nonisolated static func csvToMarkdownTable(_ text: String) -> String {
    let normalized = lines(in: text).joined(separator: "\n")
    let parsedCSV = parseDelimitedRows(normalized, delimiter: ",")
    let rows = parsedCSV.isTSV ? parseDelimitedRows(normalized, delimiter: "\t").rows : parsedCSV.rows
    return rows.isEmpty ? "" : formatMarkdownTable(rows: rows)
  }

  /// Parses CSV or TSV text with "\n" line endings, skipping blank lines and rendering line breaks in quoted cells as
  /// `<br>`. With a comma delimiter, a tab outside quoted cells on a non-blank line means the text is TSV; parsing stops
  /// after that line, and the rows are incomplete.
  private nonisolated static func parseDelimitedRows(
    _ text: String,
    delimiter: Character
  ) -> (rows: [[String]], isTSV: Bool) {
    var rows: [[String]] = []
    var hasUnquotedTab = false
    var lineHasUnquotedTab = false
    var fields: [String] = []
    var current = ""
    var inQuotes = false
    var atFieldStart = true
    var closedQuotedField = false
    var isBlankLine = true
    // Where parsing resumes, outside quotes, if the open quoted cell is not properly closed: at the cell's first line
    // break in CSV, and right after the opening quote, which is then literal text, in TSV.
    var resumePoint: (index: String.Index, cell: String)?
    var index = text.startIndex

    func finishField() {
      // The space keeps the tag apart from the text before it, which could be a secret the detector has to recognize
      // or end in a backslash that would escape the tag.
      fields.append(
        current.replacingOccurrences(of: "\n", with: " <br>").trimmingCharacters(in: .whitespaces)
      )
      current.removeAll(keepingCapacity: true)
    }

    func finishRow() {
      finishField()
      if !isBlankLine {
        rows.append(fields)
        hasUnquotedTab = hasUnquotedTab || lineHasUnquotedTab
      }
      fields.removeAll()
      atFieldStart = true
      closedQuotedField = false
      isBlankLine = true
      lineHasUnquotedTab = false
    }

    func resume(at point: (index: String.Index, cell: String)) {
      index = point.index
      current = point.cell
      inQuotes = false
      lineHasUnquotedTab = lineHasUnquotedTab || current.contains("\t")
    }

    while index < text.endIndex, !hasUnquotedTab {
      let character = text[index]
      if inQuotes {
        if character == "\"" {
          let nextIndex = text.index(after: index)
          if nextIndex < text.endIndex, text[nextIndex] == "\"" {
            current.append("\"")
            index = nextIndex
          } else {
            if let next = text[nextIndex...].first(where: { $0 == delimiter || ($0 != " " && $0 != "\t") }),
               next != delimiter, next != "\n" {
              // A quote followed by other text does not close this cell. After a line break, it opens a later one.
              if let resumePoint {
                resume(at: resumePoint)
                continue
              }
              // Otherwise the quotes are literal text, so a tab between them separates TSV columns.
              lineHasUnquotedTab = lineHasUnquotedTab || current.contains("\t")
            }
            inQuotes = false
            closedQuotedField = true
          }
        } else {
          if character == "\n", resumePoint == nil {
            resumePoint = (index, current)
          }
          current.append(character)
        }
      } else {
        if character == "\"", atFieldStart, !closedQuotedField {
          current.removeAll(keepingCapacity: true)
          inQuotes = true
          resumePoint = delimiter == "\t" ? (index: text.index(after: index), cell: "\"") : nil
          atFieldStart = false
          isBlankLine = false
        } else if character == delimiter {
          finishField()
          atFieldStart = true
          closedQuotedField = false
          // A line of tabs is blank, but a line of commas is a row of empty cells.
          isBlankLine = isBlankLine && delimiter == "\t"
        } else if character == "\n" {
          finishRow()
        } else {
          if !character.unicodeScalars.allSatisfy(CharacterSet.whitespaces.contains) {
            atFieldStart = false
            isBlankLine = false
          }
          if character == "\t" {
            lineHasUnquotedTab = true
          }
          current.append(character)
        }
      }
      index = text.index(after: index)
      if index == text.endIndex, inQuotes, let resumePoint {
        resume(at: resumePoint)
      }
    }

    if inQuotes, current.contains("\t") {
      lineHasUnquotedTab = true
    }
    finishRow()
    return (rows, hasUnquotedTab)
  }

  nonisolated static func wrapInCodeBlock(_ text: String) -> String {
    let normalized = lines(in: text).joined(separator: "\n")
    let maxRun = backtickRunLengths(in: normalized).max() ?? 0
    let fence = String(repeating: "`", count: max(3, maxRun + 1))
    return "\(fence)\n\(normalized)\n\(fence)"
  }

  nonisolated static func wrapInInlineCode(_ text: String) -> String {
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

  nonisolated static func markdownBlockquote(_ text: String) -> String {
    lines(in: text)
      .map { $0.isEmpty ? ">" : "> \($0)" }
      .joined(separator: "\n")
  }

  nonisolated static func markdownTaskList(_ text: String) -> String {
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


  nonisolated enum URLSanitizationContext {
    case htmlLink
    case htmlImage
    case markdownLink
    case markdownImage
    case rtfLink
  }

  private nonisolated static let markdownEntityRefRegex: NSRegularExpression? = try? NSRegularExpression(
    pattern: #"&(?:#[0-9]+|#[xX][0-9a-fA-F]+|[A-Za-z][A-Za-z0-9]*);"#
  )

  private nonisolated static func isSafeURLCandidate(
    _ candidate: String,
    context: URLSanitizationContext
  ) -> Bool {
    guard !candidate.isEmpty else {
      return false
    }
    for scalar in candidate.unicodeScalars where scalar.value <= 0x1F || scalar.value == 0x7F {
      return false
    }

    let inspection = String(candidate.unicodeScalars.filter { $0.value > 0x20 && $0.value != 0x7F })
    guard !inspection.isEmpty else {
      return false
    }

    let delimiterIndex = inspection.firstIndex(where: { $0 == ":" || $0 == "/" || $0 == "?" || $0 == "#" })
    let hasScheme = delimiterIndex.map { inspection[$0] == ":" } ?? false

    if !hasScheme {
      return context != .rtfLink
    }
    guard let colonIndex = delimiterIndex else {
      return false
    }
    let scheme = inspection[..<colonIndex].lowercased()
    switch context {
    case .htmlLink, .markdownLink, .rtfLink:
      guard scheme == "http" || scheme == "https" || scheme == "mailto" else {
        return false
      }
      if context == .rtfLink, URL(string: candidate) == nil {
        return false
      }
      return true
    case .htmlImage, .markdownImage:
      if scheme == "http" || scheme == "https" {
        return true
      }
      return scheme == "data" && isAllowedRasterDataURI(inspection)
    }
  }

  private nonisolated static func escapeMarkdownEntityReferences(in url: String) -> String {
    guard url.contains("&"), url.contains(";"), let regex = markdownEntityRefRegex else {
      return url
    }
    let range = NSRange(url.startIndex..<url.endIndex, in: url)
    return regex.stringByReplacingMatches(in: url, range: range, withTemplate: #"\\$0"#)
  }

  nonisolated static func sanitizedURL(
    _ rawURL: String,
    context: URLSanitizationContext,
    decodeEntities: Bool = false
  ) -> String? {
    let entityDecoded = decodeEntities ? decodeHTMLEntities(rawURL) : rawURL
    let trimmed = entityDecoded.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n"))
    guard isSafeURLCandidate(trimmed, context: context) else {
      return nil
    }

    if trimmed.contains("&") {
      var decoded = trimmed
      for _ in 0..<3 {
        let next = decodeHTMLEntities(decoded).trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n"))
        if next == decoded {
          break
        }
        decoded = next
        guard isSafeURLCandidate(decoded, context: context) else {
          return nil
        }
      }
    }

    if context == .markdownLink || context == .markdownImage {
      let escaped = escapeMarkdownEntityReferences(in: trimmed)
      return escaped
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
    case lineBreak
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
            bodyRows.append(cells.map { parseMarkdownInlines($0, isTableCell: true) })
            index += 1
          }
          blocks.append(.table(
            headers: headerCells.map { parseMarkdownInlines($0, isTableCell: true) },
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

  /// Returns each backtick run's length and each code span's closing run, keyed by run start.
  private nonisolated static func backtickSpans(
    in chars: [Character]
  ) -> (runLengthAt: [Int: Int], matchingClose: [Int: Int]) {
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

    return (backtickRunLengthAt, matchingBacktickClose)
  }

  /// Escapes literal `<br>` text outside code spans, so a table cell does not render it as a line break.
  nonisolated static func escapingTableBreakTags(_ cell: String) -> String {
    guard cell.contains("<br>") else {
      return cell
    }
    let chars = Array(cell)
    let (runLengthAt, matchingClose) = backtickSpans(in: chars)
    var result = ""
    var i = 0
    while i < chars.count {
      var end = i + 1
      if chars[i] == "\\", end < chars.count, markdownEscapableCharacters.contains(chars[end]) {
        end += 1
      } else if let runLength = runLengthAt[i], let closeStart = matchingClose[i] {
        end = closeStart + runLength
      } else if chars[i...].starts(with: "<br>") {
        result.append("\\")
      }
      result.append(contentsOf: chars[i..<end])
      i = end
    }
    return result
  }

  private nonisolated static func parseMarkdownInlines(
    _ text: String,
    allowLinks: Bool = true,
    isTableCell: Bool = false
  ) -> [MarkdownInline] {
    guard !text.isEmpty else {
      return []
    }
    let chars = Array(text)
    let count = chars.count

    let (backtickRunLengthAt, matchingBacktickClose) = backtickSpans(in: chars)

    // Precompute link/image ranges in O(N)
    var bracketStack: [Int] = []
    var matchingCloseBracket = [Int: Int]()
    var scan = 0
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

        // Line break in a table cell, which cannot contain a newline. Spaces before it are not part of the text.
        if isTableCell, ch == "<", i + 4 <= end, String(chars[i..<(i + 4)]) == "<br>" {
          while plainBuffer.last == " " {
            plainBuffer.removeLast()
          }
          flushPlain()
          result.append(.lineBreak)
          i += 4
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
          let altText = unescapeMarkdown(String(chars[(i + 2)..<match.closeBracket]))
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
      case .lineBreak:
        result += "<br>"
      }
    }
    return result
  }

  // MARK: - Markdown to Plain Text & RTF Data

  nonisolated static func markdownToPlainText(_ markdown: String) -> String {
    let blocks = parseMarkdownBlocks(markdown)
    guard !blocks.isEmpty else {
      return ""
    }

    var output = ""
    func appendInlines(_ inlines: [MarkdownInline]) {
      for inline in inlines {
        switch inline {
        case let .text(text):
          output += text
        case let .code(code):
          output += code
        case let .image(alt, _):
          output += alt
        case let .link(label, _):
          appendInlines(label)
        case let .boldItalic(children),
             let .bold(children),
             let .italic(children),
             let .strikethrough(children):
          appendInlines(children)
        case .lineBreak:
          output += " "
        }
      }
    }

    for (blockIndex, block) in blocks.enumerated() {
      if blockIndex > 0 {
        output += "\n\n"
      }

      switch block {
      case let .codeBlock(_, code):
        output += code
      case let .heading(_, inlines):
        appendInlines(inlines)
      case .horizontalRule:
        output += "---"
      case let .blockquote(quoteLines):
        for (lineIndex, lineInlines) in quoteLines.enumerated() {
          if lineIndex > 0 {
            output += "\n"
          }
          if !lineInlines.isEmpty {
            appendInlines(lineInlines)
          }
        }
      case let .table(headers, rows):
        let allRows = [headers] + rows
        for (rowIndex, row) in allRows.enumerated() {
          if rowIndex > 0 {
            output += "\n"
          }
          for (cellIndex, cell) in row.enumerated() {
            if cellIndex > 0 {
              output += "\t"
            }
            appendInlines(cell)
          }
        }
      case let .taskList(items):
        for (itemIndex, item) in items.enumerated() {
          if itemIndex > 0 {
            output += "\n"
          }
          output += item.checked ? "☑ " : "☐ "
          appendInlines(item.inlines)
        }
      case let .unorderedList(items):
        for (itemIndex, item) in items.enumerated() {
          if itemIndex > 0 {
            output += "\n"
          }
          output += "• "
          appendInlines(item)
        }
      case let .orderedList(start, items):
        for (itemIndex, item) in items.enumerated() {
          if itemIndex > 0 {
            output += "\n"
          }
          let (num, overflow) = start.addingReportingOverflow(itemIndex)
          let displayNum = overflow ? Int.max : num
          output += "\(displayNum). "
          appendInlines(item)
        }
      case let .paragraph(inlines):
        appendInlines(inlines)
      }
    }

    return output
  }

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
        case .lineBreak:
          appendStyled(" ", font: currentFont)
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
}
