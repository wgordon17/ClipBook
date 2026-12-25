import AppKit
import Foundation

extension ClipboardTextTransform {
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
        if ch == 0x000A || ch == 0x000D || ch == 0x0085 || ch == 0x2028 || ch == 0x2029 {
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
          outputChunks.append(formatMarkdownTable(rows: tableRows.map { $0.map(escapingTableBreakTags) }))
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

    // Check list / checkbox / ordered list prefix (supports optional leading indentation and space/tab separator)
    var listPrefix = ""
    var trimPrefixCount = 0
    var isListLine = false
    let indentEnd = rawLine.firstIndex(where: { $0 != " " && $0 != "\t" }) ?? rawLine.endIndex
    let indent = String(rawLine[..<indentEnd])
    let afterIndent = rawLine[indentEnd...]
    if let bulletChar = afterIndent.first,
       bulletChar == "☐" || bulletChar == "☑" || bulletChar == "•" || bulletChar == "◦" || bulletChar == "▪" {
      let afterBullet = afterIndent.dropFirst()
      let wsCount = afterBullet.prefix(while: { $0 == " " || $0 == "\t" }).count
      if wsCount >= 1 {
        isListLine = true
        let marker = bulletChar == "☐" ? "- [ ] " : (bulletChar == "☑" ? "- [x] " : "- ")
        listPrefix = "\(indent)\(marker)"
        trimPrefixCount = indent.count + 1 + wsCount
      }
    } else {
      let digits = afterIndent.prefix(while: { $0.isASCII && $0.isNumber })
      if !digits.isEmpty {
        let afterDigits = afterIndent.dropFirst(digits.count)
        if let punct = afterDigits.first, punct == "." || punct == ")" {
          let afterPunct = afterDigits.dropFirst()
          let wsCount = afterPunct.prefix(while: { $0 == " " || $0 == "\t" }).count
          if wsCount >= 1 {
            isListLine = true
            listPrefix = "\(indent)\(digits)\(punct) "
            trimPrefixCount = indent.count + digits.count + 1 + wsCount
          }
        }
      }
    }

    // Check if line is a tab-separated table row (require internal tab between non-empty segments)
    if !isBlockquote, !isListLine, rawLine.trimmingCharacters(in: .whitespaces).contains("\t") {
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

    var formatted = isMono ? wrapInInlineCode(core) : (linkURL != nil ? escapingMarkdownBrackets(core) : core)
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
}
