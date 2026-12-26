import AppKit
import Quartz
import WebKit

@MainActor
final class ItemPreviewDialogController: NSViewController {
  enum Presentation {
    /// A sheet of its own, with a toolbar, sized to fit the item.
    case sheet
    /// The preview pane of the history window, which decides its size. It
    /// follows the history selection without ever taking the focus.
    case pane
  }

  static let minimumContentSize = NSSize(width: 360, height: 300)
  // The toolbar sits outside the content view, so its height has to be reserved
  // separately when the sheet is sized against the available screen space.
  static let toolbarHeight = ItemPreviewToolbar.height
  private static let contentInset: CGFloat = 6
  private static let defaultContentSize = NSSize(width: 640, height: 520)
  // Text-like items (text, rich text, email, link) get a shorter dialog: the
  // height covers the preview and the details bar together.
  private static let compactDialogHeight: CGFloat = 400
  // An email is a single address, so it needs even less room than the other
  // text-like items.
  private static let emailDialogHeight: CGFloat = 300
  // Quick Look previews of files that are not images, and of folders. Like
  // the compact height, the height covers the preview and the details bar.
  private static let fileDialogSize = NSSize(width: 600, height: 400)
  // An image file names itself in the title bar and carries the widest toolbar,
  // so its dialog is kept wide enough for both. The other files show a single
  // toolbar item and fit their name into whatever width their preview asks for.
  private static let imageFileMinimumDialogWidth = ItemPreviewToolbar.minimumTitleBarWidth
  private static let colorContentSize = NSSize(width: 420, height: 340)
  // A web page needs room to lay itself out the way it does in a browser. The
  // height covers the preview and the details bar together, and both sides are
  // clamped to what the screen allows.
  private static let webPageDialogSize = NSSize(width: 1280, height: 680)
  // Like the file preview, the height covers the preview and the details bar.
  // The picture is drawn from its markup, so it is scaled to fill the room.
  private static let svgDialogSize = NSSize(width: 560, height: 460)
  private static let svgContentPadding: CGFloat = 24
  // A schedule is read at a glance, so its card is kept compact. Like the
  // others, the height covers the card and the details bar together.
  private static let cronDialogSize = NSSize(width: 560, height: 380)
  private static let cronContentMargin: CGFloat = 12
  private static let cronNextRunCount = 3
  private static let cronDescriptionMaximumWidth: CGFloat = 480
  private static let cronBreakdownColumnMaximumWidth: CGFloat = 96
  // All below the priority at which a window holds its size, so nothing in the
  // card can make the sheet or the pane grow. Short of height, the lowest goes
  // first: the next runs, the breakdown, and only then is what is left clipped.
  private static let cronNextRunsVisibility = NSStackView.VisibilityPriority(
    rawValue: NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 100
  )
  private static let cronBreakdownVisibility = NSStackView.VisibilityPriority(
    rawValue: NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 80
  )
  private static let cronLabelVerticalResistance = NSLayoutConstraint.Priority(
    rawValue: NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 20
  )
  private static let cronLayoutPriority = NSLayoutConstraint.Priority(
    rawValue: NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 10
  )
  private static let cronStackClippingResistance = NSLayoutConstraint.Priority(
    rawValue: NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 50
  )
  private static let colorSwatchDiameter: CGFloat = 180
  private static let colorContentHorizontalMargin: CGFloat = 16
  private static let colorContentVerticalMargin: CGFloat = 16
  // Kept small vertically, so the first line sits close to the toolbar. The
  // inset applies to the bottom too, so the last line gets the rest of its gap
  // above the details panel from `textBottomSpacing`.
  private static let textContainerInset = NSSize(width: 14, height: 4)
  // The pane keeps its text as far from the sides as from the top, 16 from
  // its edges: the content inset of 6, plus the text container's own line
  // padding of 5 on each side.
  private static let paneTextContainerInset = NSSize(width: 5, height: 10)
  // The pane is a glance at the item next to the history, so its text is set
  // a size smaller than in the preview dialog.
  private static let paneTextScale: CGFloat = 12 / 13
  private static let textBottomSpacing: CGFloat = 10
  // With the content inset, the card sits 10 from the edges of the pane, in
  // line with the rows of the details listed under it.
  private static let linkCardMargin: CGFloat = 4
  private static let linkCardMaximumWidth: CGFloat = 520

  private enum PreviewContent {
    case image(NSImage)
    case fileQuickLook(URL)
    case fileList([String])
    case color(NSColor, String)
    case svg(SVGImageRenderer.Rendering)
    case cron(CronExpression)
    case webPage(URL)
    case linkCard(LinkPreview)
    case text(NSAttributedString)
  }

  private struct CachedBody {
    let id: UUID
    let searchRevision: UInt64
    let hasFormatting: Bool
    let htmlDigest: String?
    let scope: ClipboardContentScope
    let hydratedItem: ClipboardItem

    func applyingHeaderMetadata(from header: ClipboardItem) -> ClipboardItem {
      var merged = hydratedItem
      if merged.isFavorite != header.isFavorite {
        merged.isFavorite = header.isFavorite
      }
      merged.favoriteOrder = header.favoriteOrder
      merged.copyCount = header.copyCount
      merged.copiedAt = header.copiedAt
      merged.firstCopiedAt = header.firstCopiedAt
      merged.sensitivity = header.sensitivity
      merged.expiresAt = header.expiresAt
      merged.deletedAt = header.deletedAt
      merged.copySequenceID = header.copySequenceID
      merged.copySequenceOrder = header.copySequenceOrder
      merged.storedContentKey = header.storedContentKey ?? merged.storedContentKey
      return merged
    }
  }

  private(set) var item: ClipboardItem
  private var resolvedItem: ClipboardItem
  private var cachedBody: CachedBody?
  private let loadContent: (ClipboardItem, ClipboardContentScope) throws -> ClipboardItem
  private let detectsSensitiveContent: Bool
  // Whether the user asked to see the hidden content of the item for now.
  private(set) var revealsSensitiveContent: Bool
  private let maximumContentSize: NSSize
  private let toolbar: ItemPreviewToolbar
  private var contentView: NSView?
  // The text view of the in-place editor, present only while editing, and
  // the text it started from, to tell whether there is anything to save.
  private weak var editingTextView: NSTextView?
  private var originalEditingText = ""
  // Set when the sheet was presented only to edit the item, so leaving the
  // edit mode dismisses the whole preview instead of falling back to it.
  private var closesWhenEditingEnds = false
  // Model updates that arrive while editing are applied once the edit ends,
  // so the editor is not torn down underneath the user.
  private var pendingItem: ClipboardItem?
  private var pendingRevealsSensitiveContent = false
  // The size the preview asks for. It is applied to the window directly rather
  // than through `preferredContentSize`: once AppKit has seen a preferred size
  // on a sheet it holds the sheet at that size, and every later resize is
  // ignored, the user dragging an edge included.
  private(set) var windowContentSize: NSSize = .zero
  // A sheet the user has resized keeps the size they chose instead of jumping
  // back to the size of whichever item they move to next.
  private var hasUserResizedWindow = false
  // Created eagerly on first access, because the dialog size depends on how
  // tall the details bar is before the view hierarchy exists.
  private lazy var detailsView = ItemPreviewDetailsView(
    item: item,
    loadedItem: resolvedItem,
    style: presentation == .sheet ? .floating : .docked,
    hidesSensitiveContent: sensitiveContent.hidesContent
  )
  // The web page preview of a link, and the two views layered over it while it
  // loads or when it fails to.
  private weak var webView: WKWebView?
  private weak var webLoadingIndicator: NSProgressIndicator?
  private weak var webMessageField: NSTextField?
  // Whether an SVG document is previewed as its markup rather than its picture,
  // as the user chose in the toolbar. It holds for every item while the preview
  // is open.
  private var showsSVGMarkup = false
  var onCancel: (() -> Void)?
  var onToggleFavorite: ((ClipboardItem) -> Void)?
  var onToggleSensitiveContentVisibility: ((ClipboardItem) -> Void)?
  var onCopyTextFromImage: ((ClipboardItem) -> Void)?
  var onCopyTextFromQRCode: ((ClipboardItem) -> Void)?
  // Both present a panel or hand the item to another application, so the
  // preview gets out of the way first.
  var onSaveAsFile: ((ClipboardItem) -> Void)?
  var onOpenInApplication: ((ClipboardItem) -> Void)?
  var onShowInFinder: ((ClipboardItem) -> Void)?
  var openExternalURL: @MainActor (URL) -> Void
  // Called with the edited text when the in-place editor is saved. Saving
  // may change the kind of the item; the preview follows the model update.
  var onSave: ((ClipboardItem, String) -> Void)?
  var moreActionsMenuProvider: ((ClipboardItem) -> NSMenu?)?
  var tagsMenuProvider: ((ClipboardItem) -> NSMenu?)?
  // Gives the presenter a chance to handle keys the sheet does not consume itself,
  // e.g. arrow keys that move the history selection while the preview stays open.
  var onKeyDown: ((NSEvent) -> Bool)?
  // A read-only history (after the trial) is previewed without editing and
  // without selecting its text to copy.
  private let isReadOnly: Bool
  private let presentation: Presentation
  // Called in the pane when the content the focus was in goes away, so the
  // focus can go back to the history list instead of being left nowhere.
  var onContentFocusLost: (() -> Void)?
  // Whether a link is previewed as its page: loaded in the sheet, and as the
  // picture, title and description the page gives for sharing in the pane,
  // which is usually too small to lay a page out in.
  var showsWebPages = true {
    didSet {
      guard showsWebPages != oldValue, item.kind == .link else {
        return
      }
      reinstallContentView()
    }
  }
  // Code in a text item is colored by its language.
  var highlightsSyntax = true {
    didSet {
      guard highlightsSyntax != oldValue, item.kind == .text else {
        return
      }
      reinstallContentView()
    }
  }
  // Counts the texts handed to the highlighter, so colors that come back from
  // the background after the preview moved on are dropped.
  private var syntaxHighlightingGeneration = 0
  // The background check of a long text for hidden characters. It is cancelled
  // when the preview moves on, so its result never lands on another item's text.
  // Readable so tests can await it.
  private(set) var hiddenUnicodeTokenizingTask: Task<Void, Never>?
  // A long link whose content was made without its hidden-character check, which
  // starts when that content is installed.
  private struct PendingLinkCheck {
    let item: ClipboardItem
    let text: String
    let context: HiddenUnicodeContext
  }
  private var pendingLinkCheck: PendingLinkCheck?
  // The background check of a long link, which swaps its text for its page when
  // nothing is found. Cancelled like `hiddenUnicodeTokenizingTask`; readable so
  // tests can await it.
  private(set) var hiddenUnicodeLinkCheckTask: Task<Void, Never>?
  // Called with an item whose long link the preview found alerting, so its row can
  // show the warning badge.
  var onHiddenUnicodeReportChange: ((ClipboardItem.ID) -> Void)?
  // The details panel can be turned off in the pane, which then gives its
  // room to the preview.
  var showsDetails = true {
    didSet {
      guard showsDetails != oldValue else {
        return
      }
      detailsView.isHidden = !showsDetails
      detailsFadeView.isHidden = !showsDetailsFade
      reinstallContentView()
    }
  }
  // The pane can show the details alone, as a bar the height of its fields,
  // while the preview is hidden. Showing the preview again fills in the
  // content above the same bar.
  var showsPreview = true {
    didSet {
      guard showsPreview != oldValue else {
        return
      }
      detailsView.showsTopSeparator = showsPreview
      detailsFadeView.isHidden = !showsDetailsFade
      reinstallContentView()
    }
  }

  /// How the pane sets out the details under the preview: next to each other,
  /// or listed one per row when the pane has the height for it.
  var detailsArrangement: ItemPreviewDetailsView.Arrangement {
    get { detailsView.arrangement }
    set {
      let oldValue = detailsView.arrangement
      detailsView.arrangement = newValue
      updateDetailsFade()
      // The link card and the schedule card are laid out for where the pane
      // is, which the arrangement follows.
      if newValue != oldValue, item.kind == .link || showsScheduleCard {
        reinstallContentView()
      }
    }
  }

