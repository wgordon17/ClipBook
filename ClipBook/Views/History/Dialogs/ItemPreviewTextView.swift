import AppKit

final class HiddenUnicodeOriginal: NSObject {
  let scalars: String
  let severity: HiddenUnicodeSeverity
  let font: NSFont?
  let foregroundColor: NSColor?
  let backgroundColor: NSColor?

  init(
    scalars: String,
    severity: HiddenUnicodeSeverity,
    font: NSFont?,
    foregroundColor: NSColor?,
    backgroundColor: NSColor?
  ) {
    self.scalars = scalars
    self.severity = severity
    self.font = font
    self.foregroundColor = foregroundColor
    self.backgroundColor = backgroundColor
    super.init()
  }
}

final class HiddenUnicodeSpanOriginal: NSObject {
  let foregroundColor: NSColor?
  let underlineStyle: Any?

  init(foregroundColor: NSColor?, underlineStyle: Any?) {
    self.foregroundColor = foregroundColor
    self.underlineStyle = underlineStyle
    super.init()
  }
}

extension NSAttributedString.Key {
  static let hiddenUnicodeOriginal = NSAttributedString.Key("ClipBookHiddenUnicodeOriginal")
  static let hiddenUnicodeLookalike = NSAttributedString.Key("ClipBookHiddenUnicodeLookalike")
}

@MainActor
enum HiddenUnicodeAttributes {
  static func materializingWritingDirectionControls(
    in attributedText: NSAttributedString,
    sourceText: String? = nil
  ) -> NSAttributedString {
    let length = attributedText.length
    guard length > 0 else {
      return attributedText
    }

    let fullRange = NSRange(location: 0, length: length)
    var hasWritingDirection = false
    attributedText.enumerateAttribute(.writingDirection, in: fullRange, options: []) { value, _, stop in
      if let directions = value as? [NSNumber], !directions.isEmpty {
        hasWritingDirection = true
        stop.pointee = true
      }
    }
    guard hasWritingDirection else {
      return attributedText
    }

    let unclosedDepthByLine: [Int]?
    if let sourceText {
      var depths: [Int] = []
      var unclosedDepth = 0
      let scalars = sourceText.unicodeScalars
      var idx = scalars.startIndex
      while idx < scalars.endIndex {
        let v = scalars[idx].value
        switch v {
        case 0x202A, 0x202B, 0x202D, 0x202E:
          unclosedDepth += 1
        case 0x202C:
          if unclosedDepth > 0 {
            unclosedDepth -= 1
          }
        case 0x0D:
          depths.append(unclosedDepth)
          unclosedDepth = 0
          let next = scalars.index(after: idx)
          if next < scalars.endIndex, scalars[next].value == 0x0A {
            idx = next
          }
        case 0x0A, 0x2028, 0x2029:
          depths.append(unclosedDepth)
          unclosedDepth = 0
        default:
          break
        }
        idx = scalars.index(after: idx)
      }
      depths.append(unclosedDepth)
      unclosedDepthByLine = depths
    } else {
      unclosedDepthByLine = nil
    }

    let result = NSMutableAttributedString()
    let nsString = attributedText.string as NSString
    var lineIndex = 0
    var currentStack: [Int] = []
    var lastControlAttrs: [NSAttributedString.Key: Any] = [:]

    result.beginEditing()
    attributedText.enumerateAttribute(.writingDirection, in: fullRange, options: []) { value, range, _ in
      let nextStack = (value as? [NSNumber])?.map(\.intValue) ?? []
      var commonPrefix = 0
      let minCount = min(currentStack.count, nextStack.count)
      while commonPrefix < minCount, currentStack[commonPrefix] == nextStack[commonPrefix] {
        commonPrefix += 1
      }

      var controlAttrs = attributedText.attributes(at: range.location, effectiveRange: nil)
      controlAttrs.removeValue(forKey: .writingDirection)
      lastControlAttrs = controlAttrs

      let startsWithLineBreak: Bool = {
        guard range.location < nsString.length else { return false }
        let ch = nsString.character(at: range.location)
        return ch == 0x0A || ch == 0x0D || ch == 0x2028 || ch == 0x2029
      }()

      let popCount: Int
      if nextStack.isEmpty, !currentStack.isEmpty, startsWithLineBreak, let unclosedDepthByLine {
        let unclosed = lineIndex < unclosedDepthByLine.count ? unclosedDepthByLine[lineIndex] : 0
        popCount = max(0, currentStack.count - unclosed)
      } else {
        popCount = currentStack.count - commonPrefix
      }
      if popCount > 0 {
        let pdfs = String(repeating: "\u{202C}", count: popCount)
        result.append(NSAttributedString(string: pdfs, attributes: controlAttrs))
      }

      for code in nextStack[commonPrefix...] {
        let scalar: String? = switch code {
        case 0: "\u{202A}"
        case 1: "\u{202B}"
        case 2: "\u{202D}"
        case 3: "\u{202E}"
        default: nil
        }
        if let scalar {
          result.append(NSAttributedString(string: scalar, attributes: controlAttrs))
        }
      }

      let substring = NSMutableAttributedString(attributedString: attributedText.attributedSubstring(from: range))
      substring.removeAttribute(.writingDirection, range: NSRange(location: 0, length: substring.length))
      result.append(substring)

      var utf16Pos = range.location
      let rangeEnd = NSMaxRange(range)
      while utf16Pos < rangeEnd {
        let ch = nsString.character(at: utf16Pos)
        if ch == 0x0D {
          lineIndex += 1
          if utf16Pos + 1 < rangeEnd, nsString.character(at: utf16Pos + 1) == 0x0A {
            utf16Pos += 2
            continue
          }
        } else if ch == 0x0A || ch == 0x2028 || ch == 0x2029 {
          lineIndex += 1
        }
        utf16Pos += 1
      }

      currentStack = nextStack
    }

    if !currentStack.isEmpty, let unclosedDepthByLine {
      let unclosed = lineIndex < unclosedDepthByLine.count ? unclosedDepthByLine[lineIndex] : 0
      let closeCount = max(0, currentStack.count - unclosed)
      if closeCount > 0 {
        let pdfs = String(repeating: "\u{202C}", count: closeCount)
        result.append(NSAttributedString(string: pdfs, attributes: lastControlAttrs))
      }
    }
    result.endEditing()

    return result
  }

