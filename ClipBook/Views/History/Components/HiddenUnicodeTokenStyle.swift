import AppKit

nonisolated struct HiddenUnicodeTokenRange: Equatable {
  let range: NSRange
  let severity: HiddenUnicodeSeverity
}

@MainActor
enum HiddenUnicodeTokenStyle {
  private static let tokenBackgroundAlpha: CGFloat = 0.14

  static func tokenAttributes(
    baseFont: NSFont,
    severity: HiddenUnicodeSeverity,
    in appearance: NSAppearance? = nil
  ) -> [NSAttributedString.Key: Any] {
    let baseColor: NSColor = severity == .alert ? .systemRed : .systemOrange
    let foregroundColor = resolvedColor(baseColor, in: appearance)
    let backgroundColor = foregroundColor.withAlphaComponent(tokenBackgroundAlpha)
    let tokenFont = NSFont.monospacedSystemFont(
      ofSize: round(baseFont.pointSize * 0.8),
      weight: .semibold
    )
    return [
      .font: tokenFont,
      .foregroundColor: foregroundColor,
      .backgroundColor: backgroundColor
    ]
  }

  static func lookalikeAttributes(in appearance: NSAppearance? = nil) -> [NSAttributedString.Key: Any] {
    [
      .foregroundColor: resolvedColor(.systemRed, in: appearance),
      .underlineStyle: NSUnderlineStyle.single.rawValue
    ]
  }

  static func apply(
    tokenRanges: [HiddenUnicodeTokenRange],
    lookalikeRanges: [NSRange],
    baseFont: NSFont,
    to attributedString: NSMutableAttributedString,
    in appearance: NSAppearance? = nil
  ) {
    guard !tokenRanges.isEmpty || !lookalikeRanges.isEmpty else {
      return
    }

    let length = attributedString.length
    var alertAttributes: [NSAttributedString.Key: Any]?
    var visibleAttributes: [NSAttributedString.Key: Any]?

    attributedString.beginEditing()
    for token in tokenRanges {
      guard token.range.location >= 0, NSMaxRange(token.range) <= length else {
        continue
      }
      let attributes: [NSAttributedString.Key: Any]
      switch token.severity {
      case .alert:
        if let cached = alertAttributes {
          attributes = cached
        } else {
          let created = tokenAttributes(baseFont: baseFont, severity: .alert, in: appearance)
          alertAttributes = created
          attributes = created
        }
      case .visible:
        if let cached = visibleAttributes {
          attributes = cached
        } else {
          let created = tokenAttributes(baseFont: baseFont, severity: .visible, in: appearance)
          visibleAttributes = created
          attributes = created
        }
      }
      attributedString.addAttributes(attributes, range: token.range)
    }

    if !lookalikeRanges.isEmpty {
      let spanAttributes = lookalikeAttributes(in: appearance)
      for range in lookalikeRanges {
        guard range.location >= 0, NSMaxRange(range) <= length else {
          continue
        }
        attributedString.addAttributes(spanAttributes, range: range)
      }
    }
    attributedString.endEditing()
  }

  static func singleLineLabel(
    _ text: String,
    font: NSFont,
    color: NSColor,
    lineBreakMode: NSLineBreakMode,
    alignment: NSTextAlignment = .natural,
    appearance: NSAppearance? = nil,
    cachesResult: Bool = true,
    tokenTooltip: ((HiddenUnicodeDisplay.Token) -> String)? = nil,
    spanTooltip: ((HiddenUnicodeDisplay.Span) -> String)? = nil
  ) -> NSAttributedString? {
    let report = HiddenUnicodeCache.report(forText: text, cachesResult: cachesResult)
    let display = HiddenUnicodeDisplay.make(text: text, report: report)
    guard !display.tokens.isEmpty || !display.spans.isEmpty else {
      return nil
    }

    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.lineBreakMode = lineBreakMode
    paragraphStyle.alignment = alignment
    let resolvedForeground = resolvedColor(color, in: appearance)

    let attributedString = NSMutableAttributedString(
      string: display.text,
      attributes: [
        .font: font,
        .foregroundColor: resolvedForeground,
        .paragraphStyle: paragraphStyle
      ]
    )

    let tokenRanges = display.tokens.map {
      HiddenUnicodeTokenRange(range: $0.range, severity: $0.severity)
    }
    apply(
      tokenRanges: tokenRanges,
      lookalikeRanges: display.lookalikeRanges,
      baseFont: font,
      to: attributedString,
      in: appearance
    )

    if tokenTooltip != nil || spanTooltip != nil {
      attributedString.beginEditing()
      if let tokenTooltip {
        for token in display.tokens where NSMaxRange(token.range) <= attributedString.length {
          attributedString.addAttribute(.toolTip, value: tokenTooltip(token), range: token.range)
        }
      }
      if let spanTooltip {
        for span in display.spans where NSMaxRange(span.range) <= attributedString.length {
          attributedString.addAttribute(.toolTip, value: spanTooltip(span), range: span.range)
        }
      }
      attributedString.endEditing()
    }

    return attributedString
  }

  private static func resolvedColor(_ color: NSColor, in appearance: NSAppearance?) -> NSColor {
    guard let appearance else {
      return color
    }
    var resolved = color
    appearance.performAsCurrentDrawingAppearance {
      resolved = color.usingColorSpace(.deviceRGB) ?? color
    }
    return resolved
  }
}