  // The next runs a schedule card lists, and the timer that moves them on when
  // the first of them has passed. It only runs while the card is on screen.
  private struct CronNextRuns {
    let cron: CronExpression
    let view: NSStackView
    let fields: [NSTextField]
  }
  private var cronNextRuns: CronNextRuns?
  // Readable so tests can tell when it fires.
  private(set) var cronNextRunsTimer: Timer?
  private var clockObservers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
  private var isOnScreen = false

  // Whether the item is previewed as the card of its schedule.
  private var showsScheduleCard: Bool {
    ItemPreviewDetailsView.cronExpression(
      for: resolvedItem,
      hidesSensitiveContent: sensitiveContent.hidesContent
    ) != nil
  }

  // Listed details mean the pane is beside the list, tall and narrow, so the
  // card puts its picture above the text. Under the list the pane is wide but
  // short, so the picture goes next to the text, as tall as the pane.
  private var linkCardLayout: LinkPreviewCardView.Layout {
    detailsArrangement == .list ? .vertical : .horizontal
  }

  // Listed details have no line above them, so the preview fades out into
  // them instead of being cut off where they begin.
  private let detailsFadeView = HistoryListFadeView()
  private static let detailsFadeHeight: CGFloat = 24

  private var showsDetailsFade: Bool {
    presentation == .pane && showsPreview && showsDetails && detailsView.arrangement == .list
  }

  private func updateDetailsFade() {
    detailsFadeView.isHidden = !showsDetailsFade
    updateDetailsInset()
  }

  /// The height the details need at the given width, which is the height of
  /// the pane while it shows only them.
  func detailsHeight(forWidth width: CGFloat) -> CGFloat {
    detailsView.preferredHeight(forWidth: width)
  }

  init(
    item: ClipboardItem,
    maximumContentSize: NSSize,
    detectsSensitiveContent: Bool,
    revealsSensitiveContent: Bool,
    isReadOnly: Bool = false,
    presentation: Presentation = .sheet,
    showsPreview: Bool = true,
    loadContent: @escaping (ClipboardItem, ClipboardContentScope) throws -> ClipboardItem = { item, _ in item },
    openExternalURL: @escaping @MainActor (URL) -> Void = { _ = NSWorkspace.shared.open($0) }
  ) {
    self.item = item
    self.isReadOnly = isReadOnly
    self.presentation = presentation
    self.showsPreview = showsPreview
    self.loadContent = loadContent
    self.openExternalURL = openExternalURL
    self.detectsSensitiveContent = detectsSensitiveContent
    self.revealsSensitiveContent = revealsSensitiveContent
    self.maximumContentSize = maximumContentSize

    var initialCachedBody: CachedBody? = nil
    let initialResolved: ClipboardItem
    if presentation == .sheet || showsPreview {
      initialResolved = Self.resolveHydratedItem(
        for: item,
        cachedBody: &initialCachedBody,
        loadContent: loadContent
      ).item
    } else {
      initialResolved = item
    }
    self.resolvedItem = initialResolved
    self.cachedBody = initialCachedBody
    self.toolbar = ItemPreviewToolbar(
      item: initialResolved,
      sensitiveContent: SensitiveContentPresentation(
        isMasked: SensitiveContent.isMasked(initialResolved, detectsAutomatically: detectsSensitiveContent),
        isRevealed: revealsSensitiveContent
      ),
      isReadOnly: isReadOnly
    )
    super.init(nibName: nil, bundle: nil)
    toolbar.delegate = self
  }

  private static func requiredScope(for header: ClipboardItem) -> ClipboardContentScope? {
    switch header.kind {
    case .richText:
      return .preview
    case .text, .link, .email, .color:
      return .body
    case .image:
      return header.assetURL == nil ? .body : nil
    case .file:
      return nil
    }
  }

  private static func resolveHydratedItem(
    for header: ClipboardItem,
    cachedBody: inout CachedBody?,
    loadContent: (ClipboardItem, ClipboardContentScope) throws -> ClipboardItem
  ) -> (item: ClipboardItem, didAuthenticate: Bool) {
    if header.isCorruptPlaceholder {
      cachedBody = nil
      _ = try? loadContent(header, .body)
      return (header, false)
    }

    guard let scope = requiredScope(for: header) else {
      return (header, true)
    }

    let isSatisfiedInMemory: Bool
    switch scope {
    case .body:
      isSatisfiedInMemory = header.isContentLoaded
    case .preview:
      isSatisfiedInMemory = header.isContentLoaded && header.isPreviewFormattingLoaded
    case .full:
      isSatisfiedInMemory = header.isContentLoaded && header.isFormattingLoaded
    }
    if isSatisfiedInMemory {
      return (header, true)
    }

    if let cachedBody,
       cachedBody.id == header.id,
       cachedBody.searchRevision == header.searchRevision,
       cachedBody.hasFormatting == header.hasFormatting,
       cachedBody.htmlDigest == header.htmlDigest,
       cachedBody.scope >= scope {
      return (cachedBody.applyingHeaderMetadata(from: header), true)
    }

    do {
      let hydrated = try loadContent(header, scope)
      let effectiveCachedScope: ClipboardContentScope = (hydrated.isFormattingLoaded && scope < .full)
        ? .full
        : scope
      cachedBody = CachedBody(
        id: header.id,
        searchRevision: header.searchRevision,
        hasFormatting: header.hasFormatting,
        htmlDigest: header.htmlDigest,
        scope: effectiveCachedScope,
        hydratedItem: hydrated
      )
      return (hydrated, true)
    } catch {
      cachedBody = nil
      return (header, false)
    }
  }

  private func resolveHydratedItem(for header: ClipboardItem) -> ClipboardItem {
    Self.resolveHydratedItem(for: header, cachedBody: &cachedBody, loadContent: loadContent).item
  }

  func makeToolbar() -> NSToolbar {
    toolbar.makeToolbar()
  }

  func makeCloseAccessory() -> NSTitlebarAccessoryViewController {
    toolbar.makeCloseAccessory()
  }

  // The sheet shares the background of the history window, so the toolbar,
  // the content and the details bar read as one plain surface.
  static func configureWindow(_ window: NSWindow) {
    window.backgroundColor = HistoryAppearance.backgroundColor
    // The toolbar and the content share one surface, so no line between them.
    // A transparent title bar also drops the hairline of the toolbar's hard
    // scroll pocket, which the separator style alone does not control.
    window.titlebarSeparatorStyle = .none
    window.titlebarAppearsTransparent = true
    window.allowsToolTipsWhenApplicationIsInactive = true
    // The sheet's corners follow the rounded toolbar controls, as they do on
    // macOS 26; presenting the sheet resets the frame, hence the second call.
    window.applyMacOS26CornerRadiusIfNeeded()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  // The visible title lives in the toolbar accessory; the window title only
  // names the sheet for accessibility.
  var dialogTitle: String {
    "\(L10n.string("Type")): \(ItemPreviewDetailsView.typeName(for: item))"
  }

  private var sensitiveContent: SensitiveContentPresentation {
    SensitiveContentPresentation(
      isMasked: SensitiveContent.isMasked(item, detectsAutomatically: detectsSensitiveContent),
      isRevealed: revealsSensitiveContent
    )
  }

  // Whether the update held back while editing hides the item.
  private var hidesPendingItem: Bool {
    guard let pendingItem else {
      return false
    }
    return SensitiveContentPresentation(
      isMasked: SensitiveContent.isMasked(pendingItem, detectsAutomatically: detectsSensitiveContent),
      isRevealed: pendingRevealsSensitiveContent
    ).hidesContent
  }

  override func loadView() {
    // Nothing is built for a preview the pane hides.
    let content = presentation == .sheet || showsPreview ? makeContent(for: resolvedItem) : nil
    let contentSize = content.map(dialogContentSize(for:)) ?? Self.minimumContentSize
    let rootView = ItemPreviewKeyHandlingView(
      frame: NSRect(origin: .zero, size: contentSize)
    )
    // The pane leaves the keys to the history list and its search field.
    rootView.acceptsFocus = presentation == .sheet
    rootView.onCancel = { [weak self] in
      guard let self, !self.isEditing else {
        return
      }
      self.onCancel?()
    }
    rootView.onEscape = { [weak self] in
      self?.handleEscape()
    }
    rootView.onKeyDown = { [weak self] event in
      guard let self, !self.isEditing else {
        return false
      }
      return self.onKeyDown?(event) ?? false
    }
    rootView.onSaveKeyEquivalent = { [weak self] in
      guard let self, self.isEditing else {
        return false
      }
      // ⌘S with nothing changed simply leaves the edit mode.
      if self.hasUnsavedChanges {
        self.saveEditing()
      } else {
        self.cancelEditing()
      }
      return true
    }

    view = rootView

    detailsView.isHidden = !showsDetails
    rootView.addSubview(detailsView)
    switch presentation {
    case .sheet:
      // The details float over the preview as a centered capsule: as wide as
      // their fields when the dialog allows it, and as wide as the dialog
      // minus the margin otherwise, with the fields wrapping inside.
      NSLayoutConstraint.activate([
        detailsView.centerXAnchor.constraint(equalTo: rootView.centerXAnchor),
        detailsView.leadingAnchor.constraint(
          greaterThanOrEqualTo: rootView.leadingAnchor,
          constant: ItemPreviewDetailsView.horizontalFloatingMargin
        ),
        detailsView.bottomAnchor.constraint(
          equalTo: rootView.bottomAnchor,
          constant: -ItemPreviewDetailsView.floatingMargin
        )
      ])
    case .pane:
      // The details are a bar across the bottom of the pane, and the preview
      // ends where the bar begins.
      NSLayoutConstraint.activate([
        detailsView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
        detailsView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
        detailsView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
      ])
      // Kept in front of whichever preview is installed under it, like the
      // details themselves.
      detailsFadeView.translatesAutoresizingMaskIntoConstraints = false
      detailsFadeView.wantsLayer = true
      detailsFadeView.layer?.zPosition = 1
      rootView.addSubview(detailsFadeView)
      NSLayoutConstraint.activate([
        detailsFadeView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
        detailsFadeView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
        detailsFadeView.bottomAnchor.constraint(equalTo: detailsView.topAnchor),
        detailsFadeView.heightAnchor.constraint(equalToConstant: Self.detailsFadeHeight)
      ])
      detailsFadeView.isHidden = !showsDetailsFade
    }

    windowContentSize = contentSize
    detailsView.showsTopSeparator = showsPreview
    if let content {
      installContentView(for: content)
    }
  }

  // Replaces the previewed item in place, so the sheet can follow the history
  // selection without being dismissed and re-presented.
  func update(item: ClipboardItem, revealsSensitiveContent: Bool) {
    if isEditing {
      pendingItem = item
      pendingRevealsSensitiveContent = revealsSensitiveContent
      // The rest of the update waits for the edit to end, but an item that is
      // hidden now no longer shows its schedule.
      if hidesPendingItem {
        detailsView.hideSensitiveContent()
        editingTextChanged()
      }
      return
    }

    let previousItem = self.item
    let previousSensitiveContent = sensitiveContent
    self.item = item
    self.revealsSensitiveContent = revealsSensitiveContent

    if presentation == .pane && !showsPreview {
      clearHiddenPanePreview()
      return
    }

    let previousResolvedItem = self.resolvedItem
    let nextResolvedItem = resolveHydratedItem(for: item)
    self.resolvedItem = nextResolvedItem
    // The details are rebuilt unconditionally, because values such as the copy
    // count and the last copy date change without the preview content changing.
    detailsView.update(
      item: item,
      loadedItem: nextResolvedItem,
      hidesSensitiveContent: sensitiveContent.hidesContent
    )
    toolbar.update(item: nextResolvedItem, sensitiveContent: sensitiveContent)
    if presentation == .sheet {
      view.window?.title = dialogTitle
    }

    // Metadata changes such as toggling the favorite state must not rebuild the
    // content view, otherwise the preview scrolls back to the top.
    let linkCardChanged = presentation == .pane
      && item.kind == .link
      && previousItem.linkPreviewDetails != item.linkPreviewDetails
    guard contentView == nil
            || !Self.hasEqualPreviewContent(previousResolvedItem, nextResolvedItem)
            || linkCardChanged
            || previousSensitiveContent.hidesContent != sensitiveContent.hidesContent else {
      return
    }

    guard presentation == .sheet else {
      installPaneContentView(for: makeContent(for: nextResolvedItem))
      return
    }

    let content = makeContent(for: nextResolvedItem)

    let contentSize = dialogContentSize(for: content)
    windowContentSize = contentSize

    if !hasUserResizedWindow {
      view.window?.setContentSize(contentSize)
    }
    installContentView(for: content)
    view.window?.makeFirstResponder(view)
  }

  // The pane never takes the focus. When it had it, in its text for instance,
  // the focus is handed back once that text is gone. Without content, while
  // the pane hides the preview, only the details are left.
  private func installPaneContentView(for content: PreviewContent?) {
    let hadFocus = (view.window?.firstResponder as? NSView)?.isDescendant(of: view) == true
    if let content {
      installContentView(for: content)
    } else {
      tearDownContentView()
      contentView = nil
    }
    if hadFocus {
      onContentFocusLost?()
    }
  }

  private func clearHiddenPanePreview() {
    cachedBody = nil
    resolvedItem = item
    detailsView.update(item: item, hidesSensitiveContent: sensitiveContent.hidesContent)
    toolbar.update(item: item, sensitiveContent: sensitiveContent)
    installPaneContentView(for: nil)
  }

  // Rebuilds the preview of the same item, after a change in how it is shown.
  private func reinstallContentView() {
    guard isViewLoaded, !isEditing else {
      return
    }
    if presentation == .pane && !showsPreview {
      clearHiddenPanePreview()
      return
    }
    let content = makeContent(for: resolvedItem)
    detailsView.update(
      item: item,
      loadedItem: resolvedItem,
      hidesSensitiveContent: sensitiveContent.hidesContent
    )
    toolbar.update(item: resolvedItem, sensitiveContent: sensitiveContent)
    if presentation == .pane {
      installPaneContentView(for: content)
    } else {
      installContentView(for: content)
    }
  }

  func refreshLocalization() {
    toolbar.update(item: resolvedItem, sensitiveContent: sensitiveContent)
    if presentation == .sheet, isViewLoaded {
      view.window?.title = dialogTitle
    }
    detailsView.update(
      item: resolvedItem,
      hidesSensitiveContent: sensitiveContent.hidesContent || hidesPendingItem
    )
    if isEditing {
      editingTextChanged()
    }
    reinstallContentView()
  }

  override func viewWillAppear() {
    super.viewWillAppear()
    isOnScreen = true
    observeClock()
    refreshCronNextRuns()
  }

  override func viewDidDisappear() {
    super.viewDidDisappear()
    isOnScreen = false
    stopObservingClock()
    cronNextRunsTimer?.invalidate()
    cronNextRunsTimer = nil
  }

  // A timer does not count the time the Mac sleeps, and the runs are worded for
  // the clock and the time zone of the moment they were listed.
  private func observeClock() {
    stopObservingClock()
    let sources: [(NotificationCenter, Notification.Name)] = [
      (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
      (.default, .NSSystemClockDidChange),
      (.default, .NSSystemTimeZoneDidChange)
    ]
    clockObservers = sources.map { center, name in
      let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.refreshCronNextRuns()
        }
      }
      return (center, token)
    }
  }

