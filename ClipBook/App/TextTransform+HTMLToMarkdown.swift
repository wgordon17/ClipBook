import Foundation

extension ClipboardTextTransform {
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

  // MARK: - HTML to Markdown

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

      var matchingBacktickCloseEnd: [Int: Int] = [:]
      if memchr(ptr, 0x60, count) != nil {
        var backtickRuns: [(start: Int, length: Int, isEscaped: Bool)] = []
        var scan = 0
        var bs = 0
        while scan < count {
          let byte = ptr[scan]
          if byte == 0x5C {
            bs += 1
            scan += 1
          } else if byte == 0x60 {
            let escaped = (bs % 2) == 1
            bs = 0
            let runStart = scan
            while scan < count && ptr[scan] == 0x60 {
              scan += 1
            }
            backtickRuns.append((start: runStart, length: scan - runStart, isEscaped: escaped))
          } else {
            bs = 0
            scan += 1
          }
        }
        var nextEndByLength: [Int: Int] = [:]
        for run in backtickRuns.reversed() {
          if !run.isEscaped, let closeEnd = nextEndByLength[run.length] {
            matchingBacktickCloseEnd[run.start] = closeEnd
          }
          nextEndByLength[run.length] = run.start + run.length
        }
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
          if !isEscaped, let closeEnd = matchingBacktickCloseEnd[tickStart] {
            cursor = closeEnd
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
    // The line breaks in the cells of a Markdown table are Markdown, and stay as they are.
    let lineBreak = "\u{F8FF}\u{E000}"
    let html = text.contains("|") && !text.contains(lineBreak)
      ? lines(in: text).map { line in
        line.first { $0 != " " } == "|" ? line.replacingOccurrences(of: "<br>", with: lineBreak) : line
      }.joined(separator: "\n")
      : text
    if looksLikeHTML(html) {
      return htmlToMarkdown(html).replacingOccurrences(of: lineBreak, with: "<br>")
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
        return tableMD.isEmpty ? inner : "\n\n\(makePlaceholder(tableMD))\n\n"
      }
    }

    // Convert lists
    if mask.contains(.ul) {
      result = replacingHTMLElements(named: "ul", in: result) { _, inner in
        let itemsMD = convertHTMLListItems(inner, ordered: false, makePlaceholder: makePlaceholder)
        return itemsMD.isEmpty ? inner : "\n\n\(itemsMD)\n\n"
      }
    }
    if mask.contains(.ol) {
      result = replacingHTMLElements(named: "ol", in: result) { attrs, inner in
        // Markdown list numbers are limited to 0...999_999_999.
        let startValue = htmlAttribute("start", in: attrs)
          .flatMap { Int(decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1
        let start = (0...999_999_999).contains(startValue) ? startValue : 1
        let itemsMD = convertHTMLListItems(inner, ordered: true, start: start, makePlaceholder: makePlaceholder)
        return itemsMD.isEmpty ? inner : "\n\n\(itemsMD)\n\n"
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

  nonisolated static func escapingMarkdownBrackets(_ text: String) -> String {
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
    convertInlineHTMLElements(
      html,
      depth: 0,
      maskHint: nil,
      makePlaceholder: makePlaceholder
    )
  }

  private nonisolated static func convertInlineHTMLElements(
    _ html: String,
    depth: Int,
    maskHint: HTMLTagMask?,
    makePlaceholder: (String) -> String
  ) -> String {
    guard html.utf8.contains(0x3C) else {
      return html
    }
    guard depth < 16 else {
      return strippingHTMLTagsLinearly(html)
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

    func convertChildren(_ inner: String) -> String {
      guard inner.utf8.contains(0x3C) else {
        return inner
      }
      return convertInlineHTMLElements(
        inner,
        depth: depth + 1,
        maskHint: inlineMask,
        makePlaceholder: makePlaceholder
      )
    }

    if inlineMask.contains(.a) {
      result = replacingHTMLElements(named: "a", in: result) { attrs, inner in
        let innerConverted = convertChildren(inner)
        let rawHref = htmlAttribute("href", in: attrs) ?? ""
        if let safeHref = sanitizedURL(rawHref, context: .markdownLink, decodeEntities: true) {
          let flattened = flatteningBlockAndBreakTags(in: innerConverted)
          let labelText = collapsingWhitespace(in: decodeHTMLText(strippingHTMLTagsLinearly(flattened)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
          let escapedLabel = escapingMarkdownBrackets(labelText)
          return makePlaceholder("[\(escapedLabel)](\(safeHref))")
        }
        return innerConverted
      }
    }

    for (tagMask, tag) in [(HTMLTagMask.strong, "strong"), (.b, "b")] where inlineMask.contains(tagMask) {
      result = replacingHTMLElements(named: tag, in: result) { _, inner in
        wrapInlineMarkdown(convertChildren(inner), marker: "**")
      }
    }
    for (tagMask, tag) in [(HTMLTagMask.em, "em"), (.i, "i")] where inlineMask.contains(tagMask) {
      result = replacingHTMLElements(named: tag, in: result) { _, inner in
        wrapInlineMarkdown(convertChildren(inner), marker: "*")
      }
    }
    for (tagMask, tag) in [(HTMLTagMask.del, "del"), (.s, "s"), (.strike, "strike")] where inlineMask.contains(tagMask) {
      result = replacingHTMLElements(named: tag, in: result) { _, inner in
        wrapInlineMarkdown(convertChildren(inner), marker: "~~")
      }
    }

    if inlineMask.contains(.span) {
      result = replacingHTMLElements(named: "span", in: result) { attrs, inner in
        var content = convertChildren(inner)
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
    let trElements = extractOptionalCloseElements(
      named: [Array("tr".utf8)],
      containerTags: [Array("table".utf8)],
      stopClosingTags: [Array("thead".utf8), Array("tbody".utf8), Array("tfoot".utf8)],
      in: tableHTML
    )
    var rows: [[String]] = []
    for trInner in trElements {
      let cells = extractTableCells(
        from: trInner,
        makePlaceholder: makePlaceholder,
        resolvePlaceholders: resolvePlaceholders
      )
      if !cells.isEmpty {
        rows.append(cells)
      }
    }
    return formatMarkdownTable(rows: rows)
  }

  private nonisolated static func extractTableCells(
    from trInner: String,
    makePlaceholder: (String) -> String,
    resolvePlaceholders: (String) -> String
  ) -> [String] {
    let cellInners = extractOptionalCloseElements(
      named: [Array("th".utf8), Array("td".utf8)],
      containerTags: [Array("table".utf8)],
      stopClosingTags: [Array("tr".utf8)],
      in: trInner
    )
    return cellInners.map {
      flattenTableCell($0, makePlaceholder: makePlaceholder, resolvePlaceholders: resolvePlaceholders)
    }
  }

  private nonisolated static func extractOptionalCloseElements(
    named targetTags: [[UInt8]],
    containerTags: [[UInt8]],
    stopClosingTags: [[UInt8]],
    in html: String
  ) -> [String] {
    let bytes = Array(html.utf8)
    let count = bytes.count
    guard count >= 3 else {
      return []
    }

    func matchesAnyTag(_ tags: [[UInt8]], at nameStart: Int, ptr: UnsafePointer<UInt8>) -> Int? {
      for tag in tags {
        let len = tag.count
        let end = nameStart + len
        if end <= count,
           matchesASCIICaseInsensitive(ptr + nameStart, tag),
           (end == count || isHTMLTagDelimiter(ptr[end], allowSlash: true)) {
          return end
        }
      }
      return nil
    }

    return bytes.withUnsafeBufferPointer { buf in
      guard let ptr = buf.baseAddress else { return [] }
      var items: [String] = []
      var searchFrom = 0
      var noClosingDoubleQuote = false
      var noClosingSingleQuote = false
      var nestedContainerDepth = 0
      var currentContentStart: Int?

      while searchFrom < count {
        guard let match = memchr(ptr + searchFrom, 0x3C, count - searchFrom) else { break }
        let tagStart = UnsafeRawPointer(match).assumingMemoryBound(to: UInt8.self) - ptr
        let afterLT = tagStart + 1
        guard afterLT < count else { break }

        if ptr[afterLT] == 0x2F { // '</'
          let nameStart = afterLT + 1
          if let nameEnd = matchesAnyTag(containerTags, at: nameStart, ptr: ptr) {
            if nestedContainerDepth > 0 {
              nestedContainerDepth -= 1
            }
            var j = nameEnd
            while j < count && ptr[j] != 0x3E && ptr[j] != 0x3C { j += 1 }
            searchFrom = (j < count && ptr[j] == 0x3E) ? j + 1 : j
            continue
          }
          if nestedContainerDepth == 0,
             let nameEnd = matchesAnyTag(targetTags, at: nameStart, ptr: ptr)
               ?? matchesAnyTag(stopClosingTags, at: nameStart, ptr: ptr) {
            if let contentStart = currentContentStart {
              items.append(String(decoding: UnsafeBufferPointer(start: ptr + contentStart, count: tagStart - contentStart), as: UTF8.self))
              currentContentStart = nil
            }
            var j = nameEnd
            while j < count && ptr[j] != 0x3E && ptr[j] != 0x3C { j += 1 }
            searchFrom = (j < count && ptr[j] == 0x3E) ? j + 1 : j
            continue
          }
          searchFrom = afterLT + 1
          continue
        }

        if let nameEnd = matchesAnyTag(containerTags, at: afterLT, ptr: ptr) {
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
          if !isSelfClosingHTMLTag(ptr: ptr, nameEnd: nameEnd, openEnd: openEnd) {
            nestedContainerDepth += 1
          }
          searchFrom = openEnd + 1
          continue
        }

        if nestedContainerDepth == 0, let nameEnd = matchesAnyTag(targetTags, at: afterLT, ptr: ptr) {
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
          if let contentStart = currentContentStart {
            items.append(String(decoding: UnsafeBufferPointer(start: ptr + contentStart, count: tagStart - contentStart), as: UTF8.self))
            currentContentStart = nil
          }
          if isSelfClosingHTMLTag(ptr: ptr, nameEnd: nameEnd, openEnd: openEnd) {
            items.append("")
          } else {
            currentContentStart = openEnd + 1
          }
          searchFrom = openEnd + 1
          continue
        }

        searchFrom = skipNonMatchingOpenTag(
          in: ptr,
          count: count,
          afterLT: afterLT,
          noClosingDoubleQuote: &noClosingDoubleQuote,
          noClosingSingleQuote: &noClosingSingleQuote
        )
      }

      if let contentStart = currentContentStart {
        items.append(String(decoding: UnsafeBufferPointer(start: ptr + contentStart, count: count - contentStart), as: UTF8.self))
      }
      return items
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
    cell = escapingTableBreakTags(resolvePlaceholders(cell))
    return collapsingWhitespace(in: cell).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private nonisolated static func convertHTMLListItems(
    _ listHTML: String,
    ordered: Bool,
    start: Int = 1,
    makePlaceholder: (String) -> String
  ) -> String {
    let liElements = extractOptionalCloseElements(
      named: [Array("li".utf8)],
      containerTags: [Array("ul".utf8), Array("ol".utf8)],
      stopClosingTags: [],
      in: listHTML
    )
    var items: [String] = []
    var itemNumber = start
    for inner in liElements {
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
        // Only the first number sets a Markdown list's numbering, so repeating the maximum is safe.
        itemNumber = min(itemNumber + 1, 999_999_999)
      } else {
        items.append("- \(checkboxPrefix)\(text)")
      }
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

    if rawText {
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

          if isSelfClosingHTMLTag(ptr: ptr, nameEnd: nameEnd, openEnd: openEnd) {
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

          guard let close = findRawTextCloseTag(
            nameBytes: nameBytes,
            in: ptr,
            count: count,
            startingAt: openEnd + 1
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

    // Single-pass O(N) stack matching: handles nested tags and skips unclosed openers
    // without dropping subsequent properly closed elements.
    struct MatchedElementSpan {
      let openStart: Int
      let nameEnd: Int
      let openEnd: Int
      let closeLower: Int
      let closeUpper: Int
      let isSelfClosing: Bool
    }

    return bytes.withUnsafeBufferPointer { buf in
      guard let ptr = buf.baseAddress else { return html }
      var openStack: [(tagStart: Int, nameEnd: Int, openEnd: Int)] = []
      var matchedSpans: [MatchedElementSpan] = []
      var searchFrom = 0
      var noClosingDoubleQuote = false
      var noClosingSingleQuote = false

      while searchFrom + 1 + nameCount <= count {
        guard let match = memchr(ptr + searchFrom, 0x3C, count - searchFrom) else { break }
        let tagStart = UnsafeRawPointer(match).assumingMemoryBound(to: UInt8.self) - ptr
        let afterLT = tagStart + 1
        guard afterLT < count else { break }

        if ptr[afterLT] == 0x2F { // '</'
          let nameStart = afterLT + 1
          let nameEnd = nameStart + nameCount
          if nameEnd <= count && matchesASCIICaseInsensitive(ptr + nameStart, nameBytes) {
            var closeEnd: Int?
            if nameEnd < count && ptr[nameEnd] == 0x3E {
              closeEnd = nameEnd + 1
            } else if nameEnd < count && isHTMLTagDelimiter(ptr[nameEnd], allowSlash: false) {
              var j = nameEnd
              while j < count && ptr[j] != 0x3E && ptr[j] != 0x3C { j += 1 }
              if j < count && ptr[j] == 0x3E {
                closeEnd = j + 1
              }
            }
            if let closeEnd {
              if let open = openStack.popLast() {
                while let last = matchedSpans.last, last.openStart > open.tagStart {
                  matchedSpans.removeLast()
                }
                matchedSpans.append(MatchedElementSpan(
                  openStart: open.tagStart,
                  nameEnd: open.nameEnd,
                  openEnd: open.openEnd,
                  closeLower: tagStart,
                  closeUpper: closeEnd,
                  isSelfClosing: false
                ))
              }
              searchFrom = closeEnd
              continue
            }
          }
          searchFrom = afterLT + 1
          continue
        }

        let nameStart = afterLT
        let nameEnd = nameStart + nameCount
        let isMatchingName = nameEnd <= count
          && matchesASCIICaseInsensitive(ptr + nameStart, nameBytes)
          && (nameEnd == count || isHTMLTagDelimiter(ptr[nameEnd], allowSlash: true))
        guard isMatchingName else {
          searchFrom = skipNonMatchingOpenTag(
            in: ptr,
            count: count,
            afterLT: afterLT,
            noClosingDoubleQuote: &noClosingDoubleQuote,
            noClosingSingleQuote: &noClosingSingleQuote
          )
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

        if isSelfClosingHTMLTag(ptr: ptr, nameEnd: nameEnd, openEnd: openEnd) {
          matchedSpans.append(MatchedElementSpan(
            openStart: tagStart,
            nameEnd: nameEnd,
            openEnd: openEnd,
            closeLower: openEnd + 1,
            closeUpper: openEnd + 1,
            isSelfClosing: true
          ))
        } else {
          openStack.append((tagStart: tagStart, nameEnd: nameEnd, openEnd: openEnd))
        }
        searchFrom = openEnd + 1
      }

      guard !matchedSpans.isEmpty else {
        return html
      }

      var output: [UInt8] = []
      output.reserveCapacity(count)
      var copiedUpTo = 0
      for span in matchedSpans {
        let attributes: String
        let inner: String
        if span.isSelfClosing {
          let attrEnd = span.openEnd - 1
          attributes = attrEnd <= span.nameEnd
            ? ""
            : String(decoding: UnsafeBufferPointer(start: ptr + span.nameEnd, count: attrEnd - span.nameEnd), as: UTF8.self)
          inner = ""
        } else {
          attributes = span.openEnd == span.nameEnd
            ? ""
            : String(decoding: UnsafeBufferPointer(start: ptr + span.nameEnd, count: span.openEnd - span.nameEnd), as: UTF8.self)
          inner = String(decoding: UnsafeBufferPointer(start: ptr + span.openEnd + 1, count: span.closeLower - (span.openEnd + 1)), as: UTF8.self)
        }
        output.append(contentsOf: bytes[copiedUpTo..<span.openStart])
        output.append(contentsOf: replacement(attributes, inner).utf8)
        copiedUpTo = span.closeUpper
      }

      output.append(contentsOf: bytes[copiedUpTo..<count])
      return String(decoding: output, as: UTF8.self)
    }
  }

  private nonisolated static func skipNonMatchingOpenTag(
    in ptr: UnsafePointer<UInt8>,
    count: Int,
    afterLT: Int,
    noClosingDoubleQuote: inout Bool,
    noClosingSingleQuote: inout Bool
  ) -> Int {
    guard afterLT < count, isASCIIAlpha(ptr[afterLT]) else {
      return afterLT
    }
    switch scanHTMLTagEnd(
      in: ptr,
      count: count,
      from: afterLT + 1,
      noClosingDoubleQuote: &noClosingDoubleQuote,
      noClosingSingleQuote: &noClosingSingleQuote
    ) {
    case .found(let gt):
      return gt + 1
    case .interrupted(let nextLT):
      return nextLT
    case .eof(inQuote: false):
      return count
    case .eof(inQuote: true):
      return afterLT + 1
    }
  }

  private nonisolated static func findRawTextCloseTag(
    nameBytes: [UInt8],
    in ptr: UnsafePointer<UInt8>,
    count: Int,
    startingAt start: Int
  ) -> Range<Int>? {
    let nameCount = nameBytes.count
    guard nameCount > 0 else { return nil }
    return nameBytes.withUnsafeBufferPointer { nameBuf in
      guard let namePtr = nameBuf.baseAddress else { return nil }
      var i = start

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
              return tagStart..<(nameEnd + 1)
            }
            if nameEnd == count || isHTMLTagDelimiter(ptr[nameEnd], allowSlash: false) {
              var j = nameEnd
              while j < count && ptr[j] != 0x3E {
                j += 1
              }
              guard j < count else {
                return nil
              }
              return tagStart..<(j + 1)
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
}
