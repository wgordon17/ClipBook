import AppKit

@MainActor
protocol HistoryDelegate: AnyObject {
  func listPane(_ pane: History, didSelectItems items: [ClipboardItem], focusedItem: ClipboardItem?)
  func listPane(_ pane: History, didClickItem item: ClipboardItem)
  func listPane(_ pane: History, didDoubleClickItem item: ClipboardItem)
  func listPane(_ pane: History, didReceiveSearchKeyDown event: NSEvent)
  func listPane(_ pane: History, actionsMenuFor selectedItems: [ClipboardItem], focusedItem: ClipboardItem?) -> NSMenu
  func listPane(_ pane: History, shouldLoadLinkPreviewFor item: ClipboardItem)
  func listPane(_ pane: History, didChangeMultipleSelectionWith change: HistoryMultipleSelectionChange)
  /// The user dropped rows they can arrange, listed in their current order:
  /// pinned favorites, or any items while the list follows a tag's own order.
  /// They go right before the item `targetItemID` names, or at the end when
  /// it is nil.
  func listPane(_ pane: History, moveItems itemIDs: [UUID], before targetItemID: UUID?)
  /// The user clicked the eye of an item whose content is hidden or shown for now.
  func listPane(_ pane: History, didRequestTogglingSensitiveContentVisibilityOf item: ClipboardItem)
  func listPaneDidRequestUnlockHistory(_ pane: History)
}

extension HistoryDelegate {
  func listPaneDidRequestUnlockHistory(_ pane: History) {}
}

enum HistoryMultipleSelectionChange {
  case added
  case removed
}

enum HistoryKeyboardMultipleSelectionCommand {
  case addCurrent
  case removeCurrent
}

@MainActor
final class History: NSView {
  weak var delegate: HistoryDelegate?
  var filePreviewCache: FilePreviewCache?
  /// Reads the stored content of an item for the requested scope when dragging
  /// a row out of the history.
  var loadContent: ((ClipboardItem, ClipboardContentScope) throws -> ClipboardItem)?

  var items: [ClipboardItem] = []
  var availableTags: [Tag] = [] {
    didSet {
      availableTagsByID = Dictionary(uniqueKeysWithValues: availableTags.map { ($0.id, $0) })
    }
  }
  private(set) var availableTagsByID: [Int: Tag] = [:]
  var searchQuery = ""
  private(set) var tableRows = HistoryTableRows()
  private var tableRowIdentities: [HistoryTableRowIdentity] = []
  private var groupsPinnedFavorites = false
  /// Whether the list follows the order the user gives the items, so every
  /// row can be dragged to another place.
  private var arrangesEveryItem = false
  var showCommandNumberShortcut = true
  var showPreviewForLinks = true
  var detectsSensitiveContent = true
  // The items whose hidden content the user asked to see. It is never stored, and is
  // forgotten when the history window goes away.
  private var sensitiveContentRevealedItemIDs: Set<UUID> = []
  var showsDividers = false
  /// Shows every item on one short line, so more of them fit in the window.
  private(set) var showsCompactRows = false
  var preferDraggingAsPlainText = true
  /// A read-only history (after the trial) can't be dragged out of, which
  /// would copy its items. Favorites can still be rearranged.
  var isReadOnly = false
  var isSyncingSelection = false
  private var selectionAnchorRow: Int?
  var selectionLeadRow: Int?
  private var selectionOrderIDs: [UUID] = [] {
    didSet {
      guard selectionOrderIDs != oldValue else {
        return
      }
      var indexByID = [UUID: Int](minimumCapacity: selectionOrderIDs.count)
      for (index, id) in selectionOrderIDs.enumerated() where indexByID[id] == nil {
        indexByID[id] = index
      }
      selectionOrderIndexByID = indexByID
    }
  }
  private var selectionOrderIndexByID: [UUID: Int] = [:]
  var isKeyboardMultipleSelectionMode = false {
    didSet {
      tableView.isKeyboardMultipleSelectionMode = isKeyboardMultipleSelectionMode
      tileGrid.isKeyboardMultipleSelectionMode = isKeyboardMultipleSelectionMode
    }
  }
  /// Selects the item under the pointer as the pointer moves over the list.
  var selectsItemOnHover = false {
    didSet {
      guard selectsItemOnHover != oldValue else {
        return
      }

      let onMouseMovedOverRow: ((Int) -> Void)? = selectsItemOnHover
        ? { [weak self] row in self?.selectItemOnHover(atRow: row) }
        : nil
      tableView.onMouseMovedOverRow = onMouseMovedOverRow
      tileGrid.onMouseMovedOverRow = onMouseMovedOverRow
      pauseHoverSelectionUntilPointerMoves()
    }
  }
  // Where the pointer was when the selection last changed in some other way:
  // the history opened, a key or a click moved it, or the list reloaded.
  // Hover selection waits until the pointer moves away from there, so a
  // pointer that happens to rest over the list, or a nudge of the mouse,
  // doesn't take the selection away from the item the user just got to.
  private var hoverSelectionPausedAtPointerLocation: NSPoint?
  private var isSelectingItemOnHover = false
  private static let hoverSelectionResumeDistance: CGFloat = 4
  let tableView = HistoryTableView()
  let tileGrid = HistoryTileGridView()
  /// Whether the items show as tiles rather than as rows of the list.
  private(set) var showsTiles = false
  /// The view that shows the rows now, the list or the tiles.
  var rowsView: HistoryRowsView {
    showsTiles ? tileGrid : tableView
  }
  let scrollView = OverlayScrollView()
  /// The local monitor of scroll wheel events, installed while the view is in a window.
  nonisolated(unsafe) private var scrollWheelMonitor: Any?
  // Every scroll scheduled for a later turn of the run loop carries the value
  // this had when it was scheduled, and runs only if it is still the same, so
  // a newer selection or scroll is never overwritten by an older one.
  private var scheduledScrollGeneration = 0
  /// Whether the scroll to the default selection may still need to run again
  /// once the window has settled. A scroll by the user, and any later scroll,
  /// ends it.
  private(set) var hasPendingDefaultScrollAfterLayout = false
  private static let scrollBottomPadding: CGFloat = 4
  private static let firstRowPaddingBelowNotice: CGFloat = 8
  /// Removing many rows in place updates the table's row spans across every
  /// removed range, which costs more than reloading the table from scratch.
  static let largeRemovalReloadThreshold: Int = 18_000
  /// Inserting rows in place lets rows that stay on screen keep their row views, as
  /// when clearing a search that found the newest items, while a reload makes every
  /// visible row anew. Past this many rows, inserting them costs more than that.
  private static let largeInsertionReloadThreshold: Int = 10_000

  /// The trial notice sits right on top of the list. A section header (such as
  /// Today) keeps the first row away from it; without one, as in a list sorted
  /// by size, the list gets the room itself.
  var showsNoticeAbove = false {
    didSet {
      guard showsNoticeAbove != oldValue else {
        return
      }

      updateScrollContentInsets()
    }
  }

  /// Extra room below the last row, for a fade laid over the bottom of the
  /// list: scrolled all the way down, the last row ends above it.
  var additionalBottomContentInset: CGFloat = 0 {
    didSet {
      guard additionalBottomContentInset != oldValue else {
        return
      }

      needsLayout = true
    }
  }

  // Before macOS 26 the history window's titlebar is transparent, so rows
  // scrolled under the toolbar would show through it. The list starts below
  // the toolbar there instead of scrolling beneath it.
  private static var scrollsUnderToolbar: Bool {
    if #available(macOS 26.0, *) {
      return true
    }