  private func stopObservingClock() {
    clockObservers.forEach { $0.center.removeObserver($0.token) }
    clockObservers = []
  }

  // Lists the runs from now on, and again once the first of them has passed.
  func refreshCronNextRuns(after date: Date = .now) {
    cronNextRunsTimer?.invalidate()
    cronNextRunsTimer = nil
    guard let cronNextRuns else {
      return
    }

    let runs = cronNextRuns.cron.nextRuns(after: date, count: cronNextRuns.fields.count)
    let formatter = Self.cronRunFormatter(for: cronNextRuns.cron)
    for (index, field) in cronNextRuns.fields.enumerated() {
      field.stringValue = index < runs.count ? formatter.string(from: runs[index]) : ""
      field.isHidden = index >= runs.count
    }
    cronNextRuns.view.isHidden = runs.isEmpty

    guard isOnScreen, let nextRun = runs.first else {
      return
    }
    let timer = Timer(fire: nextRun.addingTimeInterval(0.1), interval: 0, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.refreshCronNextRuns()
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    cronNextRunsTimer = timer
  }

  // A resize changes how much of the name fits next to the toolbar items, and
  // how many lines the details panel wraps onto.
  override func viewDidLayout() {
    super.viewDidLayout()
    if presentation == .sheet {
      toolbar.refreshAccessoryLayout()
    }
    updateDetailsInset()
    refreshTextViewport()
  }

  // A text view installed into a dialog that is already laid out prepares its
  // text only for the part the details panel does not cover, and leaves the
  // rest blank until the user scrolls. Laying the viewport out again once the
  // dialog settles draws the text all the way down under the panel.
  private func refreshTextViewport() {
    guard let textView = (contentView as? NSScrollView)?.documentView as? NSTextView else {
      return
    }
    textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
  }

  override func cancelOperation(_ sender: Any?) {
    handleEscape()
  }

  // Escape closes the preview, cancels an edit that changed nothing, and asks
  // what to do with an edit that did.
  private func handleEscape() {
    guard isEditing else {
      onCancel?()
      return
    }
    guard hasUnsavedChanges else {
      cancelEditing()
      return
    }
    confirmDiscardingChanges()
  }

  // Keeps the details bar and the Restore button in step with the editor.
  private func editingTextChanged() {
    guard let editingTextView else {
      return
    }
    detailsView.showLength(of: editingTextView.string)
    toolbar.setRestoreEnabled(hasUnsavedChanges)
  }

  private var hasUnsavedChanges: Bool {
    guard let editingTextView else {
      return false
    }
    return editingTextView.string != originalEditingText
  }

  private func confirmDiscardingChanges() {
    guard let window = view.window else {
      return
    }

    let alert = NSAlert()
    alert.messageText = L10n.string("Save changes?")
    alert.informativeText = L10n.string(
      "The text has unsaved changes. You can save them or discard them."
    )
    let saveButton = alert.addButton(withTitle: L10n.string("Save"))
    let discardButton = alert.addButton(withTitle: L10n.string("Don't Save"))
    let cancelButton = alert.addButton(withTitle: L10n.string("Cancel"))
    saveButton.keyEquivalent = "\r"
    discardButton.hasDestructiveAction = true
    cancelButton.keyEquivalent = "\u{1b}"
    // Save stays the default action, while the keyboard focus starts on Cancel
    // so an accidental Space keeps the edit.
    alert.window.initialFirstResponder = cancelButton
    // The preview is a sheet of the history panel and hidden from screen
    // capture along with it; the alert on top has to be hidden too.
    if let historyWindow = window.sheetParent as? HistoryContentWindow {
      alert.window.setSharingTypeIncludingAttachedWindows(historyWindow.screenCaptureSharingType)
    }

    alert.beginSheetModal(for: window) { [weak self] response in
      guard let self else {
        return
      }
      switch response {
      case .alertFirstButtonReturn:
        self.saveEditing()
      case .alertSecondButtonReturn:
        self.cancelEditing()
      default:
        self.view.window?.makeFirstResponder(self.editingTextView)
      }
    }
  }

  // MARK: - Editing

  var isEditing: Bool {
    toolbar.isEditing
  }

  // Replaces the preview with an editable text view and switches the toolbar
  // to Cancel/Save. Only kinds whose content is text can be edited.
  // `closesWhenFinished` is used when the sheet is presented for editing: the
  // preview was never asked for, so it goes away together with the editor.
  func beginEditing(closesWhenFinished: Bool = false) {
    guard !isEditing, !isReadOnly, item.kind.canEditTextContent, !item.isCorruptPlaceholder else {
      if closesWhenFinished {
        onCancel?()
      }
      return
    }

    let resolution = Self.resolveHydratedItem(
      for: item,
      cachedBody: &cachedBody,
      loadContent: loadContent
    )
    guard resolution.didAuthenticate,
          Self.requiredScope(for: item) == nil || resolution.item.isContentLoaded else {
      if closesWhenFinished {
        onCancel?()
      }
      return
    }
    let hydrated = resolution.item
    resolvedItem = hydrated
    closesWhenEditingEnds = closesWhenFinished
    toolbar.setEditing(true)
    installEditor(text: hydrated.text ?? hydrated.previewText)
  }

  func cancelEditing() {
    guard isEditing else {
      return
    }
    endEditing()
  }

  // Puts the original text back without leaving the edit mode.
  func restoreEditingText() {
    guard isEditing, let editingTextView, hasUnsavedChanges else {
      return
    }

    editingTextView.string = originalEditingText
    editingTextView.setSelectedRange(NSRange(location: originalEditingText.count, length: 0))
    editingTextView.undoManager?.removeAllActions()
    editingTextChanged()
    view.window?.makeFirstResponder(editingTextView)
  }

  func saveEditing() {
    guard isEditing, let editingTextView else {
      return
    }
    guard hasUnsavedChanges else {
      cancelEditing()
      return
    }

    cachedBody = nil
    // Saved before the editor is torn down, so the resulting model update is
    // parked as the pending item and applied by endEditing().
    onSave?(item, editingTextView.string)
    endEditing()
  }

  // Restores the regular preview of the current item and applies any model
  // update that was held back while editing, or dismisses the sheet when it
  // was presented for editing in the first place.
  private func endEditing() {
    if let pendingItem {
      self.pendingItem = nil
      self.item = pendingItem
      self.revealsSensitiveContent = pendingRevealsSensitiveContent
    }
    toolbar.setEditing(false)
    editingTextView = nil

    guard !closesWhenEditingEnds else {
      if presentation == .pane && !showsPreview {
        self.cachedBody = nil
        self.resolvedItem = item
      } else {
        self.resolvedItem = resolveHydratedItem(for: item)
      }
      detailsView.update(item: resolvedItem, hidesSensitiveContent: sensitiveContent.hidesContent)
      closesWhenEditingEnds = false
      onCancel?()
      return
    }

    if presentation == .pane && !showsPreview {
      clearHiddenPanePreview()
      return
    }

    let hydrated = resolveHydratedItem(for: item)
    self.resolvedItem = hydrated
    toolbar.update(item: hydrated, sensitiveContent: sensitiveContent)
    if presentation == .sheet {
      view.window?.title = dialogTitle
    }
    // The details were following the editor, so they go back to the item.
    detailsView.update(item: hydrated, hidesSensitiveContent: sensitiveContent.hidesContent)

    let content = makeContent(for: hydrated)
    if presentation == .pane {
      installPaneContentView(for: content)
    } else {
      installContentView(for: content)
      view.window?.makeFirstResponder(view)
    }
  }

  private func installEditor(text: String) {
    tearDownContentView()

    let scrollView = makeTextScrollView(frame: contentFrame)
    let textView = scrollView.documentView as? NSTextView
    textView?.isEditable = true
    textView?.isRichText = false
    textView?.importsGraphics = false
    textView?.allowsUndo = true
    textView?.isAutomaticQuoteSubstitutionEnabled = false
    textView?.isAutomaticDashSubstitutionEnabled = false
    textView?.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
    textView?.textColor = .labelColor
    textView?.string = text
    // Compared against later edits as the text view stores it, so any
    // normalization done on assignment does not count as a change.
    originalEditingText = textView?.string ?? text
    textView?.delegate = self
    editingTextView = textView
    editingTextChanged()

    addContentView(scrollView)
    view.window?.makeFirstResponder(textView)
  }

  // The preview fills the dialog; the details panel floats over its bottom.
  private var contentFrame: NSRect {
    NSRect(
      x: Self.contentInset,
      y: Self.contentInset,
      width: max(0, view.bounds.width - Self.contentInset * 2),
      height: max(0, view.bounds.height - Self.contentInset * 2)
    )
  }

  private func installContentView(for content: PreviewContent) {
    tearDownContentView()
    if let pendingLinkCheck {
      self.pendingLinkCheck = nil
      checkLinkForHiddenUnicodeInBackground(pendingLinkCheck)
    }
    addContentView(makeContentView(for: content, frame: contentFrame))
  }

  private func checkLinkForHiddenUnicodeInBackground(_ pending: PendingLinkCheck) {
    let invalidationCount = HiddenUnicodeCache.invalidationCount(itemID: pending.item.id)
    hiddenUnicodeLinkCheckTask = Task { [weak self] in
      let scanned = await HiddenUnicodeBackgroundScanner.shared.scan(pending.text, context: pending.context)
      guard !Task.isCancelled, let self else {
        return
      }
      self.hiddenUnicodeLinkCheckTask = nil
      let item = pending.item
      guard let scanned, self.resolvedItem.id == item.id, !self.isEditing, self.showsWebPages else {
        return
      }
      // After an edit saved other text (`invalidate(itemID:)`), the result neither
      // replaces nor evicts what is cached for the item now, and is not remembered.
      let report: HiddenUnicodeReport
      if HiddenUnicodeCache.invalidationCount(itemID: item.id) != invalidationCount {
        report = HiddenUnicodeCache.uncachedReport(scanned)
      } else {
        report = HiddenUnicodeCache.report(
          for: item,
          context: pending.context,
          cachesResult: !item.isStoredEncrypted && !self.resolvedItem.isStoredEncrypted,
          precomputed: scanned
        )
        if HiddenUnicodeCache.recordLinkCheck(report, itemID: item.id, context: pending.context) {
          self.onHiddenUnicodeReportChange?(item.id)
        }
      }
      let content = Self.makeContent(
        for: item,
        showsSVGMarkup: self.showsSVGMarkup,
        showsWebPages: true,
        showsLinkCards: self.presentation == .pane,
        linkReport: report
      )
      // Still text: an alert, or no page to show. The text and its tokens stay.
      if case .text = content {
        return
      }
      if self.presentation == .pane {
        self.installPaneContentView(for: content)
      } else {
        // The sheet keeps the keyboard focus, as `update(item:revealsSensitiveContent:)` does.
        self.installContentView(for: content)
        self.view.window?.makeFirstResponder(self.view)
      }
    }
  }

  /// Stops what the preview has going, such as a page loading, before the
  /// pane lets go of it.
  func tearDownContent() {
    cachedBody = nil
    resolvedItem = item
    tearDownContentView()
  }

  private func tearDownContentView() {
    cronNextRunsTimer?.invalidate()
    cronNextRunsTimer = nil
    cronNextRuns = nil
    hiddenUnicodeTokenizingTask?.cancel()
    hiddenUnicodeTokenizingTask = nil
    hiddenUnicodeLinkCheckTask?.cancel()
    hiddenUnicodeLinkCheckTask = nil
    if let quickLookView = contentView as? QLPreviewView {
      quickLookView.close()
    }
    tearDownWebPageContentView()
    contentView?.removeFromSuperview()
  }

  private func addContentView(_ newContentView: NSView) {
    newContentView.translatesAutoresizingMaskIntoConstraints = false
    // Kept under the floating details panel, which blurs whatever the preview
    // shows beneath it.
    view.addSubview(newContentView, positioned: .below, relativeTo: detailsView)

    let constraints = [
      newContentView.leadingAnchor.constraint(
        equalTo: view.leadingAnchor,
        constant: Self.contentInset
      ),
      newContentView.trailingAnchor.constraint(
        equalTo: view.trailingAnchor,
        constant: -Self.contentInset
      ),
      newContentView.topAnchor.constraint(equalTo: view.topAnchor, constant: Self.contentInset),
      // In the pane the preview stops at the details bar rather than going
      // on underneath it.
      presentation == .pane && !detailsView.isHidden
        ? newContentView.bottomAnchor.constraint(equalTo: detailsView.topAnchor)
        : newContentView.bottomAnchor.constraint(
            equalTo: view.bottomAnchor,
            constant: -Self.contentInset
          )
    ]
    NSLayoutConstraint.activate(constraints)
    contentView = newContentView
    updateDetailsInset()
    // The new view is laid out on the next pass, so its viewport is refreshed
    // once that pass is over.
    DispatchQueue.main.async { [weak self] in
      self?.refreshTextViewport()
    }
  }

  // MARK: - Content

  private func makeContent(for item: ClipboardItem) -> PreviewContent {
    let item = resolveHydratedItem(for: item)
    self.resolvedItem = item
    pendingLinkCheck = nil
    guard sensitiveContent.hidesContent else {
      // A long link not checked yet is shown as its text, and its page only once
      // the background check finds nothing to alert about.
      let context = HiddenUnicodeCache.context
      if item.kind == .link,
         showsWebPages,
         let text = HiddenUnicodeCache.textNeedingBackgroundScan(for: item, context: context) {
        pendingLinkCheck = PendingLinkCheck(item: item, text: text, context: context)
      }
      return Self.makeContent(
        for: item,
        showsSVGMarkup: showsSVGMarkup,
        showsWebPages: showsWebPages && pendingLinkCheck == nil,
        showsLinkCards: presentation == .pane
      )
    }

    if item.kind == .image {
      return .text(Self.withStyledMask(Self.plainTextContent(SensitiveContent.wholeMask)))
    }

    // The page of a link would show what its address hides, so a link with hidden
    // content is previewed as text, like the other kinds.
    if item.kind == .richText,
       let rtfData = item.rtfData,
       let rawAttributedText = NSAttributedString(rtf: rtfData, documentAttributes: nil) {
      let attributedText = HiddenUnicodeAttributes.materializingWritingDirectionControls(
        in: rawAttributedText,
        sourceText: item.previewText
      )
      let maskedAttributed = SensitiveContent.maskedAttributedText(
        attributedText,
        for: item,
        detectsAutomatically: detectsSensitiveContent
      )
      if SensitiveContent.maskRanges(in: maskedAttributed.string).isEmpty {
        return .text(Self.withStyledMask(Self.plainTextContent(SensitiveContent.wholeMask)))
      }
      return .text(Self.withStyledMask(maskedAttributed))
    }

    let masked = SensitiveContent.maskedText(
      item.previewText,
      for: item,
      detectsAutomatically: detectsSensitiveContent,
      characterLimit: SensitiveContent.previewCharacterLimit
    )
    let displayMasked = (item.kind == .file && SensitiveContent.maskRanges(in: masked).isEmpty)
      ? SensitiveContent.wholeMask
      : masked
    return .text(Self.withStyledMask(Self.plainTextContent(displayMasked)))
  }

  // The dots that stand for hidden content are drawn smaller and spread apart, so they do
  // not read as text.
  private static func withStyledMask(_ attributedText: NSAttributedString) -> NSAttributedString {
    let styledText = NSMutableAttributedString(attributedString: attributedText)
    for range in SensitiveContent.maskRanges(in: attributedText.string) {
      let font = attributedText.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
        ?? .systemFont(ofSize: NSFont.systemFontSize)
      styledText.addAttributes(SensitiveContent.maskAttributes(for: font), range: range)
      styledText.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
      SensitiveContent.addSpacing(beforeMaskAt: range, in: styledText)
    }
    return styledText
  }

  private static func makeContent(
    for item: ClipboardItem,
    showsSVGMarkup: Bool,
    showsWebPages: Bool,
    showsLinkCards: Bool,
    linkReport: HiddenUnicodeReport? = nil
  ) -> PreviewContent {
    // Text that is an SVG document is previewed as the picture it draws, unless
    // the user switched the preview to its markup.
    if !showsSVGMarkup, let rendering = SVGImageRenderer.shared.rendering(for: item) {
      return .svg(rendering)
    }

    switch item.kind {
    case .image:
      if let imageURL = item.assetURL,
         let image = ImageAssetThumbnailLoader.loadImage(
           at: imageURL,
           role: .image,
           ownerClipID: item.id,
           requiresEncryption: SensitiveContent.requiresEncryptedAsset(for: item, role: .image)
         ) {
        return .image(image)
      }
      return .text(plainTextContent(item.previewText))
    case .file:
      return fileContent(for: item)
    case .color:
      if let color = NSColor(colorItemText: item.previewText) {
        return .color(color, item.previewText.trimmingCharacters(in: .whitespacesAndNewlines))
      }
      return .text(plainTextContent(item.previewText))
    case .link:
      let hasHiddenUnicodeAlert = showsWebPages && (linkReport ?? HiddenUnicodeCache.report(
        for: item,
        cachesResult: !item.isStoredEncrypted && !SensitiveContent.shouldEncryptAtRest(item)
      )).hasAlert
      guard showsWebPages,
            !hasHiddenUnicodeAlert,
            let browserURL = item.browserURL,
            Self.isWebPageURL(browserURL) else {
        return .text(plainTextContent(item.previewText))
      }
      guard showsLinkCards else {
        return .webPage(browserURL)
      }
      // Until the page details arrive, or when the page gives none, the link
      // is shown as its address.
      if let linkPreview = item.linkPreview,
         linkPreview.title != nil || linkPreview.description != nil || linkPreview.imageURL != nil {
        return .linkCard(linkPreview)
      }
      return .text(plainTextContent(item.previewText))
    case .richText:
      if let rtfData = item.rtfData,
         let attributedText = NSAttributedString(rtf: rtfData, documentAttributes: nil) {
        return .text(HiddenUnicodeAttributes.materializingWritingDirectionControls(
          in: attributedText,
          sourceText: item.previewText
        ))
      }
      return .text(plainTextContent(item.previewText))
    case .text, .email:
      // The caller has made content that hides the item before this, so what
      // is left is shown, and a text with a mark in it stays a text.
      if let cron = ItemPreviewDetailsView.cronExpression(for: item, hidesSensitiveContent: false) {
        return .cron(cron)
      }
      return .text(plainTextContent(item.previewText))
    }
  }

  // Only pages the web view can actually load are previewed as one; anything
  // else, such as a mailto: or a custom scheme, falls back to its text.
  private static func isWebPageURL(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased() else {
      return false
    }

    return scheme == "http" || scheme == "https"
  }

  private static func isAllowedWebPageNavigationURL(_ url: URL) -> Bool {
    isWebPageURL(url) || url.absoluteString.caseInsensitiveCompare("about:blank") == .orderedSame
  }

  private static func fileContent(for item: ClipboardItem) -> PreviewContent {
    guard item.filePaths.count == 1, let filePath = item.filePaths.first else {
      return .fileList(item.filePaths)
    }

    guard FileManager.default.fileExists(atPath: filePath) else {
      return .fileList(item.filePaths)
    }

    if ClipboardItem.isImageFile(at: filePath), let image = NSImage(contentsOfFile: filePath) {
      return .image(image)
    }

    return .fileQuickLook(URL(fileURLWithPath: filePath))
  }

  private static func hasEqualPreviewContent(_ lhs: ClipboardItem, _ rhs: ClipboardItem) -> Bool {
    lhs.id == rhs.id
      && lhs.kind == rhs.kind
      && lhs.text == rhs.text
      && lhs.hasFormatting == rhs.hasFormatting
      && lhs.htmlDigest == rhs.htmlDigest
      && lhs.assetPath == rhs.assetPath
      && lhs.filePaths == rhs.filePaths
    // The link preview details are deliberately left out: the sheet shows the
    // page itself, so metadata arriving later must not rebuild the content view
    // and reload the page underneath the user. The pane shows those details,
    // and checks them on its own.
  }

  // Every font in the text, rich text included, is made smaller or larger by
  // the same factor, so the text keeps its proportions.
  private static func scalingFonts(of text: NSAttributedString, by scale: CGFloat) -> NSAttributedString {
    let scaledText = NSMutableAttributedString(attributedString: text)
    text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
      guard let font = value as? NSFont,
            let scaledFont = NSFont(descriptor: font.fontDescriptor, size: font.pointSize * scale) else {
        return
      }
      scaledText.addAttribute(.font, value: scaledFont, range: range)
    }
    return scaledText
  }