  static func tokenized(
    _ attributedText: NSAttributedString,
    cacheID: String? = nil,
    cachesResult: Bool = true
  ) -> NSAttributedString {
    let report = if let cacheID {
      HiddenUnicodeCache.report(
        forText: attributedText.string,
        cacheID: cacheID,
        cachesResult: cachesResult
      )
    } else {
      HiddenUnicodeCache.report(
        forText: attributedText.string,
        cachesResult: cachesResult
      )
    }

    return tokenized(attributedText, report: report)
  }

  // Built in one forward pass, so a text with many hidden characters costs one
  // copy of the text instead of one per character.
  static func tokenized(
    _ attributedText: NSAttributedString,
    report: HiddenUnicodeReport
  ) -> NSAttributedString {
    let display = HiddenUnicodeDisplay.make(text: attributedText.string, report: report)
    guard !display.tokens.isEmpty || !display.spans.isEmpty else {
      return attributedText
    }

    let sourceLength = attributedText.length
    let result = NSMutableAttributedString()
    let charFindings = report.characterFindings.sorted { $0.range.location < $1.range.location }

    result.beginEditing()

    var cursor = 0
    for (finding, token) in zip(charFindings, display.tokens) {
      let location = max(cursor, min(finding.range.location, sourceLength))
      let end = max(location, min(NSMaxRange(finding.range), sourceLength))
      if location > cursor {
        result.append(attributedText.attributedSubstring(
          from: NSRange(location: cursor, length: location - cursor)
        ))
      }

      var attrs: [NSAttributedString.Key: Any] = if location < sourceLength {
        attributedText.attributes(at: location, effectiveRange: nil)
      } else if sourceLength > 0 {
        attributedText.attributes(at: sourceLength - 1, effectiveRange: nil)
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
      attrs[.toolTip] = tooltip(for: token)

      let replacement = "[\(finding.label)]"
      result.append(NSAttributedString(string: replacement, attributes: attrs))
      cursor = end
    }
    if cursor < sourceLength {
      result.append(attributedText.attributedSubstring(
        from: NSRange(location: cursor, length: sourceLength - cursor)
      ))
    }

    let lookalikeAttrs = HiddenUnicodeTokenStyle.lookalikeAttributes(in: nil)
    for span in display.spans {
      guard span.range.location >= 0, NSMaxRange(span.range) <= result.length else {
        continue
      }
      let spanTip = tooltip(for: span)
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
        result.addAttribute(.toolTip, value: spanTip, range: subRange)
      }
    }

    result.endEditing()
    return result
  }