    return false
  }
  private let emptyListView = EmptyHistory(
    title: L10n.string("No clipboard items"),
    message: L10n.string("Copy text, images, files, links, emails, or colors to build your history."),
    symbolName: "clipboard"
  )
  private let emptySearchResultsView = EmptyHistory(
    title: L10n.string("No results"),
    symbolName: "magnifyingglass"
  )
  private let emptyTrashView = EmptyHistory(
    title: L10n.string("Trash is empty"),
    message: L10n.string("Deleted items stay here for a while, so you can put them back."),
    symbolName: "trash"
  )
  private lazy var lockedHistoryView = LockedHistoryView { [weak self] in
    guard let self else {
      return
    }
    self.delegate?.listPaneDidRequestUnlockHistory(self)
  }
  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    configure()
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    // A view released while still in its window never moves out of it.
    if let scrollWheelMonitor {
      NSEvent.removeMonitor(scrollWheelMonitor)
    }
  }

  func focusTableView() {
    window?.makeFirstResponder(rowsView)
  }

  /// Whether the keyboard focus is on the rows of the history, the list or the tiles.
  func isFocused(_ responder: NSResponder?) -> Bool {
    guard let view = responder as? NSView else {
      return false
    }

    return view.isDescendant(of: rowsView)
  }

  /// Scrolls the item's row to the middle of the list, so the items copied
  /// just before and after it are visible on both sides. It runs after the
  /// scroll that a selection change schedules, which would otherwise only
  /// bring the row to an edge of the list.
  func scrollItemToCenter(_ itemID: UUID) {
    let generation = supersedeScheduledScrolls()
    performAfterMainQueueHops(3, generation: generation) { history in
      guard let row = history.tableRowIndex(forItemID: itemID) else {
        return
      }

      history.scrollRowToCenter(row)
    }
  }

  /// Scrolls once the list has caught up with the selection and the window
  /// has been laid out.
  func scrollSelectionIntoView() {
    let generation = supersedeScheduledScrolls()
    performAfterMainQueueHops(2, generation: generation) { history in
      history.scrollToRevealSelectedRow(history.currentSelectionFocusRow())
    }
  }

  /// Scrolls the selected row to where the history starts out showing it, now
  /// and again once the window has been laid out.
  func scrollDefaultSelectionIntoView() {
    let row = currentSelectionFocusRow()
    guard row >= 0 else {
      return
    }

    applyAndScheduleDefaultSelectionScroll(row)
  }

  /// Scrolls the selected row to where the history starts out showing it again,
  /// if nothing scrolled the list since, for when the room around the list
  /// changes after the scroll.
  func reapplyDefaultSelectionScrollIfPending() {
    guard hasPendingDefaultScrollAfterLayout else {
      return
    }

    let row = currentSelectionFocusRow()
    guard row >= 0 else {
      return
    }

    applyDefaultSelectionScroll(toRow: row)
  }

  func clearPendingDefaultScrollAfterLayout() {
    hasPendingDefaultScrollAfterLayout = false
  }

  /// Cancels every scroll scheduled for a later turn and returns the
  /// generation that the next one to be scheduled carries.
  @discardableResult
  private func supersedeScheduledScrolls() -> Int {
    scheduledScrollGeneration &+= 1
    hasPendingDefaultScrollAfterLayout = false
    return scheduledScrollGeneration
  }

  /// Runs `action` once the main queue has turned `hops` times, unless a scroll
  /// has been scheduled since the generation was read.
  private func performAfterMainQueueHops(
    _ hops: Int,
    generation: Int,
    _ action: @escaping (History) -> Void
  ) {
    DispatchQueue.main.async { [weak self] in
      guard let self else {
        return
      }

      if hops > 1 {
        self.performAfterMainQueueHops(hops - 1, generation: generation, action)
      } else if self.scheduledScrollGeneration == generation {
        action(self)
      }
    }
  }

  /// Runs `action` with the row of the item that `row` holds now, once the
  /// main queue has turned `hops` times. Rows inserted above the item in the
  /// meantime do not move the scroll to another item, and an item that left
  /// the list is not scrolled to.
  private func performAfterMainQueueHops(
    _ hops: Int,
    generation: Int,
    forItemAt row: Int,
    _ action: @escaping (History, Int) -> Void
  ) {
    guard let itemID = tableRows.itemID(at: row) else {
      return
    }

    performAfterMainQueueHops(hops, generation: generation) { history in
      guard let row = history.tableRowIndex(forItemID: itemID) else {
        return
      }

      action(history, row)
    }
  }

  func reload(
    items: [ClipboardItem],
    availableTags: [Tag],
    selectedItemID: UUID?,
    selectedItemIDs: Set<UUID>,
    searchQuery: String,
    showCommandNumberShortcut: Bool,
    showPreviewForLinks: Bool,
    detectSensitiveContent: Bool,
    showDividers: Bool,
    preferPastingAsPlainText: Bool,
    groupPinnedFavorites: Bool,
    sectionDate: ((ClipboardItem) -> Date?)?,
    arrangesEveryItem: Bool = false,
    isShowingTrash: Bool = false,
    showsTiles: Bool = false,
    showsCompactRows: Bool = false,
    storeLockState: StoreLockState = .unlocked,
    resetsDefaultScroll: Bool = false,
    onSelectDefaultItem: @escaping () -> Void
  ) {
    let previousItems = self.items
    let selectedRowsBeforeReload = rowsView.selectedRowIndexes
    let previousRows = tableRows
    let previousIdentities = tableRowIdentities
    let previousSearchQuery = self.searchQuery
    let changesSearchTerms = HistorySearchTerms(query: searchQuery) != HistorySearchTerms(query: previousSearchQuery)
    let changesLayout = showsTiles != self.showsTiles
    let built = HistoryTableRowBuilder.buildWithIdentities(
      from: items,
      groupPinnedFavorites: groupPinnedFavorites,
      sectionDate: sectionDate
    )
    let newRows = built.rows
    let newIdentities = built.identities
    // Every row changes its height and content with the compact mode.
    let changesRowStyle = showsCompactRows != self.showsCompactRows
    let changesRowConfiguration = changesRowStyle
      || availableTags != self.availableTags
      || showCommandNumberShortcut != self.showCommandNumberShortcut
      || showPreviewForLinks != self.showPreviewForLinks
      || detectSensitiveContent != self.detectsSensitiveContent
      || showDividers != self.showsDividers
    let removedRowIndexes = changesLayout || changesRowConfiguration || previousIdentities.count - newIdentities.count > Self.largeRemovalReloadThreshold
      ? nil
      : self.removedRowIndexes(from: previousIdentities, to: newIdentities, allowEmpty: changesSearchTerms)
    let insertedRowIndexes = changesLayout || changesRowConfiguration || removedRowIndexes != nil || previousIdentities.isEmpty || newIdentities.count - previousIdentities.count > Self.largeInsertionReloadThreshold
      ? nil
      : self.removedRowIndexes(from: newIdentities, to: previousIdentities)

    self.items = items
    self.availableTags = availableTags
    self.searchQuery = searchQuery
    self.showCommandNumberShortcut = showCommandNumberShortcut
    self.showPreviewForLinks = showPreviewForLinks
    detectsSensitiveContent = detectSensitiveContent
    showsDividers = showDividers
    preferDraggingAsPlainText = preferPastingAsPlainText
    groupsPinnedFavorites = groupPinnedFavorites
    self.arrangesEveryItem = arrangesEveryItem
    if changesRowStyle {
      self.showsCompactRows = showsCompactRows
      tableView.showsCompactRows = showsCompactRows
      tableView.rowHeight = HistoryRow.height(isCompact: showsCompactRows)
    }
    tableRows = newRows
    tableRowIdentities = newIdentities
    if changesLayout {
      setShowsTiles(showsTiles)
    }
    applyTableReload(removedRowIndexes: removedRowIndexes, insertedRowIndexes: insertedRowIndexes)
    // Typing in the search field mostly takes rows out of the list or puts them back.
    // The rows that stay keep their views, so stale items reload and the rest highlight
    // the new query's matches in place.
    if !showsTiles, removedRowIndexes != nil || insertedRowIndexes != nil {
      var staleRows = IndexSet()
      tableView.enumerateAvailableRowViews { _, row in
        guard let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? HistoryItemRowView else {
          return
        }
        if case .item(let item, _) = tableRows[safe: row],
           cell.configuredItem != item || cell.configuredItem?.searchRevision != item.searchRevision {
          staleRows.insert(row)
        } else if changesSearchTerms {
          cell.updateSearchQuery(searchQuery)
        }
      }
      if !staleRows.isEmpty {
        tableView.reloadData(forRowIndexes: staleRows, columnIndexes: IndexSet(integer: 0))
      }
    }
    updateScrollContentInsets()
    // Keep the scroll view visible even when the list is empty. Hiding it makes
    // the window's automatic titlebar separator lose the scroll view it tracks,
    // and a permanent separator line appears above the empty view.
    let isSearchActive = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    if storeLockState != .unlocked {
      lockedHistoryView.update(for: storeLockState)
      lockedHistoryView.isHidden = false
      emptyListView.isHidden = true
      emptyTrashView.isHidden = true
      emptySearchResultsView.isHidden = true
    } else {
      lockedHistoryView.isHidden = true
      emptyListView.isHidden = !items.isEmpty || isSearchActive || isShowingTrash
      emptyTrashView.isHidden = !items.isEmpty || isSearchActive || !isShowingTrash
      emptySearchResultsView.isHidden = !items.isEmpty || !isSearchActive
    }
    // Taking rows in and out shifts the selected rows along with the rows. A
    // reload of every row clears them, and the tiles always do, so the rows the
    // selection had before say whether the selected items moved. The rows of
    // the list and of the tiles have nothing in common.
    let reloadsEveryRow = showsTiles || (removedRowIndexes == nil && insertedRowIndexes == nil)
    let rowsSelectedBefore: IndexSet?
    if changesLayout {
      rowsSelectedBefore = []
    } else if reloadsEveryRow {
      rowsSelectedBefore = selectedRowsBeforeReload
    } else {
      rowsSelectedBefore = nil
    }
    syncSelection(
      selectedItemID: selectedItemID,
      selectedItemIDs: selectedItemIDs,
      previousSelectedRows: rowsSelectedBefore,
      resetsDefaultScroll: resetsDefaultScroll,
      onSelectDefaultItem: onSelectDefaultItem
    )
    // The rows above the selection change their height, which moves it. A
    // scroll to the default selection places it by itself.
    if changesRowStyle, !resetsDefaultScroll {
      scrollSelectionIntoView()
    }
    if previousRows.count > 2_000 || previousItems.count > 2_000 {
      let dropped = (previousItems, previousRows, previousIdentities)
      DispatchQueue.global(qos: .utility).async {
        _ = dropped
      }
    }
  }

  func revealsSensitiveContent(of item: ClipboardItem) -> Bool {
    sensitiveContentRevealedItemIDs.contains(item.id)
  }

  func setRevealsSensitiveContent(_ reveals: Bool, of item: ClipboardItem) {
    guard reveals != revealsSensitiveContent(of: item) else {
      return
    }

    if reveals {
      sensitiveContentRevealedItemIDs.insert(item.id)
    } else {
      sensitiveContentRevealedItemIDs.remove(item.id)
    }
    if showsTiles {
      tileGrid.reloadVisibleRows()
    } else if let row = tableRowIndex(forItemID: item.id) {
      reloadRows(IndexSet(integer: row))
    }
  }

  @discardableResult
  func hideRevealedSensitiveContent() -> Set<UUID> {
    guard !sensitiveContentRevealedItemIDs.isEmpty else {
      return []
    }

    let hiddenIDs = sensitiveContentRevealedItemIDs
    let rows = tableRowIndexes(forItemIDs: hiddenIDs)
    sensitiveContentRevealedItemIDs = []
    if showsTiles {
      tileGrid.reloadVisibleRows()
    } else {
      reloadRows(rows)
    }
    return hiddenIDs
  }

  /// Sets up again the row or tile of an item whose hidden-character report was
  /// cached after the row was set up, so its warning badge shows.
  func reloadRow(forItemID id: UUID) {
    guard let row = tableRowIndex(forItemID: id) else {
      return
    }
    reloadRows(IndexSet(integer: row))
  }

  private func reloadRows(_ rows: IndexSet) {
    if showsTiles {
      tileGrid.reloadRows(rows)
    } else {
      tableView.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integer: 0))
    }
  }

  func refreshVisibleFilePreviewRows() {
    guard !showsTiles else {
      tileGrid.reloadVisibleRows()
      return
    }

    let visibleRows = tableView.rows(in: tableView.visibleRect)
    guard visibleRows.location != NSNotFound else {
      return
    }

    let fileRows = IndexSet(
      (visibleRows.location..<(visibleRows.location + visibleRows.length)).filter { row in
        guard tableRows.indices.contains(row),
              case .item(let item, _) = tableRows[row] else {
          return false
        }

        return item.kind == .file
      }
    )
    guard !fileRows.isEmpty else {
      return
    }

    tableView.reloadData(forRowIndexes: fileRows, columnIndexes: IndexSet(integer: 0))
  }

  /// Shows the rows as tiles or as the list, and the view that comes in
  /// takes over the keyboard focus.
  ///
  /// The list leaves the window with its rows as they are, and gets the rows
  /// of the moment once it is back. Emptying it on the way out parked its
  /// row views in `NSTableView`'s row view purgatory, which only the list's
  /// next pass in the window empties, so every switch to the tiles left the
  /// row views shown at the time behind for good.
  private func setShowsTiles(_ showsTiles: Bool) {
    let hadFocus = isFocused(window?.firstResponder)
    self.showsTiles = showsTiles
    isKeyboardMultipleSelectionMode = false

    if !showsTiles {
      isSyncingSelection = true
      tileGrid.reload(rows: HistoryTableRows())
      isSyncingSelection = false
    }

    scrollView.documentView = rowsView
    if hadFocus {
      focusTableView()
    }
  }

  private func applyTableReload(removedRowIndexes: IndexSet?, insertedRowIndexes: IndexSet? = nil) {
    isSyncingSelection = true
    defer { isSyncingSelection = false }

    guard !showsTiles else {
      tileGrid.reload(rows: tableRows)
      return
    }

    let quickPasteLimit: Int
    let affectsFirstRow: Bool
    if let removedRowIndexes {
      guard !removedRowIndexes.isEmpty else {
        return
      }

      tableView.beginUpdates()
      tableView.removeRows(at: removedRowIndexes, withAnimation: [])
      tableView.endUpdates()
      quickPasteLimit = 9
      affectsFirstRow = removedRowIndexes.contains(0)
    } else if let insertedRowIndexes {
      tableView.beginUpdates()
      tableView.insertRows(at: insertedRowIndexes, withAnimation: [])
      tableView.endUpdates()
      quickPasteLimit = 9 + insertedRowIndexes.count
      affectsFirstRow = insertedRowIndexes.contains(0)
    } else {
      tableView.reloadData()
      return
    }

    if affectsFirstRow {
      var changedHeaderHeightRows = IndexSet(integersIn: 0..<min(2, tableRows.count))
      if let secondHeaderRow = tableRows.indices.dropFirst().first(where: tableRows.isSectionHeader(at:)) {
        changedHeaderHeightRows.insert(secondHeaderRow)
      }
      if let insertedRowIndexes,
         let shiftedFirstRow = tableRows.indices.first(where: { !insertedRowIndexes.contains($0) }) {
        changedHeaderHeightRows.insert(shiftedFirstRow)
      }
      tableView.enumerateAvailableRowViews { _, row in
        guard tableRows.indices.contains(row),
              case .sectionHeader(let title) = tableRows[row],
              let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? HistorySectionHeaderCellView else {
          return
        }
        cell.configure(title: title, isFirst: row == 0)
        changedHeaderHeightRows.insert(row)
      }
      if !changedHeaderHeightRows.isEmpty {
        tableView.noteHeightOfRows(withIndexesChanged: changedHeaderHeightRows)
      }
    }

    let changedAccessoryRows = rowsToReloadForQuickPasteIndexes(firstItemRows(limit: quickPasteLimit))
    if !changedAccessoryRows.isEmpty {
      tableView.reloadData(forRowIndexes: changedAccessoryRows, columnIndexes: IndexSet(integer: 0))
    }
  }

  /// Selects the rows of the selected items, and scrolls to them when the
  /// selection is new or its items moved to other rows. Selected items that
  /// stay in their rows scroll only when `resetsDefaultScroll` asks for the
  /// scroll the history starts out with, so the list holds still while it is
  /// browsed and an item changes in the background.
  ///
  /// `previousSelectedRows` are the rows the selection had before the rows were
  /// reloaded, for a reload that cleared them. Without them, the selected rows
  /// of the list are the ones to compare with.
  func syncSelection(
    selectedItemID: UUID?,
    selectedItemIDs: Set<UUID>,
    previousSelectedRows: IndexSet? = nil,
    resetsDefaultScroll: Bool = false,
    onSelectDefaultItem: () -> Void
  ) {
    guard !isSyncingSelection else {
      return
    }

    let selectedIDs = selectedItemIDs.isEmpty
      ? Set(selectedItemID.map { [$0] } ?? [])
      : selectedItemIDs
    let selectedRows = tableRowIndexes(forItemIDs: selectedIDs)

    if !selectedRows.isEmpty {
      let focusedRow = selectedItemID.flatMap(tableRowIndex(forItemID:)) ?? selectedRows.first
      // An item copied again takes the row of the selected one, so the rows can
      // stay the same while the selection moves to another item, and the items
      // can stay the same while a change of the favorites or of the sort moves
      // them to other rows.
      let listedIDs = Set(selectedRows.compactMap { tableRows.itemID(at: $0) })
      let selectionChanged = Set(selectionOrderIDs) != listedIDs
        || (previousSelectedRows ?? rowsView.selectedRowIndexes) != selectedRows
      // A reload that cleared the rows of a selection that stayed put gets them
      // back without a scroll.
      if !selectionChanged, rowsView.selectedRowIndexes != selectedRows {
        isSyncingSelection = true
        rowsView.selectRowIndexes(selectedRows, byExtendingSelection: false)
        isSyncingSelection = false
      }
      if selectionChanged {
        // The model sets a selection of its own once the selected items are
        // gone, deleted or put back for instance, which ends the multiple
        // selection they were picked with. Rows that only moved, under an item
        // copied meanwhile, keep it.
        if Set(selectionOrderIDs) != selectedIDs {
          isKeyboardMultipleSelectionMode = false
        }
        isSyncingSelection = true
        defer { isSyncingSelection = false }
        rowsView.selectRowIndexes(selectedRows, byExtendingSelection: false)
        selectionAnchorRow = focusedRow
        selectionLeadRow = focusedRow
        selectionOrderIDs = selectionOrderIDs(for: selectedRows, focusedRow: focusedRow)
        if let focusedRow {
          if resetsDefaultScroll {
            applyAndScheduleDefaultSelectionScroll(focusedRow)
          } else {
            scheduleScrollToRevealSelectedRow(focusedRow)
          }
        }
      } else if resetsDefaultScroll, let focusedRow {
        selectionAnchorRow = focusedRow
        selectionLeadRow = focusedRow
        applyAndScheduleDefaultSelectionScroll(focusedRow)
      } else if focusedRow != selectionLeadRow {
        selectionAnchorRow = focusedRow
        selectionLeadRow = focusedRow
      }
    } else if !items.isEmpty {
      onSelectDefaultItem()
    } else {
      hasPendingDefaultScrollAfterLayout = false
      isKeyboardMultipleSelectionMode = false
      isSyncingSelection = true
      defer { isSyncingSelection = false }
      selectionAnchorRow = nil
      selectionLeadRow = nil
      selectionOrderIDs = []
      rowsView.deselectAll(nil)
    }

    updateVisibleRowDividers()
    updateVisibleRowSelectionOrderBadges()
  }

  /// Returns `false` when the selection stayed put because the list ran out of
  /// rows in that direction, which is what lets the caller move the focus
  /// somewhere else instead.
  @discardableResult
  func moveSelection(_ direction: HistorySelectionDirection) -> Bool {
    moveSelection(by: selectionStep(for: direction))
  }

  /// Moves the selection a step: up and down go to the previous and the next
  /// item of the list, or to the tile above and below; the previous and the
  /// next item are the tile on the left and on the right.
  @discardableResult
  func moveSelection(by step: HistorySelectionStep) -> Bool {
    guard !items.isEmpty else {
      return false
    }

    let selectedRow = selectionLeadRow ?? rowsView.selectedRow
    let nextRow: Int

    if selectedRow < 0 {
      switch step {
      case .previous, .up:
        nextRow = lastSelectableRow() ?? 0
      case .next, .down:
        nextRow = firstSelectableRow() ?? 0
      }
    } else {
      guard let adjacentRow = adjacentSelectableRow(to: selectedRow, step) else {
        return false
      }
      nextRow = adjacentRow
    }

    guard isSelectableRow(nextRow) else {
      return false
    }

    focusTableView()
    selectSingleRow(nextRow)
    return true
  }

  func extendSelection(_ direction: HistorySelectionDirection) {
    extendSelection(by: selectionStep(for: direction))
  }

  func extendSelection(by step: HistorySelectionStep) {
    guard !items.isEmpty else {
      return
    }

    focusTableView()
    isKeyboardMultipleSelectionMode = false

    let currentLeadRow = selectionLeadRow ?? rowsView.selectedRow
    let leadRow: Int
    if currentLeadRow < 0 {
      leadRow = firstSelectableRow() ?? 0
    } else {
      leadRow = currentLeadRow
    }

    let anchorRow = selectionAnchorRow ?? leadRow
    guard let nextRow = adjacentSelectableRow(to: leadRow, step), isSelectableRow(nextRow) else {
      return
    }

    let lowerBound = min(anchorRow, nextRow)
    let upperBound = max(anchorRow, nextRow)
    let selectedRows = IndexSet((lowerBound...upperBound).filter(isSelectableRow(_:)))

    isSyncingSelection = true
    rowsView.selectRowIndexes(selectedRows, byExtendingSelection: false)
    isSyncingSelection = false

    selectionAnchorRow = anchorRow
    selectionLeadRow = nextRow
    notifySelectionChanged(focusedRow: nextRow)
    scrollToRevealSelectedRow(nextRow)
  }

  func updateKeyboardMultipleSelection(_ command: HistoryKeyboardMultipleSelectionCommand) {
    guard !items.isEmpty else {
      return
    }

    focusTableView()

    let currentRow = currentKeyboardSelectionFocusRow()
    guard isSelectableRow(currentRow) else {
      return
    }

    let wasKeyboardMultipleSelectionMode = isKeyboardMultipleSelectionMode
    isKeyboardMultipleSelectionMode = true
    var selectedRows = rowsView.selectedRowIndexes
    var selectionChange: HistoryMultipleSelectionChange?

    switch command {
    case .addCurrent:
      if !selectedRows.contains(currentRow) {
        selectedRows.insert(currentRow)
        selectionChange = .added
      } else if !wasKeyboardMultipleSelectionMode {
        // The focused row is already selected when the multiple selection
        // starts, so the first command promotes it into the selection.
        selectionChange = .added
      }
    case .removeCurrent:
      if selectedRows.contains(currentRow) {
        // The focused row is selected even outside of the multiple selection,
        // so removing it is only a selection change when the selection exists.
        let hadMultipleSelection = wasKeyboardMultipleSelectionMode || selectedRows.count > 1
        selectedRows.remove(currentRow)
        if hadMultipleSelection {
          selectionChange = .removed
        }
      }
    }

    guard !selectedRows.isEmpty else {
      selectSingleRow(currentRow)
      notifyMultipleSelectionChanged(selectionChange)
      return
    }

    selectionAnchorRow = currentRow
    selectionLeadRow = currentRow
    applyKeyboardMultipleSelection(selectedRows, focusedRow: currentRow)
    notifyMultipleSelectionChanged(selectionChange)
  }

  func exitKeyboardMultipleSelectionMode() {
    guard isKeyboardMultipleSelectionMode else {
      return
    }

    isKeyboardMultipleSelectionMode = false
    updateVisibleRowDividers()
    updateVisibleRowSelectionOrderBadges()
  }

  func moveKeyboardMultipleSelectionFocus(_ direction: HistorySelectionDirection) {
    guard isKeyboardMultipleSelectionMode, !items.isEmpty else {
      return
    }

    focusTableView()

    let currentRow = currentKeyboardSelectionFocusRow()
    guard let nextRow = adjacentSelectableRow(to: currentRow, selectionStep(for: direction)) else {
      return
    }

    selectionAnchorRow = nextRow
    selectionLeadRow = nextRow
    notifySelectionChanged(focusedRow: nextRow)
    scrollToRevealSelectedRow(nextRow)
  }

  private func applyKeyboardMultipleSelection(_ selectedRows: IndexSet, focusedRow: Int) {
    isSyncingSelection = true
    rowsView.selectRowIndexes(selectedRows, byExtendingSelection: false)
    isSyncingSelection = false

    notifySelectionChanged(focusedRow: focusedRow)
    scrollToRevealSelectedRow(focusedRow)
  }

  override func layout() {
    super.layout()
    updateScrollContentInsets()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    updateScrollContentInsets()
    if window == nil {
      removeScrollWheelMonitor()
    } else {
      installScrollWheelMonitor()
    }
  }

  /// Watches the scroll wheel events of the window without overriding
  /// `scrollWheel(with:)` on the scroll view, which would opt it out of
  /// responsive scrolling.
  private func installScrollWheelMonitor() {
    guard scrollWheelMonitor == nil else {
      return
    }

    scrollWheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
      self?.scrollWheelEventWillScroll(event)
      return event
    }
  }

  private func removeScrollWheelMonitor() {
    guard let scrollWheelMonitor else {
      return
    }

    NSEvent.removeMonitor(scrollWheelMonitor)
    self.scrollWheelMonitor = nil
  }

  /// Ends the scrolls scheduled for a later turn when a scroll wheel event, from
  /// a mouse wheel as well as a trackpad, lands on the list.
  private func scrollWheelEventWillScroll(_ event: NSEvent) {
    guard let window, event.window === window else {
      return
    }

    // The list runs under the toolbar, so the view the event lands on decides,
    // not the bounds of the list.
    let hitView = window.contentView?.superview?.hitTest(event.locationInWindow)
    guard hitView?.isDescendant(of: scrollView) == true else {
      return
    }

    supersedeScheduledScrolls()
  }

  private func updateScrollContentInsets() {
    var firstRowPadding: CGFloat = 0
    if showsNoticeAbove, let firstRow = tableRows.first {
      if case .sectionHeader = firstRow {} else {
        firstRowPadding = Self.firstRowPaddingBelowNotice
      }
    }
    let insets = NSEdgeInsets(
      top: (Self.scrollsUnderToolbar ? safeAreaInsets.top : 0) + firstRowPadding,
      left: 0,
      bottom: max(safeAreaInsets.bottom, Self.scrollBottomPadding) + additionalBottomContentInset,
      right: 0
    )
    let previousInsets = scrollView.contentInsets
    scrollView.automaticallyAdjustsContentInsets = false
    guard insets.top != previousInsets.top || insets.bottom != previousInsets.bottom else {
      return
    }

    // A list scrolled to its top stays there, rather than keeping its offset
    // and hiding the first row under the new inset or leaving a gap.
    let clipView = scrollView.contentView
    let wasAtTop = clipView.bounds.origin.y <= -previousInsets.top + 0.5
    scrollView.contentInsets = insets
    if wasAtTop {
      clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: -insets.top))
      scrollView.reflectScrolledClipView(clipView)
    }
  }

  private func tableRowIndex(forItemID id: UUID) -> Int? {
    let target = HistoryTableRowIdentity.item(id)
    return tableRowIdentities.withUnsafeBufferPointer { buffer in
      for row in buffer.indices where buffer[row] == target {
        return row
      }
      return nil
    }
  }

  private func tableRowIndexes(forItemIDs ids: Set<UUID>) -> IndexSet {
    guard !ids.isEmpty else {
      return []
    }
    if ids.count == 1, let singleID = ids.first {
      if let row = tableRowIndex(forItemID: singleID) {
        return IndexSet(integer: row)
      }
      return []
    }

    var indexes = IndexSet()
    var remaining = ids.count
    for row in tableRows.indices {
      guard let itemID = tableRows.itemID(at: row) else {
        continue
      }
      if ids.contains(itemID) {
        indexes.insert(row)
        remaining -= 1
        if remaining == 0 {
          break
        }
      }
    }
    return indexes
  }

  private func removedRowIndexes(
    from previousRows: [HistoryTableRowIdentity],
    to newRows: [HistoryTableRowIdentity],
    allowEmpty: Bool = false
  ) -> IndexSet? {
    guard previousRows.count > newRows.count || (allowEmpty && previousRows.count == newRows.count) else {
      return nil
    }

    return previousRows.withUnsafeBufferPointer { prevBuffer in
      newRows.withUnsafeBufferPointer { newBuffer in
        var newRowIndex = newBuffer.startIndex
        var removedIndexes = IndexSet()
        var removedRunStart: Int?

        for previousRowIndex in prevBuffer.indices {
          if newRowIndex < newBuffer.endIndex,
             prevBuffer[previousRowIndex] == newBuffer[newRowIndex] {
            if let start = removedRunStart {
              removedIndexes.insert(integersIn: start..<previousRowIndex)
              removedRunStart = nil
            }
            newRowIndex += 1
          } else if removedRunStart == nil {
            removedRunStart = previousRowIndex
          }
        }
        if let start = removedRunStart {
          removedIndexes.insert(integersIn: start..<prevBuffer.endIndex)
        }

        guard newRowIndex == newBuffer.endIndex,
              prevBuffer.count - removedIndexes.count == newBuffer.count,
              allowEmpty || !removedIndexes.isEmpty,
              !(prevBuffer.count > 2_000 && newBuffer.count < 200 && removedIndexes.rangeView.count > 10) else {
          return nil
        }

        return removedIndexes
      }
    }
  }

  private func firstItemRows(limit: Int) -> IndexSet {
    guard limit > 0 else {
      return []
    }

    var indexes = IndexSet()
    for row in tableRows.indices {
      guard tableRows.isItem(at: row) else {
        continue
      }

      indexes.insert(row)
      if indexes.count == limit {
        break
      }
    }

    return indexes
  }

  private func selectSingleRow(_ row: Int, scrollsToReveal: Bool = true) {
    isKeyboardMultipleSelectionMode = false
    isSyncingSelection = true
    rowsView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    isSyncingSelection = false

    selectionAnchorRow = row
    selectionLeadRow = row
    selectionOrderIDs = selectionOrderIDs(for: IndexSet(integer: row), focusedRow: row)
    notifySelectionChanged(focusedRow: row)
    if scrollsToReveal {
      scrollToRevealSelectedRow(row)
    }
  }

  func handleTableSelectionDidChange(clickedRow: Int?) {
    guard !isSyncingSelection else {
      return
    }

    isKeyboardMultipleSelectionMode = false

    let focusedRow: Int?
    if let clickedRow, rowsView.selectedRowIndexes.contains(clickedRow) {
      focusedRow = clickedRow
    } else {
      focusedRow = rowsView.selectedRowIndexes.first
    }

    selectionAnchorRow = focusedRow
    selectionLeadRow = focusedRow
    notifySelectionChanged(focusedRow: focusedRow)
  }

  private func notifySelectionChanged(focusedRow: Int?) {
    // The selection moved by the user's own doing, so a scroll scheduled for an
    // earlier selection must not run over the one that follows.
    supersedeScheduledScrolls()
    updateVisibleRowDividers()

    let selectedItemsByID = Dictionary(uniqueKeysWithValues: selectedItemsInRowOrder().map { ($0.id, $0) })
    updateSelectionOrder(focusedRow: focusedRow)
    updateVisibleRowSelectionOrderBadges()
    let selectedItems = selectionOrderIDs.compactMap { selectedItemsByID[$0] }

    let focusedItem: ClipboardItem?
    if let focusedRow,
       tableRows.indices.contains(focusedRow),
       case .item(let item, _) = tableRows[focusedRow] {
      focusedItem = item
    } else {
      focusedItem = selectedItems.first
    }

    delegate?.listPane(self, didSelectItems: selectedItems, focusedItem: focusedItem)
  }

  private func notifyMultipleSelectionChanged(_ change: HistoryMultipleSelectionChange?) {
    guard let change else {
      return
    }

    delegate?.listPane(self, didChangeMultipleSelectionWith: change)
  }

  private func currentKeyboardSelectionFocusRow() -> Int {
    if let selectionLeadRow, isSelectableRow(selectionLeadRow) {
      return selectionLeadRow
    }

    if rowsView.selectedRow >= 0, isSelectableRow(rowsView.selectedRow) {
      return rowsView.selectedRow
    }

    return firstSelectableRow() ?? 0
  }

  private func currentSelectionFocusRow() -> Int {
    if isKeyboardMultipleSelectionMode {
      return currentKeyboardSelectionFocusRow()
    }

    return rowsView.selectedRow
  }

  private func selectedItemsInRowOrder() -> [ClipboardItem] {
    rowsView.selectedRowIndexes.compactMap { row -> ClipboardItem? in
      guard tableRows.indices.contains(row),
            case .item(let item, _) = tableRows[row] else {
        return nil
      }
      return item
    }
  }

  private func updateSelectionOrder(focusedRow: Int?) {
    selectionOrderIDs = selectionOrderIDs(for: rowsView.selectedRowIndexes, focusedRow: focusedRow)
  }

  var isMultipleSelectionOrderBadgeMode: Bool {
    isKeyboardMultipleSelectionMode || rowsView.selectedRowIndexes.count > 1
  }

  func selectionOrderBadgeNumber(forItemID id: UUID) -> Int? {
    guard isMultipleSelectionOrderBadgeMode,
          let index = selectionOrderIndexByID[id] else {
      return nil
    }

    return index + 1
  }

  func updateVisibleRowSelectionOrderBadges() {
    guard !showsTiles else {
      tileGrid.updateVisibleTileSelectionStates()
      return
    }

    let showsPlaceholder = isMultipleSelectionOrderBadgeMode
    tableView.enumerateAvailableRowViews { _, row in
      guard tableRows.indices.contains(row),
            case .item(let item, _) = tableRows[row],
            let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? HistoryItemRowView else {
        return
      }

      cell.setSelectionOrderBadge(
        number: selectionOrderBadgeNumber(forItemID: item.id),
        showsPlaceholder: showsPlaceholder,
        animated: true
      )
    }
  }

  private func selectionOrderIDs(for selectedRows: IndexSet, focusedRow: Int?) -> [UUID] {
    let selectedItemsByRow = selectedRows.compactMap { row -> (row: Int, item: ClipboardItem)? in
      guard tableRows.indices.contains(row),
            case .item(let item, _) = tableRows[row] else {
        return nil
      }
      return (row, item)
    }
    let selectedIDs = Set(selectedItemsByRow.map { $0.item.id })

    var orderedIDs = selectionOrderIDs.filter { selectedIDs.contains($0) }
    var seen = Set(orderedIDs)
    if let focusedRow,
       let focusedItem = selectedItemsByRow.first(where: { $0.row == focusedRow })?.item,
       seen.insert(focusedItem.id).inserted {
      orderedIDs.append(focusedItem.id)
    }

    for entry in selectedItemsByRow where seen.insert(entry.item.id).inserted {
      orderedIDs.append(entry.item.id)
    }

    return orderedIDs
  }

  private func isSelectableRow(_ row: Int) -> Bool {
    tableRows.isItem(at: row)
  }

  private func firstSelectableRow() -> Int? {
    tableRows.indices.first(where: isSelectableRow(_:))
  }

  private func lastSelectableRow() -> Int? {
    tableRows.indices.last(where: isSelectableRow(_:))
  }

  private func nextSelectableRow(after row: Int) -> Int? {
    guard row + 1 < tableRows.count else {
      return nil
    }

    return (row + 1..<tableRows.count).first(where: isSelectableRow(_:))
  }

  private func selectionStep(for direction: HistorySelectionDirection) -> HistorySelectionStep {
    switch direction {
    case .up:
      return .up
    case .down:
      return .down
    }
  }

  private func adjacentSelectableRow(to row: Int, _ step: HistorySelectionStep) -> Int? {
    switch step {
    case .previous:
      return previousSelectableRow(before: row)
    case .next:
      return nextSelectableRow(after: row)
    case .up:
      return showsTiles ? tileGrid.row(above: row) : previousSelectableRow(before: row)
    case .down:
      return showsTiles ? tileGrid.row(below: row) : nextSelectableRow(after: row)
    }
  }

  private func previousSelectableRow(before row: Int) -> Int? {
    guard row > 0 else {
      return nil
    }

    return stride(from: row - 1, through: 0, by: -1).first(where: isSelectableRow(_:))
  }

  private func firstSectionHeaderRow() -> Int? {
    tableRows.indices.first(where: tableRows.isSectionHeader(at:))
  }

  private func scrollToRevealSelectedRow(_ row: Int) {
    guard row >= 0 else {
      return
    }

    if isInFirstLine(row), let headerRow = firstSectionHeaderRow() {
      scrollRowFullyIntoView(headerRow, alignToTop: true)
      return
    }

    // Scrolling the row fully into view keeps it clear of the content insets,
    // the toolbar above the list and the fade over the bottom of the list.
    scrollRowFullyIntoView(row, alignToTop: false)
  }

  /// Whether the row is in the first line of the rows: the first item of the
  /// list, or a tile of the first line of the tiles, where every tile is the
  /// first of a column.
  private func isInFirstLine(_ row: Int) -> Bool {
    showsTiles ? tileGrid.line(ofRow: row) == 0 : row == firstSelectableRow()
  }

  private func scheduleScrollToRevealSelectedRow(_ row: Int) {
    let generation = supersedeScheduledScrolls()
    performAfterMainQueueHops(2, generation: generation, forItemAt: row) { history, row in
      history.scrollToRevealSelectedRow(row)
    }
  }

  /// Lays out the window around the list, whose insets and height the room
  /// around it decides, before a scroll reads them.
  private func layOutForScrolling() {
    (window?.contentView ?? superview ?? self).layoutSubtreeIfNeeded()
  }

  private func applyAndScheduleDefaultSelectionScroll(_ row: Int) {
    let generation = supersedeScheduledScrolls()
    hasPendingDefaultScrollAfterLayout = true
    if window != nil {
      applyDefaultSelectionScroll(toRow: row)
    }
    // The window may still change its size after this turn, which the scroll
    // above then has to follow.
    performAfterMainQueueHops(2, generation: generation, forItemAt: row) { history, row in
      history.applyDefaultSelectionScroll(toRow: row)
    }
  }

  /// What the scroll arithmetic reads from the scroll view: the room the list
  /// shows rows in, and the range its scroll position can take.
  private struct ScrollMetrics {
    let clipView: NSClipView
    let insets: NSEdgeInsets
    let visibleHeight: CGFloat
    let minScrollY: CGFloat
    let maxScrollY: CGFloat
  }

  private func scrollMetrics() -> ScrollMetrics {
    let clipView = scrollView.contentView
    let insets = scrollView.contentInsets
    let minScrollY = -insets.top
    return ScrollMetrics(
      clipView: clipView,
      insets: insets,
      visibleHeight: max(0, clipView.bounds.height - insets.top - insets.bottom),
      minScrollY: minScrollY,
      maxScrollY: max(minScrollY, rowsView.frame.height - clipView.bounds.height + insets.bottom)
    )
  }

  private func scroll(toY targetY: CGFloat, metrics: ScrollMetrics) {
    metrics.clipView.scroll(to: NSPoint(x: metrics.clipView.bounds.origin.x, y: targetY))
    scrollView.reflectScrolledClipView(metrics.clipView)
  }

  /// Scrolls to where the history starts out showing the row: the top of the
  /// list while the rows down to this one fit, so the favorites above stay in
  /// view, and otherwise just far enough to show the row above the bottom inset.
  private func applyDefaultSelectionScroll(toRow row: Int) {
    guard row >= 0, tableRows.indices.contains(row) else {
      return
    }

    layOutForScrolling()
    let metrics = scrollMetrics()
    let targetY: CGFloat
    if isInFirstLine(row) {
      targetY = metrics.minScrollY
    } else {
      let rowRect = rowsView.rect(ofRow: row)
      guard !rowRect.isEmpty else {
        rowsView.scrollRowToVisible(row)
        return
      }

      if rowRect.maxY <= metrics.visibleHeight {
        targetY = metrics.minScrollY
      } else {
        // The top of a tall tile stays in view when the room is short.
        let bottomAlignedY = rowRect.maxY - metrics.visibleHeight - metrics.insets.top
        let topAlignedY = rowRect.minY - metrics.insets.top
        targetY = min(max(min(bottomAlignedY, topAlignedY), metrics.minScrollY), metrics.maxScrollY)
      }
    }

    guard abs(metrics.clipView.bounds.origin.y - targetY) > 0.5 else {
      return
    }

    scroll(toY: targetY, metrics: metrics)
  }

  private func scrollRowToCenter(_ row: Int) {
    layOutForScrolling()
    let rowRect = rowsView.rect(ofRow: row)
    guard !rowRect.isEmpty else {
      rowsView.scrollRowToVisible(row)
      return
    }

    let metrics = scrollMetrics()
    let centeredY = rowRect.midY - metrics.visibleHeight / 2 - metrics.insets.top
    scroll(toY: min(max(centeredY, metrics.minScrollY), metrics.maxScrollY), metrics: metrics)
  }

  private func scrollRowFullyIntoView(_ row: Int, alignToTop: Bool) {
    layOutForScrolling()
    let metrics = scrollMetrics()
    if alignToTop, row == 0, !showsTiles {
      if abs(metrics.clipView.bounds.origin.y - metrics.minScrollY) > 0.5 {
        scroll(toY: metrics.minScrollY, metrics: metrics)
      }
      return
    }
    let rowRect = rowsView.rect(ofRow: row)
    guard !rowRect.isEmpty else {
      rowsView.scrollRowToVisible(row)
      return
    }

    let visibleRect = NSRect(
      x: metrics.clipView.documentVisibleRect.minX,
      y: metrics.clipView.bounds.origin.y + metrics.insets.top,
      width: metrics.clipView.documentVisibleRect.width,
      height: metrics.visibleHeight
    )
    let clampedY = { (y: CGFloat) in min(max(y, metrics.minScrollY), metrics.maxScrollY) }
    let topAlignedY = clampedY(rowRect.minY - metrics.insets.top)

    if alignToTop {
      guard rowRect.minY < visibleRect.minY || rowRect.maxY > visibleRect.maxY else {
        return
      }

      scroll(toY: topAlignedY, metrics: metrics)
      return
    }

    guard rowRect.maxY > visibleRect.maxY else {
      if rowRect.minY < visibleRect.minY {
        scroll(toY: topAlignedY, metrics: metrics)
      }
      return
    }

    scroll(toY: clampedY(rowRect.maxY - metrics.visibleHeight - metrics.insets.top), metrics: metrics)
  }

  private func configure() {
    translatesAutoresizingMaskIntoConstraints = false

    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.hasVerticalScroller = true
    scrollView.drawsBackground = true
    scrollView.backgroundColor = HistoryAppearance.backgroundColor
    scrollView.documentView = tableView
    // Whoever scrolls the list, with a wheel, a trackpad or the scroller, has
    // seen it where it is, so no scroll scheduled for a later turn may move it
    // again. A live scroll posts this notification; a mouse wheel notch does
    // not, and is seen by the scroll wheel monitor instead.
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(scrollViewWillStartLiveScroll(_:)),
      name: NSScrollView.willStartLiveScrollNotification,
      object: scrollView
    )

    tableView.headerView = nil
    tableView.style = .fullWidth
    tableView.backgroundColor = HistoryAppearance.backgroundColor
    tableView.autoresizingMask = [.width]
    tableView.rowHeight = HistoryRow.height
    tableView.allowsMultipleSelection = true
    tableView.selectionHighlightStyle = .regular
    tableView.dataSource = self
    tableView.delegate = self
    tableView.onMouseDownSelection = { [weak self] row, event in
      self?.handleMouseDownSelection(row: row, event: event) ?? false
    }
    tableView.onMouseUpSelection = { [weak self] row, event in
      self?.handleMouseUpSelection(row: row, event: event)
    }
    tableView.onItemClick = { [weak self] row, event in
      self?.handleItemClick(row: row, event: event)
    }
    tableView.dragPayloadForRow = { [weak self] row, modifierFlags in
      self?.dragPayload(forRow: row, modifierFlags: modifierFlags)
    }
    tableView.reorderItemIDForRow = { [weak self] row in
      self?.reorderableItemID(forRow: row)
    }
    tableView.registerForDraggedTypes([.historyItemID])
    tableView.onExtendSelectionKeyDown = { [weak self] direction in
      self?.extendSelection(direction)
    }
    tableView.onKeyboardMultipleSelectionKeyDown = { [weak self] command in
      self?.updateKeyboardMultipleSelection(command)
    }
    tableView.onKeyboardMultipleSelectionMoveKeyDown = { [weak self] direction in
      self?.moveKeyboardMultipleSelectionFocus(direction)
    }
    tableView.onWidthChange = { [weak self] in
      self?.reloadVisibleMultipleFilePreviewRowsForWidthChange()
    }
    tableView.onSearchKeyDown = { [weak self] event in
      guard let self else {
        return
      }
      self.delegate?.listPane(self, didReceiveSearchKeyDown: event)
    }

    let column = NSTableColumn(identifier: .historyItemColumn)
    column.resizingMask = .autoresizingMask
    tableView.addTableColumn(column)

    let menu = NSMenu()
    menu.delegate = self
    tableView.menu = menu

    configureTileGrid(menu: menu)

    emptyListView.translatesAutoresizingMaskIntoConstraints = false
    emptySearchResultsView.translatesAutoresizingMaskIntoConstraints = false
    emptySearchResultsView.isHidden = true
    emptyTrashView.translatesAutoresizingMaskIntoConstraints = false
    emptyTrashView.isHidden = true
    lockedHistoryView.translatesAutoresizingMaskIntoConstraints = false
    lockedHistoryView.isHidden = true

    addSubview(scrollView)
    addSubview(emptyListView)
    addSubview(emptySearchResultsView)
    addSubview(emptyTrashView)
    addSubview(lockedHistoryView)

    NSLayoutConstraint.activate([
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 0),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 0),
      scrollView.topAnchor.constraint(
        equalTo: Self.scrollsUnderToolbar ? topAnchor : safeAreaLayoutGuide.topAnchor
      ),
      scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.scrollBottomPadding),
      emptyListView.leadingAnchor.constraint(equalTo: leadingAnchor),
      emptyListView.trailingAnchor.constraint(equalTo: trailingAnchor),
      emptyListView.topAnchor.constraint(equalTo: topAnchor),
      emptyListView.bottomAnchor.constraint(equalTo: bottomAnchor),
      emptySearchResultsView.leadingAnchor.constraint(equalTo: leadingAnchor),
      emptySearchResultsView.trailingAnchor.constraint(equalTo: trailingAnchor),
      emptySearchResultsView.topAnchor.constraint(equalTo: topAnchor),
      emptySearchResultsView.bottomAnchor.constraint(equalTo: bottomAnchor),
      emptyTrashView.leadingAnchor.constraint(equalTo: leadingAnchor),
      emptyTrashView.trailingAnchor.constraint(equalTo: trailingAnchor),
      emptyTrashView.topAnchor.constraint(equalTo: topAnchor),
      emptyTrashView.bottomAnchor.constraint(equalTo: bottomAnchor),
      lockedHistoryView.leadingAnchor.constraint(equalTo: leadingAnchor),
      lockedHistoryView.trailingAnchor.constraint(equalTo: trailingAnchor),
      lockedHistoryView.topAnchor.constraint(equalTo: topAnchor),
      lockedHistoryView.bottomAnchor.constraint(equalTo: bottomAnchor)
    ])
  }

  @objc private func scrollViewWillStartLiveScroll(_ notification: Notification) {
    supersedeScheduledScrolls()
  }

  private func configureTileGrid(menu: NSMenu) {
    tileGrid.menu = menu
    tileGrid.configureTile = { [weak self] tileView, item, itemIndex in
      guard let self else {
        return
      }
      let hidesContent = SensitiveContent.isMasked(item, detectsAutomatically: self.detectsSensitiveContent)
        && !self.revealsSensitiveContent(of: item)
      tileView.configure(
        item: item,
        quickPasteIndex: self.quickPasteIndex(forItemIndex: itemIndex),
        detectsSensitiveContent: self.detectsSensitiveContent,
        hidesSensitiveContent: hidesContent
      )
    }
    tileGrid.selectionState = { [weak self] row in
      self?.tileSelectionState(forRow: row) ?? HistoryTileSelectionState()
    }
    tileGrid.onSelectionDidChange = { [weak self] in
      guard let self, !self.isSyncingSelection else {
        return
      }

      let clickedRow = self.tileGrid.lastMouseDownRow
      self.tileGrid.lastMouseDownRow = nil
      self.pauseHoverSelectionUntilPointerMoves()
      self.handleTableSelectionDidChange(clickedRow: clickedRow)
    }
    tileGrid.onMouseDownSelection = { [weak self] row, event in
      self?.handleMouseDownSelection(row: row, event: event) ?? false
    }
    tileGrid.onMouseUpSelection = { [weak self] row, event in
      self?.handleMouseUpSelection(row: row, event: event)
    }
    tileGrid.onItemClick = { [weak self] row, event in
      self?.handleItemClick(row: row, event: event)
    }
    tileGrid.dragPayloadForRow = { [weak self] row, modifierFlags in
      self?.dragPayload(forRow: row, modifierFlags: modifierFlags)
    }
    tileGrid.onMoveSelectionKeyDown = { [weak self] step in
      self?.moveSelection(by: step)
    }
    tileGrid.onExtendSelectionKeyDown = { [weak self] step in
      self?.extendSelection(by: step)
    }
    tileGrid.onSearchKeyDown = { [weak self] event in
      guard let self else {
        return
      }
      self.delegate?.listPane(self, didReceiveSearchKeyDown: event)
    }
  }

  private func tileSelectionState(forRow row: Int) -> HistoryTileSelectionState {
    let selectedRows = tileGrid.selectedRowIndexes
    var state = HistoryTileSelectionState()
    state.isSelected = selectedRows.contains(row)
    state.isPartOfMultipleSelection = selectedRows.count > 1
    state.isKeyboardMultipleSelectionMode = isKeyboardMultipleSelectionMode
    state.isKeyboardSelectionFocused = selectionLeadRow == row
    if case .item(let item, _) = tableRows[safe: row] {
      state.selectionOrderNumber = selectionOrderBadgeNumber(forItemID: item.id)
    }
    return state
  }

  // The number of file previews a multiple files row shows depends on the row width.
  private func reloadVisibleMultipleFilePreviewRowsForWidthChange() {
    let visibleRows = tableView.rows(in: tableView.visibleRect)
    guard visibleRows.location != NSNotFound else {
      return
    }

    var multipleFileRowIndexes = IndexSet()
    for row in visibleRows.location..<(visibleRows.location + visibleRows.length) {
      guard tableRows.indices.contains(row),
            case .item(let item, _) = tableRows[row],
            item.kind == .file,
            item.filePaths.count > 1 else {
        continue
      }

      multipleFileRowIndexes.insert(row)
    }

    guard !multipleFileRowIndexes.isEmpty else {
      return
    }

    tableView.reloadData(forRowIndexes: multipleFileRowIndexes, columnIndexes: IndexSet(integer: 0))
  }

  func pauseHoverSelectionUntilPointerMoves() {
    guard !isSelectingItemOnHover else {
      return
    }

    hoverSelectionPausedAtPointerLocation = NSEvent.mouseLocation
  }

  private func selectItemOnHover(atRow row: Int) {
    if let pausedAtLocation = hoverSelectionPausedAtPointerLocation {
      let location = NSEvent.mouseLocation
      guard hypot(location.x - pausedAtLocation.x, location.y - pausedAtLocation.y)
              >= Self.hoverSelectionResumeDistance else {
        return
      }
      hoverSelectionPausedAtPointerLocation = nil
    }

    // A multiple selection was made on purpose, so the pointer leaves it be.
    guard !isKeyboardMultipleSelectionMode,
          rowsView.selectedRowIndexes.count <= 1,
          row != rowsView.selectedRow,
          isSelectableRow(row) else {
      return
    }

    // The row is already under the pointer. Scrolling it into view would move
    // another row under the pointer, which the next move would select.
    isSelectingItemOnHover = true
    selectSingleRow(row, scrollsToReveal: false)
    isSelectingItemOnHover = false
  }

  private func handleMouseDownSelection(row: Int, event: NSEvent) -> Bool {
    isKeyboardMultipleSelectionMode = false

    guard isSelectableRow(row) else {
      return false
    }

    // Option is the drag modifier (it flips the plain-text payload), so it is
    // ignored for selection: an Option press selects like a plain one.
    let modifiers = event.modifierFlags.intersection([.command, .shift, .control])
    let previousSelectedRows = rowsView.selectedRowIndexes
    let selectedRows: IndexSet
    var shiftSelectionRowOrder: [Int]?

    if modifiers.isEmpty {
      // A press on a row that is already selected keeps the selection for now:
      // it may turn into a drag of all selected rows, and only a release
      // narrows the selection down to this row.
      guard !previousSelectedRows.contains(row) else {
        return true
      }
      selectedRows = IndexSet(integer: row)
    } else if modifiers == .shift {
      let anchorRow = selectionAnchorRow ?? previousSelectedRows.first ?? row
      let lowerBound = min(anchorRow, row)
      let upperBound = max(anchorRow, row)
      let rangeRows = (lowerBound...upperBound).filter(isSelectableRow(_:))
      selectedRows = IndexSet(rangeRows)
      // Number the range from the anchor toward the clicked row so badges
      // follow the visual selection direction instead of click order.
      shiftSelectionRowOrder = anchorRow <= row ? rangeRows : rangeRows.reversed()
    } else if modifiers == .command {
      var toggledRows = previousSelectedRows
      if toggledRows.contains(row) {
        toggledRows.remove(row)
      } else {
        toggledRows.insert(row)
      }
      selectedRows = toggledRows
    } else {
      return false
    }

    guard selectedRows != previousSelectedRows else {
      return true
    }

    if let shiftSelectionRowOrder {
      selectionOrderIDs = shiftSelectionOrderIDs(forOrderedRows: shiftSelectionRowOrder)
    }
    rowsView.selectRowIndexes(selectedRows, byExtendingSelection: false)
    return true
  }

  private func shiftSelectionOrderIDs(forOrderedRows rows: [Int]) -> [UUID] {
    let orderedRangeIDs = rows.compactMap { row -> UUID? in
      guard tableRows.indices.contains(row),
            case .item(let item, _) = tableRows[row] else {
        return nil
      }
      return item.id
    }

    // Items that already had a badge keep their numbers; newly selected items
    // are appended in anchor-to-clicked-row order.
    let rangeIDs = Set(orderedRangeIDs)
    var orderedIDs = selectionOrderIDs.filter { rangeIDs.contains($0) }
    var seen = Set(orderedIDs)
    for id in orderedRangeIDs where seen.insert(id).inserted {
      orderedIDs.append(id)
    }

    return orderedIDs
  }

  /// The release half of a plain press on an already selected row: a
  /// multiple selection collapses to the released row, as it would in any
  /// list, now that the press did not become a drag.
  private func handleMouseUpSelection(row: Int, event: NSEvent) {
    guard event.modifierFlags.intersection([.command, .shift, .control]).isEmpty,
          isSelectableRow(row) else {
      return
    }

    let selectedRows = rowsView.selectedRowIndexes
    guard selectedRows.count > 1, selectedRows.contains(row) else {
      return
    }

    rowsView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
  }

  /// Text-like items follow the "prefer pasting as plain text" setting, and
  /// Option held while dragging flips it, like the secondary paste shortcut
  /// does.
  /// The rows of the favorites pinned at the top of the list, which sit right
  /// under the "Favorites" header at row 0. Nil when favorites are not pinned
  /// there or none is listed.
  private var pinnedFavoriteRows: Range<Int>? {
    guard groupsPinnedFavorites, case .sectionHeader = tableRows.first else {
      return nil
    }

    var end = 1
    while end < tableRows.count, case .item(let item, _) = tableRows[end], item.isFavorite {
      end += 1
    }
    return end > 1 ? 1..<end : nil
  }

  /// The rows the user can drag into another order: every row while the list
  /// follows the order the user gives the items, otherwise the pinned
  /// favorites. Nil when there are none.
  var reorderableRows: Range<Int>? {
    guard arrangesEveryItem else {
      return pinnedFavoriteRows
    }

    return tableRows.isEmpty ? nil : 0..<tableRows.count
  }

  private func reorderableItemID(forRow row: Int) -> UUID? {
    guard let reorderableRows, reorderableRows.contains(row),
          case .item(let item, _) = tableRows[row] else {
      return nil
    }

    return item.id
  }

  private func dragPayload(forRow row: Int, modifierFlags: NSEvent.ModifierFlags) -> HistoryRowDragPayload? {
    guard !isReadOnly,
          tableRows.indices.contains(row),
          case .item(let item, _) = tableRows[row],
          !item.isCorruptPlaceholder else {
      return nil
    }

    let asPlainText = preferDraggingAsPlainText != modifierFlags.contains(.option)
    let draggedItem: ClipboardItem
    do {
      switch item.kind {
      case .file, .image:
        draggedItem = item
      case .richText where !asPlainText:
        draggedItem = try loadContent?(item, .full) ?? item
      default:
        let scope: ClipboardContentScope = (!item.hasTextContent && item.hasFormatting) ? .full : .body
        draggedItem = try loadContent?(item, scope) ?? item
      }
    } catch {
      return nil
    }
    return HistoryItemDragging.payload(for: draggedItem, asPlainText: asPlainText)
  }

  private func handleItemClick(row: Int, event: NSEvent) {
    guard event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
          tableRows.indices.contains(row),
          case .item(let item, _) = tableRows[row] else {
      return
    }

    switch event.clickCount {
    case 1:
      delegate?.listPane(self, didClickItem: item)
    case 2:
      delegate?.listPane(self, didDoubleClickItem: item)
    default:
      return
    }
  }
}