  private static func plainTextContent(_ text: String) -> NSAttributedString {
    NSAttributedString(
      string: text,
      attributes: [
        .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
        .foregroundColor: NSColor.labelColor
      ]
    )
  }

  // MARK: - Sizing

  // The dialog is as tall as the preview plus the room the floating details
  // panel takes, which depends on how many lines the fields wrap onto at the
  // resulting width.
  private func dialogContentSize(for content: PreviewContent) -> NSSize {
    let previewSize = previewContentSize(for: content)
    // The details panel is kept on a single line whenever the screen allows
    // it, so the dialog is widened rather than letting the fields wrap.
    var width = min(
      maximumContentSize.width,
      max(
        previewSize.width,
        detailsView.preferredWidth + ItemPreviewDetailsView.horizontalFloatingMargin * 2
      )
    )
    if item.kind == .file, item.firstFileIsImage, !item.isMultipleFileItem {
      width = min(maximumContentSize.width, max(width, Self.imageFileMinimumDialogWidth))
    }
    let detailsHeight = detailsView.reservedHeight(forWidth: width)

    return NSSize(
      width: width,
      height: min(
        maximumContentSize.height,
        max(Self.minimumContentSize.height, previewSize.height + detailsHeight)
      )
    )
  }

  // The height the details panel takes away from the preview. It is measured
  // at the widest the dialog can get, because the preview width is not known
  // yet.
  private var reservedDetailsHeight: CGFloat {
    detailsView.reservedHeight(forWidth: maximumContentSize.width)
  }