  static func restoreForegroundColors(in textStorage: NSTextStorage) {
    let fullRange = NSRange(location: 0, length: textStorage.length)
    guard fullRange.length > 0 else {
      return
    }

    var updates: [(NSRange, NSColor)] = []
    textStorage.enumerateAttribute(.hiddenUnicodeOriginal, in: fullRange, options: []) { value, range, _ in
      if let original = value as? HiddenUnicodeOriginal {
        updates.append((range, original.severity == .alert ? .systemRed : .systemOrange))
      }
    }
    textStorage.enumerateAttribute(.hiddenUnicodeLookalike, in: fullRange, options: []) { value, range, _ in
      if value is HiddenUnicodeSpanOriginal {
        updates.append((range, .systemRed))
      }
    }

    guard !updates.isEmpty else {
      return
    }

    textStorage.beginEditing()
    for (range, color) in updates {
      textStorage.addAttribute(.foregroundColor, value: color, range: range)
    }
    textStorage.endEditing()
  }

  static func originalString(of attributedText: NSAttributedString) -> String {
    let mutable = NSMutableString(string: attributedText.string)
    attributedText.enumerateAttribute(
      .hiddenUnicodeOriginal,
      in: NSRange(location: 0, length: attributedText.length),
      options: .reverse
    ) { value, range, _ in
      if let original = value as? HiddenUnicodeOriginal {
        mutable.replaceCharacters(in: range, with: original.scalars)
      }
    }
    return mutable as String
  }

  static func label(
    _ text: String,
    font: NSFont,
    color: NSColor,
    lineBreakMode: NSLineBreakMode,
    cachesResult: Bool = true
  ) -> NSAttributedString {
    if let styled = HiddenUnicodeTokenStyle.singleLineLabel(
      text,
      font: font,
      color: color,
      lineBreakMode: lineBreakMode,
      appearance: nil,
      cachesResult: cachesResult,
      tokenTooltip: { tooltip(for: $0) },
      spanTooltip: { tooltip(for: $0) }
    ) {
      return styled
    }

    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.lineBreakMode = lineBreakMode
    return NSAttributedString(
      string: text,
      attributes: [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: paragraphStyle
      ]
    )
  }

  private static func tooltip(for token: HiddenUnicodeDisplay.Token) -> String {
    switch token.rule {
    case .bidiOverride, .unbalancedBidi, .bidiOutsideRTLText:
      return L10n.string("Text direction control: it can change the order text is displayed in.")
    case .tagPayload(let decoded):
      return L10n.string("Hidden tag characters that spell: %@", decoded)
    case .variationSelectorPayload:
      return L10n.string("Hidden variation selectors that can carry data.")
    case .hiddenCharacterInHost:
      return L10n.string("Invisible character inside a web address.")
    case .invisibleIdentifier:
      return L10n.string("Invisible character that code can use as a name.")
    case .zeroWidthPayload:
      return L10n.string("A run of invisible characters that can carry hidden data.")
    case .invisibleCharacter:
      return L10n.string("Invisible character: %@", scalarDescription(for: token.original))
    case .spacingWatermark:
      return L10n.string(
        "No-break space between words, used often enough to be a possible AI-text watermark: %@",
        scalarDescription(for: token.original)
      )
    case .controlCharacter:
      return L10n.string("Control character: %@", scalarDescription(for: token.original))
    case .mixedScriptHost, .latinLookalikeInHost, .wholeScriptLookalikeHost, .mixedScriptIdentifier:
      return ""
    }
  }

  private static func tooltip(for span: HiddenUnicodeDisplay.Span) -> String {
    switch span.kind {
    case .lookalike(let script, let ascii):
      return L10n.string(
        "%1$@ letter that looks like the Latin “%2$@”.",
        localizedScriptName(for: script),
        String(ascii)
      )
    case .encodedLookalike(let script):
      return L10n.string(
        "Encoded web address containing lookalike %@ letters.",
        localizedScriptName(for: script)
      )
    case .hiddenCharacterInHost:
      return L10n.string("Invisible character inside a web address.")
    }
  }