private final class LockedHistoryView: NSView {
  private let imageView = NSImageView()
  private let titleField = NSTextField(labelWithString: "")
  private let messageField = NSTextField(wrappingLabelWithString: "")
  private let unlockButton = NSButton(title: "", target: nil, action: nil)
  private let onUnlock: () -> Void

  init(onUnlock: @escaping () -> Void) {
    self.onUnlock = onUnlock
    super.init(frame: .zero)

    imageView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 48, weight: .regular)
    imageView.contentTintColor = .secondaryLabelColor

    titleField.font = .systemFont(ofSize: NSFont.systemFontSize + 8, weight: .semibold)
    titleField.textColor = .secondaryLabelColor
    titleField.alignment = .center

    messageField.textColor = .secondaryLabelColor
    messageField.alignment = .center

    unlockButton.bezelStyle = .rounded
    unlockButton.target = self
    unlockButton.action = #selector(unlockClicked)

    let stack = NSStackView(views: [imageView, titleField, messageField, unlockButton])
    stack.orientation = .vertical
    stack.spacing = 8
    stack.setCustomSpacing(14, after: messageField)
    stack.alignment = .centerX
    stack.translatesAutoresizingMaskIntoConstraints = false

    addSubview(stack)

    NSLayoutConstraint.activate([
      imageView.widthAnchor.constraint(equalToConstant: 56),
      imageView.heightAnchor.constraint(equalToConstant: 56),
      stack.centerXAnchor.constraint(equalTo: centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
      stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24)
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func update(for state: StoreLockState) {
    let title = PersistenceErrorLocalization.statusTitle(for: state)
    imageView.image = NSImage(systemSymbolName: "lock", accessibilityDescription: title)
    titleField.stringValue = title
    messageField.stringValue = PersistenceErrorLocalization.statusMessage(for: state)
    unlockButton.title = L10n.string("Unlock History")
  }

  @objc private func unlockClicked() {
    onUnlock()
  }
}

private extension Array {
  subscript(safe index: Int) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