  // Scrollable previews get extra room at the bottom, so their last rows can
  // be scrolled out from under the floating details panel. Scrolled all the
  // way down, the content ends right at the top edge of the panel. The panel
  // wraps onto more lines as the dialog narrows, so this follows every layout.
  private func updateDetailsInset() {
    guard let scrollView = contentView as? NSScrollView else {
      return
    }

    // Before the first layout the panel has no frame yet, so its top edge is
    // estimated from the height it needs at the width of the dialog. A hidden
    // panel covers nothing, and neither does the bar of the pane, which the
    // preview ends above.
    let panelTop = detailsView.isHidden || presentation == .pane
      ? Self.contentInset
      : detailsView.frame.height > 0
      ? detailsView.frame.maxY
      : detailsView.reservedHeight(forWidth: view.bounds.width) - ItemPreviewDetailsView.floatingMargin
    let spacing = scrollView.documentView is NSTextView ? Self.textBottomSpacing : 0
    // Scrolled all the way down, the last line ends above the fade.
    let fadeHeight = showsDetailsFade ? Self.detailsFadeHeight : 0
    let bottomInset = max(0, panelTop - Self.contentInset + spacing + fadeHeight)
    guard scrollView.automaticallyAdjustsContentInsets
            || abs(scrollView.contentInsets.bottom - bottomInset) > 0.5 else {
      return
    }

    scrollView.automaticallyAdjustsContentInsets = false
    scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0)
    // The scroller keeps running the full height of the preview.
    scrollView.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: -bottomInset, right: 0)
  }

  private var availablePreviewSize: NSSize {
    NSSize(
      width: maximumContentSize.width,
      height: max(
        Self.minimumContentSize.height / 2,
        maximumContentSize.height - reservedDetailsHeight
      )
    )
  }

  private func previewContentSize(for content: PreviewContent) -> NSSize {
    switch content {
    case .image(let image):
      return imageDialogContentSize(for: image.size)
    case .fileQuickLook:
      return clampedContentSize(
        NSSize(
          width: Self.fileDialogSize.width,
          height: Self.fileDialogSize.height - reservedDetailsHeight
        )
      )
    case .fileList(let filePaths):
      return clampedContentSize(
        NSSize(width: 560, height: CGFloat(filePaths.count) * 52 + 48)
      )
    case .color:
      return clampedContentSize(Self.colorContentSize)
    case .svg:
      return clampedContentSize(
        NSSize(
          width: Self.svgDialogSize.width,
          height: Self.svgDialogSize.height - reservedDetailsHeight
        )
      )
    case .cron:
      return clampedContentSize(
        NSSize(
          width: Self.cronDialogSize.width,
          height: Self.cronDialogSize.height - reservedDetailsHeight
        )
      )
    case .webPage:
      return clampedContentSize(
        NSSize(
          width: Self.webPageDialogSize.width,
          height: Self.webPageDialogSize.height - reservedDetailsHeight
        )
      )
    case .linkCard, .text:
      let dialogHeight = item.kind == .email ? Self.emailDialogHeight : Self.compactDialogHeight
      return clampedContentSize(
        NSSize(
          width: Self.defaultContentSize.width,
          height: dialogHeight - reservedDetailsHeight
        )
      )
    }
  }

  private func clampedContentSize(_ size: NSSize) -> NSSize {
    let availableSize = availablePreviewSize
    return NSSize(
      width: min(availableSize.width, max(Self.minimumContentSize.width, size.width)),
      height: min(availableSize.height, size.height)
    )
  }

  // The room an image can take in the preview without being scaled down.
  private var availableImageSize: NSSize {
    let previewSize = availablePreviewSize
    return NSSize(
      width: max(1, previewSize.width - Self.contentInset * 2),
      height: max(1, previewSize.height - Self.contentInset * 2)
    )
  }

  // The pane decides its own size, so an image there is always centred in the
  // room it gets and only ever scaled down to fit.
  private func imageFitsAtNaturalSize(_ imageSize: NSSize) -> Bool {
    guard presentation == .sheet else {
      return true
    }

    let availableSize = availableImageSize
    return imageSize.width <= availableSize.width && imageSize.height <= availableSize.height
  }

  private func imageDialogContentSize(for imageSize: NSSize) -> NSSize {
    let previewSize = availablePreviewSize
    let availableSize = availableImageSize
    let imageScale = min(
      1,
      availableSize.width / max(imageSize.width, 1),
      availableSize.height / max(imageSize.height, 1)
    )

    return NSSize(
      width: min(
        previewSize.width,
        max(Self.minimumContentSize.width, imageSize.width * imageScale + Self.contentInset * 2)
      ),
      height: min(
        previewSize.height,
        imageSize.height * imageScale + Self.contentInset * 2
      )
    )
  }

  // MARK: - Content views

  private func makeContentView(for content: PreviewContent, frame: NSRect) -> NSView {
    switch content {
    case .image(let image):
      return makeImageContentView(image: image, frame: frame)
    case .fileQuickLook(let fileURL):
      return makeQuickLookContentView(fileURL: fileURL, frame: frame)
    case .fileList(let filePaths):
      return makeFileListContentView(filePaths: filePaths, frame: frame)
    case .color(let color, let colorText):
      return makeColorContentView(color: color, colorText: colorText, frame: frame)
    case .svg(let rendering):
      return makeSVGContentView(rendering: rendering, frame: frame)
    case .cron(let cron):
      return makeCronContentView(cron: cron, frame: frame)
    case .webPage(let url):
      return makeWebPageContentView(url: url, frame: frame)
    case .linkCard(let linkPreview):
      return makeLinkCardContentView(linkPreview: linkPreview, frame: frame)
    case .text(let attributedText):
      let cachesResult = !resolvedItem.isStoredEncrypted
        && !SensitiveContent.shouldEncryptAtRest(resolvedItem)
        && !sensitiveContent.isMasked
      let cacheID = "\(resolvedItem.id.uuidString)/preview"
      let context = HiddenUnicodeCache.context
      // Text longer than a row preview is shown at once and checked off the main
      // actor, unless its check is already cached.
      guard attributedText.length > HiddenUnicodeCache.synchronousScanUTF16Limit,
            !(cachesResult && HiddenUnicodeCache.hasCachedReport(
              forText: attributedText.string,
              cacheID: cacheID,
              context: context
            )) else {
        let tokenizedText = HiddenUnicodeAttributes.tokenized(
          attributedText,
          cacheID: cacheID,
          cachesResult: cachesResult
        )
        return makeTextContentView(attributedText: tokenizedText, frame: frame)
      }
      let scrollView = makeTextContentView(attributedText: attributedText, frame: frame)
      if let textView = (scrollView as? NSScrollView)?.documentView as? NSTextView {
        tokenizeHiddenUnicodeInBackground(
          of: attributedText,
          cacheID: cacheID,
          cachesResult: cachesResult,
          context: context,
          in: textView
        )
      }
      return scrollView
    }
  }

  private func makeImageContentView(image: NSImage, frame: NSRect) -> NSView {
    // An image that fits is shown at its own size rather than blown up to the
    // dialog, which the details panel often makes much wider than the image.
    // It is centred in the room above the panel, and only ever scaled down, in
    // case that room shrinks.
    if imageFitsAtNaturalSize(image.size) {
      let imageView = NSImageView()
      imageView.translatesAutoresizingMaskIntoConstraints = false
      imageView.imageAlignment = .alignCenter
      imageView.imageScaling = .scaleProportionallyDown
      imageView.image = image
      imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
      imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
      imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

      let containerView = AboveDetailsPreviewContentView(frame: frame, detailsView: detailsView)
      containerView.addSubview(imageView)
      NSLayoutConstraint.activate([
        imageView.topAnchor.constraint(equalTo: containerView.previewArea.topAnchor),
        imageView.bottomAnchor.constraint(equalTo: containerView.previewArea.bottomAnchor),
        imageView.leadingAnchor.constraint(equalTo: containerView.previewArea.leadingAnchor),
        imageView.trailingAnchor.constraint(equalTo: containerView.previewArea.trailingAnchor)
      ])
      return containerView
    }

    let imageView = NSImageView(frame: frame)
    imageView.imageAlignment = .alignCenter
    imageView.imageScaling = .scaleProportionallyUpOrDown
    imageView.image = image
    // No corner rounding here: the image is shown as it is, and a scaled image
    // rarely fills the view all the way into its corners anyway.
    // The image view must never push the dialog around: the sheet size is
    // decided up front, and the image is scaled to whatever room is left.
    imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
    imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
    imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    return imageView
  }

  private func makeQuickLookContentView(fileURL: URL, frame: NSRect) -> NSView {
    guard let previewView = QLPreviewView(frame: frame, style: .normal) else {
      return makeFileListContentView(filePaths: [fileURL.path], frame: frame)
    }

    previewView.shouldCloseWithWindow = true
    previewView.previewItem = fileURL as NSURL
    return previewView
  }

  private func makeFileListContentView(filePaths: [String], frame: NSRect) -> NSView {
    let cachesResult = !resolvedItem.isStoredEncrypted
      && !SensitiveContent.shouldEncryptAtRest(resolvedItem)
      && !sensitiveContent.isMasked
    return ItemPreviewFileListView.makeScrollView(filePaths: filePaths, frame: frame, cachesResult: cachesResult)
  }

  private func makeColorContentView(color: NSColor, colorText: String, frame: NSRect) -> NSView {
    // A circle rather than a rectangle, so the swatch reads as a colour sample
    // instead of a filled area of the dialog.
    let swatchView = ColorSwatchView(color: color)
    swatchView.translatesAutoresizingMaskIntoConstraints = false

    let colorField = NSTextField(labelWithString: colorText)
    colorField.translatesAutoresizingMaskIntoConstraints = false
    colorField.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
    colorField.textColor = .labelColor
    colorField.lineBreakMode = .byTruncatingMiddle
    colorField.alignment = .center
    // The swatch gives way when room is short, never the name of the colour.
    colorField.setContentCompressionResistancePriority(.required, for: .vertical)

    let contentStack = NSStackView(views: [swatchView, colorField])
    contentStack.orientation = .vertical
    contentStack.alignment = .centerX
    contentStack.spacing = 16
    contentStack.translatesAutoresizingMaskIntoConstraints = false

    // As large as the full size allows, and smaller in a preview too short for
    // it, such as the pane of the history window.
    let preferredDiameter = swatchView.widthAnchor.constraint(equalToConstant: Self.colorSwatchDiameter)
    preferredDiameter.priority = .defaultHigh
    NSLayoutConstraint.activate([
      preferredDiameter,
      swatchView.widthAnchor.constraint(lessThanOrEqualToConstant: Self.colorSwatchDiameter),
      swatchView.heightAnchor.constraint(equalTo: swatchView.widthAnchor)
    ])

    // Centred in the room above the details panel rather than in the whole preview.
    let containerView = ItemPreviewCanvasView(
      frame: frame,
      detailsView: detailsView,
      backgroundColor: .textBackgroundColor
    )
    containerView.addSubview(contentStack)
    NSLayoutConstraint.activate([
      contentStack.centerXAnchor.constraint(equalTo: containerView.previewArea.centerXAnchor),
      contentStack.centerYAnchor.constraint(equalTo: containerView.previewArea.centerYAnchor),
      contentStack.leadingAnchor.constraint(
        greaterThanOrEqualTo: containerView.leadingAnchor,
        constant: Self.colorContentHorizontalMargin
      ),
      contentStack.trailingAnchor.constraint(
        lessThanOrEqualTo: containerView.trailingAnchor,
        constant: -Self.colorContentHorizontalMargin
      ),
      contentStack.topAnchor.constraint(
        greaterThanOrEqualTo: containerView.previewArea.topAnchor,
        constant: Self.colorContentVerticalMargin
      ),
      contentStack.bottomAnchor.constraint(
        lessThanOrEqualTo: containerView.previewArea.bottomAnchor,
        constant: -Self.colorContentVerticalMargin
      )
    ])
    return containerView
  }

  private func makeSVGContentView(rendering: SVGImageRenderer.Rendering, frame: NSRect) -> NSView {
    let imageView = NSImageView()
    imageView.translatesAutoresizingMaskIntoConstraints = false
    imageView.imageAlignment = .alignCenter
    imageView.imageScaling = .scaleProportionallyUpOrDown
    imageView.image = rendering.image
    imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
    imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
    imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

    // Centred in the room above the details panel, on a background the picture
    // stays visible on.
    let containerView = ItemPreviewCanvasView(
      frame: frame,
      detailsView: detailsView,
      backgroundColor: rendering.backgroundColor(matching: .textBackgroundColor)
    )
    containerView.addSubview(imageView)
    let padding = Self.svgContentPadding
    NSLayoutConstraint.activate([
      imageView.topAnchor.constraint(equalTo: containerView.previewArea.topAnchor, constant: padding),
      imageView.bottomAnchor.constraint(equalTo: containerView.previewArea.bottomAnchor, constant: -padding),
      imageView.leadingAnchor.constraint(equalTo: containerView.previewArea.leadingAnchor, constant: padding),
      imageView.trailingAnchor.constraint(equalTo: containerView.previewArea.trailingAnchor, constant: -padding)
    ])
    return containerView
  }

  // The schedule as a card: the expression, what it means, what each of its
  // fields means and when it runs next. The pane can be small, so the card never
  // asks the sheet or the pane for room. Its labels are cut short before it does,
  // and when it is too short its next runs go first, then its breakdown, which
  // leave the expression and its description.
  private func makeCronContentView(cron: CronExpression, frame: NSRect) -> NSView {
    let containerView = ItemPreviewCanvasView(
      frame: frame,
      detailsView: detailsView,
      backgroundColor: .textBackgroundColor
    )
    let margin = Self.cronContentMargin

    let expressionField = Self.makeCronLabel(
      cron.rawExpression,
      font: .monospacedSystemFont(ofSize: 20, weight: .semibold),
      color: .labelColor
    )

    let descriptionField = ItemPreviewWrappingLabel(wrappingLabelWithString: cron.humanDescription)
    Self.configureCronLabel(
      descriptionField,
      font: .systemFont(ofSize: 15, weight: .medium),
      color: .labelColor,
      alignment: .center
    )

    let breakdownView = makeCronBreakdownView(for: cron.fields)
    let contentStack = Self.makeCronStack(
      [expressionField, descriptionField, breakdownView],
      orientation: .vertical,
      alignment: .centerX,
      spacing: 14
    )
    // Short of height, the next runs are dropped before the breakdown, and the
    // expression and its description stay.
    contentStack.setVisibilityPriority(.mustHold, for: expressionField)
    contentStack.setVisibilityPriority(.mustHold, for: descriptionField)
    contentStack.setVisibilityPriority(Self.cronBreakdownVisibility, for: breakdownView)

    if let nextRunsView = makeCronNextRunsView(for: cron) {
      contentStack.addArrangedSubview(nextRunsView)
      contentStack.setVisibilityPriority(Self.cronNextRunsVisibility, for: nextRunsView)
    }

    containerView.addSubview(contentStack)
    // The description is as wide as the card allows, so it wraps to that width.
    let descriptionWidth = descriptionField.widthAnchor.constraint(
      equalTo: containerView.previewArea.widthAnchor,
      constant: -margin * 2
    )
    descriptionWidth.priority = Self.cronLayoutPriority
    // The margins give way like the rest, as the details can leave no room at all.
    let marginConstraints = [
      contentStack.leadingAnchor.constraint(
        greaterThanOrEqualTo: containerView.previewArea.leadingAnchor,
        constant: margin
      ),
      contentStack.trailingAnchor.constraint(
        lessThanOrEqualTo: containerView.previewArea.trailingAnchor,
        constant: -margin
      ),
      contentStack.topAnchor.constraint(
        greaterThanOrEqualTo: containerView.previewArea.topAnchor,
        constant: margin
      ),
      contentStack.bottomAnchor.constraint(
        lessThanOrEqualTo: containerView.previewArea.bottomAnchor,
        constant: -margin
      )
    ]
    marginConstraints.forEach { $0.priority = Self.cronLayoutPriority }
    containerView.clipsToBounds = true
    NSLayoutConstraint.activate([
      descriptionWidth,
      descriptionField.widthAnchor.constraint(lessThanOrEqualToConstant: Self.cronDescriptionMaximumWidth),
      contentStack.centerXAnchor.constraint(equalTo: containerView.previewArea.centerXAnchor),
      contentStack.centerYAnchor.constraint(equalTo: containerView.previewArea.centerYAnchor)
    ] + marginConstraints)
    return containerView
  }

  // One row per field while the pane lists its details, which is when it is
  // narrow, and one column per field otherwise.
  private func makeCronBreakdownView(for fields: [CronExpression.FieldSummary]) -> NSStackView {
    let isListed = detailsArrangement == .list
    let tokenFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold)
    let kindFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
    let meaningFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    let alignment: NSTextAlignment = isListed ? .left : .center

    let fieldViews = fields.map { field -> NSStackView in
      let tokenField = Self.makeCronLabel(field.rawToken, font: tokenFont, color: .labelColor, alignment: alignment)
      let kindField = Self.makeCronLabel(
        field.kind.localizedName,
        font: kindFont,
        color: .secondaryLabelColor,
        alignment: alignment
      )
      let meaningField: NSTextField
      if isListed {
        meaningField = Self.makeCronLabel(
          field.localizedMeaning,
          font: meaningFont,
          color: .tertiaryLabelColor,
          alignment: alignment
        )
      } else {
        // A column is narrow, so the meaning wraps rather than being cut at a word.
        let wrappingField = ItemPreviewWrappingLabel(wrappingLabelWithString: field.localizedMeaning)
        Self.configureCronLabel(wrappingField, font: meaningFont, color: .tertiaryLabelColor, alignment: alignment)
        wrappingField.maximumNumberOfLines = 3
        wrappingField.cell?.truncatesLastVisibleLine = true
        meaningField = wrappingField
      }

      let labels = [tokenField, kindField, meaningField]
      let fieldStack = Self.makeCronStack(
        labels,
        orientation: isListed ? .horizontal : .vertical,
        alignment: isListed ? .firstBaseline : .centerX,
        spacing: isListed ? 8 : 2
      )
      if !isListed {
        for label in labels {
          label.widthAnchor.constraint(lessThanOrEqualToConstant: Self.cronBreakdownColumnMaximumWidth).isActive = true
        }
      }
      return fieldStack
    }

    let breakdownView = Self.makeCronStack(
      fieldViews,
      orientation: isListed ? .vertical : .horizontal,
      alignment: isListed ? .leading : .top,
      spacing: isListed ? 4 : 16
    )
    if !isListed {
      breakdownView.distribution = .fillEqually
    }
    return breakdownView
  }

  private static func cronRunFormatter(for cron: CronExpression) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = L10n.currentLocale
    formatter.dateStyle = .medium
    formatter.timeStyle = cron.includesSecondsField ? .medium : .short
    return formatter
  }

  private func makeCronNextRunsView(for cron: CronExpression) -> NSStackView? {
    let runCount = cron.nextRuns(count: Self.cronNextRunCount).count
    guard runCount > 0 else {
      return nil
    }

    let captionField = Self.makeCronLabel(
      L10n.string("Next Runs"),
      font: .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium),
      color: .secondaryLabelColor
    )
    let runFields = (0..<runCount).map { _ in
      Self.makeCronLabel(
        "",
        font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular),
        color: .labelColor
      )
    }
    let view = Self.makeCronStack([captionField] + runFields, orientation: .vertical, alignment: .centerX, spacing: 4)
    cronNextRuns = CronNextRuns(cron: cron, view: view, fields: runFields)
    refreshCronNextRuns()
    return view
  }

  private static func makeCronLabel(
    _ text: String,
    font: NSFont,
    color: NSColor,
    alignment: NSTextAlignment = .center
  ) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    configureCronLabel(field, font: font, color: color, alignment: alignment)
    field.lineBreakMode = .byTruncatingTail
    return field
  }

  // Not selectable, as in the colour preview. The label is cut short in width
  // before the card asks for more room, and keeps its height until its stack
  // has dropped what it can.
  private static func configureCronLabel(
    _ field: NSTextField,
    font: NSFont,
    color: NSColor,
    alignment: NSTextAlignment
  ) {
    field.font = font
    field.textColor = color
    field.alignment = alignment
    field.isSelectable = false
    // A label that was cut short shows its full text under the pointer.
    field.allowsExpansionToolTips = true
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    field.setContentCompressionResistancePriority(cronLabelVerticalResistance, for: .vertical)
  }

  // A stack that neither holds on to its size nor resists being clipped at the
  // priority a window holds its own, so it never grows the sheet or the pane.
  private static func makeCronStack(
    _ views: [NSView],
    orientation: NSUserInterfaceLayoutOrientation,
    alignment: NSLayoutConstraint.Attribute,
    spacing: CGFloat
  ) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = orientation
    stack.alignment = alignment
    stack.spacing = spacing
    stack.translatesAutoresizingMaskIntoConstraints = false
    for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
      stack.setContentCompressionResistancePriority(.defaultLow, for: axis)
      stack.setClippingResistancePriority(cronStackClippingResistance, for: axis)
    }
    return stack
  }

  private func makeWebPageContentView(url: URL, frame: NSRect) -> NSView {
    let containerView = TextBackgroundView(frame: frame)

    let configuration = WKWebViewConfiguration()
    // Link previews use an ephemeral data store so cookies and site storage do not persist across previews.
    configuration.websiteDataStore = .nonPersistent()
    // A preview is not a browser: it never starts playing media or opening external windows on its own.
    configuration.mediaTypesRequiringUserActionForPlayback = .all
    configuration.preferences.javaScriptCanOpenWindowsAutomatically = false

    let webView = WKWebView(frame: containerView.bounds, configuration: configuration)
    webView.autoresizingMask = [.width, .height]
    webView.allowsBackForwardNavigationGestures = false
    webView.navigationDelegate = self
    webView.uiDelegate = self
    containerView.addSubview(webView)
    self.webView = webView

    // A page takes a moment to arrive, and an empty preview reads as broken.
    let loadingIndicator = NSProgressIndicator()
    loadingIndicator.style = .spinning
    loadingIndicator.isIndeterminate = true
    loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
    containerView.addSubview(loadingIndicator)
    loadingIndicator.startAnimation(nil)
    webLoadingIndicator = loadingIndicator

    let messageField = NSTextField(labelWithString: "")
    messageField.font = .systemFont(ofSize: 13)
    messageField.textColor = .secondaryLabelColor
    messageField.alignment = .center
    messageField.lineBreakMode = .byWordWrapping
    messageField.maximumNumberOfLines = 3
    messageField.isHidden = true
    messageField.translatesAutoresizingMaskIntoConstraints = false
    containerView.addSubview(messageField)
    webMessageField = messageField

    NSLayoutConstraint.activate([
      loadingIndicator.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
      loadingIndicator.centerYAnchor.constraint(equalTo: containerView.centerYAnchor),
      messageField.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
      messageField.centerYAnchor.constraint(equalTo: containerView.centerYAnchor),
      messageField.widthAnchor.constraint(
        lessThanOrEqualTo: containerView.widthAnchor,
        multiplier: 0.8
      )
    ])

    webView.load(URLRequest(url: url))
    return containerView
  }

  // Beside the list, the card is as wide as the pane up to a point, so a wide
  // pane does not blow its picture up to fill the whole height, and it scrolls
  // when the pane is too short for it. Under the list it fills the pane.
  private func makeLinkCardContentView(linkPreview: LinkPreview, frame: NSRect) -> NSView {
    let layout = linkCardLayout
    let cardView = LinkPreviewCardView(preview: linkPreview, layout: layout)
    cardView.translatesAutoresizingMaskIntoConstraints = false
    let margin = Self.linkCardMargin

    guard layout == .vertical else {
      let containerView = TextBackgroundView(frame: frame)
      containerView.addSubview(cardView)
      // The preview ends right at the details bar, without the inset it has at
      // the other edges, so the card makes up for it to keep the same gap below.
      let endsAtDetailsBar = presentation == .pane && !detailsView.isHidden
      let bottomMargin = margin + (endsAtDetailsBar ? Self.contentInset : 0)
      NSLayoutConstraint.activate([
        cardView.topAnchor.constraint(equalTo: containerView.topAnchor, constant: margin),
        cardView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -bottomMargin),
        cardView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: margin),
        cardView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -margin)
      ])
      return containerView
    }

    let documentView = ItemPreviewFlippedView()
    documentView.translatesAutoresizingMaskIntoConstraints = false
    documentView.addSubview(cardView)

    let scrollView = OverlayScrollView(frame: frame)
    scrollView.hasVerticalScroller = true
    scrollView.drawsBackground = true
    scrollView.backgroundColor = .textBackgroundColor
    scrollView.borderType = .noBorder
    scrollView.documentView = documentView

    let fillsWidth = cardView.widthAnchor.constraint(equalTo: documentView.widthAnchor, constant: -margin * 2)
    fillsWidth.priority = .defaultHigh
    NSLayoutConstraint.activate([
      cardView.topAnchor.constraint(equalTo: documentView.topAnchor, constant: margin),
      cardView.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -margin),
      cardView.centerXAnchor.constraint(equalTo: documentView.centerXAnchor),
      cardView.widthAnchor.constraint(lessThanOrEqualToConstant: Self.linkCardMaximumWidth),
      fillsWidth,
      documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
      documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
      documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor)
    ])

    return scrollView
  }

  // Called when a load ends, successfully or not. A failed load leaves the web
  // view blank, so the reason is spelled out instead.
  private func finishWebPageLoading(errorMessage: String?) {
    webLoadingIndicator?.stopAnimation(nil)
    webLoadingIndicator?.isHidden = true

    guard let errorMessage else {
      webMessageField?.isHidden = true
      return
    }

    webMessageField?.stringValue = errorMessage
    webMessageField?.isHidden = false
    webView?.isHidden = true
  }

  // The web view keeps loading after it leaves the view hierarchy, so it is
  // stopped when the preview moves on to another item or to the editor.
  private func tearDownWebPageContentView() {
    guard let webView else {
      return
    }

    webView.stopLoading()
    webView.navigationDelegate = nil
    webView.uiDelegate = nil
    self.webView = nil
    webLoadingIndicator = nil
    webMessageField = nil
  }

  private struct TokenOffsetMapping: Sendable {
    let origStart: Int
    let origEnd: Int
    let dispStart: Int
    let dispEnd: Int
    let deltaAfter: Int
  }

  private static func tokenOffsetMappings(in attributedText: NSAttributedString) -> [TokenOffsetMapping] {
    var mappings: [TokenOffsetMapping] = []
    var cumulativeDelta = 0
    attributedText.enumerateAttribute(
      .hiddenUnicodeOriginal,
      in: NSRange(location: 0, length: attributedText.length),
      options: []
    ) { value, range, _ in
      guard let original = value as? HiddenUnicodeOriginal else {
        return
      }
      let origLength = original.scalars.utf16.count
      let dispStart = range.location
      let dispEnd = NSMaxRange(range)
      let origStart = dispStart - cumulativeDelta
      let origEnd = origStart + origLength
      let deltaAfter = cumulativeDelta + (range.length - origLength)
      mappings.append(TokenOffsetMapping(
        origStart: origStart,
        origEnd: origEnd,
        dispStart: dispStart,
        dispEnd: dispEnd,
        deltaAfter: deltaAfter
      ))
      cumulativeDelta = deltaAfter
    }
    return mappings
  }

  private nonisolated static func mappedSyntaxTokens(
    _ tokens: [SyntaxHighlighter.Token],
    mappings: [TokenOffsetMapping]
  ) -> [SyntaxHighlighter.Token] {
    guard !mappings.isEmpty else {
      return tokens
    }

    return tokens.map { token in
      SyntaxHighlighter.Token(
        range: displayRange(ofOriginal: token.range, mappings: mappings),
        kind: token.kind
      )
    }
  }

  /// Where an offset of the original text lands in the text with its hidden
  /// characters shown as tokens. A start inside a token's characters moves to the
  /// token's start, and an end inside them to the token's end.
  private nonisolated static func displayOffset(
    ofOriginal pos: Int,
    isEnd: Bool,
    mappings: [TokenOffsetMapping]
  ) -> Int {
    var lo = 0
    var hi = mappings.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if mappings[mid].origEnd <= pos {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    if lo < mappings.count {
      if !isEnd, mappings[lo].origStart <= pos {
        return mappings[lo].dispStart
      }
      if isEnd, mappings[lo].origStart < pos {
        return mappings[lo].dispEnd
      }
    }
    let delta = lo > 0 ? mappings[lo - 1].deltaAfter : 0
    return pos + delta
  }

  private nonisolated static func displayRange(
    ofOriginal range: NSRange,
    mappings: [TokenOffsetMapping]
  ) -> NSRange {
    let start = displayOffset(ofOriginal: range.location, isEnd: false, mappings: mappings)
    guard range.length > 0 else {
      return NSRange(location: start, length: 0)
    }
    let end = displayOffset(ofOriginal: NSMaxRange(range), isEnd: true, mappings: mappings)
    return NSRange(location: start, length: max(0, end - start))
  }

  private func makeTextContentView(attributedText: NSAttributedString, frame: NSRect) -> NSView {
    let scrollView = makeTextScrollView(frame: frame)
    if let textStorage = (scrollView.documentView as? NSTextView)?.textStorage {
      setPreviewText(attributedText, in: textStorage)
    }
    return scrollView
  }

  private func setPreviewText(_ attributedText: NSAttributedString, in textStorage: NSTextStorage) {
    let text = presentation == .pane
      ? Self.scalingFonts(of: attributedText, by: Self.paneTextScale)
      : attributedText
    textStorage.setAttributedString(text)
    let originalText = HiddenUnicodeAttributes.originalString(of: text)
    let mappings = Self.tokenOffsetMappings(in: text)
    highlightSyntax(of: originalText, mappings: mappings, in: textStorage)
  }

  // Shows the hidden characters of a long text once its background check is
  // done. The colors are applied again, because the marked-up text shifts the
  // offsets the highlighter used.
  private func tokenizeHiddenUnicodeInBackground(
    of attributedText: NSAttributedString,
    cacheID: String,
    cachesResult: Bool,
    context: HiddenUnicodeContext,
    in textView: NSTextView
  ) {
    hiddenUnicodeTokenizingTask?.cancel()
    let text = attributedText.string
    let itemID = resolvedItem.id
    let invalidationCount = HiddenUnicodeCache.invalidationCount(itemID: itemID)
    hiddenUnicodeTokenizingTask = Task { [weak self, weak textView] in
      let scanned = await HiddenUnicodeBackgroundScanner.shared.scan(text, context: context)
      guard !Task.isCancelled, let self else {
        return
      }
      self.hiddenUnicodeTokenizingTask = nil
      guard let scanned, let textView, let textStorage = textView.textStorage else {
        return
      }
      // After an edit saved other text (`invalidate(itemID:)`), the result neither
      // replaces nor evicts what is cached for the item now.
      let report = HiddenUnicodeCache.invalidationCount(itemID: itemID) != invalidationCount
        ? HiddenUnicodeCache.uncachedReport(scanned)
        : HiddenUnicodeCache.report(
          forText: text,
          cacheID: cacheID,
          context: context,
          cachesResult: cachesResult,
          precomputed: scanned
        )
      let tokenizedText = HiddenUnicodeAttributes.tokenized(attributedText, report: report)
      guard tokenizedText !== attributedText else {
        return
      }
      self.replacePreviewTextKeepingPosition(with: tokenizedText, in: textView, textStorage: textStorage)
    }
  }

  // Swaps the shown text for its marked-up version while the user may already be
  // reading or selecting it: the selection is moved over the inserted tokens, and
  // the text at the top of the view stays where it was on screen.
  private func replacePreviewTextKeepingPosition(
    with tokenizedText: NSAttributedString,
    in textView: NSTextView,
    textStorage: NSTextStorage
  ) {
    let mappings = Self.tokenOffsetMappings(in: tokenizedText)
    let selectedRanges = textView.selectedRanges.map(\.rangeValue)
    let clipView = textView.enclosingScrollView?.contentView
    let visibleTop = NSPoint(
      x: textView.visibleRect.minX + textView.textContainerOrigin.x,
      y: textView.visibleRect.minY + textView.textContainerOrigin.y
    )
    let topIndex = clipView == nil || textStorage.length == 0
      ? nil
      : min(textView.characterIndexForInsertion(at: visibleTop), textStorage.length)
    let topYBefore = topIndex.flatMap { Self.lineMinY(ofCharacterAt: $0, in: textView) }

    setPreviewText(tokenizedText, in: textStorage)

    let length = textStorage.length
    textView.selectedRanges = selectedRanges.map { range in
      let mapped = Self.displayRange(ofOriginal: range, mappings: mappings)
      let location = min(mapped.location, length)
      return NSValue(range: NSRange(location: location, length: min(mapped.length, length - location)))
    }

    guard let clipView, let topIndex, let topYBefore else {
      return
    }
    let mappedTop = min(Self.displayOffset(ofOriginal: topIndex, isEnd: false, mappings: mappings), length)
    guard let topYAfter = Self.lineMinY(ofCharacterAt: mappedTop, in: textView) else {
      return
    }
    var origin = clipView.bounds.origin
    origin.y += topYAfter - topYBefore
    let constrained = clipView.constrainBoundsRect(NSRect(origin: origin, size: clipView.bounds.size))
    clipView.scroll(to: constrained.origin)
    textView.enclosingScrollView?.reflectScrolledClipView(clipView)
  }

  /// The top of the line holding the character at `index`, in the text view's
  /// coordinates, or nil when the view is not in a window.
  private static func lineMinY(ofCharacterAt index: Int, in textView: NSTextView) -> CGFloat? {
    guard let window = textView.window else {
      return nil
    }
    let screenRect = textView.firstRect(forCharacterRange: NSRange(location: index, length: 0), actualRange: nil)
    guard screenRect != .zero else {
      return nil
    }
    let viewRect = textView.convert(window.convertFromScreen(screenRect), from: nil)
    return viewRect.minY
  }

  // Only plain text is colored: rich text has colors of its own, and hidden
  // content shows nothing to color. A typical snippet is colored before it is
  // first drawn; longer text shows plain until the background pass is done.
  private func highlightSyntax(
    of originalText: String,
    mappings: [TokenOffsetMapping],
    in textStorage: NSTextStorage
  ) {
    syntaxHighlightingGeneration += 1
    let originalUTF16Count = originalText.utf16.count
    guard highlightsSyntax, item.kind == .text, !sensitiveContent.hidesContent,
          originalUTF16Count <= SyntaxHighlighter.characterLimit else {
      return
    }

    guard originalUTF16Count > SyntaxHighlighter.synchronousCharacterLimit else {
      let mapped = Self.mappedSyntaxTokens(SyntaxHighlighter.tokens(in: originalText), mappings: mappings)
      SyntaxHighlighter.apply(mapped, to: textStorage)
      HiddenUnicodeAttributes.restoreForegroundColors(in: textStorage)
      return
    }

    let generation = syntaxHighlightingGeneration
    Task { [weak self, weak textStorage] in
      let tokens = await Task.detached(priority: .userInitiated) {
        Self.mappedSyntaxTokens(SyntaxHighlighter.tokens(in: originalText), mappings: mappings)
      }.value
      guard let self, let textStorage, generation == self.syntaxHighlightingGeneration else {
        return
      }
      SyntaxHighlighter.apply(tokens, to: textStorage)
      HiddenUnicodeAttributes.restoreForegroundColors(in: textStorage)
    }
  }

  // Shared by the read-only text preview and the in-place editor, so both
  // look the same apart from being editable.
  private func makeTextScrollView(frame: NSRect) -> NSScrollView {
    // The text view AppKit sets up for scrolling is moved into a scroll view
    // that keeps its scroller hidden while the text is still.
    let textHost = ItemPreviewTextView.scrollableTextView()
    let hostedTextView = textHost.documentView
    textHost.documentView = nil

    // The frame is set after the text view is in, the way AppKit sizes its own
    // scroll view, so the text view grows with it to the full width.
    let scrollView = OverlayScrollView(frame: textHost.frame)
    scrollView.documentView = hostedTextView
    scrollView.frame = frame
    scrollView.hasVerticalScroller = true
    scrollView.drawsBackground = true
    scrollView.borderType = .noBorder

    if let textView = scrollView.documentView as? NSTextView {
      textView.isEditable = false
      textView.isSelectable = !isReadOnly
      textView.drawsBackground = true
      textView.backgroundColor = .textBackgroundColor
      textView.textContainerInset = presentation == .sheet
        ? Self.textContainerInset
        : Self.paneTextContainerInset
    }

    return scrollView
  }
}

