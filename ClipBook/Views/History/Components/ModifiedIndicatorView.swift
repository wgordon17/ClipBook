import AppKit

/// The pencil a history row shows for an item that was changed after it was
/// copied. Its tooltip tells when it changed and how many earlier versions are
/// saved, worked out when the tooltip shows rather than when the row was filled.
final class ModifiedIndicatorView: NSImageView, NSViewToolTipOwner {
  var state: (modifiedAt: Date, revisionCount: Int)? {
    didSet {
      isHidden = state == nil
    }
  }

  init() {
    super.init(frame: .zero)
    let configuration = NSImage.SymbolConfiguration(pointSize: NSFont.systemFontSize, weight: .regular)
      .applying(NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor]))
    image = NSImage(systemSymbolName: "pencil", accessibilityDescription: L10n.string("Modified"))?
      .withSymbolConfiguration(configuration)
    isHidden = true
    setContentHuggingPriority(.required, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .horizontal)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    removeAllToolTips()
    addToolTip(bounds, owner: self, userData: nil)
  }

  func view(
    _ view: NSView,
    stringForToolTip tag: NSView.ToolTipTag,
    point: NSPoint,
    userData data: UnsafeMutableRawPointer?
  ) -> String {
    guard let state else {
      return ""
    }

    return Self.toolTip(modifiedAt: state.modifiedAt, revisionCount: state.revisionCount)
  }

  static func toolTip(modifiedAt: Date, revisionCount: Int) -> String {
    let formattedDate = ClipboardRevisionSummary.formattedTimestamp(modifiedAt)
    if revisionCount <= 0 {
      return L10n.string("Modified %@", formattedDate)
    }
    if revisionCount == 1 {
      return L10n.string("Modified %@ (original saved)", formattedDate)
    }
    return L10n.string("Modified %@ (%d saved versions)", formattedDate, revisionCount)
  }
}