  private static func scalarDescription(for original: String) -> String {
    guard let scalar = original.unicodeScalars.first else {
      return ""
    }
    if let name = scalar.properties.name {
      return name
    }
    return "\(HiddenUnicode.label(for: scalar.value)) (U+\(String(format: "%04X", scalar.value)))"
  }

  private static func localizedScriptName(for script: UnicodeScript) -> String {
    if let code = script.iso15924Code,
       let localized = L10n.currentLocale.localizedString(forScriptCode: code) {
      return localized
    }
    return script.englishName
  }
}

final class ItemPreviewTextView: NSTextView {
  override func writeSelection(
    to pboard: NSPasteboard,
    types: [NSPasteboard.PasteboardType]
  ) -> Bool {
    let normalizedTypes = Self.normalizedPasteboardTypes(types)
    guard let textStorage else {
      return super.writeSelection(to: pboard, types: normalizedTypes)
    }

    let length = textStorage.length
    let nonEmptyRanges = selectedRanges
      .map(\.rangeValue)
      .compactMap { range -> NSRange? in
        let start = max(0, min(range.location, length))
        let end = max(start, min(NSMaxRange(range), length))
        return end > start ? NSRange(location: start, length: end - start) : nil
      }

    guard !nonEmptyRanges.isEmpty else {
      return super.writeSelection(to: pboard, types: normalizedTypes)
    }

    var touchesHiddenUnicode = false
    for range in nonEmptyRanges {
      textStorage.enumerateAttribute(.hiddenUnicodeOriginal, in: range, options: []) { value, _, stop in
        if value is HiddenUnicodeOriginal {
          touchesHiddenUnicode = true
          stop.pointee = true
        }
      }
      if touchesHiddenUnicode { break }
      textStorage.enumerateAttribute(.hiddenUnicodeLookalike, in: range, options: []) { value, _, stop in
        if value is HiddenUnicodeSpanOriginal {
          touchesHiddenUnicode = true
          stop.pointee = true
        }
      }
      if touchesHiddenUnicode { break }
    }

    guard touchesHiddenUnicode else {
      return super.writeSelection(to: pboard, types: normalizedTypes)
    }

    let fullRange = NSRange(location: 0, length: length)
    let extendedRanges = nonEmptyRanges.map { range -> NSRange in
      var start = range.location
      var end = NSMaxRange(range)
      var effective = NSRange()
      if textStorage.attribute(
        .hiddenUnicodeOriginal,
        at: start,
        longestEffectiveRange: &effective,
        in: fullRange
      ) is HiddenUnicodeOriginal {
        start = min(start, effective.location)
        end = max(end, NSMaxRange(effective))
      }
      if end > 0,
         textStorage.attribute(
           .hiddenUnicodeOriginal,
           at: end - 1,
           longestEffectiveRange: &effective,
           in: fullRange
         ) is HiddenUnicodeOriginal {
        start = min(start, effective.location)
        end = max(end, NSMaxRange(effective))
      }
      return NSRange(location: start, length: end - start)
    }

    let sorted = extendedRanges.sorted { lhs, rhs in
      if lhs.location != rhs.location {
        return lhs.location < rhs.location
      }
      return lhs.length < rhs.length
    }
    var mergedRanges: [NSRange] = []
    for range in sorted {
      if let last = mergedRanges.last, NSMaxRange(last) > range.location {
        mergedRanges[mergedRanges.count - 1] = NSRange(
          location: last.location,
          length: max(NSMaxRange(last), NSMaxRange(range)) - last.location
        )
      } else {
        mergedRanges.append(range)
      }
    }

    let cleanedPieces = mergedRanges.map { mergedRange -> NSMutableAttributedString in
      let piece = NSMutableAttributedString(attributedString: textStorage.attributedSubstring(from: mergedRange))
      let pieceFullRange = NSRange(location: 0, length: piece.length)

      var lookalikeRuns: [(NSRange, HiddenUnicodeSpanOriginal)] = []
      piece.enumerateAttribute(.hiddenUnicodeLookalike, in: pieceFullRange, options: []) { value, range, _ in
        if let spanOriginal = value as? HiddenUnicodeSpanOriginal {
          lookalikeRuns.append((range, spanOriginal))
        }
      }
      if !lookalikeRuns.isEmpty {
        piece.beginEditing()
        for (subRange, spanOriginal) in lookalikeRuns {
          if let fg = spanOriginal.foregroundColor {
            piece.addAttribute(.foregroundColor, value: fg, range: subRange)
          } else {
            piece.removeAttribute(.foregroundColor, range: subRange)
          }
          if let ul = spanOriginal.underlineStyle {
            piece.addAttribute(.underlineStyle, value: ul, range: subRange)
          } else {
            piece.removeAttribute(.underlineStyle, range: subRange)
          }
          piece.removeAttribute(.hiddenUnicodeLookalike, range: subRange)
          piece.removeAttribute(.toolTip, range: subRange)
        }
        piece.endEditing()
      }

      var tokenRuns: [(NSRange, HiddenUnicodeOriginal)] = []
      piece.enumerateAttribute(
        .hiddenUnicodeOriginal,
        in: NSRange(location: 0, length: piece.length),
        options: .reverse
      ) { value, range, _ in
        if let original = value as? HiddenUnicodeOriginal {
          tokenRuns.append((range, original))
        }
      }
      if !tokenRuns.isEmpty {
        piece.beginEditing()
        for (subRange, original) in tokenRuns {
          var attrs = piece.attributes(at: subRange.location, effectiveRange: nil)
          attrs.removeValue(forKey: .hiddenUnicodeOriginal)
          attrs.removeValue(forKey: .hiddenUnicodeLookalike)
          attrs.removeValue(forKey: .toolTip)

          if let savedFont = original.font {
            attrs[.font] = savedFont
          } else if let fallbackFont = self.font {
            attrs[.font] = fallbackFont
          } else {
            attrs.removeValue(forKey: .font)
          }

          if let savedForeground = original.foregroundColor {
            attrs[.foregroundColor] = savedForeground
          } else if let fallbackForeground = self.textColor {
            attrs[.foregroundColor] = fallbackForeground
          } else {
            attrs.removeValue(forKey: .foregroundColor)
          }

          if let savedBackground = original.backgroundColor {
            attrs[.backgroundColor] = savedBackground
          } else {
            attrs.removeValue(forKey: .backgroundColor)
          }

          piece.replaceCharacters(
            in: subRange,
            with: NSAttributedString(string: original.scalars, attributes: attrs)
          )
        }
        piece.endEditing()
      }

      return piece
    }

    let combined = NSMutableAttributedString()
    var restoredRanges: [NSValue] = []
    restoredRanges.reserveCapacity(cleanedPieces.count)
    for (index, piece) in cleanedPieces.enumerated() {
      if index > 0 {
        combined.append(NSAttributedString(string: "\n"))
      }
      let start = combined.length
      combined.append(piece)
      restoredRanges.append(NSValue(range: NSRange(location: start, length: piece.length)))
    }

    let helper = NSTextView(frame: .zero)
    helper.isRichText = true
    helper.importsGraphics = true
    helper.textStorage?.setAttributedString(combined)
    helper.selectedRanges = restoredRanges
    return helper.writeSelection(to: pboard, types: normalizedTypes)
  }

  private static func normalizedPasteboardTypes(
    _ types: [NSPasteboard.PasteboardType]
  ) -> [NSPasteboard.PasteboardType] {
    var result: [NSPasteboard.PasteboardType] = []
    var seen: Set<NSPasteboard.PasteboardType> = []
    for type in types {
      let mapped: NSPasteboard.PasteboardType
      switch type.rawValue {
      case NSPasteboard.PasteboardType.string.rawValue, "public.plain-text":
        mapped = NSPasteboard.PasteboardType("NSStringPboardType")
      case NSPasteboard.PasteboardType.rtf.rawValue:
        mapped = NSPasteboard.PasteboardType("NeXT Rich Text Format v1.0 pasteboard type")
      case NSPasteboard.PasteboardType.rtfd.rawValue, "com.apple.rtfd":
        mapped = NSPasteboard.PasteboardType("NeXT RTFD pasteboard type")
      case NSPasteboard.PasteboardType.multipleTextSelection.rawValue:
        mapped = NSPasteboard.PasteboardType("Apple multiple text selection pasteboard type")
      default:
        mapped = type
      }
      if seen.insert(mapped).inserted {
        result.append(mapped)
      }
    }
    return result
  }
}