extension ItemPreviewDialogController: WKNavigationDelegate, WKUIDelegate {
  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = navigationAction.request.url,
          Self.isAllowedWebPageNavigationURL(url) else {
      decisionHandler(.cancel)
      return
    }

    decisionHandler(.allow)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    finishWebPageLoading(errorMessage: nil)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    handleWebPageFailure(error)
  }

  func webView(
    _ webView: WKWebView,
    didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    handleWebPageFailure(error)
  }

  // A page that asks for a new window, such as a target="_blank" link, is handed
  // to the default browser when its address is an HTTP(S) page rather than opened inside the preview.
  func webView(
    _ webView: WKWebView,
    createWebViewWith configuration: WKWebViewConfiguration,
    for navigationAction: WKNavigationAction,
    windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    guard let url = navigationAction.request.url, Self.isWebPageURL(url) else {
      return nil
    }

    openExternalURL(url)
    return nil
  }

  // Replacing one load with another cancels the first one, which is not a
  // failure worth showing.
  private func handleWebPageFailure(_ error: Error) {
    let error = error as NSError
    guard error.domain != NSURLErrorDomain || error.code != NSURLErrorCancelled else {
      return
    }

    finishWebPageLoading(errorMessage: error.localizedDescription)
  }
}

extension ItemPreviewDialogController: NSWindowDelegate {
  // Only a drag on the edge of the sheet ends a live resize, so this is the
  // point where the size stops following the previewed item.
  func windowDidEndLiveResize(_ notification: Notification) {
    hasUserResizedWindow = true
    windowContentSize = view.window?.contentRect(forFrameRect: view.window?.frame ?? .zero).size
      ?? windowContentSize
  }
}

extension ItemPreviewDialogController: NSTextViewDelegate {
  func textDidChange(_ notification: Notification) {
    editingTextChanged()
  }
}

extension ItemPreviewDialogController: ItemPreviewToolbarDelegate {
  func itemPreviewToolbarDidRequestClose(_ toolbar: ItemPreviewToolbar) {
    // Closing during an edit asks about the changes, exactly like Escape.
    handleEscape()
  }

  func itemPreviewToolbarDidRequestToggleFavorite(_ toolbar: ItemPreviewToolbar) {
    onToggleFavorite?(item)
    // Toolbar clicks move the focus away from the content, which would stop the
    // arrow keys from moving the history selection while the preview stays open.
    view.window?.makeFirstResponder(view)
  }

  func itemPreviewToolbarDidRequestToggleSensitiveContentVisibility(_ toolbar: ItemPreviewToolbar) {
    onToggleSensitiveContentVisibility?(item)
    view.window?.makeFirstResponder(view)
  }

  func itemPreviewToolbarDidRequestEdit(_ toolbar: ItemPreviewToolbar) {
    beginEditing()
  }

  // The dialog keeps its size, so switching back and forth does not make it jump.
  func itemPreviewToolbar(_ toolbar: ItemPreviewToolbar, didSelectSVGMarkup showsMarkup: Bool) {
    guard showsSVGMarkup != showsMarkup else {
      return
    }

    showsSVGMarkup = showsMarkup
    installContentView(for: makeContent(for: resolvedItem))
    view.window?.makeFirstResponder(view)
  }

  func itemPreviewToolbarDidRequestSave(_ toolbar: ItemPreviewToolbar) {
    saveEditing()
  }

  func itemPreviewToolbarDidRequestRestore(_ toolbar: ItemPreviewToolbar) {
    restoreEditingText()
  }

  func itemPreviewToolbarDidRequestCopyTextFromImage(_ toolbar: ItemPreviewToolbar) {
    onCopyTextFromImage?(item)
    view.window?.makeFirstResponder(view)
  }

  func itemPreviewToolbarDidRequestCopyTextFromQRCode(_ toolbar: ItemPreviewToolbar) {
    onCopyTextFromQRCode?(item)
    view.window?.makeFirstResponder(view)
  }

  func itemPreviewToolbarDidRequestSaveAsFile(_ toolbar: ItemPreviewToolbar) {
    onSaveAsFile?(item)
  }

  func itemPreviewToolbarDidRequestOpenInApplication(_ toolbar: ItemPreviewToolbar) {
    onOpenInApplication?(item)
  }

  func itemPreviewToolbarDidRequestShowInFinder(_ toolbar: ItemPreviewToolbar) {
    onShowInFinder?(item)
  }

  func itemPreviewToolbarMoreActionsMenu(_ toolbar: ItemPreviewToolbar) -> NSMenu? {
    moreActionsMenuProvider?(item)
  }

  func itemPreviewToolbarTagsMenu(_ toolbar: ItemPreviewToolbar) -> NSMenu? {
    tagsMenuProvider?(item)
  }
}

// Covers only the room above the floating details panel through `previewArea`, so
// content can sit between the toolbar and the panel rather than in the middle of the
// whole preview.
private class AboveDetailsPreviewContentView: NSView {
  let previewArea = NSLayoutGuide()
  private weak var detailsView: NSView?
  private var previewAreaBottomConstraint: NSLayoutConstraint?

  init(frame: NSRect, detailsView: NSView) {
    self.detailsView = detailsView
    super.init(frame: frame)

    addLayoutGuide(previewArea)
    NSLayoutConstraint.activate([
      previewArea.topAnchor.constraint(equalTo: topAnchor),
      previewArea.leadingAnchor.constraint(equalTo: leadingAnchor),
      previewArea.trailingAnchor.constraint(equalTo: trailingAnchor)
    ])
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  // The details panel is a sibling in the dialog, so the preview area can only reach its
  // top edge once this view is in the dialog too.
  override func viewDidMoveToSuperview() {
    super.viewDidMoveToSuperview()
    previewAreaBottomConstraint?.isActive = false
    previewAreaBottomConstraint = nil

    guard superview != nil, let detailsView else {
      return
    }

    let constraint = detailsView.isHidden
      ? previewArea.bottomAnchor.constraint(equalTo: bottomAnchor)
      : previewArea.bottomAnchor.constraint(equalTo: detailsView.topAnchor)
    constraint.isActive = true
    previewAreaBottomConstraint = constraint
  }
}

// Fills the whole preview with a color that may differ by appearance, which a layer
// background would keep at the color of the appearance it was set in.
private final class ItemPreviewCanvasView: AboveDetailsPreviewContentView {
  private let canvasColor: NSColor

  init(frame: NSRect, detailsView: NSView, backgroundColor: NSColor) {
    canvasColor = backgroundColor
    super.init(frame: frame, detailsView: detailsView)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func draw(_ dirtyRect: NSRect) {
    canvasColor.setFill()
    dirtyRect.fill()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

// A plain view on the text background, kept in step with the appearance, which a
// layer background set once would keep at the color of the appearance it was set in.
private final class TextBackgroundView: NSView {
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  override func updateLayer() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
    }
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

// A colour sample drawn as a circle of whatever size it is given, with a
// hairline that keeps a pale colour visible against the background.
private final class ColorSwatchView: NSView {
  private let color: NSColor

  init(color: NSColor) {
    self.color = color
    super.init(frame: .zero)
    wantsLayer = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  override func updateLayer() {
    layer?.backgroundColor = color.cgColor
    layer?.borderWidth = 1
    var borderColor = NSColor.separatorColor.cgColor
    effectiveAppearance.performAsCurrentDrawingAppearance {
      borderColor = NSColor.separatorColor.cgColor
    }
    layer?.borderColor = borderColor
  }

  override func layout() {
    super.layout()
    layer?.cornerRadius = min(bounds.width, bounds.height) / 2
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

// A wrapping label that measures its height for the width the layout gives it,
// which the label does not do by itself while it is held by constraints.
private final class ItemPreviewWrappingLabel: NSTextField {
  override func layout() {
    super.layout()
    // A label's frame is wider than the room it has for its text.
    let textWidth = alignmentRect(forFrame: frame).width
    guard textWidth > 0, abs(preferredMaxLayoutWidth - textWidth) > 0.5 else {
      return
    }

    preferredMaxLayoutWidth = textWidth
    invalidateIntrinsicContentSize()
  }
}

private final class ItemPreviewFlippedView: NSView {
  override var isFlipped: Bool {
    true
  }
}

private final class ItemPreviewKeyHandlingView: NSView {
  var onCancel: (() -> Void)?
  var onEscape: (() -> Void)?
  var onKeyDown: ((NSEvent) -> Bool)?
  var onSaveKeyEquivalent: (() -> Bool)?
  var acceptsFocus = true

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var acceptsFirstResponder: Bool {
    acceptsFocus
  }

  override var wantsUpdateLayer: Bool {
    true
  }

  // The background is a layer fill rather than a draw(_:) fill, because fills
  // drawn into the dirty rect are composited over the sibling views on macOS 26.
  override func updateLayer() {
    layer?.backgroundColor = HistoryAppearance.backgroundCGColor(for: self)
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  // ⌘S saves the in-place edit, wherever the focus is inside the sheet.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
    if modifiers == [.command], event.charactersIgnoringModifiers?.lowercased() == "s",
       onSaveKeyEquivalent?() == true {
      return true
    }
    // A shortcut that carries a modifier is offered to the window as a key
    // equivalent and never reaches keyDown(with:), so it is handed to the same
    // handler from here. That is what lets the shortcuts of the history window,
    // such as copying the item, work while the sheet is open.
    if !modifiers.isEmpty, !selectedTextOwnsCopy(event), onKeyDown?(event) == true {
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  // Text selected inside the preview keeps ⌘C for itself, so copying a part of
  // the text still works; the whole item is copied when nothing is selected.
  private func selectedTextOwnsCopy(_ event: NSEvent) -> Bool {
    let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
    guard modifiers == [.command],
          event.charactersIgnoringModifiers?.lowercased() == "c",
          let textView = window?.firstResponder as? NSTextView else {
      return false
    }

    return textView.selectedRange().length > 0
  }

  override func keyDown(with event: NSEvent) {
    let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
    if event.keyCode == 53 {
      onEscape?()
      return
    }
    if event.keyCode == 49, modifiers.isEmpty {
      onCancel?()
      return
    }

    if onKeyDown?(event) == true {
      return
    }

    super.keyDown(with: event)
  }
}
