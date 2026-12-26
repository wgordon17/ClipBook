@testable import ClipBook
import AppKit
import CryptoKit
import Foundation
import ImageIO
import os
import SwiftUI
import Testing
import UniformTypeIdentifiers
import WebKit

// These suites touch process-global state (`L10n`, `NSApp` focus/appearance,
// `ImageAssetThumbnailLoader.shared`, `SVGImageRenderer.shared`, `ImageDragFiles`).
extension SharedProcessStateTests {
    @Suite(.serialized)
    struct RowBuilderAndFormattingTests {
        @Test
        func historyTableRowBuilderGroupingAndDST() throws {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))

            let now = Date()
            let todayStart = calendar.startOfDay(for: now)
            let yesterdayDate = try #require(calendar.date(byAdding: .day, value: -1, to: todayStart)).addingTimeInterval(3600)
            let olderDate = try #require(calendar.date(byAdding: .day, value: -10, to: todayStart)).addingTimeInterval(3600)

            // DST spring-forward in America/New_York on 2026-03-08.
            let dstComponents = DateComponents(year: 2026, month: 3, day: 8, hour: 1, minute: 30)
            let dstBeforeJump = try #require(calendar.date(from: dstComponents))
            let dstAfterJump = dstBeforeJump.addingTimeInterval(3 * 3600)

            let pinnedFav = ClipboardItem.fixture(
                kind: .text,
                text: "Pinned Favorite",
                copiedAt: olderDate,
                isFavorite: true,
                favoriteOrder: 0
            )
            let todayItem = ClipboardItem.fixture(
                kind: .text,
                text: "Today Item",
                copiedAt: todayStart.addingTimeInterval(600)
            )
            let yesterdayItem = ClipboardItem.fixture(
                kind: .text,
                text: "Yesterday Item",
                copiedAt: yesterdayDate
            )
            let dstItem1 = ClipboardItem.fixture(
                kind: .text,
                text: "DST Early",
                copiedAt: dstAfterJump
            )
            let dstItem2 = ClipboardItem.fixture(
                kind: .text,
                text: "DST Late",
                copiedAt: dstBeforeJump
            )

            // 00:30 the day after the jump is inside 24 hours of the start of the 23-hour day before it.
            let nextDayComponents = DateComponents(year: 2026, month: 3, day: 9, hour: 0, minute: 30)
            let dstNextDay = ClipboardItem.fixture(
                kind: .text,
                text: "DST Next Day",
                copiedAt: try #require(calendar.date(from: nextDayComponents))
            )

            let rows = HistoryTableRowBuilder.build(
                from: [pinnedFav, todayItem, yesterdayItem, dstNextDay, dstItem1, dstItem2],
                groupPinnedFavorites: true,
                calendar: calendar
            )

            let favoritesHeader = L10n.string("Favorites")
            let todayHeader = L10n.string("Today")
            let yesterdayHeader = L10n.string("Yesterday")

            #expect(rows.count == 11)
            #expect(rows[0] == .sectionHeader(favoritesHeader))
            #expect(rows[1] == .item(pinnedFav, itemIndex: 0))
            #expect(rows[2] == .sectionHeader(todayHeader))
            #expect(rows[3] == .item(todayItem, itemIndex: 1))
            #expect(rows[4] == .sectionHeader(yesterdayHeader))
            #expect(rows[5] == .item(yesterdayItem, itemIndex: 2))

            guard case .sectionHeader(let nextDayTitle) = rows[6], case .sectionHeader(let jumpDayTitle) = rows[8] else {
                Issue.record("Expected a section header for each of the two days around the DST jump")
                return
            }
            #expect(!nextDayTitle.isEmpty)
            #expect(!jumpDayTitle.isEmpty)
            #expect(nextDayTitle != jumpDayTitle)
            #expect(![nextDayTitle, jumpDayTitle].contains(todayHeader))
            #expect(![nextDayTitle, jumpDayTitle].contains(yesterdayHeader))
            #expect(rows[7] == .item(dstNextDay, itemIndex: 3))
            #expect(rows[9] == .item(dstItem1, itemIndex: 4))
            #expect(rows[10] == .item(dstItem2, itemIndex: 5))
        }

        @Test
        func searchMatchHighlighterDiacritics() {
            let text = "Café résumé naïve CAFÉ"
            let font = NSFont.systemFont(ofSize: 13)
            let baseColor = NSColor.labelColor
            let attributed = HistorySearchMatchHighlighter.attributedString(
                text: text,
                font: font,
                textColor: baseColor,
                searchQuery: "cafe"
            )

            let nsText = text as NSString
            let firstCafeRange = nsText.range(of: "Café")
            let secondCafeRange = nsText.range(of: "CAFÉ")
            let resumeRange = nsText.range(of: "résumé")

            let firstColor = attributed.attribute(.foregroundColor, at: firstCafeRange.location, effectiveRange: nil) as? NSColor
            let secondColor = attributed.attribute(.foregroundColor, at: secondCafeRange.location, effectiveRange: nil) as? NSColor
            let resumeColor = attributed.attribute(.foregroundColor, at: resumeRange.location, effectiveRange: nil) as? NSColor

            #expect(firstColor == .systemBlue)
            #expect(secondColor == .systemBlue)
            #expect(resumeColor == baseColor)
        }

        @Test
        @MainActor
        func maskStyleRespectsHidesSensitiveContentFlag() throws {
            TestSupport.ensureAppKitInitialized()
            let view = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
            let baseFont = NSFont.systemFont(ofSize: 14, weight: .regular)
            let literalBullets = "Prefix ●●●●●●●● Suffix"
            let nsLiteral = literalBullets as NSString
            let bulletRange = nsLiteral.range(of: "●●●●●●●●")

            let unmaskedAttr = NSMutableAttributedString(
                string: literalBullets,
                attributes: [.font: baseFont, .foregroundColor: NSColor.secondaryLabelColor]
            )
            HistoryPreviewSymbolAppearance.applyMaskStyle(
                to: unmaskedAttr,
                text: literalBullets,
                font: baseFont,
                in: view,
                hidesSensitiveContent: false
            )
            let unmaskedFont = try #require(unmaskedAttr.attribute(.font, at: bulletRange.location, effectiveRange: nil) as? NSFont)
            #expect(abs(unmaskedFont.pointSize - baseFont.pointSize) < 0.01)

            let maskedAttr = NSMutableAttributedString(
                string: literalBullets,
                attributes: [.font: baseFont, .foregroundColor: NSColor.secondaryLabelColor]
            )
            HistoryPreviewSymbolAppearance.applyMaskStyle(
                to: maskedAttr,
                text: literalBullets,
                font: baseFont,
                in: view,
                hidesSensitiveContent: true
            )
            let maskedFont = try #require(maskedAttr.attribute(.font, at: bulletRange.location, effectiveRange: nil) as? NSFont)
            let expectedMaskSize = baseFont.pointSize * 0.42
            #expect(abs(maskedFont.pointSize - expectedMaskSize) < 0.01)
            let kern = maskedAttr.attribute(.kern, at: bulletRange.location, effectiveRange: nil) as? CGFloat
            #expect(kern != nil && (kern ?? 0) > 0)
        }

        @Test
        func anUnquotedAttributeValueEndsBeforeTheSlashOfASelfClosingTag() throws {
            let baseURL = try #require(URL(string: "https://example.com/articles/post"))
            let html = "<head><link rel=icon href=/favicon.png/><meta property=og:image content=/cover.png/></head>"

            let metadata = LinkPreviewHTMLParser.parse(html: html, baseURL: baseURL)

            #expect(metadata.faviconURLs.map(\.absoluteString).first == "https://example.com/favicon.png")
            #expect(metadata.imageURL?.absoluteString == "https://example.com/cover.png")
        }

        @Test
        func linkPreviewHTMLParserMetadataAndEntities() throws {
            let baseURL = try #require(URL(string: "https://example.com/articles/post"))
            let html = """
            <html>
            <head>
              <title>Fallback &amp; Title</title>
              <meta property="og:title" content="Tom &amp; Jerry&nbsp;&mdash;&nbsp;Official &rsquo;Site&rsquo; &copy; 2026 &amp; more">
              <meta name="twitter:description" content="A &quot;classic&quot; show &amp; tell with bare &amp; ampersand">
              <meta property="og:image" content="/assets/preview.png">
              <link rel="shortcut icon" href="/old.ico" type="image/x-icon">
              <link rel="icon" href="/favicon-custom.png">
              <link rel="apple-touch-icon" href="/apple-touch.png">
            </head>
            </html>
            """

            let metadata = LinkPreviewHTMLParser.parse(html: html, baseURL: baseURL)
            #expect(metadata.title == "Tom & Jerry \u{2014} Official \u{2019}Site\u{2019} \u{00A9} 2026 & more")
            #expect(metadata.description == "A \"classic\" show & tell with bare & ampersand")
            #expect(metadata.imageURL?.absoluteString == "https://example.com/assets/preview.png")

            let faviconStrings = metadata.faviconURLs.map(\.absoluteString)
            #expect(faviconStrings.count >= 4)
            #expect(faviconStrings[0] == "https://example.com/apple-touch.png")
            #expect(faviconStrings[1] == "https://example.com/favicon-custom.png")
            #expect(faviconStrings[2] == "https://example.com/old.ico")

            let fallbackHTML = """
            <html><head><title>Bare &amp; Simple &nbsp; Title</title></head></html>
            """
            let fallbackMeta = LinkPreviewHTMLParser.parse(html: fallbackHTML, baseURL: baseURL)
            #expect(fallbackMeta.title == "Bare & Simple Title")
        }
    }

    @Suite(.serialized)
    struct ViewsDialogsAndWindowsTests {
        private static let rowFrame = NSRect(x: 0, y: 0, width: 480, height: HistoryRow.height)

        @MainActor
        private static func labels(of row: NSView) -> [HistoryFixedTextColorLabel] {
            row.layoutSubtreeIfNeeded()
            return collectLabels(in: row)
        }

        @Test
        @MainActor
        func linkRowMasksASensitiveURLOnLineTwo() throws {
            TestSupport.ensureAppKitInitialized()
            let secretToken = ["sk", "-", String(repeating: "aB3dE5fG", count: 4)].joined()
            let secretURLString = "https://api.example.com/v1/auth?token=\(secretToken)"
            let item = ClipboardItem.fixture(
                kind: .link,
                title: "Production Webhook",
                text: secretURLString,
                sensitivity: .sensitive
            )
            let preview = LinkPreview(
                url: try #require(URL(string: secretURLString)),
                title: "Webhook Dashboard",
                description: "Internal portal",
                image: NSImage(size: NSSize(width: 80, height: 40)),
                favicon: NSImage(size: NSSize(width: 16, height: 16))
            )

            let row = HistoryItemRowLinkView(frame: Self.rowFrame)
            row.configureForTest(item: item, linkPreview: preview, showsLinkPreview: true)

            let labels = Self.labels(of: row)
            #expect(labels.contains { $0.text == "Production Webhook" })
            #expect(!labels.contains { $0.text.contains(secretToken) })
            #expect(labels.contains { $0.text.contains(SensitiveContent.inlineMask) })
        }

        @Test
        @MainActor
        func reusedLinkRowShowsLiteralBulletsAsTheyAre() throws {
            TestSupport.ensureAppKitInitialized()
            let sensitiveItem = ClipboardItem.fixture(
                kind: .link,
                title: "Production Webhook",
                text: "https://api.example.com/v1/auth?token=sk-secret-token-value",
                sensitivity: .sensitive
            )
            let bulletItem = ClipboardItem.fixture(
                kind: .link,
                title: "Bullet Doc",
                text: "https://example.com/●●●●●●●●",
                sensitivity: .notSensitive
            )

            let row = HistoryItemRowLinkView(frame: Self.rowFrame)
            row.configureForTest(item: sensitiveItem, showsLinkPreview: true)
            row.prepareForReuse()
            row.configureForTest(item: bulletItem, quickPasteIndex: 2, showsLinkPreview: true)

            let secondLineLabel = try #require(Self.labels(of: row).first { $0.text.contains("●●●●●●●●") })
            #expect(!secondLineLabel.hidesSensitiveContent)
        }

        @Test
        @MainActor
        func emailRowMasksASensitiveAddress() {
            TestSupport.ensureAppKitInitialized()
            let item = ClipboardItem.fixture(
                kind: .email,
                title: "Root Contact",
                text: "security-admin@example.com",
                sensitivity: .sensitive
            )

            let row = HistoryItemRowEmailView(frame: Self.rowFrame)
            row.configureForTest(item: item)

            let labels = Self.labels(of: row)
            #expect(labels.contains { $0.text == "Root Contact" })
            #expect(!labels.contains { $0.text.contains("security-admin@example.com") })
            #expect(labels.contains { $0.text.contains(SensitiveContent.inlineMask) })
        }

        /// A toolbar with its search item built, and a delegate that records what the toolbar reports.
        @MainActor
        private static func makeSearchToolbar() throws -> (toolbar: HistoryToolbar, delegate: ToolbarDelegateSpy, searchView: NSView) {
            let toolbar = HistoryToolbar()
            let delegate = ToolbarDelegateSpy()
            toolbar.delegate = delegate
            let searchItem = try #require(
                toolbar.toolbar(
                    toolbar.makeToolbar(),
                    itemForItemIdentifier: NSToolbarItem.Identifier("HistoryToolbarSearch"),
                    willBeInsertedIntoToolbar: true
                )
            )
            return (toolbar, delegate, try #require(searchItem.view))
        }

        @Test
        @MainActor
        func historyToolbarSuggestionSelectionAndRanking() throws {
            TestSupport.ensureAppKitInitialized()
            let tagPrefix = ClipBook.Tag(id: 1, name: "SwiftUI", color: "#3B84ED")
            let tagInfix = ClipBook.Tag(id: 2, name: "RxSwift", color: "#E03E3E")
            let sourceApp = HistorySourceApplication(name: "Swift Playgrounds", bundleIdentifier: "com.apple.Playgrounds")

            let suggestions = SearchSuggestionProvider.suggestions(
                for: "swift",
                tags: [tagInfix, tagPrefix],
                sourceApplications: [sourceApp],
                activeKinds: []
            )
            #expect(suggestions.count == 3)
            #expect(suggestions[0].token.kind == .sourceApplication(sourceApp.id))
            #expect(suggestions[1].token.kind == .tag(tagPrefix.id))
            #expect(suggestions[2].token.kind == .tag(tagInfix.id))

            let (toolbar, delegate, _) = try Self.makeSearchToolbar()
            let onSelect = try #require(toolbar.suggestionsPopup.onSelect)
            onSelect(suggestions[1])
            #expect(delegate.selectedTags.map(\.0) == [tagPrefix.id])
            #expect(delegate.selectedTags.map(\.1) == [true])
            #expect(toolbar.searchField.tokens.contains { $0.kind == .tag(tagPrefix.id) })
        }

        @Test
        @MainActor
        func searchTokenFieldChipNavigation() throws {
            TestSupport.ensureAppKitInitialized()
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 80),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            defer { window.orderOut(nil) }

            let (toolbar, _, searchView) = try Self.makeSearchToolbar()
            searchView.frame = NSRect(x: 0, y: 0, width: 360, height: 52)
            window.contentView?.addSubview(searchView)

            let field = toolbar.searchField
            field.setTokens([
                SearchToken(kind: .contentType(.links), title: "Link", image: nil),
                SearchToken(kind: .contentType(.images), title: "Image", image: nil)
            ])
            field.text = ""
            field.layoutSubtreeIfNeeded()

            #expect(field.control(NSControl(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveLeft(_:))))
            #expect(field.selectedChipIndex == 1)

            // Left arrow (keyCode 123) selects chip 0.
            field.keyDown(with: try TestSupport.keyDownEvent(keyCode: 123, windowNumber: window.windowNumber))
            #expect(field.selectedChipIndex == 0)

            // Right arrow (keyCode 124) moves from chip 0 to chip 1, then back to the text field.
            let rightArrow = try TestSupport.keyDownEvent(keyCode: 124, windowNumber: window.windowNumber)
            field.keyDown(with: rightArrow)
            #expect(field.selectedChipIndex == 1)

            field.keyDown(with: rightArrow)
            #expect(field.selectedChipIndex == nil)
        }

        @MainActor
        private static func allItems(in menu: NSMenu) -> [NSMenuItem] {
            menu.items.flatMap { [$0] + ($0.submenu.map(allItems(in:)) ?? []) }
        }

        /// The preview's "More actions" menu for a stored rich text item, with the full context
        /// menu it is built from and a count of how often the preview was dismissed.
        @MainActor
        private final class PreviewMenuFixture {
            let harness: TestCoordinatorHarness
            let item = ClipboardItem.fixture(kind: .richText, text: "Bold Text", html: "<b>Bold Text</b>")
            let viewController: HistoryContentViewController
            let contextMenuBuilder: HistoryItemContextMenu
            private(set) var dismissCount = 0
            private(set) var previewMenuBuilder: ItemPreviewActionsMenu!
            /// Built once: building the menu again forgets the actions of the one before.
            private(set) var previewMenuItems: [NSMenuItem] = []

            init() throws {
                TestSupport.ensureAppKitInitialized()
                harness = try TestSupport.makeTestCoordinator()
                try harness.seedHistory([item])
                viewController = HistoryContentViewController(model: harness.model, coordinator: harness.coordinator)
                contextMenuBuilder = HistoryItemContextMenu(
                    target: viewController,
                    availableTags: [],
                    preferences: harness.model.preferences
                )
                previewMenuBuilder = ItemPreviewActionsMenu(
                    makeItemMenu: { [contextMenuBuilder] in contextMenuBuilder.makeMenu(for: $0) },
                    dismissPreview: { [unowned self] in dismissCount += 1 }
                )
                previewMenuItems = ViewsDialogsAndWindowsTests.allItems(in: previewMenuBuilder.makeMenu(for: item))
            }

            /// Every item of the full context menu.
            var fullMenuItems: [NSMenuItem] {
                ViewsDialogsAndWindowsTests.allItems(in: contextMenuBuilder.makeMenu(for: item))
            }

            /// The item of the preview menu that shows the same title as the item of the full menu with `action`.
            func previewItem(forFullMenuAction action: Selector) throws -> NSMenuItem {
                let title = try #require(fullMenuItems.first { $0.action == action }).title
                return try #require(previewMenuItems.first { $0.title == title })
            }

            func cleanup() {
                TestSupport.drainDelayedPerforms([viewController] + viewController.children)
                harness.cleanup()
            }
        }

        @Test
        @MainActor
        func previewActionsMenuDropsPasteAndCopyActionsAndKeepsTheRest() throws {
            let fixture = try PreviewMenuFixture()
            defer { fixture.cleanup() }

            let droppedActions = [
                #selector(HistoryContentViewController.pasteMenuItem(_:)),
                #selector(HistoryContentViewController.pastePlainTextMenuItem(_:)),
                #selector(HistoryContentViewController.copyMenuItem(_:)),
                #selector(HistoryContentViewController.copyPlainTextMenuItem(_:))
            ]
            let droppedTitles = fixture.fullMenuItems.filter { $0.action.map(droppedActions.contains) == true }.map(\.title)
            #expect(!droppedTitles.isEmpty, "The full context menu should offer the actions the preview leaves out")

            let previewTitles = fixture.previewMenuItems.map(\.title)
            #expect(previewTitles.contains { !$0.isEmpty })
            for title in droppedTitles {
                #expect(!previewTitles.contains(title), "\(title) should not be in the preview menu")
            }
        }

        @Test
        @MainActor
        func previewActionsThatOpenASheetDismissThePreviewAndInPlaceActionsDoNot() throws {
            let fixture = try PreviewMenuFixture()
            defer { fixture.cleanup() }

            let sheetAction = try fixture.previewItem(forFullMenuAction: #selector(HistoryContentViewController.deleteMenuItem(_:)))
            let inPlaceAction = try fixture.previewItem(forFullMenuAction: #selector(HistoryContentViewController.sensitiveMenuItem(_:)))

            NSApp.sendAction(try #require(inPlaceAction.action), to: inPlaceAction.target, from: inPlaceAction)
            #expect(fixture.dismissCount == 0)

            NSApp.sendAction(try #require(sheetAction.action), to: sheetAction.target, from: sheetAction)
            #expect(fixture.dismissCount == 1)
        }

        /// The preview masks only an item found to hold a secret, so a secret far into a long item has
        /// to make the item count as holding one.
        @Test(arguments: [3_000, 50_000])
        @MainActor
        func previewMasksASecretWhereverItIs(offset: Int) {
            TestSupport.ensureAppKitInitialized()
            let token = ["ghp", "_", "1234567890abcdefghijklmnopqrstuvwxyzAB"].joined()
            let controller = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .text, text: String(repeating: "a", count: offset) + " " + token + " end"),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([controller]) }
            _ = controller.view

            func textViews(in view: NSView) -> [NSTextView] {
                ((view as? NSTextView).map { [$0] } ?? []) + view.subviews.flatMap(textViews(in:))
            }
            let shown = textViews(in: controller.view).map(\.string).joined()
            #expect(!shown.isEmpty)
            #expect(!shown.contains(token))
        }

        /// A row for every file in one Auto Layout engine took memory with the square of the number
        /// of files, so an item of a few thousand files froze the app as soon as it was previewed.
        @Test
        @MainActor
        func previewOfThousandsOfFilesBuildsOnlyTheRowsInView() throws {
            TestSupport.ensureAppKitInitialized()
            let filePaths = (0..<5_000).map { "/Users/alice/Documents/Archive/folder-\($0 % 17)/report-\($0).pdf" }
            let controller = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .file, text: nil, filePaths: filePaths),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentViewController = controller
            defer { TestSupport.tearDownWindow(window, keepingAlive: [controller]) }
            window.layoutIfNeeded()

            func descendants(of view: NSView) -> [NSView] {
                view.subviews.flatMap { [$0] + descendants(of: $0) }
            }
            let views = descendants(of: controller.view)
            let fileList = try #require(views.compactMap { $0 as? ItemPreviewFileListView }.first)
            #expect(fileList.numberOfRows == filePaths.count)
            #expect(fileList.frame.height > 5_000 * ItemPreviewFileListView.rowContentHeight)

            let rowViews = views.compactMap { $0 as? ItemPreviewFileListRowView }
            #expect(!rowViews.isEmpty)
            #expect(rowViews.count < 100)
            #expect(views.count < 1_000)
        }

        @Test
        @MainActor
        func itemPreviewFileListHandlesEmptySingleMultiRowHeightsAndRowReconfiguration() throws {
            TestSupport.ensureAppKitInitialized()

            try TestSupport.withTemporaryDirectory { tempDir in
                let existingFile = tempDir.appendingPathComponent("sample.txt")
                try Data("hello".utf8).write(to: existingFile)
                let missingDir = tempDir.appendingPathComponent("nested")
                let missingFile = missingDir.appendingPathComponent("missing.pdf")

                let frame = NSRect(x: 0, y: 0, width: 400, height: 300)

                // Empty filePaths
                let emptyList = ItemPreviewFileListView(filePaths: [], frame: frame)
                #expect(emptyList.numberOfRows == 0)
                #expect(emptyList.numberOfRows(in: emptyList) == 0)

                // Single-row height includes both top and bottom edgeInset
                let singleList = ItemPreviewFileListView(filePaths: [existingFile.path], frame: frame)
                #expect(singleList.numberOfRows == 1)
                #expect(
                    singleList.tableView(singleList, heightOfRow: 0)
                        == ItemPreviewFileListView.edgeInset + ItemPreviewFileListView.rowContentHeight + ItemPreviewFileListView.edgeInset
                )
                #expect(!singleList.tableView(singleList, shouldSelectRow: 0))

                // Multi-row heights: edgeInset on first/last outer edges, rowSpacing / 2 between rows
                let multiList = ItemPreviewFileListView(
                    filePaths: [existingFile.path, missingFile.path, existingFile.path],
                    frame: frame
                )
                let halfSpacing = ItemPreviewFileListView.rowSpacing / 2
                #expect(
                    multiList.tableView(multiList, heightOfRow: 0)
                        == ItemPreviewFileListView.edgeInset + ItemPreviewFileListView.rowContentHeight + halfSpacing
                )
                #expect(
                    multiList.tableView(multiList, heightOfRow: 1)
                        == halfSpacing + ItemPreviewFileListView.rowContentHeight + halfSpacing
                )
                #expect(
                    multiList.tableView(multiList, heightOfRow: 2)
                        == halfSpacing + ItemPreviewFileListView.rowContentHeight + ItemPreviewFileListView.edgeInset
                )

                @MainActor
                func assertRow(
                    _ row: ItemPreviewFileListRowView,
                    height: CGFloat,
                    fileName: String,
                    directoryPath: String,
                    fullPath: String,
                    isTemplateIcon: Bool,
                    topPadding: CGFloat,
                    sourceLocation: SourceLocation = #_sourceLocation
                ) throws {
                    row.frame = NSRect(x: 0, y: 0, width: 400, height: height)
                    row.layoutSubtreeIfNeeded()
                    let icon = try #require(
                        row.subviews.compactMap { $0 as? NSImageView }.first,
                        sourceLocation: sourceLocation
                    )
                    let fields = row.subviews.compactMap { $0 as? NSTextField }
                    #expect(fields.count == 2, sourceLocation: sourceLocation)
                    #expect(fields[0].stringValue == fileName, sourceLocation: sourceLocation)
                    #expect(fields[1].stringValue == directoryPath, sourceLocation: sourceLocation)
                    #expect(row.toolTip == fullPath, sourceLocation: sourceLocation)
                    #expect(icon.image != nil, sourceLocation: sourceLocation)
                    #expect(icon.image?.isTemplate == isTemplateIcon, sourceLocation: sourceLocation)
                    #expect(icon.frame.minY == topPadding, sourceLocation: sourceLocation)
                }

                // Existing vs missing file configuration (icon, labels, tooltip)
                let column = multiList.tableColumns.first
                let existingRow = try #require(
                    multiList.tableView(multiList, viewFor: column, row: 0) as? ItemPreviewFileListRowView
                )
                try assertRow(
                    existingRow,
                    height: multiList.tableView(multiList, heightOfRow: 0),
                    fileName: "sample.txt",
                    directoryPath: tempDir.path,
                    fullPath: existingFile.path,
                    isTemplateIcon: false,
                    topPadding: ItemPreviewFileListView.edgeInset
                )

                let missingRow = try #require(
                    multiList.tableView(multiList, viewFor: column, row: 1) as? ItemPreviewFileListRowView
                )
                try assertRow(
                    missingRow,
                    height: multiList.tableView(multiList, heightOfRow: 1),
                    fileName: "missing.pdf",
                    directoryPath: missingDir.path,
                    fullPath: missingFile.path,
                    isTemplateIcon: true,
                    topPadding: halfSpacing
                )

                // Recycled row reconfiguration updates labels, tooltip, icon, and topPadding layout
                existingRow.configure(filePath: missingFile.path, topPadding: halfSpacing)
                try assertRow(
                    existingRow,
                    height: multiList.tableView(multiList, heightOfRow: 1),
                    fileName: "missing.pdf",
                    directoryPath: missingDir.path,
                    fullPath: missingFile.path,
                    isTemplateIcon: true,
                    topPadding: halfSpacing
                )

                existingRow.configure(filePath: existingFile.path, topPadding: ItemPreviewFileListView.edgeInset)
                try assertRow(
                    existingRow,
                    height: multiList.tableView(multiList, heightOfRow: 0),
                    fileName: "sample.txt",
                    directoryPath: tempDir.path,
                    fullPath: existingFile.path,
                    isTemplateIcon: false,
                    topPadding: ItemPreviewFileListView.edgeInset
                )
            }
        }

        @Test
        @MainActor
        func itemPreviewDialogSavesEditedText() throws {
            TestSupport.ensureAppKitInitialized()

            let item = ClipboardItem.fixture(kind: .richText, text: "Bold Text", html: "<b>Bold Text</b>")
            var saved: [(ClipboardItem, String)] = []
            let controller = ItemPreviewDialogController(
                item: item,
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([controller]) }
            controller.onSave = { saved.append(($0, $1)) }
            _ = controller.view

            // Saving without a change saves nothing and keeps the formatting.
            controller.beginEditing()
            #expect(controller.isEditing)
            controller.saveEditing()
            #expect(!controller.isEditing)
            #expect(saved.isEmpty)
            #expect(controller.item.html == "<b>Bold Text</b>")

            // Restoring the original text leaves nothing to save either.
            controller.beginEditing()
            let textView = try #require(findEditableTextView(in: controller.view))
            #expect(textView.string == "Bold Text")
            textView.string = "Changed"
            controller.restoreEditingText()
            #expect(textView.string == "Bold Text")
            controller.saveEditing()
            #expect(saved.isEmpty)

            // A real edit is saved exactly once, with the new text.
            controller.beginEditing()
            let editor = try #require(findEditableTextView(in: controller.view))
            editor.string = "Edited text"
            controller.saveEditing()
            #expect(!controller.isEditing)
            #expect(saved.count == 1)
            #expect(saved.first?.0.id == item.id)
            #expect(saved.first?.1 == "Edited text")
        }

        @Test
        @MainActor
        func itemPreviewDetailsViewReusesSameShapeSubviewsAndTruncatesDockedListPaths() throws {
            TestSupport.ensureAppKitInitialized()

            let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
            let longText = String(repeating: "x", count: 4_096)
            let textItemA = ClipboardItem.fixture(
                kind: .text,
                text: "Hello world",
                sourceAppName: "Notes",
                sourceBundleIdentifier: "com.apple.Notes",
                copiedAt: baseDate,
                firstCopiedAt: baseDate,
                byteSize: 11,
                copyCount: 1
            )
            let textItemB = ClipboardItem.fixture(
                kind: .text,
                text: longText,
                sourceAppName: "Notes",
                sourceBundleIdentifier: "com.apple.Notes",
                copiedAt: baseDate,
                firstCopiedAt: baseDate,
                byteSize: 4_096,
                copyCount: 2
            )

            let floatingDetails = ItemPreviewDetailsView(item: textItemA, style: .floating)
            floatingDetails.frame = NSRect(x: 0, y: 0, width: 640, height: 80)
            floatingDetails.layoutSubtreeIfNeeded()

            let initialViews = allViewDescendants(in: floatingDetails)
            let initialStacks = initialViews.compactMap { $0 as? NSStackView }.map(ObjectIdentifier.init)
            let initialTextFields = initialViews.compactMap { $0 as? NSTextField }
            let initialTextFieldIDs = initialTextFields.map(ObjectIdentifier.init)

            let sizeA = ByteCountFormatter.string(fromByteCount: 11, countStyle: .file)
            let sizeB = ByteCountFormatter.string(fromByteCount: 4_096, countStyle: .file)
            let numberFormatter = NumberFormatter()
            numberFormatter.locale = L10n.currentLocale
            numberFormatter.numberStyle = .decimal
            let charsB = try #require(numberFormatter.string(from: 4_096))

            #expect(initialTextFields.contains { $0.stringValue == "11" })
            #expect(initialTextFields.contains { $0.stringValue == sizeA })

            floatingDetails.update(item: textItemB)
            floatingDetails.layoutSubtreeIfNeeded()

            let updatedViews = allViewDescendants(in: floatingDetails)
            let updatedStacks = updatedViews.compactMap { $0 as? NSStackView }.map(ObjectIdentifier.init)
            let updatedTextFields = updatedViews.compactMap { $0 as? NSTextField }
            #expect(!initialStacks.isEmpty)
            #expect(updatedStacks == initialStacks)
            #expect(updatedTextFields.map(ObjectIdentifier.init) == initialTextFieldIDs)
            #expect(updatedTextFields.contains { $0.stringValue == charsB })
            #expect(updatedTextFields.contains { $0.stringValue == sizeB })
            #expect(!updatedTextFields.contains { $0.stringValue == "11" })

            let pathA = "/Users/alice/Documents/Projects/ClipBook/Archive/report-alpha.pdf"
            let pathB = "/Users/alice/Documents/Projects/ClipBook/Archive/report-beta.pdf"
            let expectedPathA = (pathA as NSString).abbreviatingWithTildeInPath
            let expectedPathB = (pathB as NSString).abbreviatingWithTildeInPath

            let singleFileA = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: [pathA],
                copiedAt: baseDate,
                firstCopiedAt: baseDate,
                byteSize: 1_024,
                copyCount: 1
            )
            let singleFileB = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: [pathB],
                copiedAt: baseDate,
                firstCopiedAt: baseDate,
                byteSize: 8_192,
                copyCount: 2
            )
            let multiFile = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: [pathA, pathB],
                copiedAt: baseDate,
                firstCopiedAt: baseDate,
                byteSize: 9_216,
                copyCount: 2
            )

            let dockedDetails = ItemPreviewDetailsView(item: singleFileA, style: .docked)
            dockedDetails.arrangement = .list
            dockedDetails.frame = NSRect(x: 0, y: 0, width: 320, height: 180)
            dockedDetails.layoutSubtreeIfNeeded()

            let pathTitle = L10n.string("Path")
            let dockedFieldsInitial = allViewDescendants(in: dockedDetails).compactMap { $0 as? NSTextField }
            let pathTitleField = try #require(dockedFieldsInitial.first { $0.stringValue == pathTitle })
            let pathRowView = try #require(pathTitleField.superview)
            let fieldsContainer = try #require(pathRowView.superview)
            let initialListRowIDs = fieldsContainer.subviews.map(ObjectIdentifier.init)
            let pathValueField = try #require(
                pathRowView.subviews.compactMap { $0 as? NSTextField }.first { $0 !== pathTitleField }
            )
            #expect(pathValueField.stringValue == expectedPathA)
            #expect(pathValueField.lineBreakMode == .byTruncatingMiddle)

            dockedDetails.update(item: singleFileB)
            dockedDetails.layoutSubtreeIfNeeded()

            #expect(fieldsContainer.subviews.map(ObjectIdentifier.init) == initialListRowIDs)
            #expect(pathValueField.superview === pathRowView)
            #expect(pathValueField.stringValue == expectedPathB)
            #expect(pathValueField.lineBreakMode == .byTruncatingMiddle)
            #expect(pathRowView.toolTip == expectedPathB)

            dockedDetails.update(item: multiFile)
            dockedDetails.layoutSubtreeIfNeeded()

            let multiFields = allViewDescendants(in: dockedDetails).compactMap { $0 as? NSTextField }
            #expect(fieldsContainer.subviews.count == initialListRowIDs.count - 1)
            #expect(!multiFields.contains { $0.stringValue == pathTitle })
            #expect(!multiFields.contains { $0.stringValue.contains("report-") })
            #expect(multiFields.contains { $0.stringValue == L10n.string("Files") })
        }

        // MARK: Schedule of a cron expression

        private static let scheduleText = "0 9 * * *"
        private static let frequentScheduleText = "*/5 * * * *"
        private static let dash = "—"

        private static func schedule(_ text: String) throws -> CronExpression {
            try #require(CronExpression(text))
        }

        private static func scheduleItem(_ text: String = scheduleText, sensitivity: ItemSensitivity? = nil) -> ClipboardItem {
            .fixture(kind: .text, text: text, sensitivity: sensitivity)
        }

        @MainActor
        private static func scheduleController(
            _ item: ClipboardItem,
            presentation: ItemPreviewDialogController.Presentation = .sheet,
            arrangement: ItemPreviewDetailsView.Arrangement = .inline,
            reveals: Bool = false
        ) -> ItemPreviewDialogController {
            TestSupport.ensureAppKitInitialized()
            let controller = ItemPreviewDialogController(
                item: item,
                maximumContentSize: NSSize(width: 1200, height: 900),
                detectsSensitiveContent: true,
                revealsSensitiveContent: reveals,
                presentation: presentation,
                showsPreview: true,
                loadContent: { item, _ in item }
            )
            controller.detailsArrangement = arrangement
            return controller
        }

        /// Puts the controller's view in a window of `size`, held by constraints as a container is: whatever
        /// the view holds on to above the priority a window keeps its size at makes the window grow.
        @MainActor
        private static func host(_ controller: ItemPreviewDialogController, size: NSSize, appearance: NSAppearance.Name = .aqua) -> NSWindow {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: appearance)
            let view = controller.view
            view.translatesAutoresizingMaskIntoConstraints = false
            window.contentView = view
            settle(window)
            return window
        }

        /// `TestSupport.tearDownWindow` asks for the title bar accessories, which a borderless window raises on.
        @MainActor
        private static func tearDownHosted(_ window: NSWindow, _ controller: ItemPreviewDialogController) {
            TestSupport.drainDelayedPerforms([controller])
            window.orderOut(nil)
            window.contentView = nil
            controller.tearDownContent()
        }

        /// The wrapping labels measure themselves in a layout pass and ask for another, so one pass is not enough.
        @MainActor
        private static func settle(_ window: NSWindow) {
            for _ in 0..<3 {
                window.contentView?.needsLayout = true
                window.layoutIfNeeded()
                window.contentView?.layoutSubtreeIfNeeded()
            }
        }

        @MainActor
        private static func contentSize(of window: NSWindow) -> NSSize {
            window.contentRect(forFrameRect: window.frame).size
        }

        /// What the views show or say about themselves: label and text view text, tool tips and accessibility
        /// labels, whether the view is in sight or not.
        @MainActor
        private static func shownStrings(in roots: [NSView]) -> [String] {
            var strings: [String] = []
            for view in roots.flatMap({ allViewDescendants(in: $0) }) {
                if let field = view as? NSTextField {
                    strings += [field.stringValue, field.attributedStringValue.string]
                }
                if let textView = view as? NSTextView {
                    strings.append(textView.string)
                }
                strings += [view.toolTip, view.accessibilityLabel(), view.accessibilityTitle(), view.accessibilityValue() as? String].compactMap { $0 }
            }
            return strings
        }

        /// The words that only a schedule puts on screen.
        @MainActor
        private static func scheduleStrings(_ text: String = scheduleText) throws -> [String] {
            [text, try schedule(text).humanDescription, L10n.string("Schedule"), L10n.string("Next Runs")]
        }

        @MainActor
        private static func showsSchedule(_ strings: [String], _ text: String = scheduleText) throws -> Bool {
            let markers = try scheduleStrings(text)
            return strings.contains { string in markers.contains { string.contains($0) } }
        }

        @MainActor
        private static func detailsView(of controller: ItemPreviewDialogController) throws -> ItemPreviewDetailsView {
            try #require(allViewDescendants(in: controller.view).compactMap { $0 as? ItemPreviewDetailsView }.first)
        }

        @MainActor
        private static func scheduleValueField(in details: NSView) -> NSTextField? {
            let fields = allViewDescendants(in: details).compactMap { $0 as? NSTextField }
            guard let title = fields.first(where: { $0.stringValue == L10n.string("Schedule") }) else {
                return nil
            }
            return title.superview?.subviews.compactMap { $0 as? NSTextField }.first { $0 !== title }
        }

        /// A schedule card as laid out: the four parts that are on screen, and the room above the details.
        private struct CardParts {
            var previewRect: NSRect
            var expression: NSTextField?
            var description: NSTextField?
            var breakdown: NSStackView?
            var nextRuns: NSStackView?
        }

        @MainActor
        private static func cardParts(of controller: ItemPreviewDialogController, cron: CronExpression) -> CardParts {
            let root = controller.view
            let details = allViewDescendants(in: root).first { $0 is ItemPreviewDetailsView }
            let outsideDetails = allViewDescendants(in: root).filter { view in
                !(details.map { view === $0 || view.isDescendant(of: $0) } ?? false)
            }
            func isShown(_ view: NSView) -> Bool {
                view.window != nil && !view.isHiddenOrHasHiddenAncestor
            }
            func enclosingStack(of view: NSView, holding count: Int) -> NSStackView? {
                var current = view.superview
                while let ancestor = current {
                    if let stack = ancestor as? NSStackView, stack.arrangedSubviews.count == count {
                        return stack
                    }
                    current = ancestor.superview
                }
                return nil
            }
            let fields = outsideDetails.compactMap { $0 as? NSTextField }.filter(isShown)
            let detailsTop = details.map { $0.isHidden ? 0 : $0.frame.maxY } ?? 0
            let kindName = cron.fields[0].kind.localizedName
            return CardParts(
                previewRect: NSRect(x: 0, y: detailsTop, width: root.bounds.width, height: root.bounds.height - detailsTop),
                expression: fields.first { $0.stringValue == cron.rawExpression },
                description: fields.first { $0.stringValue == cron.humanDescription },
                breakdown: fields.first { $0.stringValue == kindName }.flatMap { enclosingStack(of: $0, holding: cron.fields.count) },
                nextRuns: fields.first { $0.stringValue == L10n.string("Next Runs") }.flatMap { enclosingStack(of: $0, holding: 4) }
            )
        }

        @MainActor
        private static func frame(of view: NSView, in root: NSView) -> NSRect {
            view.convert(view.bounds, to: root)
        }

        @MainActor
        private static func isWithin(_ view: NSView, _ rect: NSRect, in root: NSView) -> Bool {
            let viewFrame = frame(of: view, in: root)
            return viewFrame.height > 0 && viewFrame.width > 0 && rect.insetBy(dx: -0.5, dy: -0.5).contains(viewFrame)
        }

        @Test(arguments: ["floating", "dockedInline", "dockedList"])
        @MainActor
        func theDetailsShowAScheduleThatFollowsTheEditorAndGivesWayToADashForOtherText(placement: String) throws {
            TestSupport.ensureAppKitInitialized()
            let item = Self.scheduleItem()
            let details = ItemPreviewDetailsView(item: item, style: placement == "floating" ? .floating : .docked)
            if placement == "dockedList" {
                details.arrangement = .list
            }
            details.frame = NSRect(x: 0, y: 0, width: 640, height: 200)
            details.layoutSubtreeIfNeeded()

            func expectValue(_ expected: String, _ step: String) throws {
                details.layoutSubtreeIfNeeded()
                let value = try #require(Self.scheduleValueField(in: details), "\(step)")
                #expect(value.stringValue == expected, "\(step)")
                #expect(value.superview?.toolTip == expected, "\(step)")
            }
            let description = try Self.schedule(Self.scheduleText).humanDescription
            try expectValue(description, "item")

            details.showLength(of: Self.frequentScheduleText)
            try expectValue(try Self.schedule(Self.frequentScheduleText).humanDescription, "edited to another schedule")
            details.showLength(of: "plain words")
            try expectValue(Self.dash, "edited to words")
            // The expression CronExpression reads past a character that the text view marks.
            details.showLength(of: Self.scheduleText + "\u{200B}")
            try expectValue(Self.dash, "edited to hidden characters")

            // An item that is no schedule has no field for the editor to fill.
            details.update(item: Self.scheduleItem("plain words"))
            details.showLength(of: Self.scheduleText)
            #expect(Self.scheduleValueField(in: details) == nil)
            #expect(!(try Self.showsSchedule(Self.shownStrings(in: [details]))))
            details.update(item: item)
            try expectValue(description, "item again")
        }

        @Test
        @MainActor
        func aHiddenItemShowsNoScheduleInTheDetailsAndTheSameItemRevealedDoes() throws {
            TestSupport.ensureAppKitInitialized()
            let item = Self.scheduleItem(sensitivity: .sensitive)
            for style in [ItemPreviewDetailsView.Style.floating, .docked] {
                let details = ItemPreviewDetailsView(item: item, style: style, hidesSensitiveContent: true)
                details.frame = NSRect(x: 0, y: 0, width: 640, height: 200)
                details.layoutSubtreeIfNeeded()
                #expect(!(try Self.showsSchedule(Self.shownStrings(in: [details]))))

                details.update(item: item, hidesSensitiveContent: false)
                details.layoutSubtreeIfNeeded()
                #expect(try Self.showsSchedule(Self.shownStrings(in: [details])))

                details.update(item: item, hidesSensitiveContent: true)
                #expect(!(try Self.showsSchedule(Self.shownStrings(in: [details]))))
                details.update(item: item, hidesSensitiveContent: false)
                details.hideSensitiveContent()
                #expect(!(try Self.showsSchedule(Self.shownStrings(in: [details]))))
            }
        }

        @Test
        @MainActor
        func aSheetNeverShowsTheScheduleOfAHiddenItemWhichItShowsOnceRevealedAndHidesAgain() throws {
            let controller = Self.scheduleController(Self.scheduleItem(sensitivity: .sensitive))
            let accessory = controller.makeCloseAccessory()
            defer { TestSupport.drainDelayedPerforms([controller, accessory]) }
            _ = controller.view
            func strings() -> [String] {
                controller.view.layoutSubtreeIfNeeded()
                accessory.view.layoutSubtreeIfNeeded()
                return Self.shownStrings(in: [controller.view, accessory.view])
            }
            let expression = try Self.schedule(Self.scheduleText)

            #expect(!(try Self.showsSchedule(strings())), "hidden")
            #expect(strings().contains { $0.contains(SensitiveContent.wholeMask) }, "hidden item shows its mask")

            controller.update(item: controller.item, revealsSensitiveContent: true)
            let revealed = strings()
            #expect(revealed.contains(Self.scheduleText), "card shows the expression")
            #expect(revealed.contains(expression.humanDescription), "card shows the description")
            #expect(revealed.contains(L10n.string("Next Runs")))
            #expect(revealed.contains(L10n.string("Schedule")), "details show the field")
            #expect(!revealed.contains { $0.contains(SensitiveContent.wholeMask) })

            controller.update(item: controller.item, revealsSensitiveContent: false)
            #expect(!(try Self.showsSchedule(strings())), "hidden again")
            #expect(strings().contains { $0.contains(SensitiveContent.wholeMask) })
        }

        @Test
        @MainActor
        func aSheetReusedForAVisibleScheduleAHiddenOneAndPlainTextShowsAScheduleOnlyForTheFirst() throws {
            let visible = Self.scheduleItem()
            let hidden = Self.scheduleItem(Self.frequentScheduleText, sensitivity: .sensitive)
            let plain = Self.scheduleItem("plain words")
            let controller = Self.scheduleController(visible)
            let accessory = controller.makeCloseAccessory()
            defer { TestSupport.drainDelayedPerforms([controller, accessory]) }
            _ = controller.view
            func strings() -> [String] {
                controller.view.layoutSubtreeIfNeeded()
                return Self.shownStrings(in: [controller.view, accessory.view])
            }

            #expect(try Self.showsSchedule(strings()))
            controller.update(item: hidden, revealsSensitiveContent: false)
            #expect(!(try Self.showsSchedule(strings())))
            #expect(!(try Self.showsSchedule(strings(), Self.frequentScheduleText)))
            controller.update(item: plain, revealsSensitiveContent: false)
            #expect(!(try Self.showsSchedule(strings())))
            #expect(!(try Self.showsSchedule(strings(), Self.frequentScheduleText)))
            #expect(strings().contains("plain words"))
            controller.update(item: visible, revealsSensitiveContent: false)
            #expect(try Self.showsSchedule(strings()))
        }

        @Test
        @MainActor
        func anItemHiddenWhileItIsBeingEditedLosesItsScheduleFromTheDetailsAtOnce() throws {
            let item = Self.scheduleItem(sensitivity: .sensitive)
            let controller = Self.scheduleController(item, reveals: true)
            defer { TestSupport.drainDelayedPerforms([controller]) }
            _ = controller.view
            controller.beginEditing()
            #expect(controller.isEditing)
            let details = try Self.detailsView(of: controller)
            details.layoutSubtreeIfNeeded()
            #expect(try Self.showsSchedule(Self.shownStrings(in: [details])), "the field is there while the item is shown")

            controller.update(item: item, revealsSensitiveContent: false)

            details.layoutSubtreeIfNeeded()
            #expect(controller.isEditing, "the edit goes on, and the rest of the update waits")
            #expect(!(try Self.showsSchedule(Self.shownStrings(in: [details]))))
            #expect(Self.scheduleValueField(in: details) == nil)
        }

        @Test
        @MainActor
        func theDetailsFollowTheTextInTheEditorWhileAScheduleIsEdited() throws {
            let controller = Self.scheduleController(Self.scheduleItem())
            defer { TestSupport.drainDelayedPerforms([controller]) }
            _ = controller.view
            controller.beginEditing()
            let editor = try #require(findEditableTextView(in: controller.view))
            let details = try Self.detailsView(of: controller)
            details.layoutSubtreeIfNeeded()

            editor.string = Self.frequentScheduleText
            editor.didChangeText()
            #expect(Self.scheduleValueField(in: details)?.stringValue == (try Self.schedule(Self.frequentScheduleText)).humanDescription)
            editor.string = "plain words"
            editor.didChangeText()
            #expect(Self.scheduleValueField(in: details)?.stringValue == Self.dash)
        }

        /// The header the history list holds for `item`, as the store makes it.
        @MainActor
        private static func storedHeader(of item: ClipboardItem) throws -> ClipboardItem {
            try TestSupport.withTemporaryHistoryStore { store, _ in
                try store.saveAndReconcileItem(item, convertingExternalAssets: true)
                let header = try #require(try store.fetchActiveItemHeader(id: item.id))
                #expect(!header.isContentLoaded)
                return header
            }
        }

        @Test(arguments: [
            ("0 9 * * *", true),
            (" 0 9 * * *", true),
            ("\n0 9 * * *\n", true),
            ("\u{200B}0 9 * * *", false),
            ("0 9 * * *\u{200B}", false),
            // The header's preview leaves off the spaces, so it alone would be short enough to be read.
            (String(repeating: " ", count: 300) + "0 9 * * *", false)
        ])
        @MainActor
        func theCardAndTheDetailsOfAnItemKnownByItsHeaderShowTheSameSchedule(text: String, holdsSchedule: Bool) throws {
            TestSupport.ensureAppKitInitialized()
            let loaded = Self.scheduleItem(text)
            let header = try Self.storedHeader(of: loaded)
            for presentation in [ItemPreviewDialogController.Presentation.sheet, .pane] {
                let controller = ItemPreviewDialogController(
                    item: header,
                    maximumContentSize: NSSize(width: 1200, height: 900),
                    detectsSensitiveContent: true,
                    revealsSensitiveContent: false,
                    presentation: presentation,
                    loadContent: { _, _ in loaded }
                )
                defer { TestSupport.drainDelayedPerforms([controller]) }
                _ = controller.view
                func expectAgreement(_ step: String) throws {
                    let shown = Self.shownStrings(in: [controller.view])
                    #expect(shown.contains(L10n.string("Next Runs")) == holdsSchedule, "card, \(step)")
                    #expect((Self.scheduleValueField(in: try Self.detailsView(of: controller)) != nil) == holdsSchedule, "details, \(step)")
                }
                try expectAgreement("opened")
                controller.update(item: Self.scheduleItem("plain words"), revealsSensitiveContent: false)
                #expect(Self.scheduleValueField(in: try Self.detailsView(of: controller)) == nil)
                controller.update(item: header, revealsSensitiveContent: false)
                try expectAgreement("moved back to")
            }
        }

        @Test
        @MainActor
        func theNextRunsMoveOnOnceTheFirstHasPassedAndGoAwayAfterTheLast() throws {
            let expression = "0 9 1 1 * 2098-2099"
            let cron = try Self.schedule(expression)
            let runs = cron.nextRuns(count: 3)
            #expect(runs.count == 2)
            let controller = Self.scheduleController(Self.scheduleItem(expression))
            defer { TestSupport.drainDelayedPerforms([controller]) }
            _ = controller.view
            let caption = try #require(
                allViewDescendants(in: controller.view).compactMap { $0 as? NSTextField }
                    .first { $0.stringValue == L10n.string("Next Runs") }
            )
            let list = try #require(caption.superview as? NSStackView)
            func shownRuns() -> [String] {
                list.arrangedSubviews.compactMap { $0 as? NSTextField }
                    .filter { $0 !== caption && !$0.isHidden }.map(\.stringValue)
            }
            let initial = shownRuns()
            #expect(initial.count == 2)

            controller.refreshCronNextRuns(after: runs[0].addingTimeInterval(1))
            #expect(shownRuns() == [initial[1]])
            #expect(!list.isHidden)
            controller.refreshCronNextRuns(after: runs[1].addingTimeInterval(1))
            #expect(list.isHidden)
        }

        /// Cron runs on days that match either day field, unless one of them starts with `*`. Then both have to match.
        @Test(arguments: [
            // From December 2026 on, a Monday that is day 1, 11, 21 or 31 of its month.
            (
                expression: "0 9 */10 * 1",
                description: "At 9:00 AM, on days 1, 11, 21, and 31 of the month, only on Monday",
                runs: [[2026, 12, 21], [2027, 1, 11], [2027, 2, 1]]
            ),
            // The Mondays of December 2026, and the 15th, which is a Tuesday.
            (
                expression: "0 9 15 * 1",
                description: "At 9:00 AM, on day 15 of the month or on Monday",
                runs: [[2026, 12, 7], [2026, 12, 14], [2026, 12, 15]]
            )
        ])
        @MainActor
        func theCardAndTheDetailsFollowCronsRuleForTwoDayFields(expression: String, description: String, runs: [[Int]]) throws {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            func date(_ day: [Int], hour: Int) throws -> Date {
                try #require(calendar.date(from: DateComponents(year: day[0], month: day[1], day: day[2], hour: hour)))
            }
            let controller = Self.scheduleController(Self.scheduleItem(expression))
            defer { TestSupport.drainDelayedPerforms([controller]) }
            _ = controller.view

            controller.refreshCronNextRuns(after: try date([2026, 12, 1], hour: 0))

            #expect(Self.scheduleValueField(in: try Self.detailsView(of: controller))?.stringValue == description)
            let fields = allViewDescendants(in: controller.view).compactMap { $0 as? NSTextField }
            #expect(fields.filter { $0.stringValue == description }.count == 2, "the card and the details")
            let caption = try #require(fields.first { $0.stringValue == L10n.string("Next Runs") })
            let formatter = DateFormatter()
            formatter.locale = L10n.currentLocale
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            let shown = try #require(caption.superview as? NSStackView).arrangedSubviews
                .compactMap { $0 as? NSTextField }.filter { $0 !== caption }.map(\.stringValue)
            let expected = try runs.map { formatter.string(from: try date($0, hour: 9)) }
            #expect(shown == expected)
        }

        /// The clock can be ahead when the card opens, so that its last run seems to have passed.
        @Test
        @MainActor
        func theNextRunsAppearWhenTheClockGoesBackBeforeTheLastOne() throws {
            let expression = "0 9 1 1 * 2020"
            #expect(try Self.schedule(expression).nextRuns(count: 1).isEmpty)
            let controller = Self.scheduleController(Self.scheduleItem(expression))
            defer { TestSupport.drainDelayedPerforms([controller]) }
            let window = Self.host(controller, size: controller.windowContentSize)
            defer { Self.tearDownHosted(window, controller) }
            func showsNextRuns() -> Bool {
                Self.settle(window)
                return allViewDescendants(in: controller.view).contains {
                    ($0 as? NSTextField)?.stringValue == L10n.string("Next Runs") && !$0.isHiddenOrHasHiddenAncestor
                }
            }
            #expect(!showsNextRuns())

            controller.refreshCronNextRuns(after: Date(timeIntervalSince1970: 1_560_000_000))

            #expect(showsNextRuns())
        }

        @Test
        @MainActor
        func theNextRunsAreKeptCurrentOnlyWhileTheCardIsOnScreen() throws {
            let expression = "0 9 1 1 * 2098-2099"
            let firstRun = try #require(try Self.schedule(expression).nextRuns(count: 1).first)
            let controller = Self.scheduleController(Self.scheduleItem(expression))
            defer { TestSupport.drainDelayedPerforms([controller]) }
            _ = controller.view
            #expect(controller.cronNextRunsTimer == nil)

            controller.viewWillAppear()
            let timer = try #require(controller.cronNextRunsTimer)
            #expect(timer.isValid)
            #expect(abs(timer.fireDate.timeIntervalSince(firstRun)) < 1)
            // The clock moving on its own lists the runs again.
            NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
            #expect(!timer.isValid)
            #expect(controller.cronNextRunsTimer?.isValid == true)

            controller.update(item: Self.scheduleItem("plain words"), revealsSensitiveContent: false)
            #expect(controller.cronNextRunsTimer == nil, "text has no runs")
            controller.update(item: Self.scheduleItem(expression), revealsSensitiveContent: false)
            #expect(controller.cronNextRunsTimer?.isValid == true, "a new card starts its own")
            controller.viewDidDisappear()
            #expect(controller.cronNextRunsTimer == nil)
            NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
            #expect(controller.cronNextRunsTimer == nil)
        }

        @Test
        @MainActor
        func theCardGetsItsPartsBackWhenThePaneGrows() throws {
            let expression = "0 0/15 8-18 ? * MON-FRI 2099"
            let cron = try Self.schedule(expression)
            let controller = Self.scheduleController(Self.scheduleItem(expression), presentation: .pane)
            controller.showsDetails = false
            defer { TestSupport.drainDelayedPerforms([controller]) }
            let window = Self.host(controller, size: NSSize(width: 800, height: 400))
            defer { Self.tearDownHosted(window, controller) }
            func breakdownWidths() throws -> [CGFloat] {
                try #require(Self.cardParts(of: controller, cron: cron).breakdown).arrangedSubviews.map(\.frame.width)
            }
            let initial = try breakdownWidths()

            window.setContentSize(NSSize(width: 220, height: 120))
            Self.settle(window)
            #expect(Self.contentSize(of: window) == NSSize(width: 220, height: 120))
            #expect(Self.cardParts(of: controller, cron: cron).breakdown == nil)
            #expect(Self.cardParts(of: controller, cron: cron).nextRuns == nil)

            window.setContentSize(NSSize(width: 800, height: 400))
            Self.settle(window)
            #expect(Self.cardParts(of: controller, cron: cron).nextRuns != nil)
            let restored = try breakdownWidths()
            #expect(zip(initial, restored).allSatisfy { abs($0 - $1) < 1 }, "\(initial) became \(restored)")
        }

        @Test
        @MainActor
        func theDetailsGetTheScheduleWhenThePreviewIsTurnedOnAndLoadsTheText() throws {
            TestSupport.ensureAppKitInitialized()
            let loaded = Self.scheduleItem(" 0 9 * * *")
            let controller = ItemPreviewDialogController(
                item: try Self.storedHeader(of: loaded),
                maximumContentSize: NSSize(width: 1200, height: 900),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                presentation: .pane,
                showsPreview: false,
                loadContent: { _, _ in loaded }
            )
            defer { TestSupport.drainDelayedPerforms([controller]) }
            _ = controller.view
            controller.showsPreview = true
            #expect(Self.shownStrings(in: [controller.view]).contains(L10n.string("Next Runs")))
            #expect(Self.scheduleValueField(in: try Self.detailsView(of: controller)) != nil)
        }

        @Test
        @MainActor
        func aLanguageChangeWhileAHiddenItemIsEditedDoesNotBringItsScheduleBack() throws {
            let item = Self.scheduleItem(sensitivity: .sensitive)
            let controller = Self.scheduleController(item, reveals: true)
            defer { TestSupport.drainDelayedPerforms([controller]) }
            _ = controller.view
            controller.beginEditing()
            controller.refreshLocalization()
            #expect(Self.scheduleValueField(in: try Self.detailsView(of: controller)) != nil, "shown while revealed")
            controller.update(item: item, revealsSensitiveContent: false)

            controller.refreshLocalization()

            #expect(controller.isEditing)
            #expect(Self.scheduleValueField(in: try Self.detailsView(of: controller)) == nil)
        }

        @Test(arguments: ["0 9 * * *", "0 0/15 8-18 ? * MON-FRI 2099"])
        @MainActor
        func theScheduleCardInASheetShowsAllFourPartsWithoutOverlapOrClipping(expression: String) throws {
            let cron = try Self.schedule(expression)
            let controller = Self.scheduleController(Self.scheduleItem(expression))
            defer { TestSupport.drainDelayedPerforms([controller]) }
            _ = controller.view
            let size = controller.windowContentSize
            let window = Self.host(controller, size: size)
            defer { Self.tearDownHosted(window, controller) }

            #expect(Self.contentSize(of: window) == size, "the sheet keeps its size")
            let parts = Self.cardParts(of: controller, cron: cron)
            let root = controller.view
            let expressionField = try #require(parts.expression)
            let descriptionField = try #require(parts.description)
            let breakdown = try #require(parts.breakdown)
            let nextRuns = try #require(parts.nextRuns)
            let views: [NSView] = [expressionField, descriptionField, breakdown, nextRuns]
            for view in views {
                #expect(Self.isWithin(view, parts.previewRect, in: root), "\(view) is outside the room above the details")
            }
            for (index, view) in views.enumerated() {
                for other in views[(index + 1)...] {
                    #expect(!Self.frame(of: view, in: root).intersects(Self.frame(of: other, in: root)), "\(view) overlaps \(other)")
                }
            }
            let labels = views.flatMap { allViewDescendants(in: $0).compactMap { $0 as? NSTextField } }
            for label in labels {
                #expect(label.frame.height + 0.5 >= label.intrinsicContentSize.height, "\(label.stringValue) is clipped")
            }
            #expect(expressionField.frame.width + 0.5 >= expressionField.intrinsicContentSize.width)
            for label in allViewDescendants(in: breakdown).compactMap({ $0 as? NSTextField }) {
                let room = label.alignmentRect(forFrame: label.frame).size
                let needed = label.attributedStringValue.boundingRect(
                    with: NSSize(width: room.width, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading]
                )
                #expect(label.expansionFrame(withFrame: label.bounds) == .zero, "\(label.stringValue) is cut short")
                #expect(needed.height <= room.height + 0.5, "\(label.stringValue) needs more lines")
            }
            let tokens = Set(breakdown.arrangedSubviews.flatMap { allViewDescendants(in: $0).compactMap { ($0 as? NSTextField)?.stringValue } })
            for field in cron.fields {
                #expect(tokens.contains(field.rawToken) && tokens.contains(field.kind.localizedName))
            }
        }

        enum PaneCase: String, CaseIterable, CustomTestStringConvertible {
            case tallWithListedDetails
            case wideWithInlineDetails
            case tinyWithoutDetails
            case tinyWithInlineDetails

            var testDescription: String { rawValue }

            var size: NSSize {
                switch self {
                case .tallWithListedDetails: NSSize(width: 240, height: 520)
                case .wideWithInlineDetails: NSSize(width: 600, height: 200)
                case .tinyWithoutDetails, .tinyWithInlineDetails: NSSize(width: 220, height: 120)
                }
            }

            var arrangement: ItemPreviewDetailsView.Arrangement {
                self == .tallWithListedDetails ? .list : .inline
            }

            var showsDetails: Bool {
                self != .tinyWithoutDetails
            }
        }

        @Test(arguments: PaneCase.allCases)
        @MainActor
        func theScheduleCardInAPaneKeepsThePaneItsSizeAndGivesWayToTheExpressionAndItsDescription(paneCase: PaneCase) throws {
            let cron = try Self.schedule(Self.scheduleText)
            let controller = Self.scheduleController(Self.scheduleItem(), presentation: .pane, arrangement: paneCase.arrangement)
            controller.showsDetails = paneCase.showsDetails
            defer { TestSupport.drainDelayedPerforms([controller]) }
            let window = Self.host(controller, size: paneCase.size)
            defer { Self.tearDownHosted(window, controller) }

            let contentSize = Self.contentSize(of: window)
            if paneCase == .tinyWithInlineDetails {
                // The details bar alone is taller than this pane, so the card has no room and may ask for
                // none: beyond its bar, the pane is as tall as with the text of an item over its own.
                let bar = controller.detailsHeight(forWidth: paneCase.size.width)
                #expect(bar > paneCase.size.height)
                let text = Self.scheduleController(Self.scheduleItem(Self.scheduleText + "\u{200B}"), presentation: .pane)
                defer { TestSupport.drainDelayedPerforms([text]) }
                let textWindow = Self.host(text, size: paneCase.size)
                defer { Self.tearDownHosted(textWindow, text) }
                let textRoom = Self.contentSize(of: textWindow).height - text.detailsHeight(forWidth: paneCase.size.width)
                #expect(contentSize.width == paneCase.size.width, "the card widens the pane")
                #expect(contentSize.height - bar <= textRoom, "the card makes the pane taller")
            } else {
                #expect(contentSize == paneCase.size, "the pane keeps its size")
            }
            if paneCase == .tinyWithInlineDetails {
                return
            }

            let parts = Self.cardParts(of: controller, cron: cron)
            let root = controller.view
            // Nothing that is shown is cut off, and a part that does not fit is not shown at all.
            for view in [parts.expression, parts.description, parts.breakdown, parts.nextRuns].compactMap({ $0 }) {
                #expect(Self.isWithin(view, parts.previewRect, in: root), "\(view) is cut off")
            }
            #expect(try Self.isWithin(#require(parts.expression), parts.previewRect, in: root), "the expression is missing")
            #expect(try Self.isWithin(#require(parts.description), parts.previewRect, in: root), "the description is missing")
            if paneCase == .tinyWithoutDetails {
                #expect(parts.breakdown == nil, "the breakdown makes way")
                #expect(parts.nextRuns == nil, "the next runs make way")
            }
            if paneCase == .tallWithListedDetails {
                #expect(try #require(parts.breakdown).orientation == .vertical)
                #expect(parts.nextRuns != nil)
            }
        }

        @Test
        @MainActor
        func theScheduleCardInAPaneFollowsTheArrangementOfTheDetails() throws {
            let cron = try Self.schedule(Self.scheduleText)
            let controller = Self.scheduleController(Self.scheduleItem(), presentation: .pane, arrangement: .inline)
            defer { TestSupport.drainDelayedPerforms([controller]) }
            let window = Self.host(controller, size: NSSize(width: 360, height: 520))
            defer { Self.tearDownHosted(window, controller) }
            #expect(try #require(Self.cardParts(of: controller, cron: cron).breakdown).orientation == .horizontal)

            controller.detailsArrangement = .list
            Self.settle(window)
            #expect(try #require(Self.cardParts(of: controller, cron: cron).breakdown).orientation == .vertical)
            controller.detailsArrangement = .inline
            Self.settle(window)
            #expect(try #require(Self.cardParts(of: controller, cron: cron).breakdown).orientation == .horizontal)
        }

        @Test
        @MainActor
        func aLongMinuteListNeitherWidensTheSheetNorTheDetailsAndKeepsItsFullTextInTheToolTip() throws {
            let long = (0..<30).map { String($0 * 2 + 1) }.joined(separator: ",") + " * * * *"
            let longCron = try Self.schedule(long)
            #expect(longCron.humanDescription.count > 100, "the list has to be long for this to mean anything")

            // The details bar sets how wide the sheet is, so a long value may widen it by the cap and no more.
            let shortDetails = ItemPreviewDetailsView(item: Self.scheduleItem(), style: .floating)
            let longDetails = ItemPreviewDetailsView(item: Self.scheduleItem(long), style: .floating)
            #expect(longDetails.preferredWidth - shortDetails.preferredWidth <= 240)
            let shortValue = try #require(Self.scheduleValueField(in: shortDetails))
            let longValue = try #require(Self.scheduleValueField(in: longDetails))
            #expect(longValue.intrinsicContentSize.width > 400, "uncapped, the list would be this wide")
            #expect(longValue.fittingSize.width <= 240 + shortValue.fittingSize.width)

            let wide = Self.scheduleController(Self.scheduleItem(long))
            defer { TestSupport.drainDelayedPerforms([wide]) }
            _ = wide.view
            let window = Self.host(wide, size: wide.windowContentSize)
            defer { Self.tearDownHosted(window, wide) }
            #expect(Self.contentSize(of: window) == wide.windowContentSize, "the sheet keeps its size")
            let value = try #require(Self.scheduleValueField(in: try Self.detailsView(of: wide)))
            #expect(value.stringValue == longCron.humanDescription)
            #expect(value.frame.width < 260)
            #expect(value.superview?.toolTip == longCron.humanDescription)
        }

        private static func makeRuntimeSecret(tag: String) -> String {
            ["sk", "-proj-", tag, "-", String(repeating: "h7J3pQ5w", count: 4)].joined()
        }

        @Test
        @MainActor
        func rowViewsMaskInlineSecretItemTitlesPreserveHumanTitlesHideSensitiveFileDetailsAndSkipFilePreviewCacheWrites() async throws {
            TestSupport.ensureAppKitInitialized()
            let secretToken = Self.makeRuntimeSecret(tag: "row-title")
            #expect(SensitiveContent.shouldEncryptAtRest(.fixture(kind: .text, text: secretToken)))

            // 1. Human title "Production Webhook" stays visible on a .sensitive row while inline secret tokens in itemTitle are masked.
            let humanTitledRow = HistoryItemRowTextView(frame: Self.rowFrame)
            let humanItem = ClipboardItem.fixture(
                kind: .text,
                title: "Production Webhook",
                text: "Secret body \(secretToken)",
                sensitivity: .sensitive
            )
            humanTitledRow.configureForTest(item: humanItem)
            let humanLabels = Self.labels(of: humanTitledRow)
            let webhookLabel = try #require(humanLabels.first { $0.text == "Production Webhook" })
            #expect(!webhookLabel.hidesSensitiveContent)

            let inlineSecretTitleRow = HistoryItemRowTextView(frame: Self.rowFrame)
            let inlineSecretTitleItem = ClipboardItem.fixture(
                kind: .text,
                title: "Webhook \(secretToken)",
                text: "Benign body"
            )
            #expect(SensitiveContent.shouldEncryptAtRest(inlineSecretTitleItem))
            inlineSecretTitleRow.configureForTest(item: inlineSecretTitleItem)
            let maskedTitleLabels = Self.labels(of: inlineSecretTitleRow)
            #expect(!maskedTitleLabels.contains { $0.text.contains(secretToken) })
            let maskedHeaderLabel = try #require(maskedTitleLabels.first { $0.text.contains(SensitiveContent.inlineMask) })
            #expect(maskedHeaderLabel.hidesSensitiveContent)

            // 2. Sensitive single and multi-file rows hide folder/file names/tooltips/preview strip when hidden, and write zero FilePreviewCache files even when revealed!
            try await TestSupport.withTemporaryDirectory { tempDir in
                let cacheDir = tempDir.appendingPathComponent("FilePreviews", isDirectory: true)
                let previewCache = FilePreviewCache(directory: cacheDir)
                let secretFolder = tempDir.appendingPathComponent("VaultFolderAlpha", isDirectory: true)
                try FileManager.default.createDirectory(at: secretFolder, withIntermediateDirectories: true)
                let secretImage1 = secretFolder.appendingPathComponent("secret-card-one.png")
                let secretImage2 = secretFolder.appendingPathComponent("secret-card-two.png")
                let pngData = try TestSupport.makePNGData(pixelWidth: 40, pixelHeight: 40)
                try pngData.write(to: secretImage1)
                try pngData.write(to: secretImage2)
                defer {
                    ImageAssetThumbnailLoader.shared.removeThumbnails(forPath: secretImage1.path)
                    ImageAssetThumbnailLoader.shared.removeThumbnails(forPath: secretImage2.path)
                }

                let singleSensitiveFile = ClipboardItem.fixture(
                    kind: .file,
                    text: nil,
                    filePaths: [secretImage1.path],
                    byteSize: pngData.count,
                    sensitivity: .sensitive
                )
                let fileRow = HistoryItemRowFileView(frame: Self.rowFrame)
                fileRow.filePreviewCache = previewCache
                fileRow.configure(
                    item: singleSensitiveFile,
                    quickPasteIndex: 1,
                    tableWidth: 480,
                    detectsSensitiveContent: true,
                    revealsSensitiveContent: false
                )
                let hiddenFileLabels = Self.labels(of: fileRow)
                #expect(!hiddenFileLabels.contains { $0.text.contains("secret-card-one.png") })
                #expect(!hiddenFileLabels.contains { $0.text.contains("VaultFolderAlpha") })
                let hiddenFileTooltips = allViewDescendants(in: fileRow).compactMap(\.toolTip)
                #expect(!hiddenFileTooltips.contains { $0.contains("secret-card-one") || $0.contains("VaultFolderAlpha") })

                let multiSensitiveFiles = ClipboardItem.fixture(
                    kind: .file,
                    text: nil,
                    filePaths: [secretImage1.path, secretImage2.path],
                    byteSize: pngData.count * 2,
                    sensitivity: .sensitive
                )
                let filesRow = HistoryItemRowFilesView(frame: Self.rowFrame)
                filesRow.filePreviewCache = previewCache
                filesRow.configure(
                    item: multiSensitiveFiles,
                    quickPasteIndex: 1,
                    tableWidth: 480,
                    detectsSensitiveContent: true,
                    revealsSensitiveContent: false
                )
                filesRow.layoutSubtreeIfNeeded()
                let hiddenMultiImageViews = allViewDescendants(in: filesRow)
                    .compactMap { $0 as? NSImageView }
                    .filter { !$0.isHidden && $0.superview != nil }
                let hiddenPreviewStripViews = hiddenMultiImageViews.filter { $0.wantsLayer && $0.layer?.cornerRadius == 4 }
                // Only the type icon box symbols (document symbol + lock badge) are visible; the trailing preview strip is omitted and has zero file-name tooltips.
                let hiddenMultiTooltips = allViewDescendants(in: filesRow).compactMap(\.toolTip)
                #expect(!hiddenMultiTooltips.contains { $0.contains("secret-card") })
                #expect(hiddenMultiImageViews.count <= 2)
                #expect(hiddenPreviewStripViews.isEmpty)

                filesRow.configure(
                    item: multiSensitiveFiles,
                    quickPasteIndex: 1,
                    tableWidth: 480,
                    detectsSensitiveContent: true,
                    revealsSensitiveContent: true
                )
                filesRow.layoutSubtreeIfNeeded()
                let revealedMultiImageViews = allViewDescendants(in: filesRow)
                    .compactMap { $0 as? NSImageView }
                    .filter { !$0.isHidden && $0.superview != nil }
                let revealedPreviewStripViews = revealedMultiImageViews.filter { $0.wantsLayer && $0.layer?.cornerRadius == 4 }
                #expect(revealedPreviewStripViews.count == 2)
                #expect(revealedMultiImageViews.count == hiddenMultiImageViews.count + 2)

                // Revealing the sensitive .file row decodes via in-memory ImageAssetThumbnailLoader without writing anything to FilePreviews/!
                fileRow.configure(
                    item: singleSensitiveFile,
                    quickPasteIndex: 1,
                    tableWidth: 480,
                    detectsSensitiveContent: true,
                    revealsSensitiveContent: true
                )
                fileRow.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(150))
                let cacheEntries = (try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path)) ?? []
                #expect(cacheEntries.isEmpty, "Sensitive .file rows must never write thumbnails or metadata to FilePreviewCache on disk")
            }
        }

        @Test
        @MainActor
        func historyTileViewRendersPlaceholderWhenHiddenAndClearsScreenshotBackToPlaceholderWhenRehidden() async throws {
            TestSupport.ensureAppKitInitialized()
            let secretToken = Self.makeRuntimeSecret(tag: "tile")

            try await TestSupport.withTemporaryDirectory { supportDir in
                let store = GRDBHistoryStore(directory: supportDir, keyProvider: InMemoryDatabaseKeyProvider())
                defer { store.close() }

                let pngData = try TestSupport.makePNGData(pixelWidth: 64, pixelHeight: 48, color: .systemBlue)
                let imageID = UUID()
                let encURL = try store.writeManagedAsset(pngData: pngData, role: .image, clipID: imageID, encrypted: true)
                var item = ClipboardItem.fixture(
                    id: imageID,
                    kind: .image,
                    title: "Key \(secretToken)",
                    text: "OCR \(secretToken)",
                    assetPath: encURL.path,
                    sensitivity: .sensitive
                )
                item.imageWidth = 64
                item.imageHeight = 48

                let tileView = HistoryTileView(frame: NSRect(x: 0, y: 0, width: 180, height: 150))
                tileView.configure(
                    item: item,
                    quickPasteIndex: 1,
                    detectsSensitiveContent: true,
                    hidesSensitiveContent: true
                )
                tileView.layoutSubtreeIfNeeded()

                @MainActor
                func tilePictureImageView() throws -> NSImageView {
                    let imageViews = allViewDescendants(in: tileView).compactMap { $0 as? NSImageView }
                    return try #require(imageViews.first { $0.image != nil })
                }

                let hiddenFields = allViewDescendants(in: tileView).compactMap { $0 as? NSTextField }
                #expect(!hiddenFields.contains { $0.stringValue.contains(secretToken) })
                #expect(hiddenFields.contains { $0.stringValue.contains(SensitiveContent.inlineMask) })
                #expect(tileView.toolTip == nil)
                #expect(try tilePictureImageView().image?.isTemplate == true)

                // Reveal the same item (isSameItem == true) and wait for the encrypted screenshot to decode.
                tileView.configure(
                    item: item,
                    quickPasteIndex: 1,
                    detectsSensitiveContent: true,
                    hidesSensitiveContent: false
                )
                tileView.layoutSubtreeIfNeeded()
                let decodedShown = await TestSupport.waitUntil(timeout: .seconds(5)) {
                    allViewDescendants(in: tileView)
                        .compactMap { $0 as? NSImageView }
                        .contains { $0.image?.isTemplate == false && ($0.image?.size.width ?? 0) > 20 }
                }
                #expect(decodedShown)

                // Re-hide the same item (isSameItem == true): screenshot must immediately clear back to the template placeholder!
                tileView.configure(
                    item: item,
                    quickPasteIndex: 1,
                    detectsSensitiveContent: true,
                    hidesSensitiveContent: true
                )
                tileView.layoutSubtreeIfNeeded()
                let nonTemplatePicturesAfterRehide = allViewDescendants(in: tileView)
                    .compactMap { $0 as? NSImageView }
                    .filter { $0.image?.isTemplate == false && ($0.image?.size.width ?? 0) > 20 }
                #expect(nonTemplatePicturesAfterRehide.isEmpty, "Re-hiding a tile must clear the decoded screenshot back to placeholder")
                #expect(try tilePictureImageView().image?.isTemplate == true)
                #expect(tileView.toolTip == nil)
            }
        }

        @Test
        @MainActor
        func contextMenuAndPreviewToolbarExposeSensitivityActionsAndOmitOpenActionsOnEncryptedImagesWithoutDuplication() throws {
            TestSupport.ensureAppKitInitialized()
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            let secretToken = Self.makeRuntimeSecret(tag: "menus")
            let pngData = try TestSupport.makePNGData(pixelWidth: 32, pixelHeight: 24)

            let plainImgID = UUID()
            let plainImgURL = try harness.historyStore.writeManagedAsset(pngData: pngData, role: .image, clipID: plainImgID, encrypted: false)
            let plainImg = ClipboardItem.fixture(id: plainImgID, kind: .image, text: nil, assetPath: plainImgURL.path)

            let encImgID = UUID()
            let encImgURL = try harness.historyStore.writeManagedAsset(pngData: pngData, role: .image, clipID: encImgID, encrypted: true)
            let encImg = ClipboardItem.fixture(id: encImgID, kind: .image, text: "Token \(secretToken)", assetPath: encImgURL.path)
            #expect(encImg.hasEncryptedImageAsset)
            #expect(encImg.quickLookURL == nil)
            #expect(!plainImg.hasEncryptedImageAsset)

            let tempFileA = harness.supportDirectory.appendingPathComponent("doc-a.txt")
            let tempFileB = harness.supportDirectory.appendingPathComponent("doc-b.txt")
            try Data("a".utf8).write(to: tempFileA)
            try Data("b".utf8).write(to: tempFileB)
            let singleFile = ClipboardItem.fixture(kind: .file, text: nil, filePaths: [tempFileA.path])
            let multiFile = ClipboardItem.fixture(kind: .file, text: nil, filePaths: [tempFileA.path, tempFileB.path], sensitivity: .sensitive)

            try harness.seedHistory([plainImg, encImg, singleFile, multiFile])
            let vc = HistoryContentViewController(model: harness.model, coordinator: harness.coordinator)
            defer { TestSupport.drainDelayedPerforms([vc]) }
            let menuBuilder = HistoryItemContextMenu(target: vc, availableTags: [], preferences: harness.model.preferences)

            // 1. Context menu checks on plain .png vs encrypted .enc image (including detectSensitiveContent == false!) and .file items.
            let plainImgMenuItems = Self.allItems(in: menuBuilder.makeMenu(for: plainImg))
            let plainImgMenuTitles = plainImgMenuItems.map(\.title)
            #expect(plainImgMenuTitles.contains(L10n.string("Mark as Sensitive")))
            #expect(plainImgMenuItems.contains { $0.action == #selector(HistoryContentViewController.openInAssociatedApplicationMenuItem(_:)) })

            let encImgMenu = menuBuilder.makeMenu(for: encImg)
            let encImgItems = Self.allItems(in: encImgMenu)
            let encImgTitles = encImgItems.map(\.title)
            #expect(encImgTitles.contains(L10n.string("Show Sensitive Content")))
            #expect(encImgTitles.contains(L10n.string("Mark as Not Sensitive")))
            #expect(!encImgItems.contains { $0.action == #selector(HistoryContentViewController.openInAssociatedApplicationMenuItem(_:)) })
            #expect(!encImgTitles.contains(L10n.string("Open With")))

            // Even when detectSensitiveContent == false, canMarkAsNotSensitive still offers single-click "Mark as Not Sensitive" on rest-secret items!
            harness.model.preferences.detectSensitiveContent = false
            let unmaskedAutoMenuBuilder = HistoryItemContextMenu(target: vc, availableTags: [], preferences: harness.model.preferences)
            let encUnmaskedTitles = Self.allItems(in: unmaskedAutoMenuBuilder.makeMenu(for: encImg)).map(\.title)
            #expect(encUnmaskedTitles.contains(L10n.string("Mark as Not Sensitive")))
            harness.model.preferences.detectSensitiveContent = true

            let singleFileTitles = Self.allItems(in: menuBuilder.makeMenu(for: singleFile)).map(\.title)
            #expect(singleFileTitles.contains(L10n.string("Mark as Sensitive")))
            let multiFileTitles = Self.allItems(in: menuBuilder.makeMenu(for: multiFile)).map(\.title)
            #expect(multiFileTitles.contains(L10n.string("Show Sensitive Content")))
            #expect(multiFileTitles.contains(L10n.string("Mark as Not Sensitive")))

            // 2. ItemPreviewToolbar identifiers & ItemPreviewActionsMenu deduplication ("Save as File...", "Show in Finder", "Open in ...").
            let moreID = NSToolbarItem.Identifier("ItemPreviewToolbarMoreActions")
            let openID = NSToolbarItem.Identifier("ItemPreviewToolbarOpenInApplication")
            let saveID = NSToolbarItem.Identifier("ItemPreviewToolbarSaveAsFile")
            let finderID = NSToolbarItem.Identifier("ItemPreviewToolbarShowInFinder")
            let eyeID = NSToolbarItem.Identifier("ItemPreviewToolbarSensitiveContent")

            func toolbarIdentifiers(for item: ClipboardItem) -> [NSToolbarItem.Identifier] {
                let controller = ItemPreviewDialogController(
                    item: item,
                    maximumContentSize: NSSize(width: 800, height: 600),
                    detectsSensitiveContent: true,
                    revealsSensitiveContent: false,
                    loadContent: { item, _ in item }
                )
                defer { TestSupport.drainDelayedPerforms([controller]) }
                return withExtendedLifetime(controller) {
                    let toolbar = controller.makeToolbar()
                    return toolbar.delegate?.toolbarDefaultItemIdentifiers?(toolbar) ?? []
                }
            }

            let plainImgToolbar = toolbarIdentifiers(for: plainImg)
            #expect(plainImgToolbar.contains(saveID))
            #expect(plainImgToolbar.contains(moreID))
            #expect(plainImgToolbar.contains(openID))

            let encImgToolbar = toolbarIdentifiers(for: encImg)
            #expect(encImgToolbar.contains(eyeID))
            #expect(encImgToolbar.contains(saveID))
            #expect(encImgToolbar.contains(moreID))
            #expect(!encImgToolbar.contains(openID), "Encrypted .enc image must omit Open in Application toolbar item")

            let singleFileToolbar = toolbarIdentifiers(for: singleFile)
            #expect(singleFileToolbar.contains(finderID))
            #expect(singleFileToolbar.contains(moreID))
            #expect(singleFileToolbar.contains(openID))

            let multiFileToolbar = toolbarIdentifiers(for: multiFile)
            #expect(multiFileToolbar.contains(eyeID))
            #expect(multiFileToolbar.contains(moreID))

            var dismissCount = 0
            let actionsMenu = ItemPreviewActionsMenu(
                makeItemMenu: { menuBuilder.makeMenu(for: $0) },
                dismissPreview: { dismissCount += 1 }
            )
            let plainImgMoreTitles = Self.allItems(in: actionsMenu.makeMenu(for: plainImg)).map(\.title)
            #expect(plainImgMoreTitles.contains(L10n.string("Mark as Sensitive")))
            #expect(!plainImgMoreTitles.contains(L10n.string("Save as File...")))
            #expect(!plainImgMoreTitles.contains { $0.hasPrefix("Open in ") })

            let singleFileMoreMenu = actionsMenu.makeMenu(for: singleFile)
            let singleFileMoreItems = Self.allItems(in: singleFileMoreMenu)
            let singleFileMoreTitles = singleFileMoreItems.map(\.title)
            #expect(singleFileMoreTitles.contains(L10n.string("Mark as Sensitive")))
            #expect(!singleFileMoreTitles.contains(L10n.string("Show in Finder")))
            #expect(!singleFileMoreTitles.contains { $0.hasPrefix("Open in ") })

            // Clicking "Mark as Sensitive" inside More Actions mutates in place without dismissing the preview!
            let sensitiveMoreItem = try #require(singleFileMoreItems.first { $0.title == L10n.string("Mark as Sensitive") })
            NSApp.sendAction(try #require(sensitiveMoreItem.action), to: sensitiveMoreItem.target, from: sensitiveMoreItem)
            #expect(dismissCount == 0)
            #expect(harness.currentItem(singleFile.id)?.sensitivity == .sensitive)
        }

        @Test
        @MainActor
        func itemPreviewDialogToolbarAndDetailsHideVisualImageAndFileMetadataAndRevealOnUpdate() throws {
            TestSupport.ensureAppKitInitialized()
            let secretToken = Self.makeRuntimeSecret(tag: "preview-dialog")

            try TestSupport.withTemporaryHistoryStore { store, supportDir in
                let pngData = try TestSupport.makePNGData(pixelWidth: 80, pixelHeight: 60, color: .systemGreen)
                let encImgID = UUID()
                let encImgURL = try store.writeManagedAsset(pngData: pngData, role: .image, clipID: encImgID, encrypted: true)
                var encImageItem = ClipboardItem.fixture(
                    id: encImgID,
                    kind: .image,
                    text: "Secret \(secretToken)",
                    assetPath: encImgURL.path,
                    sensitivity: .sensitive
                )
                encImageItem.imageWidth = 80
                encImageItem.imageHeight = 60

                // 1. Encrypted .image in ItemPreviewDialogController hides screenshot while hidden and decodes .enc when revealed!
                let imageDialog = ItemPreviewDialogController(
                    item: encImageItem,
                    maximumContentSize: NSSize(width: 800, height: 600),
                    detectsSensitiveContent: true,
                    revealsSensitiveContent: false,
                    loadContent: { item, _ in item }
                )
                defer { TestSupport.drainDelayedPerforms([imageDialog]) }
                _ = imageDialog.view
                imageDialog.view.layoutSubtreeIfNeeded()

                @MainActor
                func hasDecodedPreviewPicture(in root: NSView) -> Bool {
                    allViewDescendants(in: root)
                        .compactMap { $0 as? NSImageView }
                        .contains { !$0.isHidden && $0.image?.isTemplate == false && ($0.image?.size.width ?? 0) >= 60 }
                }
                #expect(!hasDecodedPreviewPicture(in: imageDialog.view), "Hidden .enc image preview must not show the screenshot")

                imageDialog.update(item: encImageItem, revealsSensitiveContent: true)
                imageDialog.view.layoutSubtreeIfNeeded()
                #expect(hasDecodedPreviewPicture(in: imageDialog.view), "Revealing .enc image preview must decode and display screenshot")

                // 2. Sensitive single image .file across ItemPreviewDialogController, ItemPreviewToolbar, and ItemPreviewDetailsView (.docked + .list).
                let secretFolder = supportDir.appendingPathComponent("PrivateVaultDir", isDirectory: true)
                try FileManager.default.createDirectory(at: secretFolder, withIntermediateDirectories: true)
                let secretFileURL = secretFolder.appendingPathComponent("passport-scan.png")
                try pngData.write(to: secretFileURL)

                let sensitiveFileItem = ClipboardItem.fixture(
                    kind: .file,
                    text: nil,
                    filePaths: [secretFileURL.path],
                    byteSize: pngData.count,
                    sensitivity: .sensitive
                )

                let fileDialog = ItemPreviewDialogController(
                    item: sensitiveFileItem,
                    maximumContentSize: NSSize(width: 800, height: 600),
                    detectsSensitiveContent: true,
                    revealsSensitiveContent: false,
                    loadContent: { item, _ in item }
                )
                let closeAccessory = fileDialog.makeCloseAccessory()
                defer { TestSupport.drainDelayedPerforms([fileDialog, closeAccessory]) }
                _ = fileDialog.view
                fileDialog.view.layoutSubtreeIfNeeded()
                closeAccessory.view.layoutSubtreeIfNeeded()

                #expect(!hasDecodedPreviewPicture(in: fileDialog.view), "Hidden sensitive image .file must not show visual image preview")
                let hiddenAccessoryFields = allViewDescendants(in: closeAccessory.view).compactMap { $0 as? NSTextField }
                #expect(hiddenAccessoryFields.contains { $0.stringValue == ItemPreviewDetailsView.typeName(for: sensitiveFileItem) })
                #expect(!hiddenAccessoryFields.contains { !$0.isHidden && ($0.stringValue.contains("passport-scan.png") || $0.stringValue.contains("PrivateVaultDir")) })
                let hiddenAccessoryTooltips = allViewDescendants(in: closeAccessory.view).compactMap(\.toolTip)
                #expect(!hiddenAccessoryTooltips.contains { $0.contains("passport-scan") || $0.contains("PrivateVaultDir") })

                let dockedDetails = ItemPreviewDetailsView(
                    item: sensitiveFileItem,
                    style: .docked,
                    hidesSensitiveContent: true
                )
                dockedDetails.arrangement = .list
                dockedDetails.frame = NSRect(x: 0, y: 0, width: 320, height: 180)
                dockedDetails.layoutSubtreeIfNeeded()

                let hiddenDetailsFields = allViewDescendants(in: dockedDetails).compactMap { $0 as? NSTextField }
                #expect(hiddenDetailsFields.contains { $0.stringValue == SensitiveContent.wholeMask })
                #expect(!hiddenDetailsFields.contains { $0.stringValue.contains("passport-scan") || $0.stringValue.contains("PrivateVaultDir") })
                let hiddenDetailsTooltips = allViewDescendants(in: dockedDetails).compactMap(\.toolTip)
                #expect(!hiddenDetailsTooltips.contains { $0.contains("passport-scan") || $0.contains("PrivateVaultDir") })

                // Reveal sensitive .file (as Cmd+U does) and verify visual preview + filename + path + tooltip appear!
                fileDialog.update(item: sensitiveFileItem, revealsSensitiveContent: true)
                fileDialog.view.layoutSubtreeIfNeeded()
                closeAccessory.view.layoutSubtreeIfNeeded()
                #expect(hasDecodedPreviewPicture(in: fileDialog.view))
                let revealedAccessoryFields = allViewDescendants(in: closeAccessory.view).compactMap { $0 as? NSTextField }
                #expect(revealedAccessoryFields.contains { !$0.isHidden && $0.stringValue == "passport-scan.png" })
                #expect(revealedAccessoryFields.contains { !$0.isHidden && $0.stringValue.contains("PrivateVaultDir") })

                dockedDetails.update(item: sensitiveFileItem, hidesSensitiveContent: false)
                dockedDetails.layoutSubtreeIfNeeded()
                let expectedAbbrevPath = (secretFileURL.path as NSString).abbreviatingWithTildeInPath
                let revealedDetailsFields = allViewDescendants(in: dockedDetails).compactMap { $0 as? NSTextField }
                #expect(revealedDetailsFields.contains { $0.stringValue == expectedAbbrevPath })
                let revealedDetailsTooltips = allViewDescendants(in: dockedDetails).compactMap(\.toolTip)
                #expect(revealedDetailsTooltips.contains(expectedAbbrevPath))
            }
        }

        @MainActor
        private static func resolvedRGBColor(_ color: NSColor, in view: NSView) -> NSColor {
            var resolved = color
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                resolved = color.usingColorSpace(.deviceRGB) ?? color
            }
            return resolved
        }

        @Test
        @MainActor
        func textRichTextAndLinkRowsRenderHiddenUnicodeTokensAndLookalikes() throws {
            TestSupport.ensureAppKitInitialized()

            func previewField(in row: NSView) throws -> HistoryTextPreviewField {
                row.layoutSubtreeIfNeeded()
                return try #require(
                    allViewDescendants(in: row).compactMap { $0 as? HistoryTextPreviewField }.first
                )
            }

            let textRow = HistoryItemRowTextView(frame: Self.rowFrame)
            textRow.configureForTest(item: ClipboardItem.fixture(kind: .text, text: "pay\u{200B}pal"))
            let zwspField = try previewField(in: textRow)
            let zwspAttr = zwspField.attributedStringValue
            let zwspRange = (zwspAttr.string as NSString).range(of: "[ZWSP]")
            #expect(zwspRange.location != NSNotFound)
            let zwspColor = try #require(zwspAttr.attribute(.foregroundColor, at: zwspRange.location, effectiveRange: nil) as? NSColor)
            #expect(Self.resolvedRGBColor(zwspColor, in: zwspField) == Self.resolvedRGBColor(.systemOrange, in: zwspField))

            textRow.configureForTest(item: ClipboardItem.fixture(kind: .text, text: "if (x\u{202E}) {}"))
            let rloField = try previewField(in: textRow)
            let rloAttr = rloField.attributedStringValue
            let rloRange = (rloAttr.string as NSString).range(of: "[RLO]")
            #expect(rloRange.location != NSNotFound)
            let rloColor = try #require(rloAttr.attribute(.foregroundColor, at: rloRange.location, effectiveRange: nil) as? NSColor)
            #expect(Self.resolvedRGBColor(rloColor, in: rloField) == Self.resolvedRGBColor(.systemRed, in: rloField))

            textRow.configureForTest(
                item: ClipboardItem.fixture(kind: .text, text: "pay\u{200B}pal"),
                searchQuery: "ZW"
            )
            let queryZWField = try previewField(in: textRow)
            let queryZWAttr = queryZWField.attributedStringValue
            let queryZWRange = (queryZWAttr.string as NSString).range(of: "[ZWSP]")
            let queryZWColor = try #require(queryZWAttr.attribute(.foregroundColor, at: queryZWRange.location, effectiveRange: nil) as? NSColor)
            #expect(Self.resolvedRGBColor(queryZWColor, in: queryZWField) == Self.resolvedRGBColor(.systemOrange, in: queryZWField))

            textRow.configureForTest(
                item: ClipboardItem.fixture(kind: .text, text: "pay\u{200B}pal"),
                searchQuery: "y[ZW"
            )
            let boundaryField = try previewField(in: textRow)
            let boundaryAttr = boundaryField.attributedStringValue
            let yColor = try #require(boundaryAttr.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor)
            #expect(Self.resolvedRGBColor(yColor, in: boundaryField) != Self.resolvedRGBColor(HistorySearchMatchHighlighter.highlightColor, in: boundaryField))

            let richRow = HistoryItemRowRichTextView(frame: Self.rowFrame)
            richRow.configureForTest(item: ClipboardItem.fixture(kind: .richText, text: "x\u{202E}y"))
            let richField = try previewField(in: richRow)
            let richAttr = richField.attributedStringValue
            let richRLORange = (richAttr.string as NSString).range(of: "[RLO]")
            #expect(richRLORange.location != NSNotFound)
            let richRLOColor = try #require(richAttr.attribute(.foregroundColor, at: richRLORange.location, effectiveRange: nil) as? NSColor)
            #expect(Self.resolvedRGBColor(richRLOColor, in: richField) == Self.resolvedRGBColor(.systemRed, in: richField))

            for rawURL in ["https://pаypal.com", "https://pаypal.com\n"] {
                let linkRow = HistoryItemRowLinkView(frame: Self.rowFrame)
                linkRow.configureForTest(item: ClipboardItem.fixture(kind: .link, text: rawURL))
                let linkField = try previewField(in: linkRow)
                let linkAttr = linkField.attributedStringValue
                let cyrillicARange = (linkAttr.string as NSString).range(of: "\u{0430}")
                #expect(cyrillicARange.location != NSNotFound)
                let linkColor = try #require(linkAttr.attribute(.foregroundColor, at: cyrillicARange.location, effectiveRange: nil) as? NSColor)
                let underline = linkAttr.attribute(.underlineStyle, at: cyrillicARange.location, effectiveRange: nil) as? Int
                #expect(Self.resolvedRGBColor(linkColor, in: linkField) == Self.resolvedRGBColor(.systemRed, in: linkField))
                #expect(underline == NSUnderlineStyle.single.rawValue)
            }

            let reuseRow = HistoryItemRowTextView(frame: Self.rowFrame)
            reuseRow.configureForTest(item: ClipboardItem.fixture(kind: .text, text: "pay\u{200B}pal"))
            reuseRow.prepareForReuse()
            reuseRow.configureForTest(item: ClipboardItem.fixture(kind: .text, text: "pay[ZWSP]pal"))
            let literalField = try previewField(in: reuseRow)
            let literalAttr = literalField.attributedStringValue
            let literalRange = (literalAttr.string as NSString).range(of: "[ZWSP]")
            let literalColor = try #require(literalAttr.attribute(.foregroundColor, at: literalRange.location, effectiveRange: nil) as? NSColor)
            #expect(Self.resolvedRGBColor(literalColor, in: literalField) != Self.resolvedRGBColor(.systemOrange, in: literalField))

            reuseRow.prepareForReuse()
            reuseRow.configureForTest(item: ClipboardItem.fixture(kind: .text, text: "pay\u{200B}pal"))
            let restoredField = try previewField(in: reuseRow)
            let restoredAttr = restoredField.attributedStringValue
            let restoredRange = (restoredAttr.string as NSString).range(of: "[ZWSP]")
            let restoredColor = try #require(restoredAttr.attribute(.foregroundColor, at: restoredRange.location, effectiveRange: nil) as? NSColor)
            #expect(Self.resolvedRGBColor(restoredColor, in: restoredField) == Self.resolvedRGBColor(.systemOrange, in: restoredField))

            let leadingNewlinesRow = HistoryItemRowTextView(frame: Self.rowFrame)
            leadingNewlinesRow.configureForTest(
                item: ClipboardItem.fixture(kind: .text, text: String(repeating: "\n", count: 3_000) + "pay\u{200B}pal")
            )
            let leadingNewlinesField = try previewField(in: leadingNewlinesRow)
            #expect(leadingNewlinesField.attributedStringValue.string == "pay[ZWSP]pal")

            let payloadRow = HistoryItemRowTextView(frame: Self.rowFrame)
            payloadRow.configureForTest(
                item: ClipboardItem.fixture(kind: .text, text: "hello " + String(repeating: "\u{200B}", count: 7_000))
            )
            let payloadField = try previewField(in: payloadRow)
            let payloadAttr = payloadField.attributedStringValue
            #expect(payloadAttr.string == "hello [ZW \u{00D7}7000]...")
            let payloadChipRange = (payloadAttr.string as NSString).range(of: "[ZW \u{00D7}7000]")
            #expect(payloadChipRange.location != NSNotFound)
            let payloadColor = try #require(payloadAttr.attribute(.foregroundColor, at: payloadChipRange.location, effectiveRange: nil) as? NSColor)
            #expect(Self.resolvedRGBColor(payloadColor, in: payloadField) == Self.resolvedRGBColor(.systemRed, in: payloadField))
        }

        @Test
        @MainActor
        func fileRowAndTileViewRenderHiddenUnicodeTokensAndRestoreTileFont() throws {
            TestSupport.ensureAppKitInitialized()

            let fileRow = HistoryItemRowFileView(frame: Self.rowFrame)
            let fileItem = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: ["/Users/x/invoice\u{202E}fdp.exe"],
                byteSize: 128
            )
            fileRow.configureForTest(item: fileItem)
            let fileLabels = Self.labels(of: fileRow)
            let primaryFileLabel = try #require(fileLabels.first { $0.text == "invoice\u{202E}fdp.exe" })
            #expect(primaryFileLabel.attributedStringValue.string == "invoice[RLO]fdp.exe")

            let tileView = HistoryTileView(frame: NSRect(x: 0, y: 0, width: 180, height: 150))
            let rloImageItem = ClipboardItem.fixture(
                kind: .image,
                title: "\u{202E}gpj.exe",
                text: nil
            )
            tileView.configure(item: rloImageItem, quickPasteIndex: 1)
            #expect(tileView.captionForTesting.string == "[RLO]gpj.exe")

            let plainImageItem = ClipboardItem.fixture(
                kind: .image,
                title: "photo.png",
                text: nil
            )
            tileView.configure(item: plainImageItem, quickPasteIndex: 1)
            let captionField = try #require(
                allViewDescendants(in: tileView)
                    .compactMap { $0 as? NSTextField }
                    .first { $0.stringValue == "photo.png" }
            )
            #expect(captionField.font == HistoryTile.makeCaptionFont())
            #expect(captionField.textColor == .labelColor)

            let partialMaskedTile = HistoryTileView(frame: NSRect(x: 0, y: 0, width: 180, height: 150))
            let partialSecretText = ["prefix \u{202E} ", "sk", "-", "proj-1234567890abcdef1234567890abcdef"].joined()
            let partialMaskedItem = ClipboardItem.fixture(kind: .text, text: partialSecretText)
            partialMaskedTile.configure(
                item: partialMaskedItem,
                quickPasteIndex: nil,
                detectsSensitiveContent: true,
                hidesSensitiveContent: true
            )
            #expect(partialMaskedTile.captionForTesting.string.contains("[RLO]"))
        }

        @Test
        @MainActor
        func flaggedLinkRowFallsBackToURLPreviewInsteadOfLinkCard() throws {
            TestSupport.ensureAppKitInitialized()

            let row = HistoryItemRowLinkView(frame: Self.rowFrame)
            let preview = LinkPreview(
                url: URL(string: "https://example.com")!,
                title: "Trusted Site Title",
                description: "Trusted description",
                image: nil,
                favicon: nil
            )
            let flaggedItem = ClipboardItem.fixture(kind: .link, text: "https://p\u{0430}ypal.com/login")
            row.configureForTest(item: flaggedItem, linkPreview: preview, showsLinkPreview: true)

            let labels = Self.labels(of: row)
            #expect(!labels.contains { $0.text == "Trusted Site Title" })
            let previewField = try #require(
                allViewDescendants(in: row).compactMap { $0 as? HistoryTextPreviewField }.first
            )
            #expect(previewField.stringValue.contains("p\u{0430}ypal.com"))
        }

        @Test
        @MainActor
        func rowTypeIconWarningBadgeAndInactivePanelTooltips() throws {
            TestSupport.ensureAppKitInitialized()

            let lookalikeRow = HistoryItemRowLinkView(frame: Self.rowFrame)
            lookalikeRow.configureForTest(item: ClipboardItem.fixture(kind: .link, text: "https://pаypal.com"))
            #expect(lookalikeRow.typeIconBadgesForTesting.warning)

            let zwspRow = HistoryItemRowTextView(frame: Self.rowFrame)
            zwspRow.configureForTest(item: ClipboardItem.fixture(kind: .text, text: "pay\u{200B}pal"))
            #expect(!zwspRow.typeIconBadgesForTesting.warning)

            let sensitiveAlertRow = HistoryItemRowTextView(frame: Self.rowFrame)
            sensitiveAlertRow.configureForTest(
                item: ClipboardItem.fixture(kind: .text, text: "secret\u{202E}token", sensitivity: .sensitive)
            )
            sensitiveAlertRow.layoutSubtreeIfNeeded()
            let badges = sensitiveAlertRow.typeIconBadgesForTesting
            #expect(badges.lock)
            #expect(badges.warning)
            let frames = sensitiveAlertRow.typeIconBadgeFramesForTesting
            let lockFrame = try #require(frames.lock)
            let warningFrame = try #require(frames.warning)
            #expect(!NSIntersectsRect(lockFrame, warningFrame))

            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let historyWindow = HistoryWindow(model: harness.model, coordinator: harness.coordinator)
            defer { TestSupport.tearDownHistoryWindow(historyWindow) }
            #expect(historyWindow.window.allowsToolTipsWhenApplicationIsInactive)
        }

        // MARK: - Default history selection

        /// A history window over Fav1 "apple pie", Fav2 "cherry tart", NonFav1 "banana" and
        /// NonFav2 "apple crisp", newest first, with a given history selection preference.
        /// Fav1, Fav2 and NonFav2 come from "Alpha App", NonFav1 from "Beta App". Fav2, Fav1 and
        /// NonFav1 carry tag one in that manual order, and NonFav2 carries tag two.
        @MainActor
        private final class SelectionWindow {
            let harness: TestCoordinatorHarness
            let historyWindow: HistoryWindow
            let fav1: ClipboardItem
            let fav2: ClipboardItem
            let nonFav1: ClipboardItem
            let nonFav2: ClipboardItem
            let tagOneID: ClipBook.Tag.ID
            let tagTwoID: ClipBook.Tag.ID

            static let alphaAppID = HistorySourceApplication.id(forName: "Alpha App")
            static let betaAppID = HistorySourceApplication.id(forName: "Beta App")

            init(selection: HistorySelectionPreference) throws {
                let harness = try TestSupport.makeHistoryWindowTestCoordinator(selection: selection)

                let tagOne = try harness.historyStore.createTag(name: "One", color: "#FF0000")
                let tagTwo = try harness.historyStore.createTag(name: "Two", color: "#00FF00")
                let base = Date(timeIntervalSince1970: 1_700_000_000)
                var fav1 = ClipboardItem.fixture(
                    text: "apple pie",
                    sourceAppName: "Alpha App",
                    copiedAt: base.addingTimeInterval(400),
                    isFavorite: true,
                    tags: [tagOne.id]
                )
                fav1.tagOrders = [tagOne.id: 1]
                var fav2 = ClipboardItem.fixture(
                    text: "cherry tart",
                    sourceAppName: "Alpha App",
                    copiedAt: base.addingTimeInterval(300),
                    isFavorite: true,
                    tags: [tagOne.id]
                )
                fav2.tagOrders = [tagOne.id: 0]
                var nonFav1 = ClipboardItem.fixture(
                    text: "banana",
                    sourceAppName: "Beta App",
                    copiedAt: base.addingTimeInterval(200),
                    tags: [tagOne.id]
                )
                nonFav1.tagOrders = [tagOne.id: 2]
                let nonFav2 = ClipboardItem.fixture(
                    text: "apple crisp",
                    sourceAppName: "Alpha App",
                    copiedAt: base.addingTimeInterval(100),
                    tags: [tagTwo.id]
                )
                try harness.seedHistory([fav1, fav2, nonFav1, nonFav2])

                let historyWindow = TestSupport.makeInvisibleHistoryWindow(for: harness)

                self.harness = harness
                self.historyWindow = historyWindow
                self.fav1 = fav1
                self.fav2 = fav2
                self.nonFav1 = nonFav1
                self.nonFav2 = nonFav2
                self.tagOneID = tagOne.id
                self.tagTwoID = tagTwo.id
            }

            var model: AppModel { harness.model }
            var controller: HistoryContentViewController { historyWindow.contentViewController }
            var toolbar: HistoryToolbar { historyWindow.historyToolbar }
            var list: History { controller.listPaneView }
            var selectedRows: IndexSet { list.rowsView.selectedRowIndexes }

            /// What the history opens with for the preference it was made with.
            func openingItem(for selection: HistorySelectionPreference) -> ClipboardItem {
                selection == .latestNonFavorite ? nonFav1 : fav1
            }

            func row(of item: ClipboardItem) -> Int? {
                list.tableRows.indices.first { list.tableRows.itemID(at: $0) == item.id }
            }

            func select(_ item: ClipboardItem) {
                TestSupport.select(item, in: model)
            }

            func cleanup() {
                TestSupport.tearDownHistoryWindow(historyWindow)
                harness.cleanup()
            }
        }

        private static func settle() async {
            await TestSupport.settleHistoryWindow()
        }

        /// The model and the list agree that `item`, and only it, is selected.
        @MainActor
        private static func expectSelected(_ item: ClipboardItem, in window: SelectionWindow, _ context: String = "") {
            let row = window.row(of: item)
            #expect(window.model.selectedItemID == item.id, "\(context)")
            #expect(window.model.selectedItemIDs == [item.id], "\(context)")
            #expect(window.model.selectedItemIDsInSelectionOrder == [item.id], "\(context)")
            #expect(row != nil, "\(context)")
            #expect(window.selectedRows == (row.map { IndexSet(integer: $0) } ?? IndexSet()), "\(context)")
        }

        @Test
        @MainActor
        func showOpensOnTheDefaultItemOfEachSelectionOptionAndRestoresTheLastSelectedOne() async throws {
            for selection in HistorySelectionPreference.allCases {
                let window = try SelectionWindow(selection: selection)
                defer { window.cleanup() }
                let opening = window.openingItem(for: selection)
                let context = "selection=\(selection.rawValue)"

                // The selection is in place in the same turn, before anything is drained.
                window.historyWindow.show()
                Self.expectSelected(opening, in: window, "\(context) first show")
                await Self.settle()
                Self.expectSelected(opening, in: window, "\(context) first show settled")

                window.select(window.nonFav2)
                await Self.settle()
                Self.expectSelected(window.nonFav2, in: window, "\(context) manual")

                // Showing the visible window leaves the manual selection alone.
                window.historyWindow.show()
                Self.expectSelected(window.nonFav2, in: window, "\(context) show while visible")

                window.historyWindow.hide()
                window.historyWindow.show()
                let reopened = selection == .lastSelected ? window.nonFav2 : opening
                Self.expectSelected(reopened, in: window, "\(context) reopened")
                await Self.settle()
                Self.expectSelected(reopened, in: window, "\(context) reopened settled")
            }
        }

        @Test
        @MainActor
        func loadHistoryAndReUnlockSelectTheDefaultItemOfEachSelectionOption() throws {
            for selection in HistorySelectionPreference.allCases {
                let window = try SelectionWindow(selection: selection)
                defer { window.cleanup() }
                let opening = window.openingItem(for: selection)
                let context = "selection=\(selection.rawValue)"

                window.model.selectedItemID = nil
                window.model.selectedItemIDs = []
                window.model.selectedItemIDsInSelectionOrder = []
                #expect(window.harness.coordinator.loadHistory(), "\(context)")
                #expect(window.model.selectedItemID == opening.id, "\(context)")
                #expect(window.model.selectedItemIDs == [opening.id], "\(context)")
                #expect(window.model.selectedItemIDsInSelectionOrder == [opening.id], "\(context)")

                // Unlocking the store loads the history again.
                window.select(window.nonFav2)
                #expect(window.harness.coordinator.retryUnlockHistoryStore(), "\(context)")
                #expect(window.model.selectedItemID == opening.id, "\(context) unlock")
                #expect(window.model.selectedItemIDs == [opening.id], "\(context) unlock")
            }
        }

        @Test
        @MainActor
        func lastSelectedOpenFallsBackWhenTheRememberedItemIsGoneOrUnlisted() async throws {
            let window = try SelectionWindow(selection: .lastSelected)
            defer { window.cleanup() }
            window.historyWindow.show()
            await Self.settle()

            // The neighbor that took over the selection when the item was removed is restored.
            window.select(window.nonFav2)
            await Self.settle()
            window.historyWindow.hide()
            window.model.remove([window.nonFav2.id])
            #expect(window.model.selectedItemID == window.nonFav1.id)
            await Self.settle()
            window.historyWindow.show()
            Self.expectSelected(window.nonFav1, in: window, "removed item")
            await Self.settle()

            // Without a selection, or with one that is not listed, the first item opens.
            window.historyWindow.hide()
            window.model.selectedItemID = nil
            window.model.selectedItemIDs = []
            window.model.selectedItemIDsInSelectionOrder = []
            await Self.settle()
            window.historyWindow.show()
            Self.expectSelected(window.fav1, in: window, "nil selection")
            await Self.settle()

            window.historyWindow.hide()
            window.model.selectedItemID = UUID()
            window.model.selectedItemIDs = []
            window.model.selectedItemIDsInSelectionOrder = []
            await Self.settle()
            window.historyWindow.show()
            Self.expectSelected(window.fav1, in: window, "unlisted selection")
            await Self.settle()

            // A selection the filter hides is not listed either.
            window.select(window.nonFav1)
            await Self.settle()
            window.historyWindow.hide()
            window.model.selectedHistoryFilterContentTypes = [.favorites]
            await Self.settle()
            window.historyWindow.show()
            Self.expectSelected(window.fav1, in: window, "filtered out selection")
        }

        @Test
        @MainActor
        func activeSearchFallsBackToTheDefaultMatchOfEachSelectionOption() async throws {
            for selection in HistorySelectionPreference.allCases {
                let window = try SelectionWindow(selection: selection)
                defer { window.cleanup() }
                window.historyWindow.show()
                window.select(window.nonFav1)
                await Self.settle()

                // "banana" no longer matches, so the list picks the default of the two matches.
                window.model.searchQuery = "apple"
                await Self.settle()

                #expect(window.model.filteredItems.map(\.id) == [window.fav1.id, window.nonFav2.id])
                let expected = selection == .latestNonFavorite ? window.nonFav2 : window.fav1
                Self.expectSelected(expected, in: window, "selection=\(selection.rawValue)")
            }
        }

        @Test
        @MainActor
        func typingASearchSelectsTheDefaultMatchOfEachSelectionOption() async throws {
            for selection in HistorySelectionPreference.allCases {
                let window = try SelectionWindow(selection: selection)
                defer { window.cleanup() }
                window.historyWindow.show()
                let expected = selection == .latestNonFavorite ? window.nonFav2 : window.fav1
                // Start from an item that is not the expected match.
                window.select(selection == .latestNonFavorite ? window.fav1 : window.nonFav2)
                await Self.settle()

                window.controller.historyToolbar(window.toolbar, didChangeSearchQuery: "apple")
                let applied = await TestSupport.waitUntil(timeout: .seconds(5)) {
                    window.model.searchQuery == "apple"
                        && window.model.searchResult?.terms == HistorySearchTerms(query: "apple")
                }
                #expect(applied, "selection=\(selection.rawValue)")
                await Self.settle()

                Self.expectSelected(expected, in: window, "selection=\(selection.rawValue)")
            }
        }

        @Test
        @MainActor
        func clearingASearchByHandSelectsTheDefaultItemOfEachSelectionOption() async throws {
            for selection in HistorySelectionPreference.allCases {
                let window = try SelectionWindow(selection: selection)
                defer { window.cleanup() }
                window.historyWindow.show()
                let opening = window.openingItem(for: selection)
                let context = "selection=\(selection.rawValue)"

                // From a search that is applied.
                window.model.searchQuery = "apple"
                await Self.settle()
                window.select(window.nonFav2)
                await Self.settle()
                window.controller.historyToolbar(window.toolbar, didChangeSearchQuery: "")
                let cleared = await TestSupport.waitUntil(timeout: .seconds(5)) { window.model.searchQuery.isEmpty }
                #expect(cleared, "\(context) committed")
                await Self.settle()
                Self.expectSelected(opening, in: window, "\(context) committed")

                // From a search that is still waiting for its debounce.
                window.controller.historyToolbar(window.toolbar, didChangeSearchQuery: "apple")
                #expect(window.model.searchQuery.isEmpty, "\(context) pending")
                window.select(window.fav2)
                await Self.settle()
                window.controller.historyToolbar(window.toolbar, didChangeSearchQuery: "")
                await Self.settle()
                #expect(window.model.searchQuery.isEmpty, "\(context) pending")
                Self.expectSelected(opening, in: window, "\(context) pending")
            }
        }

        @Test
        @MainActor
        func hiddenIntervalSearchClearResetsTheSelectionExceptWhenItIsRemembered() async throws {
            for selection in HistorySelectionPreference.allCases {
                let window = try SelectionWindow(selection: selection)
                defer { window.cleanup() }
                window.historyWindow.show()
                window.model.searchQuery = "apple"
                await Self.settle()
                window.select(window.nonFav2)
                await Self.settle()
                window.historyWindow.hide()

                window.controller.clearSearchAfterHiddenInterval()
                await Self.settle()

                #expect(window.model.searchQuery.isEmpty, "selection=\(selection.rawValue)")
                let expected = selection == .lastSelected ? window.nonFav2 : window.openingItem(for: selection)
                Self.expectSelected(expected, in: window, "selection=\(selection.rawValue)")
            }
        }

        @Test
        @MainActor
        func filterChipsSelectTheDefaultItemOfTheFilteredList() async throws {
            for selection in HistorySelectionPreference.allCases {
                let window = try SelectionWindow(selection: selection)
                defer { window.cleanup() }
                window.historyWindow.show()
                let opening = window.openingItem(for: selection)
                let context = "selection=\(selection.rawValue)"
                let alphaFirst = selection == .latestNonFavorite ? window.nonFav2 : window.fav1

                // Content type chip.
                window.select(window.nonFav2)
                await Self.settle()
                window.controller.historyToolbar(window.toolbar, didSetFilterContentType: .favorites, isSelected: true)
                await Self.settle()
                Self.expectSelected(window.fav1, in: window, "\(context) favorites on")
                window.select(window.fav2)
                await Self.settle()
                window.controller.historyToolbar(window.toolbar, didSetFilterContentType: .favorites, isSelected: false)
                await Self.settle()
                Self.expectSelected(opening, in: window, "\(context) favorites off")

                // Source application chip.
                window.select(window.nonFav1)
                await Self.settle()
                window.controller.historyToolbar(
                    window.toolbar,
                    didSetFilterSourceApplicationID: SelectionWindow.alphaAppID,
                    isSelected: true
                )
                await Self.settle()
                Self.expectSelected(alphaFirst, in: window, "\(context) Alpha App on")
                window.controller.historyToolbar(
                    window.toolbar,
                    didSetFilterSourceApplicationID: SelectionWindow.alphaAppID,
                    isSelected: false
                )
                await Self.settle()
                Self.expectSelected(opening, in: window, "\(context) Alpha App off")

                // A group clear and a clear of every filter.
                window.controller.historyToolbar(window.toolbar, didSetFilterContentType: .favorites, isSelected: true)
                await Self.settle()
                window.controller.historyToolbar(window.toolbar, didRequestClearFilterGroup: .contentType)
                await Self.settle()
                #expect(window.model.selectedHistoryFilterContentTypes.isEmpty, "\(context)")
                Self.expectSelected(opening, in: window, "\(context) group cleared")

                window.controller.historyToolbar(window.toolbar, didSetFilterContentType: .favorites, isSelected: true)
                window.controller.historyToolbar(
                    window.toolbar,
                    didSetFilterSourceApplicationID: SelectionWindow.alphaAppID,
                    isSelected: true
                )
                await Self.settle()
                Self.expectSelected(window.fav1, in: window, "\(context) both on")
                window.controller.historyToolbarDidRequestClearFilters(window.toolbar)
                await Self.settle()
                #expect(!window.model.isHistoryFilterActive, "\(context)")
                Self.expectSelected(opening, in: window, "\(context) all cleared")
            }
        }

        @Test
        @MainActor
        func singleTagChipFollowsItsManualOrderWhileTwoTagsPinFavoritesAgain() async throws {
            for selection in HistorySelectionPreference.allCases {
                let window = try SelectionWindow(selection: selection)
                defer { window.cleanup() }
                window.historyWindow.show()
                let context = "selection=\(selection.rawValue)"
                window.select(window.nonFav2)
                await Self.settle()

                window.controller.historyToolbar(window.toolbar, didSetFilterTagID: window.tagOneID, isSelected: true)
                await Self.settle()
                #expect(window.model.orderingTagID == window.tagOneID, "\(context)")
                #expect(!window.model.pinsFavoritesInCurrentView, "\(context)")
                // No pinned section: the first row is the first item in the tag's manual order.
                let firstRowItemID = window.list.tableRows.first.flatMap { row -> UUID? in
                    if case .item(let item, itemIndex: 0) = row {
                        return item.id
                    }
                    return nil
                }
                #expect(firstRowItemID == window.fav2.id, "\(context)")
                Self.expectSelected(window.fav2, in: window, "\(context) one tag")
                #expect(window.selectedRows == IndexSet(integer: 0), "\(context)")

                window.controller.historyToolbar(window.toolbar, didSetFilterTagID: window.tagTwoID, isSelected: true)
                await Self.settle()
                #expect(window.model.orderingTagID == nil, "\(context)")
                #expect(window.model.pinsFavoritesInCurrentView, "\(context)")
                #expect(window.model.filteredItems.map(\.id) == [window.fav1.id, window.fav2.id, window.nonFav1.id, window.nonFav2.id], "\(context)")
                Self.expectSelected(window.openingItem(for: selection), in: window, "\(context) two tags")
            }
        }

        @Test
        @MainActor
        func changingTheSelectionPreferenceInSettingsAppliesWhileTheHistoryIsOpen() async throws {
            let window = try SelectionWindow(selection: .firstItem)
            defer { window.cleanup() }
            window.historyWindow.show()
            await Self.settle()
            Self.expectSelected(window.fav1, in: window, "first item")

            window.model.forkPreferences.historySelection = HistorySelectionPreference.latestNonFavorite.rawValue
            await Self.settle()
            Self.expectSelected(window.nonFav1, in: window, "latest non-favorite")

            // Switching to the remembered selection keeps the current one.
            window.select(window.nonFav2)
            await Self.settle()
            window.model.forkPreferences.historySelection = HistorySelectionPreference.lastSelected.rawValue
            await Self.settle()
            Self.expectSelected(window.nonFav2, in: window, "last selected")

            window.model.forkPreferences.historySelection = HistorySelectionPreference.firstItem.rawValue
            await Self.settle()
            Self.expectSelected(window.fav1, in: window, "back to first item")
        }

        @Test
        @MainActor
        func changingTheSelectionPreferenceWhileHiddenKeepsTheRememberedItem() async throws {
            let window = try SelectionWindow(selection: .lastSelected)
            defer { window.cleanup() }
            window.historyWindow.show()
            window.select(window.nonFav2)
            await Self.settle()
            window.historyWindow.hide()
            await Self.settle()

            window.model.forkPreferences.historySelection = HistorySelectionPreference.latestNonFavorite.rawValue
            await Self.settle()
            #expect(window.model.selectedItemID == window.nonFav2.id)
            window.model.forkPreferences.historySelection = HistorySelectionPreference.lastSelected.rawValue
            await Self.settle()
            #expect(window.model.selectedItemID == window.nonFav2.id)

            // Upstream's own toggle, which drops the remembered selection, and restoring it.
            window.model.preferences.updateHistoryAfterAction = true
            await Self.settle()
            #expect(window.model.forkPreferences.historySelectionPreference == .firstItem)
            #expect(window.model.selectedItemID == window.nonFav2.id)
            window.model.forkPreferences.historySelection = HistorySelectionPreference.lastSelected.rawValue
            await Self.settle()
            #expect(window.model.selectedItemID == window.nonFav2.id)

            window.historyWindow.show()
            Self.expectSelected(window.nonFav2, in: window, "reopened")
            await Self.settle()
            Self.expectSelected(window.nonFav2, in: window, "reopened settled")
        }

        @Test
        @MainActor
        func quickPasteNumbersFollowListPositionWhateverTheSelectionOption() async throws {
            for selection in HistorySelectionPreference.allCases {
                let window = try SelectionWindow(selection: selection)
                defer { window.cleanup() }
                window.historyWindow.show()
                await Self.settle()
                let context = "selection=\(selection.rawValue)"

                let itemIndexes = window.list.tableRows.compactMap { row -> (UUID, Int)? in
                    if case .item(let item, let itemIndex) = row {
                        return (item.id, itemIndex)
                    }
                    return nil
                }
                #expect(itemIndexes.map(\.0) == [window.fav1.id, window.fav2.id, window.nonFav1.id, window.nonFav2.id], "\(context)")
                #expect(itemIndexes.map(\.1) == [0, 1, 2, 3], "\(context)")
                #expect(window.list.quickPasteIndex(forItemIndex: 0) == 1, "\(context)")
                #expect(window.list.quickPasteIndex(forItemIndex: 2) == 3, "\(context)")
            }
        }

        @Test
        @MainActor
        func settingTheDefaultSelectionDoesNotSwallowLaterModelSelectionChanges() async throws {
            let window = try SelectionWindow(selection: .latestNonFavorite)
            defer { window.cleanup() }
            window.historyWindow.show()
            await Self.settle()

            // The default selection replaces another one, and then repeats itself.
            window.select(window.nonFav2)
            await Self.settle()
            window.controller.selectDefaultHistoryItem()
            await Self.settle()
            Self.expectSelected(window.nonFav1, in: window, "default after manual")
            window.controller.selectDefaultHistoryItem()
            await Self.settle()
            Self.expectSelected(window.nonFav1, in: window, "default repeated")

            window.select(window.fav2)
            await Self.settle()
            Self.expectSelected(window.fav2, in: window, "model change after default")

            // A reset caused by a filter chip.
            window.controller.historyToolbar(window.toolbar, didSetFilterContentType: .favorites, isSelected: true)
            await Self.settle()
            window.controller.historyToolbar(window.toolbar, didSetFilterContentType: .favorites, isSelected: false)
            await Self.settle()
            window.select(window.nonFav2)
            await Self.settle()
            Self.expectSelected(window.nonFav2, in: window, "model change after chip")
        }

        @Test
        @MainActor
        func openingOnTheRememberedSelectionDoesNotSwallowLaterModelSelectionChanges() async throws {
            let window = try SelectionWindow(selection: .lastSelected)
            defer { window.cleanup() }
            window.historyWindow.show()
            window.select(window.nonFav2)
            await Self.settle()

            for round in 1...2 {
                window.historyWindow.hide()
                window.historyWindow.show()
                Self.expectSelected(window.nonFav2, in: window, "round \(round) reopened")
                await Self.settle()

                window.select(round == 1 ? window.fav2 : window.nonFav1)
                await Self.settle()
                Self.expectSelected(round == 1 ? window.fav2 : window.nonFav1, in: window, "round \(round) model change")
                window.select(window.nonFav2)
                await Self.settle()
            }
        }

        @Test
        @MainActor
        func aCapturedItemSelectedWhileOpenIsNotReplacedByTheDefaultSelection() async throws {
            for selection in HistorySelectionPreference.allCases {
                let window = try SelectionWindow(selection: selection)
                defer { window.cleanup() }
                window.historyWindow.show()
                window.select(window.nonFav2)
                await Self.settle()

                let captured = ClipboardItem.fixture(
                    text: "freshly captured",
                    copiedAt: Date(timeIntervalSince1970: 1_700_000_900)
                )
                window.model.insert(captured)
                await Self.settle()

                #expect(window.model.selectedItemID == captured.id, "selection=\(selection.rawValue)")
                #expect(window.model.selectedItemIDs == [captured.id], "selection=\(selection.rawValue)")
                #expect(window.row(of: captured) != nil, "selection=\(selection.rawValue)")
                Self.expectSelected(captured, in: window, "selection=\(selection.rawValue)")
            }
        }

        // MARK: - Default selection viewport

        /// A history window over favorites and other items that are all copied on the same day,
        /// each group newest first. `favorites` reads Fav1, Fav2, ... and `nonFavorites` NonFav1,
        /// NonFav2, ... A text item reads "clip" and its name, so the search "clip" matches every
        /// item and "zzzz" none. The saved window size is set before the window is made, which
        /// is what the first `show()` opens with.
        @MainActor
        private final class ViewportWindow {
            static let base = Date(timeIntervalSince1970: 1_700_000_000)

            let harness: TestCoordinatorHarness
            let historyWindow: HistoryWindow
            let favorites: [ClipboardItem]
            let nonFavorites: [ClipboardItem]

            init(
                selection: HistorySelectionPreference = .latestNonFavorite,
                size: NSSize = NSSize(width: 620, height: 700),
                favoriteCount: Int,
                nonFavoriteCount: Int,
                kind: ClipboardKind = .text,
                showsPreviewPane: Bool = false,
                showsDetails: Bool = false,
                sortOption: HistorySortOption = .lastCopyTime,
                pinsFavorites: Bool = true
            ) throws {
                let harness = try TestSupport.makeHistoryWindowTestCoordinator(selection: selection)
                harness.model.preferences.historyWindowWidth = size.width
                harness.model.preferences.historyWindowHeight = size.height
                harness.model.preferences.showPreviewPane = showsPreviewPane
                harness.model.preferences.showPreviewPaneDetails = showsDetails
                harness.model.preferences.pinFavoritesToTop = pinsFavorites
                harness.model.historySortOption = sortOption
                if kind == .image {
                    harness.model.preferences.showImagesAsTiles = true
                    harness.model.selectedHistoryFilterContentTypes = [.images]
                }

                func makeItems(_ name: String, count: Int, isFavorite: Bool) -> [ClipboardItem] {
                    (1...max(count, 1)).prefix(count).map { index in
                        ClipboardItem.fixture(
                            kind: kind,
                            text: kind == .text ? "clip \(name)\(index)" : nil,
                            copiedAt: Self.base.addingTimeInterval((isFavorite ? 300 : 100) - Double(index)),
                            byteSize: 10_000 - index * 10,
                            isFavorite: isFavorite,
                            copyCount: 200 - index
                        )
                    }
                }
                let favorites = makeItems("Fav", count: favoriteCount, isFavorite: true)
                let nonFavorites = makeItems("NonFav", count: nonFavoriteCount, isFavorite: false)
                try harness.seedHistory(favorites + nonFavorites)

                let historyWindow = TestSupport.makeInvisibleHistoryWindow(for: harness)

                self.harness = harness
                self.historyWindow = historyWindow
                self.favorites = favorites
                self.nonFavorites = nonFavorites
            }

            var model: AppModel { harness.model }
            var controller: HistoryContentViewController { historyWindow.contentViewController }
            var toolbar: HistoryToolbar { historyWindow.historyToolbar }
            var list: History { controller.listPaneView }
            var clipView: NSClipView { list.scrollView.contentView }

            /// The content insets and the clip view follow the layout of the window, which is
            /// brought up to date before any of the geometry below is read.
            func layOut() {
                historyWindow.window.contentView?.layoutSubtreeIfNeeded()
            }

            var insets: NSEdgeInsets {
                layOut()
                return list.scrollView.contentInsets
            }

            /// The scroll offset that puts the first row right below the toolbar.
            var topY: CGFloat { -insets.top }

            var originY: CGFloat {
                layOut()
                return clipView.bounds.origin.y
            }

            /// The height of the list between the insets, which is where a row can be seen.
            var visibleHeight: CGFloat {
                layOut()
                let insets = list.scrollView.contentInsets
                return max(0, clipView.bounds.height - insets.top - insets.bottom)
            }

            func row(of item: ClipboardItem, sourceLocation: SourceLocation = #_sourceLocation) throws -> Int {
                try #require(list.tableRows.indices.first { list.tableRows.itemID(at: $0) == item.id }, sourceLocation: sourceLocation)
            }

            func rowRect(of item: ClipboardItem, sourceLocation: SourceLocation = #_sourceLocation) throws -> NSRect {
                try rowRect(ofItemID: item.id, sourceLocation: sourceLocation)
            }

            func rowRect(ofItemID id: UUID, sourceLocation: SourceLocation = #_sourceLocation) throws -> NSRect {
                let row = try #require(list.tableRows.indices.first { list.tableRows.itemID(at: $0) == id }, sourceLocation: sourceLocation)
                layOut()
                return list.rowsView.rect(ofRow: row)
            }

            /// The scroll offset that puts the bottom of `rect` right above the bottom inset.
            func bottomEdgeY(of rect: NSRect) -> CGFloat {
                rect.maxY - visibleHeight - insets.top
            }

            /// The scroll offset that puts the top of `rect` right below the toolbar.
            func topEdgeY(of rect: NSRect) -> CGFloat {
                rect.minY - insets.top
            }

            func isFullyVisible(_ rect: NSRect) -> Bool {
                let visibleTop = originY + insets.top
                return rect.minY >= visibleTop - 0.5 && rect.maxY <= visibleTop + visibleHeight + 0.5
            }

            /// Scrolls the list the way the user does, without changing the selection.
            func scroll(to y: CGFloat) {
                layOut()
                clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: y))
                list.scrollView.reflectScrolledClipView(clipView)
            }

            func select(_ item: ClipboardItem) {
                TestSupport.select(item, in: model)
            }

            func settle() async {
                await TestSupport.settleHistoryWindow()
            }

            func cleanup() {
                TestSupport.tearDownHistoryWindow(historyWindow)
                harness.cleanup()
            }
        }

        /// Whether the list has been scrolled to the default selection `item`: to the top while the
        /// rows down to it fit, and otherwise just far enough to show it above the bottom inset.
        @MainActor
        private static func expectDefaultScroll(
            to item: ClipboardItem,
            in window: ViewportWindow,
            fits: Bool,
            _ context: String,
            sourceLocation: SourceLocation = #_sourceLocation
        ) throws {
            let rect = try window.rowRect(of: item, sourceLocation: sourceLocation)
            let visibleHeight = window.visibleHeight
            if fits {
                try #require(rect.maxY <= visibleHeight, "\(context): the rows down to the item fit", sourceLocation: sourceLocation)
                #expect(abs(window.originY - window.topY) <= 0.5, "\(context): at the top", sourceLocation: sourceLocation)
            } else {
                try #require(rect.maxY > visibleHeight, "\(context): the rows down to the item overflow", sourceLocation: sourceLocation)
                #expect(
                    abs(window.originY - window.bottomEdgeY(of: rect)) <= 0.5,
                    "\(context): the item is flush above the bottom inset (origin \(window.originY), expected \(window.bottomEdgeY(of: rect)))",
                    sourceLocation: sourceLocation
                )
                #expect(window.isFullyVisible(rect), "\(context): the item is fully visible", sourceLocation: sourceLocation)
            }
            #expect(!window.list.hasPendingDefaultScrollAfterLayout, "\(context): nothing left to scroll", sourceLocation: sourceLocation)
        }

        /// Whether the header of the section that opens with `item` is in view above it, which is
        /// what tells the user which section the revealed item belongs to.
        @MainActor
        private static func expectSectionHeaderInView(
            above item: ClipboardItem,
            in window: ViewportWindow,
            _ context: String,
            sourceLocation: SourceLocation = #_sourceLocation
        ) throws {
            let row = try window.row(of: item, sourceLocation: sourceLocation)
            try #require(window.list.tableRows.isSectionHeader(at: row - 1), "\(context): a header opens the section", sourceLocation: sourceLocation)
            window.layOut()
            let headerRect = window.list.rowsView.rect(ofRow: row - 1)
            #expect(window.isFullyVisible(headerRect), "\(context): the section header is in view", sourceLocation: sourceLocation)
        }

        /// A scroll wheel event over the middle of `scrollView` that does not move anything, as the
        /// view scrolls by it a moment after it has handled it, which would move the list in the
        /// middle of the test. It targets the window of the view, as an event of the window server
        /// does, so `NSApp.sendEvent(_:)` passes it to the local monitors.
        @MainActor
        private static func makeScrollWheelEvent(over scrollView: NSScrollView) throws -> NSEvent {
            let window = try #require(scrollView.window)
            let center = scrollView.convert(NSPoint(x: scrollView.bounds.midX, y: scrollView.bounds.midY), to: nil)
            let screenPoint = window.convertPoint(toScreen: center)
            let primaryScreenHeight = try #require(NSScreen.screens.first).frame.height
            let cgEvent = try #require(CGEvent(
                scrollWheelEvent2Source: nil,
                units: .line,
                wheelCount: 1,
                wheel1: 0,
                wheel2: 0,
                wheel3: 0
            ))
            cgEvent.location = CGPoint(x: screenPoint.x, y: primaryScreenHeight - screenPoint.y)
            // The window number and the location in the window, which `NSEvent` reads from the
            // event; the window server fills them in for a real one.
            let windowNumberField = try #require(CGEventField(rawValue: 51))
            cgEvent.setIntegerValueField(windowNumberField, value: Int64(window.windowNumber))
            let setWindowLocation = try #require(
                dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation")
            )
            unsafeBitCast(setWindowLocation, to: (@convention(c) (CGEvent, CGPoint) -> Void).self)(
                cgEvent,
                CGPoint(x: center.x, y: window.frame.height - center.y)
            )
            return try #require(NSEvent(cgEvent: cgEvent))
        }

        /// Whether this system lets a test build a scroll wheel event that targets a window, which
        /// takes a window number field and a function of the window server that are not public.
        private static var canMakeWindowScrollWheelEvents: Bool {
            CGEventField(rawValue: 51) != nil
                && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") != nil
        }

        /// The ways the user scrolls the list, each of which a scroll scheduled for a later turn
        /// must give way to. The scroll wheel is left out where its event cannot be built.
        @MainActor
        private static var userScrolls: [(String, @MainActor (ViewportWindow) throws -> Void)] {
            [
                ("scroll wheel", { window in
                    window.layOut()
                    // AppKit may post the live scroll notification while it handles the event,
                    // so the list stops listening for it, which leaves the scroll wheel monitor
                    // as the only way the list can see this scroll.
                    NotificationCenter.default.removeObserver(
                        window.list,
                        name: NSScrollView.willStartLiveScrollNotification,
                        object: window.list.scrollView
                    )
                    NSApp.sendEvent(try Self.makeScrollWheelEvent(over: window.list.scrollView))
                }),
                ("live scroll", { window in
                    NotificationCenter.default.post(
                        name: NSScrollView.willStartLiveScrollNotification,
                        object: window.list.scrollView
                    )
                })
            ].filter { name, _ in name != "scroll wheel" || canMakeWindowScrollWheelEvents }
        }

        @Test
        @MainActor
        func defaultScrollShowsTheTopWhenTheRowsFitAndAfterAReopenOrACompactToggle() async throws {
            let window = try ViewportWindow(favoriteCount: 2, nonFavoriteCount: 60)
            defer { window.cleanup() }
            let target = window.nonFavorites[0]

            window.historyWindow.show()
            await window.settle()
            #expect(window.model.selectedItemID == target.id)
            try Self.expectDefaultScroll(to: target, in: window, fits: true, "first show")

            // The user scrolled the list and closed the history; it opens at the top again.
            window.scroll(to: 2200)
            #expect(window.originY > 1500)
            window.historyWindow.hide()
            window.historyWindow.show()
            await window.settle()
            #expect(window.model.selectedItemID == target.id)
            try Self.expectDefaultScroll(to: target, in: window, fits: true, "reopened")

            // Compact rows change the row style while the history is hidden.
            window.scroll(to: 2200)
            #expect(window.originY > 1500)
            window.historyWindow.hide()
            window.model.preferences.compactHistory = true
            window.historyWindow.show()
            await window.settle()
            try Self.expectDefaultScroll(to: target, in: window, fits: true, "reopened compact")
        }

        @Test
        @MainActor
        func defaultScrollRevealsTheSelectionAboveTheBottomInsetWhenTheFavoritesOverflow() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 500),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            let target = window.nonFavorites[0]

            window.historyWindow.show()
            await window.settle()
            // The saved size is what the window has, and what the geometry below follows.
            #expect(abs(window.historyWindow.window.frame.height - 500) <= 1)
            #expect(abs(window.historyWindow.window.frame.width - 620) <= 1)
            #expect(window.list.rowsView.frame.height > 3000)
            #expect(window.model.selectedItemID == target.id)
            try Self.expectDefaultScroll(to: target, in: window, fits: false, "first show")
            try Self.expectSectionHeaderInView(above: target, in: window, "first show")

            window.scroll(to: 2200)
            #expect(window.originY > 2000)
            window.historyWindow.hide()
            window.historyWindow.show()
            await window.settle()
            try Self.expectDefaultScroll(to: target, in: window, fits: false, "reopened")
            try Self.expectSectionHeaderInView(above: target, in: window, "reopened")
        }

        @Test
        @MainActor
        func defaultScrollFollowsTheSavedWindowSizeWhenItChangesWhileTheHistoryIsHidden() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 700),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            let target = window.nonFavorites[0]

            window.historyWindow.show()
            await window.settle()
            try Self.expectDefaultScroll(to: target, in: window, fits: false, "first show")
            // The window is never taller than the screen it opens on, so a small display
            // gives it less than the saved 700 points.
            let firstShowHeight = window.historyWindow.window.frame.height
            #expect(firstShowHeight > 501)
            window.historyWindow.hide()

            // The next turn of the main queue sets the saved size on the window, after the
            // selection has been scrolled to for the size the window still has.
            window.model.preferences.historyWindowHeight = 500
            window.historyWindow.show()
            let originBeforeResize = window.originY
            #expect(abs(window.historyWindow.window.frame.height - firstShowHeight) <= 1)
            await window.settle()
            #expect(abs(window.historyWindow.window.frame.height - 500) <= 1)
            try Self.expectDefaultScroll(to: target, in: window, fits: false, "reopened with another size")
            #expect(abs(window.originY - originBeforeResize) > 0.5, "the scroll corrected itself for the new size")
        }

        @Test
        @MainActor
        func aSelectionMadeWhileTheHistoryOpensCancelsTheDefaultScrollOfTheOpening() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 700),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            window.historyWindow.show()
            await window.settle()
            window.historyWindow.hide()

            // A shorter window makes the scroll that is still to come differ from the first one.
            window.model.preferences.historyWindowHeight = 500
            window.historyWindow.show()
            let picked = window.favorites[2]
            let pickedRow = try window.row(of: picked)
            window.list.tableView.selectRowIndexes(IndexSet(integer: pickedRow), byExtendingSelection: false)
            #expect(window.model.selectedItemID == picked.id)
            let originAfterPick = window.originY
            #expect(!window.list.hasPendingDefaultScrollAfterLayout)

            await window.settle()
            #expect(window.model.selectedItemID == picked.id)
            let opening = try window.rowRect(of: window.nonFavorites[0])
            #expect(abs(window.bottomEdgeY(of: opening) - originAfterPick) > 0.5, "the default scroll would have moved the list")
            #expect(abs(window.originY - originAfterPick) <= 0.5)
            #expect(!window.list.hasPendingDefaultScrollAfterLayout)
        }

        @Test
        @MainActor
        func defaultScrollKeepsTheSelectionAboveTheListOfTheSplitPreviewPane() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 700),
                favoriteCount: 10,
                nonFavoriteCount: 5,
                showsPreviewPane: true,
                showsDetails: false
            )
            defer { window.cleanup() }
            let target = window.nonFavorites[0]

            window.historyWindow.show()
            await window.settle()
            #expect(window.model.selectedItemID == target.id)
            try Self.expectDefaultScroll(to: target, in: window, fits: false, "split preview")

            window.scroll(to: 40)
            window.historyWindow.hide()
            window.historyWindow.show()
            await window.settle()
            try Self.expectDefaultScroll(to: target, in: window, fits: false, "split preview reopened")
        }

        @Test
        @MainActor
        func defaultScrollKeepsTheSelectionAboveTheFadeOfTheDetailsPane() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 700),
                favoriteCount: 14,
                nonFavoriteCount: 5,
                showsPreviewPane: false,
                showsDetails: true
            )
            defer { window.cleanup() }
            let target = window.nonFavorites[0]

            window.historyWindow.show()
            await TestSupport.drainMainQueue()
            // The pane is in place before the scroll, so nothing is left to scroll again.
            #expect(window.list.additionalBottomContentInset == HistoryPreviewSplitView.listFadeHeight)
            #expect(!window.list.hasPendingDefaultScrollAfterLayout)
            try Self.expectDefaultScroll(to: target, in: window, fits: false, "details under the list")
            #expect(window.insets.bottom >= window.list.additionalBottomContentInset)
        }

        @Test
        @MainActor
        func clearingTheSearchOrAFilterRightAfterTypingShowsTheDetailsFadeAtOnce() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 700),
                favoriteCount: 14,
                nonFavoriteCount: 5,
                showsPreviewPane: false,
                showsDetails: true
            )
            defer { window.cleanup() }
            let target = window.nonFavorites[0]
            window.historyWindow.show()
            await window.settle()
            try Self.expectDefaultScroll(to: target, in: window, fits: false, "first show")

            // Nothing matches, so there are no details to fade the list out for. The inset
            // being gone shows that typing has paused and the pane has been updated.
            window.controller.historyToolbar(window.toolbar, didChangeSearchQuery: "zzzz")
            let isEmpty = await TestSupport.waitUntil(timeout: .seconds(5)) {
                window.list.additionalBottomContentInset == 0
            }
            try #require(isEmpty)

            // Another keystroke changes the search terms again, so typing is under way once
            // more, and the search is cleared in the same turn, before typing has paused.
            window.controller.historyToolbar(window.toolbar, didChangeSearchQuery: "zzzzz")
            window.controller.historyToolbar(window.toolbar, didChangeSearchQuery: "")
            await TestSupport.drainMainQueue()
            #expect(window.model.searchQuery.isEmpty)
            #expect(window.list.additionalBottomContentInset == HistoryPreviewSplitView.listFadeHeight)
            #expect(!window.list.hasPendingDefaultScrollAfterLayout)
            try Self.expectDefaultScroll(to: target, in: window, fits: false, "search cleared")

            // A filter chip that ends an empty list resets the list the same way.
            window.controller.historyToolbar(window.toolbar, didSetFilterContentType: .favorites, isSelected: true)
            await window.settle()
            window.controller.historyToolbar(window.toolbar, didChangeSearchQuery: "NonFav")
            let isEmptyAgain = await TestSupport.waitUntil(timeout: .seconds(5)) {
                window.list.additionalBottomContentInset == 0
            }
            try #require(isEmptyAgain)
            // The next keystroke narrows the search to an item that only the whole history lists,
            // and the chip comes in the same turn, before typing has paused.
            window.controller.historyToolbar(window.toolbar, didChangeSearchQuery: "NonFav1")
            window.controller.historyToolbar(window.toolbar, didSetFilterContentType: .favorites, isSelected: false)
            await TestSupport.drainMainQueue()
            #expect(window.model.searchQuery == "NonFav1")
            #expect(window.model.selectedItemID == target.id)
            #expect(window.list.additionalBottomContentInset == HistoryPreviewSplitView.listFadeHeight)
            #expect(!window.list.hasPendingDefaultScrollAfterLayout)
            #expect(window.isFullyVisible(try window.rowRect(of: target)))
        }

        @Test
        @MainActor
        func typingAfterAnEmptySearchRestoresTheDetailsFadeAndRevealsTheSelectionAboveIt() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 700),
                favoriteCount: 14,
                nonFavoriteCount: 5,
                showsPreviewPane: false,
                showsDetails: true
            )
            defer { window.cleanup() }
            window.historyWindow.show()
            await window.settle()

            window.controller.historyToolbar(window.toolbar, didChangeSearchQuery: "zzzz")
            let isEmpty = await TestSupport.waitUntil(timeout: .seconds(5)) {
                window.list.additionalBottomContentInset == 0
            }
            try #require(isEmpty)

            // The pane that comes back once typing pauses takes room from the list, and the
            // selection is moved up above it.
            window.controller.historyToolbar(window.toolbar, didChangeSearchQuery: "clip")
            let hasFade = await TestSupport.waitUntil(timeout: .seconds(5)) {
                window.list.additionalBottomContentInset == HistoryPreviewSplitView.listFadeHeight
            }
            try #require(hasFade)
            await window.settle()
            #expect(!window.list.hasPendingDefaultScrollAfterLayout)
            let selectedID = try #require(window.model.selectedItemID)
            let rect = try window.rowRect(ofItemID: selectedID)
            #expect(window.isFullyVisible(rect))
            #expect(rect.maxY > window.visibleHeight, "the selection is far enough down to need the scroll")
        }

        @Test
        @MainActor
        func aScrollByTheUserEndsTheDefaultScrollThatWaitsForTheDetailsPane() async throws {
            for (name, userScroll) in Self.userScrolls {
                let window = try ViewportWindow(
                    size: NSSize(width: 620, height: 700),
                    favoriteCount: 14,
                    nonFavoriteCount: 5,
                    showsPreviewPane: false,
                    showsDetails: true
                )
                defer { window.cleanup() }
                window.historyWindow.show()
                await window.settle()

                window.controller.historyToolbar(window.toolbar, didChangeSearchQuery: "zzzz")
                let isEmpty = await TestSupport.waitUntil(timeout: .seconds(5)) {
                    window.list.additionalBottomContentInset == 0
                }
                try #require(isEmpty, "\(name)")

                // The list is scrolled to the match typed, and the details come back later.
                // The stretched pause keeps a slow main thread from bringing the details
                // back before the waiting scroll is seen.
                window.controller.typingPauseOverride = 1
                window.controller.historyToolbar(window.toolbar, didChangeSearchQuery: "clip")
                let isWaiting = await TestSupport.waitUntilDrainingMainQueue {
                    window.list.hasPendingDefaultScrollAfterLayout
                }
                try #require(isWaiting, "\(name): the default scroll waits for the details")
                #expect(window.list.additionalBottomContentInset == 0, "\(name)")

                try userScroll(window)
                #expect(!window.list.hasPendingDefaultScrollAfterLayout, "\(name)")
                window.scroll(to: 120)
                let selectedID = try #require(window.model.selectedItemID)
                let selectedRect = try window.rowRect(ofItemID: selectedID)
                #expect(abs(window.bottomEdgeY(of: selectedRect) - 120) > 0.5, "\(name): the default scroll would have moved the list")

                let hasFade = await TestSupport.waitUntil(timeout: .seconds(5)) {
                    window.list.additionalBottomContentInset == HistoryPreviewSplitView.listFadeHeight
                }
                try #require(hasFade, "\(name)")
                await window.settle()
                #expect(abs(window.originY - 120) <= 0.5, "\(name): the details did not scroll the list again")
            }
        }

        @Test
        @MainActor
        func scrollsMadeByHandAreNotUndoneByThePaneTogglesOrByAnItemChangingInTheBackground() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 700),
                favoriteCount: 14,
                nonFavoriteCount: 5,
                showsPreviewPane: false,
                showsDetails: true
            )
            defer { window.cleanup() }
            let target = window.nonFavorites[0]
            window.historyWindow.show()
            await window.settle()
            try Self.expectDefaultScroll(to: target, in: window, fits: false, "first show")

            window.scroll(to: 150)
            window.model.preferences.showPreviewPane = true
            await window.settle()
            #expect(abs(window.originY - 150) <= 0.5, "preview pane shown")
            window.model.preferences.showPreviewPane = false
            await window.settle()
            #expect(abs(window.originY - 150) <= 0.5, "preview pane hidden")

            // The selected item changes in place while it is in view, which also changes the
            // height of its details.
            var updated = target
            updated.title = "A title that the details show"
            updated.text = "clip NonFav1\nwith\nseveral\nlines of text"
            let rect = try window.rowRect(of: target)
            let inViewY = window.topEdgeY(of: rect)
            window.scroll(to: inViewY)
            #expect(window.isFullyVisible(rect))
            window.model.replace(updated)
            await window.settle()
            #expect(window.model.selectedItemID == target.id)
            #expect(abs(window.originY - inViewY) <= 0.5, "item replaced")
        }

        @Test
        @MainActor
        func anItemChangingInTheBackgroundKeepsTheListWhereItIsWhileTheItemIsInView() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 500),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            let selected = window.nonFavorites[0]
            window.historyWindow.show()
            await window.settle()
            #expect(window.model.selectedItemID == selected.id)

            // The row is in view, at the top of the list rather than where it opens.
            let rect = try window.rowRect(of: selected)
            let inViewY = window.topEdgeY(of: rect)
            window.scroll(to: inViewY)
            try #require(window.isFullyVisible(rect))
            try #require(abs(inViewY - window.bottomEdgeY(of: rect)) > 0.5)
            var updated = selected
            updated.title = "Renamed in the background"
            let rowBefore = try window.row(of: selected)
            window.model.replace(updated)
            await window.settle()

            #expect(window.model.selectedItemID == selected.id)
            #expect(try window.row(of: selected) == rowBefore)
            #expect(abs(window.originY - inViewY) <= 0.5)
        }

        /// A change of an item in place reloads the whole table, which clears the selected rows. The
        /// same items are still selected, so the list stays where the user scrolled it to, even when
        /// the selected item is out of view.
        @Test
        @MainActor
        func anItemChangingInTheBackgroundDoesNotScrollTheListBackToItWhenItIsOutOfView() async throws {
            for selection in [HistorySelectionPreference.firstItem, .latestNonFavorite] {
                let window = try ViewportWindow(
                    selection: selection,
                    size: NSSize(width: 620, height: 500),
                    favoriteCount: 20,
                    nonFavoriteCount: 50
                )
                defer { window.cleanup() }
                let selected = selection == .firstItem ? window.favorites[0] : window.nonFavorites[0]
                window.historyWindow.show()
                await window.settle()

                // A list scrolled far down for the first item, and to the top for the other one.
                let scrolledY: CGFloat = selection == .firstItem ? 900 : window.topY
                window.scroll(to: scrolledY)
                try #require(!window.isFullyVisible(try window.rowRect(of: selected)), "selection=\(selection.rawValue)")
                var updated = selected
                updated.title = "Renamed in the background"
                window.model.replace(updated)
                await window.settle()

                #expect(window.model.selectedItemID == selected.id, "selection=\(selection.rawValue)")
                #expect(abs(window.originY - scrolledY) <= 0.5, "selection=\(selection.rawValue)")
            }
        }

        /// The same reload clears the selected rows whichever item changed, so another item
        /// changing while the list is scrolled away from the selection must not scroll it back.
        @Test
        @MainActor
        func anotherItemChangingInTheBackgroundDoesNotScrollTheListBackToTheSelection() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 500),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            let selected = window.nonFavorites[0]
            window.historyWindow.show()
            await window.settle()

            // The user browses far from the selection while another item, as a link preview does, changes.
            window.scroll(to: window.topY)
            try #require(!window.isFullyVisible(try window.rowRect(of: selected)))
            var updated = window.nonFavorites[10]
            updated.title = "Renamed in the background"
            window.model.replace(updated)
            await window.settle()

            #expect(window.model.selectedItemID == selected.id)
            #expect(abs(window.originY - window.topY) <= 0.5)
        }

        /// A filter that hides some of the selected items leaves them selected in the model while the
        /// list shows the others. The rows that are listed are what the list holds still for, so
        /// another item changing while the list is scrolled away from them must not scroll it back.
        @Test
        @MainActor
        func aSelectionPartlyHiddenByAFilterDoesNotScrollTheListBackWhenAnotherItemChanges() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 500),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            let listed = [window.favorites[2], window.favorites[3]]
            let hidden = window.nonFavorites[0]
            let picked = listed + [hidden]
            window.historyWindow.show()
            window.model.selectedHistoryFilterContentTypes = [.favorites]
            await window.settle()

            // Three items are selected, one of which the favorites filter does not list.
            window.model.selectedItemID = listed[0].id
            window.model.selectedItemIDs = Set(picked.map(\.id))
            window.model.selectedItemIDsInSelectionOrder = picked.map(\.id)
            await window.settle()
            try #require(window.model.selectedItemIDs == Set(picked.map(\.id)), "the model keeps the hidden item selected")
            try #require(!window.list.tableRows.indices.contains { window.list.tableRows.itemID(at: $0) == hidden.id })
            try #require(window.list.rowsView.selectedRowIndexes == IndexSet(try listed.map { try window.row(of: $0) }))

            // The user scrolls down the favorites, away from the selected rows.
            window.scroll(to: 480)
            let scrolledY = window.originY
            for item in listed {
                try #require(!window.isFullyVisible(try window.rowRect(of: item)))
            }
            var updated = window.favorites[15]
            updated.title = "Renamed in the background"
            window.model.replace(updated)
            await window.settle()

            #expect(window.model.selectedItemIDs == Set(picked.map(\.id)))
            #expect(window.list.rowsView.selectedRowIndexes == IndexSet(try listed.map { try window.row(of: $0) }))
            #expect(abs(window.originY - scrolledY) <= 0.5, "the list stays where the user scrolled it")
        }

        /// Compact rows change the height of every row above the selection while the history is
        /// open, which moves the selection out of view unless the list follows it.
        @Test
        @MainActor
        func togglingTheCompactRowsWhileTheHistoryIsOpenScrollsToTheSelection() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 500),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            let deep = window.nonFavorites[30]
            window.historyWindow.show()
            await window.settle()
            window.select(deep)
            await window.settle()

            for isCompact in [true, false] {
                window.scroll(to: window.topY)
                try #require(!window.isFullyVisible(try window.rowRect(of: deep)), "compact=\(isCompact)")
                window.model.preferences.compactHistory = isCompact
                await window.settle()

                #expect(window.model.selectedItemID == deep.id, "compact=\(isCompact)")
                #expect(window.isFullyVisible(try window.rowRect(of: deep)), "compact=\(isCompact): the selection is in view")
            }
        }

        /// The selection is reset to the default one in the turn that the compact rows are turned
        /// on, which one reload of the list does together. The default scroll places the selection,
        /// and follows the window as it changes its size after the reload.
        @Test
        @MainActor
        func aReloadThatTurnsOnCompactRowsAndResetsTheSelectionKeepsTheDefaultScroll() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 500),
                favoriteCount: 100,
                nonFavoriteCount: 20
            )
            defer { window.cleanup() }
            let target = window.nonFavorites[0]
            window.historyWindow.show()
            await window.settle()
            try Self.expectDefaultScroll(to: target, in: window, fits: false, "first show")
            window.scroll(to: 1000)

            window.model.preferences.compactHistory = true
            // The list is reloaded for the compact rows, and the selection reset along with it.
            window.controller.selectDefaultHistoryItem()
            #expect(window.list.tableView.rowHeight == HistoryRow.height(isCompact: true), "the rows are compact")
            // The window grows after the reload, and the scroll that follows it has to follow the window.
            let panel = window.historyWindow.window
            var frame = panel.frame
            frame.origin.y -= 260
            frame.size.height += 260
            panel.setFrame(frame, display: false)
            await window.settle()

            #expect(window.model.selectedItemID == target.id)
            try Self.expectDefaultScroll(to: target, in: window, fits: false, "compact and reset")
            try Self.expectSectionHeaderInView(above: target, in: window, "compact and reset")
        }

        /// The Trash lists the items by when they were deleted without grouping the favorites, so
        /// it opens on the one deleted last, a favorite here, whichever selection option is set.
        @Test
        @MainActor
        func enteringTheTrashWhileTheHistoryIsOpenSelectsTheItemDeletedLastWhicheverSelectionOptionIsSet() async throws {
            for selection in HistorySelectionPreference.allCases {
                let window = try ViewportWindow(
                    selection: selection,
                    size: NSSize(width: 620, height: 500),
                    favoriteCount: 20,
                    nonFavoriteCount: 50
                )
                defer { window.cleanup() }
                let context = "selection=\(selection.rawValue)"
                // The favorite is deleted after the other item, which was copied after it.
                let trashedFavorite = ClipboardItem.fixture(
                    text: "clip TrashedFav",
                    copiedAt: ViewportWindow.base,
                    isFavorite: true,
                    deletedAt: ViewportWindow.base.addingTimeInterval(900)
                )
                let trashedOther = ClipboardItem.fixture(
                    text: "clip TrashedOther",
                    copiedAt: ViewportWindow.base.addingTimeInterval(50),
                    deletedAt: ViewportWindow.base.addingTimeInterval(800)
                )
                let defaultItem = selection == .latestNonFavorite ? window.nonFavorites[0] : window.favorites[0]
                let defaultScrollFits = selection != .latestNonFavorite

                window.historyWindow.show()
                await window.settle()
                #expect(window.model.selectedItemID == defaultItem.id, "\(context) opening")
                try Self.expectDefaultScroll(to: defaultItem, in: window, fits: defaultScrollFits, "\(context) opening")

                // A started coordinator reads the Trash from the store when it is shown, which this
                // one, as it is not started, leaves to the test.
                window.model.trashedItems = [trashedOther, trashedFavorite]
                window.controller.historyToolbar(window.toolbar, didSetFilterContentType: .trash, isSelected: true)
                await window.settle()
                try #require(window.model.isShowingTrash, "\(context)")
                #expect(!window.model.pinsFavoritesInCurrentView, "\(context)")
                #expect(window.model.filteredItems.map(\.id) == [trashedFavorite.id, trashedOther.id], "\(context)")
                #expect(window.model.selectedItemID == trashedFavorite.id, "\(context) trash")
                #expect(window.model.selectedItemIDs == [trashedFavorite.id], "\(context) trash")
                #expect(window.list.rowsView.selectedRowIndexes == IndexSet(integer: try window.row(of: trashedFavorite)), "\(context) trash")
                #expect(window.isFullyVisible(try window.rowRect(of: trashedFavorite)), "\(context) trash")
                #expect(abs(window.originY - window.topY) <= 0.5, "\(context) trash: at the top")

                // Leaving the Trash goes back to the default item of the history, and scrolls to it.
                window.controller.historyToolbar(window.toolbar, didSetFilterContentType: .trash, isSelected: false)
                await window.settle()
                #expect(!window.model.isShowingTrash, "\(context) leaving")
                #expect(window.model.selectedItemID == defaultItem.id, "\(context) leaving")
                try Self.expectDefaultScroll(to: defaultItem, in: window, fits: defaultScrollFits, "\(context) leaving")
            }
        }

        /// Changing the selection option in the Settings while the history is showing selects the
        /// default item of the new option at once, and scrolls the list to it.
        @Test
        @MainActor
        func changingTheSelectionOptionWhileTheHistoryIsOpenScrollsToTheNewDefaultItem() async throws {
            let window = try ViewportWindow(
                selection: .firstItem,
                size: NSSize(width: 620, height: 500),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            let firstFavorite = window.favorites[0]
            let firstNonFavorite = window.nonFavorites[0]
            window.historyWindow.show()
            await window.settle()
            #expect(window.model.selectedItemID == firstFavorite.id)
            try Self.expectDefaultScroll(to: firstFavorite, in: window, fits: true, "first item")

            window.model.forkPreferences.historySelection = HistorySelectionPreference.latestNonFavorite.rawValue
            await window.settle()
            #expect(window.model.selectedItemID == firstNonFavorite.id, "latest non-favorite")
            #expect(window.model.selectedItemIDs == [firstNonFavorite.id], "latest non-favorite")
            #expect(window.list.rowsView.selectedRowIndexes == IndexSet(integer: try window.row(of: firstNonFavorite)), "latest non-favorite")
            try Self.expectDefaultScroll(to: firstNonFavorite, in: window, fits: false, "latest non-favorite")

            window.model.forkPreferences.historySelection = HistorySelectionPreference.firstItem.rawValue
            await window.settle()
            #expect(window.model.selectedItemID == firstFavorite.id, "back to first item")
            #expect(window.model.selectedItemIDs == [firstFavorite.id], "back to first item")
            #expect(window.list.rowsView.selectedRowIndexes == IndexSet(integer: try window.row(of: firstFavorite)), "back to first item")
            try Self.expectDefaultScroll(to: firstFavorite, in: window, fits: true, "back to first item")
        }

        /// Deleting the selected item selects the next one in the list. The next row takes the place
        /// of the deleted one, so it is in view where the item was in view. The list scrolls to show
        /// it when the user has scrolled away from the selection, and stays where it is otherwise.
        @Test
        @MainActor
        func deletingTheSelectedItemOfAnOverflowingListRevealsTheNextSelectionOnlyWhenItIsOutOfView() async throws {
            func makeWindow() throws -> ViewportWindow {
                try ViewportWindow(
                    size: NSSize(width: 620, height: 500),
                    favoriteCount: 20,
                    nonFavoriteCount: 50
                )
            }

            // The default item is flush above the bottom inset, where the next one takes its place.
            do {
                let window = try makeWindow()
                defer { window.cleanup() }
                let deleted = window.nonFavorites[0]
                let next = window.nonFavorites[1]
                window.historyWindow.show()
                await window.settle()
                try Self.expectDefaultScroll(to: deleted, in: window, fits: false, "before the deletion")

                window.harness.coordinator.delete(deleted)
                await window.settle()
                #expect(!window.list.tableRows.indices.contains { window.list.tableRows.itemID(at: $0) == deleted.id })
                #expect(window.model.selectedItemID == next.id, "default item")
                #expect(window.model.selectedItemIDs == [next.id], "default item")
                #expect(window.list.rowsView.selectedRowIndexes == IndexSet(integer: try window.row(of: next)), "default item")
                #expect(window.isFullyVisible(try window.rowRect(of: next)), "default item: the next item is above the bottom inset")
            }

            // The user scrolled to the top, away from the selection, and the list shows the next item.
            do {
                let window = try makeWindow()
                defer { window.cleanup() }
                let deleted = window.nonFavorites[0]
                let next = window.nonFavorites[1]
                window.historyWindow.show()
                await window.settle()
                window.scroll(to: window.topY)
                try #require(!window.isFullyVisible(try window.rowRect(of: deleted)), "the selection is out of view")
                try #require(!window.isFullyVisible(try window.rowRect(of: next)), "the next item is out of view")

                window.harness.coordinator.delete(deleted)
                await window.settle()
                #expect(window.model.selectedItemID == next.id, "scrolled away")
                #expect(window.model.selectedItemIDs == [next.id], "scrolled away")
                #expect(window.list.rowsView.selectedRowIndexes == IndexSet(integer: try window.row(of: next)), "scrolled away")
                #expect(window.isFullyVisible(try window.rowRect(of: next)), "scrolled away: the next item is above the bottom inset")
            }

            // The list was scrolled so that the next item is in view, and stays where it is.
            do {
                let window = try makeWindow()
                defer { window.cleanup() }
                let deleted = window.nonFavorites[0]
                let next = window.nonFavorites[1]
                window.historyWindow.show()
                await window.settle()
                let inViewY = window.topEdgeY(of: try window.rowRect(of: deleted))
                window.scroll(to: inViewY)
                try #require(window.isFullyVisible(try window.rowRect(of: deleted)))
                try #require(window.isFullyVisible(try window.rowRect(of: next)), "the next item is in view")
                let originBefore = window.originY

                window.harness.coordinator.delete(deleted)
                await window.settle()
                #expect(window.model.selectedItemID == next.id, "in view")
                #expect(window.model.selectedItemIDs == [next.id], "in view")
                #expect(window.list.rowsView.selectedRowIndexes == IndexSet(integer: try window.row(of: next)), "in view")
                #expect(window.isFullyVisible(try window.rowRect(of: next)), "in view")
                #expect(abs(window.originY - originBefore) <= 0.5, "in view: the list does not scroll")
            }
        }

        /// The default scroll that follows the layout of the window gives way to the user, who has
        /// seen the list where it is, also while it is yet to come right after the history opens.
        @Test
        @MainActor
        func aScrollByTheUserWhileTheHistoryOpensCancelsTheDefaultScrollThatFollowsTheOpening() async throws {
            for (name, userScroll) in Self.userScrolls {
                let window = try ViewportWindow(
                    size: NSSize(width: 620, height: 500),
                    favoriteCount: 20,
                    nonFavoriteCount: 50
                )
                defer { window.cleanup() }
                let target = window.nonFavorites[0]

                // The scrolls that wait for later turns of the main queue have not run yet.
                window.historyWindow.show()
                try userScroll(window)
                window.scroll(to: 1500)
                let placedY = window.originY
                let opening = try window.rowRect(of: target)
                try #require(abs(window.bottomEdgeY(of: opening) - placedY) > 0.5, "\(name): the default scroll would have moved the list")

                await window.settle()
                #expect(window.model.selectedItemID == target.id, "\(name)")
                #expect(abs(window.originY - placedY) <= 0.5, "\(name): the list stays where the user put it")
                #expect(!window.list.hasPendingDefaultScrollAfterLayout, "\(name)")
            }
        }

        /// The scrolls that wait for a later turn of the main queue find the selected item again
        /// then, as rows inserted above it in the meantime move it down.
        @Test
        @MainActor
        func aRowInsertedAboveTheSelectionBeforeTheDefaultScrollFollowsItDoesNotMoveTheScrollToAnotherRow() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 500),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            let target = window.nonFavorites[0]

            // The scroll that waits for the layout of the window has not run yet.
            window.historyWindow.show()
            let newFavorite = ClipboardItem.fixture(
                text: "clip FavNew",
                copiedAt: ViewportWindow.base.addingTimeInterval(1_000),
                isFavorite: true
            )
            window.model.items = [newFavorite] + window.model.items
            await window.settle()

            #expect(window.model.selectedItemID == target.id)
            try #require(try window.row(of: newFavorite) < window.row(of: target))
            try Self.expectDefaultScroll(to: target, in: window, fits: false, "a favorite listed above")
            try Self.expectSectionHeaderInView(above: target, in: window, "a favorite listed above")
        }

        /// Favoriting the selected item moves it to the favorites at the top of the list, and
        /// unfavoriting it moves it back; the list follows it both ways rather than leaving it
        /// out of view.
        @Test
        @MainActor
        func favoritingOrUnfavoritingTheSelectedItemScrollsToWhereItMoves() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 500),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            let selected = window.nonFavorites[30]
            window.historyWindow.show()
            await window.settle()
            window.select(selected)
            await window.settle()

            let deepRect = try window.rowRect(of: selected)
            window.scroll(to: window.topEdgeY(of: deepRect))
            try #require(window.isFullyVisible(deepRect))

            var favorited = selected
            favorited.isFavorite = true
            window.model.replace(favorited)
            await window.settle()
            #expect(window.model.selectedItemID == selected.id)
            let favoriteRect = try window.rowRect(of: favorited)
            try #require(favoriteRect.maxY < deepRect.minY, "the item moved up into the favorites")
            #expect(window.isFullyVisible(favoriteRect), "favorited")

            window.model.replace(selected)
            await window.settle()
            #expect(window.model.selectedItemID == selected.id)
            let backRect = try window.rowRect(of: selected)
            try #require(backRect.minY > favoriteRect.maxY, "the item moved back down")
            #expect(window.isFullyVisible(backRect), "unfavorited")
        }

        @Test
        @MainActor
        func reversingTheSortWhileTheHistoryIsOpenScrollsToWhereTheSelectionMoves() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 500),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            let selected = window.nonFavorites[0]
            window.historyWindow.show()
            await window.settle()
            #expect(window.model.selectedItemID == selected.id)

            let rect = try window.rowRect(of: selected)
            window.scroll(to: window.topEdgeY(of: rect))
            try #require(window.isFullyVisible(rect))

            window.model.isHistorySortReversed = true
            await window.settle()
            #expect(window.model.selectedItemID == selected.id)
            let reversedRect = try window.rowRect(of: selected)
            try #require(reversedRect.minY > rect.minY + 500, "the item moved far down")
            #expect(window.isFullyVisible(reversedRect))
        }

        @Test
        @MainActor
        func anItemChangingInTheBackgroundDoesNotMoveTheTilesOrTheirSelection() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 480, height: 420),
                favoriteCount: 20,
                nonFavoriteCount: 4,
                kind: .image
            )
            defer { window.cleanup() }
            let selected = window.nonFavorites[0]
            window.historyWindow.show()
            await window.settle()
            try #require(window.list.showsTiles)
            #expect(window.model.selectedItemID == selected.id)

            for (name, changed) in [("another item", window.favorites[3]), ("the selected item", selected)] {
                window.scroll(to: window.topY)
                try #require(!window.isFullyVisible(try window.rowRect(of: selected)), "\(name)")
                let originBefore = window.originY
                var updated = changed
                updated.title = "Renamed in the background"
                window.model.replace(updated)
                await window.settle()

                #expect(window.model.selectedItemID == selected.id, "\(name)")
                #expect(abs(window.originY - originBefore) <= 0.5, "\(name): the tiles stay where they are")
                #expect(window.list.rowsView.selectedRowIndexes == IndexSet(integer: try window.row(of: selected)), "\(name)")
            }
        }

        /// Putting the selection's rows back after a reload is not a scroll of its own, so the scroll
        /// that the history starts out with, scheduled for after the window has settled, still runs.
        @Test
        @MainActor
        func aBackgroundChangeDoesNotCancelTheDefaultScrollThatIsStillScheduled() async throws {
            let window = try ViewportWindow(favoriteCount: 2, nonFavoriteCount: 60)
            defer { window.cleanup() }
            let target = window.nonFavorites[0]

            window.historyWindow.show()
            window.scroll(to: 2200)
            try #require(window.originY > 1500)
            var updated = window.nonFavorites[10]
            updated.title = "Renamed in the background"
            window.model.replace(updated)
            await window.settle()

            #expect(window.model.selectedItemID == target.id)
            try Self.expectDefaultScroll(to: target, in: window, fits: true, "after the background change")
        }

        @Test
        @MainActor
        func anItemChangingInTheBackgroundKeepsAKeyboardMultipleSelection() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 700),
                favoriteCount: 2,
                nonFavoriteCount: 20
            )
            defer { window.cleanup() }
            let items = Array(window.nonFavorites.prefix(3))
            window.historyWindow.show()
            await window.settle()

            let list = window.list
            list.updateKeyboardMultipleSelection(.addCurrent)
            for _ in 0..<2 {
                list.moveKeyboardMultipleSelectionFocus(.down)
                list.updateKeyboardMultipleSelection(.addCurrent)
            }
            await window.settle()
            let rowsBefore = IndexSet(try items.map { try window.row(of: $0) })
            try #require(list.isKeyboardMultipleSelectionMode)
            try #require(list.rowsView.selectedRowIndexes == rowsBefore)
            let badgesBefore = items.map { list.selectionOrderBadgeNumber(forItemID: $0.id) }
            try #require(!badgesBefore.contains(nil))
            let selectedIDsBefore = window.model.selectedItemIDs
            try #require(selectedIDsBefore == Set(items.map(\.id)))

            var updated = items[1]
            updated.title = "Renamed in the background"
            window.model.replace(updated)
            await window.settle()

            #expect(list.isKeyboardMultipleSelectionMode)
            #expect(list.rowsView.selectedRowIndexes == rowsBefore)
            #expect(items.map { list.selectionOrderBadgeNumber(forItemID: $0.id) } == badgesBefore)
            #expect(window.model.selectedItemIDs == selectedIDsBefore)
        }

        @Test
        @MainActor
        func imageTilesScrollToTheTopWhenTheirLinesFitAndKeepTheSelectionAboveTheBottomInsetWhenTheyOverflow() async throws {
            let fitting = try ViewportWindow(
                size: NSSize(width: 480, height: 500),
                favoriteCount: 2,
                nonFavoriteCount: 21,
                kind: .image
            )
            defer { fitting.cleanup() }
            let fittingTarget = fitting.nonFavorites[0]
            fitting.historyWindow.show()
            await fitting.settle()
            try #require(fitting.list.showsTiles)
            #expect(fitting.model.selectedItemID == fittingTarget.id)
            try Self.expectDefaultScroll(to: fittingTarget, in: fitting, fits: true, "tiles fit")

            fitting.scroll(to: 600)
            #expect(fitting.originY > 500)
            fitting.historyWindow.hide()
            fitting.historyWindow.show()
            await fitting.settle()
            try Self.expectDefaultScroll(to: fittingTarget, in: fitting, fits: true, "tiles fit reopened")

            let overflowing = try ViewportWindow(
                size: NSSize(width: 480, height: 420),
                favoriteCount: 20,
                nonFavoriteCount: 4,
                kind: .image
            )
            defer { overflowing.cleanup() }
            let overflowingTarget = overflowing.nonFavorites[0]
            overflowing.historyWindow.show()
            await overflowing.settle()
            try #require(overflowing.list.showsTiles)
            #expect(overflowing.model.selectedItemID == overflowingTarget.id)
            try Self.expectDefaultScroll(to: overflowingTarget, in: overflowing, fits: false, "tiles overflow")

            overflowing.scroll(to: 0)
            overflowing.historyWindow.hide()
            overflowing.historyWindow.show()
            await overflowing.settle()
            try Self.expectDefaultScroll(to: overflowingTarget, in: overflowing, fits: false, "tiles overflow reopened")
        }

        @Test
        @MainActor
        func arrowKeysRevealTheNextRowAboveTheBottomInsetAndThePreviousOneBelowTheToolbar() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 500),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            let first = window.nonFavorites[0]
            let second = window.nonFavorites[1]
            window.historyWindow.show()
            await window.settle()
            try Self.expectDefaultScroll(to: first, in: window, fits: false, "first show")
            // The default item is the first non-favorite, right below the header of its section
            // that follows the last favorite.
            let firstRow = try window.row(of: first)
            let lastFavoriteRow = try window.row(of: try #require(window.favorites.last))
            #expect(window.list.tableRows.isSectionHeader(at: lastFavoriteRow + 1))
            #expect(firstRow == lastFavoriteRow + 2)

            #expect(window.list.moveSelection(.down))
            #expect(window.model.selectedItemID == second.id)
            let secondRect = try window.rowRect(of: second)
            #expect(window.isFullyVisible(secondRect))
            #expect(abs(window.originY - window.bottomEdgeY(of: secondRect)) <= 0.5)
            await window.settle()
            #expect(abs(window.originY - window.bottomEdgeY(of: secondRect)) <= 0.5)

            // The row above is out of view, and comes in at the top, below the toolbar.
            window.scroll(to: window.topEdgeY(of: secondRect))
            let firstRect = try window.rowRect(of: first)
            try #require(firstRect.minY < window.originY + window.insets.top)
            #expect(window.list.moveSelection(.up))
            #expect(window.model.selectedItemID == first.id)
            #expect(abs(window.originY - window.topEdgeY(of: firstRect)) <= 0.5)
            await window.settle()
            #expect(abs(window.originY - window.topEdgeY(of: firstRect)) <= 0.5)

            // The first item shows the header of its section, from the very top.
            window.scroll(to: 1500)
            while window.list.moveSelection(.up) {}
            #expect(window.model.selectedItemID == window.favorites[0].id)
            await window.settle()
            #expect(abs(window.originY - window.topY) <= 0.5)
        }

        @Test
        @MainActor
        func theFirstRowOfAListWithoutSectionsStaysBelowTheToolbarWhenAnArrowKeyReachesIt() async throws {
            for sortOption in [HistorySortOption.size, .numberOfCopies] {
                let window = try ViewportWindow(
                    selection: .firstItem,
                    size: NSSize(width: 620, height: 500),
                    favoriteCount: 0,
                    nonFavoriteCount: 60,
                    sortOption: sortOption,
                    pinsFavorites: false
                )
                defer { window.cleanup() }
                window.historyWindow.show()
                await window.settle()
                let hasRows = await TestSupport.waitUntil(timeout: .seconds(5)) {
                    !window.list.tableRows.isEmpty
                }
                try #require(hasRows, "\(sortOption.rawValue)")
                try #require(window.list.tableRows.isItem(at: 0), "\(sortOption.rawValue)")
                try #require(!window.list.tableRows.isSectionHeader(at: 0), "\(sortOption.rawValue)")

                #expect(window.list.moveSelection(.down))
                window.scroll(to: 800)
                #expect(window.originY > 500, "\(sortOption.rawValue)")
                #expect(window.list.moveSelection(.up))
                await window.settle()

                let rect = window.list.rowsView.rect(ofRow: 0)
                #expect(abs(window.originY - window.topY) <= 0.5, "\(sortOption.rawValue)")
                #expect(rect.minY >= window.originY + window.insets.top - 0.5, "\(sortOption.rawValue): the row is not under the toolbar")
            }
        }

        @Test
        @MainActor
        func replacingTheWindowWhileItIsShowingLeavesTheSelectionAndTheScrollAlone() async throws {
            for selection in [HistorySelectionPreference.latestNonFavorite, .lastSelected] {
                for usesSheet in [false, true] {
                    let window = try ViewportWindow(
                        selection: selection,
                        size: NSSize(width: 620, height: 500),
                        favoriteCount: 20,
                        nonFavoriteCount: 50
                    )
                    defer { window.cleanup() }
                    let context = "selection=\(selection.rawValue) sheet=\(usesSheet)"
                    window.historyWindow.show()
                    await window.settle()
                    window.scroll(to: 2200)
                    #expect(window.originY > 2000, "\(context)")
                    let selectedID = window.model.selectedItemID
                    let originBefore = window.originY
                    let oldWindow = window.historyWindow.window

                    // Hiding the window from screen sharing again, once it was shown to it, takes a new window.
                    window.model.preferences.showDuringScreenSharing = true
                    var sheet: NSWindow?
                    if usesSheet {
                        let sheetWindow = NSWindow(
                            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                            styleMask: [.titled],
                            backing: .buffered,
                            defer: false
                        )
                        sheetWindow.isReleasedWhenClosed = false
                        oldWindow.beginSheet(sheetWindow, completionHandler: nil)
                        sheet = sheetWindow
                    }
                    window.model.preferences.showDuringScreenSharing = false
                    if let sheet {
                        // A window with a sheet is replaced once the sheet has ended.
                        #expect(window.historyWindow.window === oldWindow, "\(context)")
                        oldWindow.endSheet(sheet)
                        sheet.orderOut(nil)
                        await window.settle()
                    }
                    try #require(window.historyWindow.window !== oldWindow, "\(context): the window was replaced")
                    window.historyWindow.window.alphaValue = 0
                    await window.settle()

                    #expect(window.model.selectedItemID == selectedID, "\(context)")
                    #expect(abs(window.originY - originBefore) <= 0.5, "\(context): origin \(window.originY), before \(originBefore)")
                }
            }
        }

        @Test
        @MainActor
        func anItemCopiedAgainOntoTheSelectedRowScrollsBackToItAndTheHiddenOpeningKeepsTheNewestCopy() async throws {
            let window = try ViewportWindow(
                selection: .lastSelected,
                size: NSSize(width: 620, height: 500),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            let selected = window.nonFavorites[0]
            window.historyWindow.show()
            await window.settle()
            window.select(selected)
            await window.settle()
            let selectedRow = try window.row(of: selected)

            window.scroll(to: 2200)
            #expect(window.originY > 2000)
            let rowCount = window.list.tableRows.count

            // Copying an older item again lists the new copy first, where the selected item was, and
            // selects it. The rows stay the same, and so does the selected row. The store
            // gives a copy of content it holds the ID of the item it already has.
            let older = window.nonFavorites[49]
            let recopy = ClipboardItem.fixture(
                id: older.id,
                text: older.text,
                copiedAt: ViewportWindow.base.addingTimeInterval(200)
            )
            window.model.insert(recopy)
            await window.settle()
            #expect(window.model.selectedItemID == recopy.id)
            #expect(window.list.tableRows.count == rowCount)
            #expect(try window.row(of: recopy) == selectedRow)
            #expect(window.list.rowsView.selectedRowIndexes == IndexSet(integer: selectedRow))
            let recopyRect = try window.rowRect(of: recopy)
            #expect(window.isFullyVisible(recopyRect))
            #expect(window.originY < 2000)

            // An item copied while the history is hidden, and the history opened in the same turn,
            // is not replaced by the selection of the list that is still being reloaded.
            window.historyWindow.hide()
            let hiddenCopy = ClipboardItem.fixture(
                text: "clip HiddenNewNonFav",
                copiedAt: ViewportWindow.base.addingTimeInterval(210)
            )
            window.model.insert(hiddenCopy)
            window.historyWindow.show()
            #expect(window.model.selectedItemID == hiddenCopy.id)
            await window.settle()
            #expect(window.model.selectedItemID == hiddenCopy.id)
            #expect(window.model.selectedItemIDs == [hiddenCopy.id])
            let hiddenRow = try window.row(of: hiddenCopy)
            #expect(window.list.rowsView.selectedRowIndexes == IndexSet(integer: hiddenRow))
            #expect(window.isFullyVisible(try window.rowRect(of: hiddenCopy)))
        }

        @Test
        @MainActor
        func showInHistoryCentersTheItemWithoutTheScrollsOfTheSelectionOverwritingIt() async throws {
            let window = try ViewportWindow(
                size: NSSize(width: 620, height: 500),
                favoriteCount: 20,
                nonFavoriteCount: 50
            )
            defer { window.cleanup() }
            window.historyWindow.show()
            await window.settle()

            // The item is found through a filter, and shown in the whole history.
            window.controller.historyToolbar(window.toolbar, didSetFilterContentType: .favorites, isSelected: true)
            await window.settle()
            let target = window.nonFavorites[24]
            window.controller.showInHistory(target)
            await window.settle()

            #expect(window.model.selectedItemID == target.id)
            #expect(!window.model.isHistoryFilterActive)
            let rect = try window.rowRect(of: target)
            let center = window.originY + window.insets.top + window.visibleHeight / 2
            #expect(abs(rect.midY - center) <= 0.5, "centered: row middle \(rect.midY), list middle \(center)")
        }

        @MainActor
        private static func collectLabels(in root: NSView) -> [HistoryFixedTextColorLabel] {
            var results: [HistoryFixedTextColorLabel] = []
            if let label = root as? HistoryFixedTextColorLabel, !label.isHidden, label.superview != nil {
                results.append(label)
            }
            for subview in root.subviews where !subview.isHidden {
                results.append(contentsOf: collectLabels(in: subview))
            }
            return results
        }
    }
    /// A link row decodes the pictures of a stored preview in the background via
    /// `ImageAssetThumbnailLoader.shared`.
    @Suite(.serialized)
    struct LinkRowImageLoadingTests {
        private static let pageURL = URL(string: "https://site.example/page")!

        private enum Picture: CaseIterable, Sendable {
            case favicon
            case preview
        }

        private enum Change: CaseIterable, Sendable {
            case maskedWhileLoading
            case reusedForAnotherItemWhileLoading
            case previewsTurnedOffWhileLoading
        }

        private static var screenScale: CGFloat { NSScreen.main?.backingScaleFactor ?? 2 }

        private static var faviconPixelSize: Int {
            let side = HistoryRow.typeIconSize
            return ImageAssetThumbnailLoader.maximumPixelSize(forDisplaySize: CGSize(width: side, height: side), scale: screenScale)
        }

        private static var previewPixelSize: Int {
            let size = CGSize(width: HistoryRow.linkPreviewImageWidth * 2, height: HistoryRow.linkPreviewImageHeight * 2)
            return ImageAssetThumbnailLoader.maximumPixelSize(forDisplaySize: size, scale: screenScale)
        }

        private static func writePNG(named name: String, width: Int, height: Int, in directory: URL) throws -> URL {
            let rep = try TestSupport.makeBitmap(pixelsWide: width, pixelsHigh: height)
            let url = directory.appendingPathComponent(name)
            try #require(rep.representation(using: .png, properties: [:])).write(to: url)
            return url
        }

        /// Returns once the row's request for `url` has delivered its result. The loader calls
        /// the requests for one picture in the order they were made, so a request made after the
        /// row's is answered after it.
        @MainActor
        private static func waitForDecode(of url: URL, maximumPixelSize: Int) async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let cached = ImageAssetThumbnailLoader.shared.thumbnail(for: url, maximumPixelSize: maximumPixelSize) { _ in
                    continuation.resume()
                }
                if cached != nil {
                    // Decoded already: the row's callback is queued on the main queue ahead of this one.
                    DispatchQueue.main.async { continuation.resume() }
                }
            }
        }

        @MainActor
        private static func toolTips(in view: NSView) -> [String] {
            ([view.toolTip].compactMap { $0 }) + view.subviews.flatMap { toolTips(in: $0) }
        }

        @MainActor
        private static func previewImageViews(in view: NSView) -> [NSImageView] {
            let own = (view as? NSImageView).map { String(describing: type(of: $0)).contains("AspectFill") ? [$0] : [] } ?? []
            return own + view.subviews.flatMap { previewImageViews(in: $0) }
        }

        @MainActor
        private static func makeRow() -> HistoryItemRowLinkView {
            HistoryItemRowLinkView(frame: NSRect(x: 0, y: 0, width: 480, height: HistoryRow.height))
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func faviconIsShownOnceDecoded() async throws {
            TestSupport.ensureAppKitInitialized()
            try await TestSupport.withTemporaryDirectory { directory in
                let faviconURL = try Self.writePNG(named: "favicon.png", width: 32, height: 32, in: directory)
                let preview = LinkPreview(url: Self.pageURL, title: "Site", description: nil, image: nil, favicon: nil, faviconURL: faviconURL)
                let row = Self.makeRow()

                row.configureForTest(item: .fixture(kind: .link, text: Self.pageURL.absoluteString), linkPreview: preview, showsLinkPreview: true)
                #expect(!Self.toolTips(in: row).contains("site.example"))

                await Self.waitForDecode(of: faviconURL, maximumPixelSize: Self.faviconPixelSize)
                #expect(Self.toolTips(in: row).contains("site.example"))
            }
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func previewImageIsShownOnceDecoded() async throws {
            TestSupport.ensureAppKitInitialized()
            try await TestSupport.withTemporaryDirectory { directory in
                let imageURL = try Self.writePNG(named: "preview.png", width: 96, height: 48, in: directory)
                let preview = LinkPreview(url: Self.pageURL, title: "Site", description: nil, image: nil, favicon: nil, imageURL: imageURL)
                let row = Self.makeRow()

                row.configureForTest(item: .fixture(kind: .link, text: Self.pageURL.absoluteString), linkPreview: preview, showsLinkPreview: true)
                let imageView = try #require(Self.previewImageViews(in: row).first)
                #expect(imageView.image == nil)

                await Self.waitForDecode(of: imageURL, maximumPixelSize: Self.previewPixelSize)
                #expect(imageView.image != nil)
            }
        }

        @Test(.timeLimit(.minutes(1)), arguments: Picture.allCases, Change.allCases)
        @MainActor
        private func aPictureThatArrivesAfterTheRowChangedIsNotShown(picture: Picture, change: Change) async throws {
            TestSupport.ensureAppKitInitialized()
            try await TestSupport.withTemporaryDirectory { directory in
                let pictureURL = try Self.writePNG(named: "picture.png", width: 32, height: 32, in: directory)
                let preview: LinkPreview
                let pixelSize: Int
                switch picture {
                case .favicon:
                    preview = LinkPreview(url: Self.pageURL, title: "Site", description: nil, image: nil, favicon: nil, faviconURL: pictureURL)
                    pixelSize = Self.faviconPixelSize
                case .preview:
                    preview = LinkPreview(url: Self.pageURL, title: "Site", description: nil, image: nil, favicon: nil, imageURL: pictureURL)
                    pixelSize = Self.previewPixelSize
                }
                let itemID = UUID()
                let row = Self.makeRow()

                row.configureForTest(
                    item: .fixture(id: itemID, kind: .link, text: Self.pageURL.absoluteString),
                    linkPreview: preview,
                    showsLinkPreview: true
                )
                // The picture view stays with the row when it is no longer shown.
                let previewImageView = Self.previewImageViews(in: row).first

                // A row that stays as it is. The loader answers the requests for one picture in
                // the order they were made, so once the wait below is over, this row has been
                // answered too, which shows that the wait used the same request as the rows.
                let controlRow = Self.makeRow()
                controlRow.configureForTest(
                    item: .fixture(kind: .link, text: Self.pageURL.absoluteString),
                    linkPreview: preview,
                    showsLinkPreview: true
                )
                let controlImageView = Self.previewImageViews(in: controlRow).first

                switch change {
                case .maskedWhileLoading:
                    row.configureForTest(
                        item: .fixture(id: itemID, kind: .link, text: Self.pageURL.absoluteString, sensitivity: .sensitive),
                        linkPreview: preview,
                        showsLinkPreview: true
                    )
                case .reusedForAnotherItemWhileLoading:
                    row.prepareForReuse()
                    row.configureForTest(
                        item: .fixture(kind: .link, text: "https://other.example/page"),
                        showsLinkPreview: true
                    )
                case .previewsTurnedOffWhileLoading:
                    row.configureForTest(
                        item: .fixture(id: itemID, kind: .link, text: Self.pageURL.absoluteString),
                        linkPreview: preview,
                        showsLinkPreview: false
                    )
                }

                await Self.waitForDecode(of: pictureURL, maximumPixelSize: pixelSize)
                switch picture {
                case .favicon:
                    #expect(Self.toolTips(in: controlRow).contains("site.example"), "The loader had not answered the control row")
                    #expect(!Self.toolTips(in: row).contains("site.example"))
                case .preview:
                    #expect(try #require(controlImageView).image != nil, "The loader had not answered the control row")
                    #expect(try #require(previewImageView).image == nil)
                }
            }
        }
    }

    @Suite(.serialized)
    struct HistoryWindowBehaviorTests {
        @Test
        @MainActor
        func commandPaletteRunsCommandShortcuts() async throws {
            TestSupport.ensureAppKitInitialized()

            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.preferences.hideOnFocusLoss = false
            let item = ClipboardItem.fixture(kind: .text, text: "Editable clip")
            try harness.seedHistory([item])

            let historyWindow = HistoryWindow(model: harness.model, coordinator: harness.coordinator)
            historyWindow.window.alphaValue = 0
            historyWindow.show()
            defer {
                TestSupport.tearDownHistoryWindow(historyWindow)
            }

            // ⌘K opens the command palette sheet.
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 40, modifiers: [.command]))
            let paletteSheet = try #require(historyWindow.window.attachedSheet as? CommandPaletteSheetWindow)

            // Space is a plain key for typing in the search field, not a command shortcut.
            #expect(!paletteSheet.performKeyEquivalent(with: try TestSupport.keyDownEvent(keyCode: 49)))
            #expect(historyWindow.window.attachedSheet === paletteSheet)

            // ⌘S runs Add to Favorites and closes the command palette.
            #expect(paletteSheet.performKeyEquivalent(with: try TestSupport.keyDownEvent(keyCode: 1, modifiers: [.command])))
            #expect(harness.currentItem(item.id)?.isFavorite == true)
            #expect(historyWindow.window.attachedSheet == nil)

            // ⌘K then ⌘E closes the command palette and opens the preview editor sheet.
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 40, modifiers: [.command]))
            let editPaletteSheet = try #require(historyWindow.window.attachedSheet as? CommandPaletteSheetWindow)
            #expect(editPaletteSheet.performKeyEquivalent(with: try TestSupport.keyDownEvent(keyCode: 14, modifiers: [.command])))
            let editorOpened = await TestSupport.waitUntil(timeout: .seconds(5)) {
                guard let sheet = historyWindow.window.attachedSheet,
                      !(sheet is CommandPaletteSheetWindow),
                      let contentView = sheet.contentView else {
                    return false
                }
                return findEditableTextView(in: contentView) != nil
            }
            #expect(editorOpened)
            if let editSheet = historyWindow.window.attachedSheet {
                if let vc = editSheet.contentViewController {
                    TestSupport.drainDelayedPerforms([vc])
                }
                historyWindow.window.endSheet(editSheet)
            }

            // ⌘K then ⌘R closes the command palette and opens the Rename sheet.
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 40, modifiers: [.command]))
            let renamePaletteSheet = try #require(historyWindow.window.attachedSheet as? CommandPaletteSheetWindow)
            #expect(renamePaletteSheet.performKeyEquivalent(with: try TestSupport.keyDownEvent(keyCode: 15, modifiers: [.command])))
            let renameOpened = await TestSupport.waitUntil(timeout: .seconds(5)) {
                guard let sheet = historyWindow.window.attachedSheet,
                      !(sheet is CommandPaletteSheetWindow) else {
                    return false
                }
                return true
            }
            #expect(renameOpened)
        }

        @Test
        @MainActor
        func commandPaletteLeavesDeleteKeysToATypedQuery() throws {
            TestSupport.ensureAppKitInitialized()

            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.preferences.hideOnFocusLoss = false
            let item = ClipboardItem.fixture(kind: .text, text: "Deletable clip")
            try harness.seedHistory([item])

            var transientTargets: [AnyObject] = []
            let historyWindow = HistoryWindow(model: harness.model, coordinator: harness.coordinator)
            historyWindow.window.alphaValue = 0
            historyWindow.show()
            defer {
                TestSupport.tearDownHistoryWindow(historyWindow, keepingAlive: transientTargets)
            }

            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 40, modifiers: [.command]))
            let paletteSheet = try #require(historyWindow.window.attachedSheet as? CommandPaletteSheetWindow)
            transientTargets.append(paletteSheet)
            if let vc = paletteSheet.contentViewController {
                transientTargets.append(vc)
            }
            let contentView = try #require(paletteSheet.contentView)
            let searchField = try #require(findEditableTextField(in: contentView))
            let commandDelete = try TestSupport.keyDownEvent(keyCode: 51, modifiers: [.command])

            // With a query typed, ⌘⌫ is left to the search field and the item stays.
            searchField.stringValue = "Del"
            #expect(!paletteSheet.performKeyEquivalent(with: commandDelete))
            #expect(harness.currentItem(item.id) != nil)
            #expect(historyWindow.window.attachedSheet === paletteSheet)

            // With nothing typed, ⌘⌫ runs Delete as the palette lists it.
            searchField.stringValue = ""
            #expect(paletteSheet.performKeyEquivalent(with: commandDelete))
            #expect(harness.currentItem(item.id) == nil)
        }

        @Test
        @MainActor
        func windowFrameIsSavedOnceTheWindowHasBeenShown() throws {
            TestSupport.ensureAppKitInitialized()

            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            let historyWindow = HistoryWindow(model: harness.model, coordinator: harness.coordinator)
            historyWindow.window.alphaValue = 0
            defer { TestSupport.tearDownHistoryWindow(historyWindow) }

            historyWindow.show()
            historyWindow.saveWindowFrame()

            let frame = historyWindow.window.frame
            let preferences = harness.model.preferences
            #expect(preferences.historyWindowX == Double(frame.origin.x))
            #expect(preferences.historyWindowY == Double(frame.origin.y))
            #expect(preferences.historyWindowWidth == Double(frame.width))
            #expect(preferences.historyWindowHeight == Double(frame.height))
            #expect(harness.preferencesStore.load().historyWindowWidth == Double(frame.width))
        }

        @Test
        @MainActor
        func windowFrameIsNotSavedBeforeTheWindowHasBeenShown() throws {
            TestSupport.ensureAppKitInitialized()

            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            var initialPrefs = harness.model.preferences
            initialPrefs.openWindowStrategy = HistoryWindowOpenStrategy.lastLocation.rawValue
            initialPrefs.historyWindowX = 222
            initialPrefs.historyWindowY = 333
            initialPrefs.historyWindowWidth = 520
            initialPrefs.historyWindowHeight = 460
            harness.model.preferences = initialPrefs
            harness.preferencesStore.save(initialPrefs)

            let historyWindow = HistoryWindow(model: harness.model, coordinator: harness.coordinator)
            defer { TestSupport.tearDownHistoryWindow(historyWindow) }
            historyWindow.saveWindowFrame()
            #expect(harness.model.preferences.historyWindowX == 222)
            #expect(harness.model.preferences.historyWindowY == 333)
        }

        @Test
        @MainActor
        func commandPaletteAndCmdUShortcutHandleImageAndFileSensitivityAndEncryptedOpenGuards() throws {
            TestSupport.ensureAppKitInitialized()

            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.preferences.hideOnFocusLoss = false

            let secretToken = ["sk", "-proj-cmd-", String(repeating: "d4F6gH8j", count: 4)].joined()
            let pngData = try TestSupport.makePNGData(pixelWidth: 48, pixelHeight: 36)

            let plainImgID = UUID()
            let plainImgURL = try harness.historyStore.writeManagedAsset(pngData: pngData, role: .image, clipID: plainImgID, encrypted: false)
            let plainImg = ClipboardItem.fixture(
                id: plainImgID,
                kind: .image,
                text: nil,
                assetPath: plainImgURL.path,
                copiedAt: Date(timeIntervalSince1970: 1_700_000_500)
            )

            let encImgID = UUID()
            let encImgURL = try harness.historyStore.writeManagedAsset(pngData: pngData, role: .image, clipID: encImgID, encrypted: true)
            let encImg = ClipboardItem.fixture(
                id: encImgID,
                kind: .image,
                text: "Secret \(secretToken)",
                assetPath: encImgURL.path,
                copiedAt: Date(timeIntervalSince1970: 1_700_000_400)
            )

            let realFileA = harness.supportDirectory.appendingPathComponent("alpha.txt")
            let realFileB = harness.supportDirectory.appendingPathComponent("beta.txt")
            try Data("alpha".utf8).write(to: realFileA)
            try Data("beta".utf8).write(to: realFileB)

            let singleFile = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: [realFileA.path],
                copiedAt: Date(timeIntervalSince1970: 1_700_000_300)
            )
            let missingFile = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: [harness.supportDirectory.appendingPathComponent("missing.txt").path],
                copiedAt: Date(timeIntervalSince1970: 1_700_000_200),
                sensitivity: .sensitive
            )
            let multiFile = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: [realFileA.path, realFileB.path],
                copiedAt: Date(timeIntervalSince1970: 1_700_000_100)
            )

            try harness.seedHistory([plainImg, encImg, singleFile, missingFile, multiFile])

            var transientTargets: [AnyObject] = []
            let historyWindow = HistoryWindow(model: harness.model, coordinator: harness.coordinator)
            historyWindow.window.alphaValue = 0
            historyWindow.show()
            defer {
                TestSupport.tearDownHistoryWindow(historyWindow, keepingAlive: transientTargets)
            }

            func findTableView(in root: NSView) -> NSTableView? {
                if let tv = root as? NSTableView {
                    return tv
                }
                for sub in root.subviews {
                    if let found = findTableView(in: sub) {
                        return found
                    }
                }
                return nil
            }

            func allTextValues(in root: NSView) -> [String] {
                var strings: [String] = []
                if let tf = root as? NSTextField {
                    strings.append(tf.stringValue)
                }
                for sub in root.subviews {
                    strings.append(contentsOf: allTextValues(in: sub))
                }
                return strings
            }

            func paletteCommandTitles(selecting item: ClipboardItem) throws -> [String] {
                harness.model.selectedItemID = item.id
                harness.model.selectedItemIDs = [item.id]
                harness.model.selectedItemIDsInSelectionOrder = [item.id]

                historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 40, modifiers: [.command]))
                let sheet = try #require(historyWindow.window.attachedSheet as? CommandPaletteSheetWindow)
                let sheetVC = sheet.contentViewController
                transientTargets.append(sheet)
                if let sheetVC {
                    transientTargets.append(sheetVC)
                }
                defer {
                    let sheetTargets: [AnyObject] = [sheet] + (sheetVC.map { [$0] } ?? [])
                    TestSupport.drainDelayedPerforms(sheetTargets)
                    historyWindow.window.endSheet(sheet)
                    TestSupport.drainDelayedPerforms(sheetTargets)
                }

                let contentView = try #require(sheet.contentView)
                contentView.layoutSubtreeIfNeeded()
                let tableView = try #require(findTableView(in: contentView))
                let column = tableView.tableColumns.first
                var titles: [String] = []
                for row in 0..<tableView.numberOfRows {
                    if let cellView = tableView.delegate?.tableView?(tableView, viewFor: column, row: row) {
                        titles.append(contentsOf: allTextValues(in: cellView))
                    }
                }
                return titles
            }

            // 1. Plain .png image includes Mark as Sensitive AND Open With...
            let plainImgTitles = try paletteCommandTitles(selecting: plainImg)
            #expect(plainImgTitles.contains(L10n.string("Mark as Sensitive")))
            #expect(plainImgTitles.contains(L10n.string("Open With...")))

            // 2. Encrypted .enc image includes Show Sensitive Content + Mark as Not Sensitive and OMITS Open in ... / Open With...!
            let encImgTitles = try paletteCommandTitles(selecting: encImg)
            #expect(encImgTitles.contains(L10n.string("Show Sensitive Content")))
            #expect(encImgTitles.contains(L10n.string("Mark as Not Sensitive")))
            #expect(!encImgTitles.contains(L10n.string("Open With...")))
            #expect(!encImgTitles.contains { $0.hasPrefix("Open in ") })

            // 3. Cmd+U (keyCode 32, .command) toggles Show Sensitive Content -> Hide Sensitive Content on the selected .enc image!
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 32, modifiers: [.command]))
            let revealedEncImgTitles = try paletteCommandTitles(selecting: encImg)
            #expect(revealedEncImgTitles.contains(L10n.string("Hide Sensitive Content")))

            // 4. Single .file, missing .file, and multiple .file Command Palette builders all expose sensitivity commands!
            let singleFileTitles = try paletteCommandTitles(selecting: singleFile)
            #expect(singleFileTitles.contains(L10n.string("Mark as Sensitive")))

            let missingFileTitles = try paletteCommandTitles(selecting: missingFile)
            #expect(missingFileTitles.contains(L10n.string("Show Sensitive Content")))
            #expect(missingFileTitles.contains(L10n.string("Mark as Not Sensitive")))

            let multiFileTitles = try paletteCommandTitles(selecting: multiFile)
            #expect(multiFileTitles.contains(L10n.string("Mark as Sensitive")))
        }

        @Test
        @MainActor
        func previewSheetLeftAndRightArrowsNavigateOnlyWhenShowingTiles() throws {
            TestSupport.ensureAppKitInitialized()

            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.preferences.hideOnFocusLoss = false
            harness.model.preferences.showImagesAsTiles = true
            harness.model.selectedHistoryFilterContentTypes = [.images]

            let pngData = try TestSupport.makePNGData(pixelWidth: 48, pixelHeight: 36)
            let imageAID = UUID()
            let imageAURL = try harness.historyStore.writeManagedAsset(pngData: pngData, role: .image, clipID: imageAID, encrypted: false)
            var imageA = ClipboardItem.fixture(
                id: imageAID,
                kind: .image,
                text: nil,
                assetPath: imageAURL.path,
                copiedAt: Date(timeIntervalSince1970: 1_700_000_200)
            )
            imageA.imageWidth = 48
            imageA.imageHeight = 36

            let imageBID = UUID()
            let imageBURL = try harness.historyStore.writeManagedAsset(pngData: pngData, role: .image, clipID: imageBID, encrypted: false)
            var imageB = ClipboardItem.fixture(
                id: imageBID,
                kind: .image,
                text: nil,
                assetPath: imageBURL.path,
                copiedAt: Date(timeIntervalSince1970: 1_700_000_100)
            )
            imageB.imageWidth = 48
            imageB.imageHeight = 36

            try harness.seedHistory([imageA, imageB])

            let historyWindow = HistoryWindow(model: harness.model, coordinator: harness.coordinator)
            historyWindow.window.alphaValue = 0
            historyWindow.show()
            defer { TestSupport.tearDownHistoryWindow(historyWindow) }

            let contentRoot = try #require(historyWindow.window.contentView)
            contentRoot.layoutSubtreeIfNeeded()
            try #require(harness.model.selectedItem?.id == imageA.id)

            @MainActor
            func dismissAndDrainSheet(_ sheet: NSWindow, controller: ItemPreviewDialogController) {
                TestSupport.drainDelayedPerforms([sheet, controller])
                if historyWindow.window.attachedSheet === sheet {
                    historyWindow.window.endSheet(sheet)
                }
                TestSupport.drainDelayedPerforms([sheet, controller])
            }

            // Open preview sheet via Space (keyCode 49).
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 49))
            let tileSheet = try #require(historyWindow.window.attachedSheet)
            let tilePreviewController = try #require(tileSheet.contentViewController as? ItemPreviewDialogController)
            defer { dismissAndDrainSheet(tileSheet, controller: tilePreviewController) }
            #expect(tilePreviewController.item.id == imageA.id)

            // With showsTiles == true, Right (124) and Left (123) move selection and update the previewed item.
            tileSheet.sendEvent(try TestSupport.keyDownEvent(keyCode: 124, windowNumber: tileSheet.windowNumber))
            #expect(harness.model.selectedItem?.id == imageB.id)
            #expect(tilePreviewController.item.id == imageB.id)

            tileSheet.sendEvent(try TestSupport.keyDownEvent(keyCode: 123, windowNumber: tileSheet.windowNumber))
            #expect(harness.model.selectedItem?.id == imageA.id)
            #expect(tilePreviewController.item.id == imageA.id)

            // Close sheet, switch to list mode (showsTiles == false), and reopen preview sheet.
            dismissAndDrainSheet(tileSheet, controller: tilePreviewController)
            #expect(historyWindow.window.attachedSheet == nil)
            harness.model.preferences.showImagesAsTiles = false
            contentRoot.layoutSubtreeIfNeeded()

            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 49))
            let listSheet = try #require(historyWindow.window.attachedSheet)
            let listPreviewController = try #require(listSheet.contentViewController as? ItemPreviewDialogController)
            defer { dismissAndDrainSheet(listSheet, controller: listPreviewController) }
            #expect(listSheet !== tileSheet)
            #expect(listPreviewController.item.id == imageA.id)

            // With showsTiles == false, Right (124) does not move off row 0, Down (125) moves to row 1
            // (positive control that listSheet receives arrows), Left (123) does not move off row 1,
            // and Up (126) returns to row 0.
            listSheet.sendEvent(try TestSupport.keyDownEvent(keyCode: 124, windowNumber: listSheet.windowNumber))
            #expect(harness.model.selectedItem?.id == imageA.id)
            #expect(listPreviewController.item.id == imageA.id)

            listSheet.sendEvent(try TestSupport.keyDownEvent(keyCode: 125, windowNumber: listSheet.windowNumber))
            #expect(harness.model.selectedItem?.id == imageB.id)
            #expect(listPreviewController.item.id == imageB.id)

            listSheet.sendEvent(try TestSupport.keyDownEvent(keyCode: 123, windowNumber: listSheet.windowNumber))
            #expect(harness.model.selectedItem?.id == imageB.id)
            #expect(listPreviewController.item.id == imageB.id)

            listSheet.sendEvent(try TestSupport.keyDownEvent(keyCode: 126, windowNumber: listSheet.windowNumber))
            #expect(harness.model.selectedItem?.id == imageA.id)
            #expect(listPreviewController.item.id == imageA.id)
        }
    }

    @Suite(.serialized)
    struct SettingsViewWiringTests {
        @MainActor
        private static func makeLockedCoordinatorHarness(
            supportDirectory: URL,
            keyProvider: any DatabaseKeyProvider
        ) throws -> TestCoordinatorHarness {
            try TestSupport.makeTestCoordinator(
                supportDirectory: supportDirectory,
                keyProvider: keyProvider,
                probeStoreBeforeInit: true
            )
        }

        @MainActor
        private static func safeAXAttribute(_ attr: NSAccessibility.Attribute, of object: AnyObject) -> Any? {
            guard let supported = object.accessibilityAttributeNames?(),
                  supported.contains(attr) else {
                return nil
            }
            return object.accessibilityAttributeValue?(attr)
        }

        @MainActor
        private static func collectAccessibilityObjects(in root: AnyObject) -> [AnyObject] {
            var visited = Set<ObjectIdentifier>()
            var result: [AnyObject] = []
            func walk(_ object: AnyObject) {
                guard visited.insert(ObjectIdentifier(object)).inserted else { return }
                result.append(object)
                if let children = object.accessibilityChildren?() {
                    for child in children {
                        walk(child as AnyObject)
                    }
                }
                if let children = safeAXAttribute(.children, of: object) as? [AnyObject] {
                    for child in children {
                        walk(child)
                    }
                }
                if let view = object as? NSView {
                    for subview in view.subviews {
                        walk(subview)
                    }
                }
            }
            walk(root)
            return result
        }

        @MainActor
        private static func axStringAttributes(of object: AnyObject) -> [String] {
            var values: [String] = []
            if let label = object.accessibilityLabel?(), !label.isEmpty { values.append(label) }
            if let title = object.accessibilityTitle?(), !title.isEmpty { values.append(title) }
            let valueSel = NSSelectorFromString("accessibilityValue")
            if object.responds(to: valueSel),
               let val = object.perform(valueSel)?.takeUnretainedValue() as? String,
               !val.isEmpty {
                values.append(val)
            }
            for attr: NSAccessibility.Attribute in [.title, .description, .value] {
                if let str = safeAXAttribute(attr, of: object) as? String, !str.isEmpty {
                    values.append(str)
                }
            }
            return values
        }

        @MainActor
        private static func axRole(of object: AnyObject) -> NSAccessibility.Role? {
            if let role = object.accessibilityRole?() {
                return role
            }
            if let rawRole = safeAXAttribute(.role, of: object) as? String {
                return NSAccessibility.Role(rawValue: rawRole)
            }
            return nil
        }

        @MainActor
        private static func axSubrole(of object: AnyObject) -> NSAccessibility.Subrole? {
            if let subrole = object.accessibilitySubrole?() {
                return subrole
            }
            if let rawSubrole = safeAXAttribute(.subrole, of: object) as? String {
                return NSAccessibility.Subrole(rawValue: rawSubrole)
            }
            return nil
        }

        @MainActor
        private static func axIsEnabled(_ object: AnyObject) -> Bool {
            if let enabled = object.isAccessibilityEnabled?() {
                return enabled
            }
            if let number = safeAXAttribute(.enabled, of: object) as? NSNumber {
                return number.boolValue
            }
            return false
        }

        @MainActor
        private static func renderedStrings(in root: NSView) -> [String] {
            var strings: [String] = []
            for view in allViewDescendants(in: root, includeGlassContentView: false) {
                if let tf = view as? NSTextField, !tf.isHidden, !tf.stringValue.isEmpty {
                    strings.append(tf.stringValue)
                } else if let button = view as? NSButton, !button.isHidden, !button.title.isEmpty {
                    strings.append(button.title)
                }
            }
            for element in collectAccessibilityObjects(in: root) {
                strings.append(contentsOf: axStringAttributes(of: element))
            }
            return strings
        }

        @MainActor
        private static func findHostedButton(titled title: String, in root: NSView) -> (isEnabled: Bool, press: () -> Void)? {
            for view in allViewDescendants(in: root, includeGlassContentView: false) {
                if let button = view as? NSButton, !button.isHidden, button.title == title {
                    return (
                        isEnabled: button.isEnabled,
                        press: { button.performClick(nil) }
                    )
                }
            }
            for element in collectAccessibilityObjects(in: root) where axRole(of: element) == .button {
                if axStringAttributes(of: element).contains(title) {
                    return (
                        isEnabled: axIsEnabled(element),
                        press: {
                            if element.accessibilityPerformPress?() == true {
                                return
                            }
                            if let actions = element.accessibilityActionNames?(), actions.contains(.press) {
                                element.accessibilityPerformAction?(.press)
                            }
                        }
                    )
                }
            }
            return nil
        }

        @MainActor
        private static func findHostedSwitchEnabledState(labeled label: String, in root: NSView) -> Bool? {
            let switches = allViewDescendants(in: root, includeGlassContentView: false).compactMap { $0 as? NSSwitch }.filter { !$0.isHidden }
            if let matchingSwitch = switches.first(where: { axStringAttributes(of: $0).contains(label) }) {
                return matchingSwitch.isEnabled
            }
            if switches.count == 1 {
                return switches[0].isEnabled
            }
            for element in collectAccessibilityObjects(in: root) {
                let role = axRole(of: element)
                if role == .checkBox || axSubrole(of: element) == .switch {
                    if axStringAttributes(of: element).contains(label) {
                        return axIsEnabled(element)
                    }
                }
            }
            return nil
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func changingAPreferenceInTheSettingsWindowSavesIt() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }

            let hostingView = NSHostingView(
                rootView: SettingsView(model: harness.model).environmentObject(harness.coordinator)
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 680, height: 500),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.contentView = hostingView
            window.orderFront(nil)
            defer {
                TestSupport.drainDelayedPerforms([window, hostingView])
                window.orderOut(nil)
                window.contentView = nil
                TestSupport.drainDelayedPerforms([window, hostingView])
            }
            hostingView.layoutSubtreeIfNeeded()

            let original = harness.model.preferences.warnOnClearHistory
            #expect(harness.preferencesStore.load().warnOnClearHistory == original)

            harness.model.preferences.warnOnClearHistory.toggle()
            let saved = await TestSupport.waitUntil(timeout: .seconds(5)) {
                harness.preferencesStore.load().warnOnClearHistory != original
            }
            #expect(saved, "The view did not save the changed preference")
        }

        /// Shows the settings view in an invisible window, laid out, and returns
        /// what closes the window again.
        @MainActor
        private static func showHistorySettingsWindow(for harness: TestCoordinatorHarness) -> () -> Void {
            let hostingView = NSHostingView(
                rootView: SettingsView(model: harness.model).environmentObject(harness.coordinator)
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 680, height: 500),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.contentView = hostingView
            window.orderFront(nil)
            hostingView.layoutSubtreeIfNeeded()
            return {
                TestSupport.drainDelayedPerforms([window, hostingView])
                window.orderOut(nil)
                window.contentView = nil
                TestSupport.drainDelayedPerforms([window, hostingView])
            }
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func choosingTheLastSelectedItemInHistorySettingsPersistsBothPreferenceBlobs() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.coordinator.settingsSection = .history
            let closeSettingsWindow = Self.showHistorySettingsWindow(for: harness)
            defer { closeSettingsWindow() }

            #expect(harness.preferencesStore.loadForkPreferences().historySelection == "firstItem")
            #expect(harness.preferencesStore.load().updateHistoryAfterAction)

            harness.model.forkPreferences.historySelection = HistorySelectionPreference.lastSelected.rawValue
            let savedLastSelected = await TestSupport.waitUntil(timeout: .seconds(5)) {
                harness.preferencesStore.loadForkPreferences().historySelection == "lastSelected"
            }
            #expect(savedLastSelected, "The view did not save the chosen selection preference")
            #expect(harness.preferencesStore.load().rememberHistorySelection == true)
            #expect(harness.preferencesStore.load().updateHistoryAfterAction == false)

            // Turning the history update back on in the Upstream preference drops the remembered selection.
            harness.model.preferences.updateHistoryAfterAction = true
            let savedFirstItem = await TestSupport.waitUntil(timeout: .seconds(5)) {
                harness.preferencesStore.loadForkPreferences().historySelection == "firstItem"
            }
            #expect(savedFirstItem, "The view did not save the reset selection preference")
            #expect(harness.preferencesStore.load().rememberHistorySelection == false)
            #expect(harness.preferencesStore.load().updateHistoryAfterAction == true)
            #expect(harness.model.forkPreferences.historySelectionPreference == .firstItem)
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func historySettingsKeepTheLatestNonFavoriteChoiceWhenHistoryUpdatesAreToggled() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.coordinator.settingsSection = .history
            let closeSettingsWindow = Self.showHistorySettingsWindow(for: harness)
            defer { closeSettingsWindow() }

            harness.model.forkPreferences.historySelection = HistorySelectionPreference.latestNonFavorite.rawValue
            let savedChoice = await TestSupport.waitUntil(timeout: .seconds(5)) {
                harness.preferencesStore.loadForkPreferences().historySelection == "latestNonFavorite"
            }
            #expect(savedChoice, "The view did not save the chosen selection preference")
            #expect(harness.preferencesStore.load().rememberHistorySelection == false)
            #expect(harness.preferencesStore.load().updateHistoryAfterAction == true)

            // The choice survives Upstream's toggle going off and on again.
            harness.model.preferences.updateHistoryAfterAction = false
            let savedUpdateOff = await TestSupport.waitUntil(timeout: .seconds(5)) {
                harness.preferencesStore.load().updateHistoryAfterAction == false
            }
            #expect(savedUpdateOff, "The view did not save the changed preference")
            #expect(harness.preferencesStore.loadForkPreferences().historySelection == "latestNonFavorite")
            #expect(harness.preferencesStore.load().rememberHistorySelection == false)

            harness.model.preferences.updateHistoryAfterAction = true
            let savedUpdateOn = await TestSupport.waitUntil(timeout: .seconds(5)) {
                harness.preferencesStore.load().updateHistoryAfterAction == true
            }
            #expect(savedUpdateOn, "The view did not save the changed preference")
            #expect(harness.preferencesStore.loadForkPreferences().historySelection == "latestNonFavorite")
            #expect(harness.preferencesStore.load().rememberHistorySelection == false)
            #expect(harness.model.forkPreferences.historySelectionPreference == .latestNonFavorite)
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func tagsSettingsViewDisablesTagActionsWhileStoreIsLocked() async throws {
            TestSupport.ensureAppKitInitialized()

            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.tags = [Tag(id: 1, name: "Work", color: "#FF0000")]
            harness.model.storeLockState = .locked(.userCanceled)

            let hostingView = NSHostingView(
                rootView: TagsSettingsView(model: harness.model)
                    .environmentObject(harness.coordinator)
            )
            hostingView.frame = NSRect(x: 0, y: 0, width: 680, height: 320)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 680, height: 320),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.contentView = hostingView
            window.orderBack(nil)
            defer {
                TestSupport.drainDelayedPerforms([window, hostingView])
                window.orderOut(nil)
                window.contentView = nil
                TestSupport.drainDelayedPerforms([window, hostingView])
            }
            hostingView.layoutSubtreeIfNeeded()
            hostingView.displayIfNeeded()

            let axEnhancedAttr = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
            let previousEnhancedAX = (NSApp.accessibilityAttributeValue(axEnhancedAttr) as? Bool) ?? false
            NSApp.accessibilitySetValue(true, forAttribute: axEnhancedAttr)
            defer {
                NSApp.accessibilitySetValue(previousEnhancedAX, forAttribute: axEnhancedAttr)
            }

            let tagActionsTitle = L10n.string("Tag actions")
            let newTagTitle = L10n.string("New Tag...")
            func tagActionsButton() -> NSButton? {
                allViewDescendants(in: hostingView, includeGlassContentView: false)
                    .compactMap { $0 as? NSButton }
                    .first { $0.toolTip == tagActionsTitle }
            }

            let lockedRendered = await TestSupport.waitUntil(timeout: .seconds(5)) {
                hostingView.layoutSubtreeIfNeeded()
                return tagActionsButton() != nil && Self.findHostedButton(titled: newTagTitle, in: hostingView) != nil
            }
            #expect(lockedRendered)
            #expect(tagActionsButton()?.isEnabled == false)
            #expect(Self.findHostedButton(titled: newTagTitle, in: hostingView)?.isEnabled == false)

            harness.model.storeLockState = .unlocked
            let unlockedRendered = await TestSupport.waitUntil(timeout: .seconds(5)) {
                hostingView.layoutSubtreeIfNeeded()
                return tagActionsButton()?.isEnabled == true
                    && Self.findHostedButton(titled: newTagTitle, in: hostingView)?.isEnabled == true
            }
            #expect(unlockedRendered)
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func storageSettingsPersistTheModificationHistoryLimit() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.coordinator.settingsSection = .storage
            let closeSettingsWindow = Self.showHistorySettingsWindow(for: harness)
            defer { closeSettingsWindow() }

            #expect(harness.preferencesStore.loadForkPreferences().revisionHistoryLimit == ForkPreferences.defaultRevisionHistoryLimit)
            let binding = StorageSettingsView.revisionHistoryLimitBinding(model: harness.model, coordinator: harness.coordinator)
            #expect(binding.wrappedValue == ForkPreferences.defaultRevisionHistoryLimit)

            // No item holds revisions beyond the new limit, so nothing is asked.
            binding.wrappedValue = 25
            let saved = await TestSupport.waitUntil(timeout: .seconds(5)) {
                harness.preferencesStore.loadForkPreferences().revisionHistoryLimit == 25
            }
            #expect(saved, "The view did not save the chosen limit")
            #expect(harness.model.forkPreferences.revisionHistoryLimit == 25)
            #expect(binding.wrappedValue == 25)
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func importExportSettingsPersistIncludingModificationHistoryInExports() async throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.coordinator.settingsSection = .importExport
            let closeSettingsWindow = Self.showHistorySettingsWindow(for: harness)
            defer { closeSettingsWindow() }

            #expect(!harness.preferencesStore.loadForkPreferences().includeRevisionsInExport)
            harness.model.forkPreferences.includeRevisionsInExport = true
            let saved = await TestSupport.waitUntil(timeout: .seconds(5)) {
                harness.preferencesStore.loadForkPreferences().includeRevisionsInExport
            }
            #expect(saved, "The view did not save the export preference")
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func importExportSettingsViewReflectsStoreLockStateDisablesArchiveControlsAndUnlocks() async throws {
            try await TestSupport.withTemporaryDirectory { supportDir in
                let masterKey = SymmetricKey(size: .bits256)
                let seededClip = ClipboardItem.fixture(
                    kind: .text,
                    text: "Seeded clip behind locked ImportExportSettingsView",
                    copiedAt: Date(timeIntervalSince1970: 1_715_800_100)
                )
                do {
                    let seedStore = GRDBHistoryStore(
                        directory: supportDir,
                        keyProvider: InMemoryDatabaseKeyProvider(key: masterKey)
                    )
                    defer { seedStore.close() }
                    _ = try seedStore.saveAndReconcileItem(seededClip, convertingExternalAssets: true)
                }

                let toggleProvider = InMemoryDatabaseKeyProvider(
                    key: nil,
                    error: .encryptionKeyUnavailable(.interactionNotAllowed)
                )
                let lockedHarness = try Self.makeLockedCoordinatorHarness(
                    supportDirectory: supportDir,
                    keyProvider: toggleProvider
                )
                defer { lockedHarness.cleanup() }

                #expect(lockedHarness.model.storeLockState == .locked(.interactionNotAllowed))

                let hostingView = NSHostingView(
                    rootView: ImportExportSettingsView(model: lockedHarness.model)
                        .environmentObject(lockedHarness.coordinator)
                )
                hostingView.frame = NSRect(x: 0, y: 0, width: 680, height: 520)
                let window = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 680, height: 520),
                    styleMask: [.titled],
                    backing: .buffered,
                    defer: false
                )
                window.isReleasedWhenClosed = false
                window.alphaValue = 0
                window.contentView = hostingView
                window.orderBack(nil)
                defer {
                    TestSupport.drainDelayedPerforms([window, hostingView])
                    window.orderOut(nil)
                    window.contentView = nil
                    TestSupport.drainDelayedPerforms([window, hostingView])
                }
                hostingView.layoutSubtreeIfNeeded()
                hostingView.displayIfNeeded()

                let unlockTitle = L10n.string("Unlock History")
                let exportTitle = L10n.string("Export...")
                let importTitle = L10n.string("Import...")
                let passphraseToggleLabel = L10n.string("Encrypt archive with passphrase")
                let lockedState: StoreLockState = .locked(.interactionNotAllowed)
                let lockedStatusTitle = PersistenceErrorLocalization.statusTitle(for: lockedState)
                let lockedStatusMessage = PersistenceErrorLocalization.statusMessage(for: lockedState)

                let axEnhancedAttr = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
                let previousEnhancedAX = (NSApp.accessibilityAttributeValue(axEnhancedAttr) as? Bool) ?? false
                NSApp.accessibilitySetValue(true, forAttribute: axEnhancedAttr)
                defer {
                    NSApp.accessibilitySetValue(previousEnhancedAX, forAttribute: axEnhancedAttr)
                }

                // 1. While .locked(.interactionNotAllowed), warning banner + Unlock History button render and archive controls are disabled.
                let lockedRendered = await TestSupport.waitUntil(timeout: .seconds(5)) {
                    hostingView.layoutSubtreeIfNeeded()
                    let fullText = Self.renderedStrings(in: hostingView).joined(separator: "\n")
                    return fullText.contains(lockedStatusTitle)
                        && fullText.contains(lockedStatusMessage)
                        && Self.findHostedButton(titled: unlockTitle, in: hostingView) != nil
                }
                #expect(lockedRendered)

                let unlockWhileLocked = try #require(Self.findHostedButton(titled: unlockTitle, in: hostingView))
                let exportWhileLocked = try #require(Self.findHostedButton(titled: exportTitle, in: hostingView))
                let importWhileLocked = try #require(Self.findHostedButton(titled: importTitle, in: hostingView))
                #expect(unlockWhileLocked.isEnabled)
                #expect(!exportWhileLocked.isEnabled)
                #expect(!importWhileLocked.isEnabled)
                #expect(Self.findHostedSwitchEnabledState(labeled: passphraseToggleLabel, in: hostingView) == false)

                // 2. Pressing Unlock History with a wrong key invokes retryUnlockHistoryStore() and updates banner to .keyMismatch.
                toggleProvider.setError(nil)
                toggleProvider.setKey(SymmetricKey(size: .bits256))
                unlockWhileLocked.press()
                #expect(lockedHarness.model.storeLockState == .keyMismatch)

                let mismatchStatusTitle = PersistenceErrorLocalization.statusTitle(for: .keyMismatch)
                let mismatchStatusMessage = PersistenceErrorLocalization.statusMessage(for: .keyMismatch)
                let mismatchRendered = await TestSupport.waitUntil(timeout: .seconds(5)) {
                    hostingView.layoutSubtreeIfNeeded()
                    let fullText = Self.renderedStrings(in: hostingView).joined(separator: "\n")
                    return fullText.contains(mismatchStatusTitle) && fullText.contains(mismatchStatusMessage)
                }
                #expect(mismatchRendered)

                let unlockWhileMismatch = try #require(Self.findHostedButton(titled: unlockTitle, in: hostingView))
                let exportWhileMismatch = try #require(Self.findHostedButton(titled: exportTitle, in: hostingView))
                let importWhileMismatch = try #require(Self.findHostedButton(titled: importTitle, in: hostingView))
                #expect(unlockWhileMismatch.isEnabled)
                #expect(!exportWhileMismatch.isEnabled)
                #expect(!importWhileMismatch.isEnabled)
                #expect(Self.findHostedSwitchEnabledState(labeled: passphraseToggleLabel, in: hostingView) == false)

                // 3. Installing the matching key and pressing Unlock History unlocks the store, hides the banner, and enables controls.
                toggleProvider.setKey(masterKey)
                unlockWhileMismatch.press()
                #expect(lockedHarness.model.storeLockState == .unlocked)
                #expect(lockedHarness.model.items.map(\.id) == [seededClip.id])

                let unlockedRendered = await TestSupport.waitUntil(timeout: .seconds(5)) {
                    hostingView.layoutSubtreeIfNeeded()
                    let fullText = Self.renderedStrings(in: hostingView).joined(separator: "\n")
                    return Self.findHostedButton(titled: unlockTitle, in: hostingView) == nil
                        && !fullText.contains(lockedStatusMessage)
                        && !fullText.contains(mismatchStatusMessage)
                        && !fullText.contains(mismatchStatusTitle)
                        && (Self.findHostedButton(titled: exportTitle, in: hostingView)?.isEnabled == true)
                }
                #expect(unlockedRendered)

                let exportWhenUnlocked = try #require(Self.findHostedButton(titled: exportTitle, in: hostingView))
                let importWhenUnlocked = try #require(Self.findHostedButton(titled: importTitle, in: hostingView))
                #expect(exportWhenUnlocked.isEnabled)
                #expect(importWhenUnlocked.isEnabled)
                #expect(Self.findHostedSwitchEnabledState(labeled: passphraseToggleLabel, in: hostingView) == true)
            }
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func lockedHistoryViewAndAppDelegateTestStateReflectStoreLockTransitionsAndUnlock() async throws {
            // Verify internal-accessible AppDelegate test-mode state without mutating production visibility or touching NSStatusBar.
            #expect(AppDelegate.isRunningTests)
            do {
                let delegate = AppDelegate()
                defer {
                    delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
                }
                #expect(delegate.model.storeLockState == .unlocked)
            }

            try await TestSupport.withTemporaryDirectory { supportDir in
                let masterKey = SymmetricKey(size: .bits256)
                let seededClip = ClipboardItem.fixture(
                    kind: .text,
                    text: "Clip revealed after LockedHistoryView unlock",
                    copiedAt: Date(timeIntervalSince1970: 1_715_800_200)
                )
                do {
                    let seedStore = GRDBHistoryStore(
                        directory: supportDir,
                        keyProvider: InMemoryDatabaseKeyProvider(key: masterKey)
                    )
                    defer { seedStore.close() }
                    _ = try seedStore.saveAndReconcileItem(seededClip, convertingExternalAssets: true)
                }

                let toggleProvider = InMemoryDatabaseKeyProvider(
                    key: nil,
                    error: .encryptionKeyUnavailable(.interactionNotAllowed)
                )
                let lockedHarness = try Self.makeLockedCoordinatorHarness(
                    supportDirectory: supportDir,
                    keyProvider: toggleProvider
                )
                defer { lockedHarness.cleanup() }

                let hostWindow = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 680, height: 480),
                    styleMask: [.titled],
                    backing: .buffered,
                    defer: false
                )
                hostWindow.isReleasedWhenClosed = false
                hostWindow.alphaValue = 0
                let contentVC = HistoryContentViewController(
                    model: lockedHarness.model,
                    coordinator: lockedHarness.coordinator
                )
                hostWindow.contentViewController = contentVC
                defer {
                    TestSupport.drainDelayedPerforms([hostWindow, contentVC] + contentVC.children)
                    hostWindow.orderOut(nil)
                    hostWindow.contentViewController = nil
                    TestSupport.drainDelayedPerforms([contentVC])
                }
                contentVC.view.layoutSubtreeIfNeeded()

                let unlockTitle = L10n.string("Unlock History")
                let emptyListTitle = L10n.string("No clipboard items")
                let emptyTrashTitle = L10n.string("Trash is empty")
                let emptySearchTitle = L10n.string("No results")

                func visibleTextFieldStrings(in root: NSView) -> [String] {
                    func walk(_ view: NSView) -> [String] {
                        guard !view.isHidden else { return [] }
                        var found: [String] = []
                        if let tf = view as? NSTextField, !tf.stringValue.isEmpty {
                            found.append(tf.stringValue)
                        }
                        for sub in view.subviews {
                            found.append(contentsOf: walk(sub))
                        }
                        return found
                    }
                    return walk(root)
                }

                func findVisibleNSButton(titled title: String, in root: NSView) -> NSButton? {
                    func walk(_ view: NSView) -> NSButton? {
                        guard !view.isHidden else { return nil }
                        if let button = view as? NSButton, button.title == title {
                            return button
                        }
                        for sub in view.subviews {
                            if let match = walk(sub) {
                                return match
                            }
                        }
                        return nil
                    }
                    return walk(root)
                }

                // 1. Initial .locked(.interactionNotAllowed) state shows LockedHistoryView and hides all EmptyHistory views.
                let lockedState: StoreLockState = .locked(.interactionNotAllowed)
                let initialTexts = visibleTextFieldStrings(in: contentVC.view)
                #expect(initialTexts.contains(PersistenceErrorLocalization.statusTitle(for: lockedState)))
                #expect(initialTexts.contains(PersistenceErrorLocalization.statusMessage(for: lockedState)))
                #expect(!initialTexts.contains(emptyListTitle))
                #expect(!initialTexts.contains(emptyTrashTitle))
                #expect(!initialTexts.contains(emptySearchTitle))

                // Trash filter and non-empty search query still keep LockedHistoryView visible while locked.
                lockedHarness.model.selectedHistoryFilterContentTypes = [.trash]
                lockedHarness.model.searchQuery = "unmatched"
                let trashSearchSettled = await TestSupport.waitUntil(timeout: .seconds(5)) {
                    contentVC.view.layoutSubtreeIfNeeded()
                    let texts = visibleTextFieldStrings(in: contentVC.view)
                    return texts.contains(PersistenceErrorLocalization.statusTitle(for: lockedState))
                        && !texts.contains(emptyTrashTitle)
                        && !texts.contains(emptySearchTitle)
                }
                #expect(trashSearchSettled)
                lockedHarness.model.selectedHistoryFilterContentTypes = []
                lockedHarness.model.searchQuery = ""

                // 2. Clicking Unlock History with a wrong key transitions LockedHistoryView to .keyMismatch via Combine.
                let unlockButtonLocked = try #require(findVisibleNSButton(titled: unlockTitle, in: contentVC.view))
                #expect(unlockButtonLocked.isEnabled)
                toggleProvider.setError(nil)
                toggleProvider.setKey(SymmetricKey(size: .bits256))
                unlockButtonLocked.performClick(nil)
                #expect(lockedHarness.model.storeLockState == .keyMismatch)

                let mismatchUpdated = await TestSupport.waitUntil(timeout: .seconds(5)) {
                    contentVC.view.layoutSubtreeIfNeeded()
                    let texts = visibleTextFieldStrings(in: contentVC.view)
                    return texts.contains(PersistenceErrorLocalization.statusTitle(for: .keyMismatch))
                        && texts.contains(PersistenceErrorLocalization.statusMessage(for: .keyMismatch))
                }
                #expect(mismatchUpdated)

                // 3. Installing matching masterKey and clicking Unlock History unlocks the store and hides LockedHistoryView.
                let unlockButtonMismatch = try #require(findVisibleNSButton(titled: unlockTitle, in: contentVC.view))
                toggleProvider.setKey(masterKey)
                unlockButtonMismatch.performClick(nil)
                #expect(lockedHarness.model.storeLockState == .unlocked)
                #expect(lockedHarness.model.items.map(\.id) == [seededClip.id])

                let unlockedUpdated = await TestSupport.waitUntil(timeout: .seconds(5)) {
                    contentVC.view.layoutSubtreeIfNeeded()
                    return findVisibleNSButton(titled: unlockTitle, in: contentVC.view) == nil
                        && !visibleTextFieldStrings(in: contentVC.view).contains(
                            PersistenceErrorLocalization.statusMessage(for: .keyMismatch)
                        )
                }
                #expect(unlockedUpdated)

                // 4. Direct History.reload(..., storeLockState:) with empty items restores EmptyHistory once .unlocked.
                let standaloneHistory = History(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
                defer { TestSupport.drainDelayedPerforms([standaloneHistory]) }
                standaloneHistory.reload(
                    items: [],
                    availableTags: [],
                    selectedItemID: nil,
                    selectedItemIDs: [],
                    searchQuery: "",
                    showCommandNumberShortcut: true,
                    showPreviewForLinks: false,
                    detectSensitiveContent: true,
                    showDividers: false,
                    preferPastingAsPlainText: true,
                    groupPinnedFavorites: false,
                    sectionDate: nil,
                    storeLockState: .locked(.notFound),
                    onSelectDefaultItem: {}
                )
                #expect(findVisibleNSButton(titled: unlockTitle, in: standaloneHistory) != nil)
                #expect(!visibleTextFieldStrings(in: standaloneHistory).contains(emptyListTitle))

                standaloneHistory.reload(
                    items: [],
                    availableTags: [],
                    selectedItemID: nil,
                    selectedItemIDs: [],
                    searchQuery: "",
                    showCommandNumberShortcut: true,
                    showPreviewForLinks: false,
                    detectSensitiveContent: true,
                    showDividers: false,
                    preferPastingAsPlainText: true,
                    groupPinnedFavorites: false,
                    sectionDate: nil,
                    storeLockState: .unlocked,
                    onSelectDefaultItem: {}
                )
                #expect(findVisibleNSButton(titled: unlockTitle, in: standaloneHistory) == nil)
                #expect(visibleTextFieldStrings(in: standaloneHistory).contains(emptyListTitle))
            }
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func appDelegateStatusPresentationMenusAndRetryUnlockReflectStoreLockStates() async throws {
            try await TestSupport.withTemporaryDirectory { supportDir in
                let masterKey = SymmetricKey(size: .bits256)
                let seededClip = ClipboardItem.fixture(
                    kind: .text,
                    text: "Clip unlocked through AppDelegate",
                    copiedAt: Date(timeIntervalSince1970: 1_715_800_300)
                )
                do {
                    let seedStore = GRDBHistoryStore(
                        directory: supportDir,
                        keyProvider: InMemoryDatabaseKeyProvider(key: masterKey)
                    )
                    defer { seedStore.close() }
                    _ = try seedStore.saveAndReconcileItem(seededClip, convertingExternalAssets: true)
                }

                let toggleProvider = InMemoryDatabaseKeyProvider(
                    key: nil,
                    error: .encryptionKeyUnavailable(.interactionNotAllowed)
                )
                let suiteName = "com.ikryanov.clipbook.tests.\(UUID().uuidString)"
                let defaults = try #require(UserDefaults(suiteName: suiteName))
                defer { defaults.removePersistentDomain(forName: suiteName) }

                let delegate = AppDelegate(
                    supportDirectory: supportDir,
                    userDefaults: defaults,
                    keyProvider: toggleProvider
                )
                defer {
                    delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
                }

                // 1. Starts .locked(.interactionNotAllowed) on init: disables Pause/Resume and adds Unlock History...
                delegate.retryUnlockHistory()
                #expect(delegate.model.storeLockState == .locked(.interactionNotAllowed))
                let unlockTitle = L10n.string("Unlock History...")
                let lockedTitle = PersistenceErrorLocalization.statusTitle(for: .locked(.interactionNotAllowed))
                #expect(delegate.statusItemPresentation.label == "ClipBook — \(lockedTitle)")
                #expect(delegate.statusItemPresentation.isPausedIcon)

                let historyLocked = delegate.makeHistoryMenu()
                historyLocked.update()
                let historyLockStatus = try #require(historyLocked.item(withTitle: lockedTitle))
                #expect(!historyLockStatus.isEnabled)
                let historyUnlockLocked = try #require(historyLocked.item(withTitle: unlockTitle))
                #expect(historyUnlockLocked.isEnabled)
                #expect(historyUnlockLocked.target === delegate)
                #expect(historyUnlockLocked.action == #selector(AppDelegate.retryUnlockHistory))
                #expect(historyLocked.item(withTitle: L10n.string("Pause Clipboard Capture"))?.isEnabled == false)

                let statusLocked = delegate.makeStatusMenu()
                statusLocked.update()
                let statusLockStatus = try #require(statusLocked.item(withTitle: lockedTitle))
                #expect(!statusLockStatus.isEnabled)
                let statusUnlockLocked = try #require(statusLocked.item(withTitle: unlockTitle))
                #expect(statusUnlockLocked.isEnabled)
                #expect(statusUnlockLocked.target === delegate)
                #expect(statusUnlockLocked.action == #selector(AppDelegate.retryUnlockHistory))
                #expect(statusLocked.item(withTitle: L10n.string("Pause"))?.isEnabled == false)

                // 2. Dispatching the menu item action with a wrong key transitions to .keyMismatch.
                toggleProvider.setError(nil)
                toggleProvider.setKey(SymmetricKey(size: .bits256))
                delegate.perform(historyUnlockLocked.action, with: historyUnlockLocked)
                #expect(delegate.model.storeLockState == .keyMismatch)
                let mismatchTitle = PersistenceErrorLocalization.statusTitle(for: .keyMismatch)
                #expect(delegate.statusItemPresentation.label == "ClipBook — \(mismatchTitle)")
                #expect(delegate.statusItemPresentation.isPausedIcon)

                let historyMismatch = delegate.makeHistoryMenu()
                historyMismatch.update()
                #expect(historyMismatch.item(withTitle: mismatchTitle)?.isEnabled == false)
                let historyUnlockMismatch = try #require(historyMismatch.item(withTitle: unlockTitle))
                #expect(historyUnlockMismatch.isEnabled)
                #expect(historyMismatch.item(withTitle: L10n.string("Pause Clipboard Capture"))?.isEnabled == false)

                let statusMismatch = delegate.makeStatusMenu()
                statusMismatch.update()
                #expect(statusMismatch.item(withTitle: mismatchTitle)?.isEnabled == false)
                #expect(statusMismatch.item(withTitle: unlockTitle)?.isEnabled == true)
                #expect(statusMismatch.item(withTitle: L10n.string("Pause"))?.isEnabled == false)

                // 3. Installing the matching key and invoking retryUnlockHistory() restores .unlocked state and paused toggle.
                toggleProvider.setKey(masterKey)
                delegate.perform(historyUnlockMismatch.action, with: historyUnlockMismatch)
                #expect(delegate.model.storeLockState == .unlocked)
                #expect(delegate.model.items.map(\.id) == [seededClip.id])
                #expect(delegate.statusItemPresentation.label == "ClipBook")
                #expect(!delegate.statusItemPresentation.isPausedIcon)
                delegate.model.isPaused = true
                #expect(delegate.statusItemPresentation.label == "ClipBook")
                #expect(delegate.statusItemPresentation.isPausedIcon)
                delegate.model.isPaused = false
                #expect(delegate.makeHistoryMenu().item(withTitle: unlockTitle) == nil)
                #expect(delegate.makeHistoryMenu().item(withTitle: L10n.string("Pause Clipboard Capture"))?.isEnabled == true)
                #expect(delegate.makeStatusMenu().item(withTitle: unlockTitle) == nil)
                #expect(delegate.makeStatusMenu().item(withTitle: L10n.string("Pause"))?.isEnabled == true)
            }
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func archivePassphraseSheetModelValidatesCreateAndUnlockFlows() async throws {
            let createModel = ArchivePassphraseSheetModel(mode: .create)
            var confirmedPassphrases: [String] = []
            #expect(createModel.isConfirmDisabled)
            #expect(!createModel.showsMismatchWarning)

            createModel.submit(
                onConfirmExportPassphrase: { confirmedPassphrases.append($0) },
                verifyUnlockPassphrase: { _ in },
                onUnlockVerified: { _ in }
            )
            #expect(createModel.errorMessage == PersistenceErrorLocalization.message(for: ClipBookArchiveError.emptyPassphrase))
            #expect(confirmedPassphrases.isEmpty)

            createModel.passphrase = "alpha"
            #expect(createModel.errorMessage == nil)
            createModel.confirmPassphrase = "beta"
            #expect(createModel.isConfirmDisabled)
            #expect(createModel.showsMismatchWarning)

            createModel.submit(
                onConfirmExportPassphrase: { confirmedPassphrases.append($0) },
                verifyUnlockPassphrase: { _ in },
                onUnlockVerified: { _ in }
            )
            #expect(createModel.errorMessage == L10n.string("Passphrases do not match."))
            #expect(confirmedPassphrases.isEmpty)

            // NFC-equivalent passphrases (composed U+00E9 vs decomposed e + U+0301) match and normalize to NFC.
            let nfc = "caf\u{00E9}-pass"
            let nfd = "cafe\u{0301}-pass"
            createModel.passphrase = nfc
            createModel.confirmPassphrase = nfd
            #expect(!createModel.isConfirmDisabled)
            #expect(!createModel.showsMismatchWarning)
            createModel.submit(
                onConfirmExportPassphrase: { confirmedPassphrases.append($0) },
                verifyUnlockPassphrase: { _ in },
                onUnlockVerified: { _ in }
            )
            #expect(confirmedPassphrases == [nfc])

            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            try harness.seedHistory([
                ClipboardItem.fixture(kind: .text, text: "Encrypted archive clip", copiedAt: Date(timeIntervalSince1970: 1_715_800_400))
            ])
            let archiveURL = harness.supportDirectory.appendingPathComponent("passphrase-check.clipbookarchive", isDirectory: true)
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let started = harness.coordinator.beginExportHistoryArchive(
                    mode: .encrypted(passphrase: nfc),
                    destinationURL: archiveURL,
                    progress: { _ in },
                    completion: { result in
                        switch result {
                        case .success:
                            continuation.resume()
                        case .failure(let error):
                            continuation.resume(throwing: error)
                        }
                    }
                )
                if !started {
                    continuation.resume(throwing: ClipBookArchiveError.corruptedEncryptedArchive("Export did not start"))
                }
            }

            let unlockModel = ArchivePassphraseSheetModel(mode: .unlock(archiveURL))
            var verifiedPassphrases: [String] = []
            #expect(unlockModel.isConfirmDisabled)
            unlockModel.submit(
                onConfirmExportPassphrase: { _ in },
                verifyUnlockPassphrase: { _ in },
                onUnlockVerified: { verifiedPassphrases.append($0) }
            )
            #expect(unlockModel.errorMessage == PersistenceErrorLocalization.message(for: ClipBookArchiveError.emptyPassphrase))

            unlockModel.passphrase = "wrong-passphrase"
            #expect(!unlockModel.isConfirmDisabled)
            var failureCallbackCount = 0
            let wrongTask = unlockModel.submit(
                onConfirmExportPassphrase: { _ in },
                verifyUnlockPassphrase: { passphrase in
                    try await harness.coordinator.verifyArchivePassphrase(passphrase, for: archiveURL)
                },
                onUnlockVerified: { verifiedPassphrases.append($0) },
                onUnlockFailed: { failureCallbackCount += 1 }
            )
            await wrongTask?.value
            #expect(!unlockModel.isVerifying)
            #expect(unlockModel.errorMessage == PersistenceErrorLocalization.message(for: ClipBookArchiveError.incorrectPassphrase))
            #expect(verifiedPassphrases.isEmpty)
            #expect(failureCallbackCount == 1)

            unlockModel.passphrase = nfd
            #expect(unlockModel.errorMessage == nil)
            let validTask = unlockModel.submit(
                onConfirmExportPassphrase: { _ in },
                verifyUnlockPassphrase: { passphrase in
                    try await harness.coordinator.verifyArchivePassphrase(passphrase, for: archiveURL)
                },
                onUnlockVerified: { verifiedPassphrases.append($0) }
            )
            await validTask?.value
            #expect(!unlockModel.isVerifying)
            #expect(unlockModel.errorMessage == nil)
            #expect(verifiedPassphrases == [nfc])
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func importExportFlowStateBranchesSensitiveAlertsInspectsArchivesAndChainsDismissals() async throws {
            let sourceHarness = try TestSupport.makeTestCoordinator()
            defer { sourceHarness.cleanup() }
            let baseTime = Date(timeIntervalSince1970: 1_715_800_500)
            let regularClip = ClipboardItem.fixture(kind: .text, text: "Regular clip", copiedAt: baseTime)
            let sensitiveClip = ClipboardItem.fixture(
                kind: .text,
                text: "Sensitive secret",
                copiedAt: baseTime.addingTimeInterval(10),
                sensitivity: .sensitive
            )

            // 1. Without sensitive items, unencrypted export starts immediately without alert.
            try sourceHarness.seedHistory([regularClip])
            let flow = ImportExportArchiveFlowState()
            let plainURL = sourceHarness.supportDirectory.appendingPathComponent("plain.clipbookarchive", isDirectory: true)
            flow.exportArchive(
                coordinator: sourceHarness.coordinator,
                itemCount: sourceHarness.model.items.count,
                destinationURL: plainURL
            )
            #expect(!flow.isSensitiveExportAlertPresented)
            #expect(flow.activeSheet == .progress)
            let plainDone = await TestSupport.waitUntil(timeout: .seconds(5)) {
                flow.operationProgress?.isCompleted == true
            }
            #expect(plainDone)
            if case .success = flow.operationProgress?.result {} else {
                Issue.record("Expected plain export to succeed")
            }
            flow.closeProgress()
            #expect(flow.activeSheet == nil)
            #expect(flow.operationProgress == nil)

            // 2. With sensitive items and encrypt toggle off, exportArchive presents sensitive-export alert.
            try sourceHarness.seedHistory([regularClip, sensitiveClip])
            flow.exportArchive(
                coordinator: sourceHarness.coordinator,
                itemCount: sourceHarness.model.items.count
            )
            #expect(flow.isSensitiveExportAlertPresented)
            #expect(flow.activeSheet == nil)
            flow.isSensitiveExportAlertPresented = false

            // 2a. Choice: Encrypt Archive... -> opens .createPassphrase sheet and chains on dismissal.
            flow.handleSensitiveExportChoice(
                .encrypt,
                coordinator: sourceHarness.coordinator,
                itemCount: sourceHarness.model.items.count
            )
            #expect(flow.activeSheet == .createPassphrase)

            let encryptedURL = sourceHarness.supportDirectory.appendingPathComponent("encrypted.clipbookarchive", isDirectory: true)
            flow.confirmExportPassphrase("export-secret")
            #expect(flow.activeSheet == nil)
            #expect(flow.pendingConfirmedExportPassphrase == "export-secret")
            flow.handleSheetDismissal(
                coordinator: sourceHarness.coordinator,
                itemCount: sourceHarness.model.items.count,
                exportDestinationURL: encryptedURL
            )
            #expect(flow.pendingConfirmedExportPassphrase == nil)
            #expect(flow.activeSheet == .progress)
            let encryptedDone = await TestSupport.waitUntil(timeout: .seconds(5)) {
                flow.operationProgress?.isCompleted == true
            }
            #expect(encryptedDone)
            #expect(try sourceHarness.coordinator.inspectArchive(at: encryptedURL).isEncrypted)
            flow.closeProgress()

            // 2b. Choice: Skip Sensitive Items -> exports only non-sensitive items.
            let skippedURL = sourceHarness.supportDirectory.appendingPathComponent("skipped.clipbookarchive", isDirectory: true)
            flow.handleSensitiveExportChoice(
                .skipSensitive,
                coordinator: sourceHarness.coordinator,
                itemCount: sourceHarness.model.items.count,
                destinationURL: skippedURL
            )
            #expect(flow.activeSheet == .progress)
            let skippedDone = await TestSupport.waitUntil(timeout: .seconds(5)) {
                flow.operationProgress?.isCompleted == true
            }
            #expect(skippedDone)
            flow.closeProgress()

            // 2c. Choice: Export Unencrypted Anyway -> exports all items including sensitive.
            let includedURL = sourceHarness.supportDirectory.appendingPathComponent("included.clipbookarchive", isDirectory: true)
            flow.handleSensitiveExportChoice(
                .includeSensitive,
                coordinator: sourceHarness.coordinator,
                itemCount: sourceHarness.model.items.count,
                destinationURL: includedURL
            )
            #expect(flow.activeSheet == .progress)
            let includedDone = await TestSupport.waitUntil(timeout: .seconds(5)) {
                flow.operationProgress?.isCompleted == true
            }
            #expect(includedDone)
            if case .success = flow.operationProgress?.result {} else {
                Issue.record("Expected unencrypted-including-sensitive export to succeed")
            }
            #expect(try !sourceHarness.coordinator.inspectArchive(at: includedURL).isEncrypted)
            flow.closeProgress()

            let includedVerifyHarness = try TestSupport.makeTestCoordinator()
            defer { includedVerifyHarness.cleanup() }
            flow.importArchive(from: includedURL, coordinator: includedVerifyHarness.coordinator)
            #expect(flow.activeSheet == .progress)
            let includedVerifyDone = await TestSupport.waitUntil(timeout: .seconds(5)) {
                flow.operationProgress?.isCompleted == true
            }
            #expect(includedVerifyDone)
            #expect(Set(includedVerifyHarness.model.items.map(\.id)) == [regularClip.id, sensitiveClip.id])
            flow.closeProgress()

            // 3. Encrypt toggle ON opens .createPassphrase directly regardless of sensitive items.
            flow.encryptExportWithPassphrase = true
            flow.exportArchive(
                coordinator: sourceHarness.coordinator,
                itemCount: sourceHarness.model.items.count
            )
            #expect(flow.activeSheet == .createPassphrase)
            flow.activeSheet = nil

            // 4. Import inspection: unencrypted imports immediately; encrypted opens .unlockPassphrase and chains on dismissal; invalid shows failure.
            let targetHarness = try TestSupport.makeTestCoordinator()
            defer { targetHarness.cleanup() }

            flow.importArchive(from: skippedURL, coordinator: targetHarness.coordinator)
            #expect(flow.activeSheet == .progress)
            let skippedImportDone = await TestSupport.waitUntil(timeout: .seconds(5)) {
                flow.operationProgress?.isCompleted == true
            }
            #expect(skippedImportDone)
            #expect(targetHarness.model.items.map(\.id) == [regularClip.id])
            flow.closeProgress()

            flow.importArchive(from: encryptedURL, coordinator: targetHarness.coordinator)
            #expect(flow.activeSheet == .unlockPassphrase(encryptedURL))
            flow.completeUnlockVerification(for: encryptedURL, passphrase: "export-secret")
            #expect(flow.activeSheet == nil)
            #expect(flow.pendingVerifiedImport?.url == encryptedURL)
            flow.handleSheetDismissal(
                coordinator: targetHarness.coordinator,
                itemCount: targetHarness.model.items.count
            )
            #expect(flow.pendingVerifiedImport == nil)
            #expect(flow.activeSheet == .progress)
            let encryptedImportDone = await TestSupport.waitUntil(timeout: .seconds(5)) {
                flow.operationProgress?.isCompleted == true
            }
            #expect(encryptedImportDone)
            #expect(Set(targetHarness.model.items.map(\.id)) == [regularClip.id, sensitiveClip.id])
            flow.closeProgress()

            let missingURL = sourceHarness.supportDirectory.appendingPathComponent("missing.clipbookarchive", isDirectory: true)
            flow.importArchive(from: missingURL, coordinator: targetHarness.coordinator)
            #expect(flow.activeSheet == .progress)
            if case .failure = flow.operationProgress?.result {} else {
                Issue.record("Expected missing archive inspection to surface failure progress")
            }
            flow.closeProgress()

            // 5. Async failure completion paths for both startImport (wrong passphrase) and startExport (blocked symlink destination).
            flow.startImport(from: encryptedURL, passphrase: "wrong-async-passphrase", coordinator: targetHarness.coordinator)
            #expect(flow.activeSheet == .progress)
            let failedImportDone = await TestSupport.waitUntil(timeout: .seconds(5)) {
                flow.operationProgress?.isCompleted == true
            }
            #expect(failedImportDone)
            #expect(
                flow.operationProgress?.result == .failure(
                    PersistenceErrorLocalization.message(for: ClipBookArchiveError.incorrectPassphrase)
                )
            )
            flow.closeProgress()

            let blockedExportSymlink = sourceHarness.supportDirectory.appendingPathComponent("blocked-export.clipbookarchive")
            try FileManager.default.createSymbolicLink(
                at: blockedExportSymlink,
                withDestinationURL: sourceHarness.supportDirectory
            )
            flow.startExport(
                mode: .unencryptedIncludingSensitive,
                coordinator: sourceHarness.coordinator,
                itemCount: sourceHarness.model.items.count,
                destinationURL: blockedExportSymlink
            )
            #expect(flow.activeSheet == .progress)
            let failedExportDone = await TestSupport.waitUntil(timeout: .seconds(5)) {
                flow.operationProgress?.isCompleted == true
            }
            #expect(failedExportDone)
            if case .failure = flow.operationProgress?.result {} else {
                Issue.record("Expected async export to symlink destination to surface failure progress")
            }
            flow.closeProgress()
        }
    }

    @Suite(.serialized)
    struct LazyPreviewDragAndSVGHydrationTests {
        private static let sentinel = "TAIL_SENTINEL_AT_40KB"

        private static func make40KBBody(prefix: String = "") -> String {
            let padCount = max(0, 40_020 - prefix.count - sentinel.count)
            return prefix + String(repeating: "a", count: padCount) + sentinel
        }

        @MainActor
        private static func allTextStrings(in root: NSView) -> String {
            var parts: [String] = []
            for view in allViewDescendants(in: root, includeGlassContentView: false) {
                if let tv = view as? NSTextView {
                    parts.append(tv.string)
                } else if let tf = view as? NSTextField, !tf.isHidden {
                    parts.append(tf.stringValue)
                }
            }
            return parts.joined(separator: "\n")
        }

        @Test
        @MainActor
        func rowDragPreviewDialogDetailsOnlyPaneAndLivePaneEditingHydrateMinimalScopes() async throws {
            TestSupport.ensureAppKitInitialized()

            let (harness, spyStore, _) = try TestSupport.makeSpiedTestCoordinator()
            defer { harness.cleanup() }

            let baseTime = Date(timeIntervalSince1970: 1_710_200_000)
            let text40KB = Self.make40KBBody()
            #expect(text40KB.count == 40_020)

            let richPlain40KB = Self.make40KBBody(prefix: "RichPlain ")
            let richRTF40KB = try TestSupport.makeRTFData(text: "RTFOnly_" + richPlain40KB)
            let richHTML40KB = "<section>HTMLOnly_\(richPlain40KB)</section>"

            let pngBytes = try TestSupport.makePNGData(pixelWidth: 64, pixelHeight: 48, color: .systemBlue)
            let imageID = UUID()
            let imageURL = try spyStore.writeManagedAsset(pngData: pngBytes, role: .image, clipID: imageID, encrypted: false)
            let sampleFileURL = harness.supportDirectory.appendingPathComponent("preview-doc.txt")
            try Data("preview-file".utf8).write(to: sampleFileURL)

            let seededText = ClipboardItem.fixture(kind: .text, text: text40KB, copiedAt: baseTime.addingTimeInterval(40))
            let seededRich = ClipboardItem.fixture(
                kind: .richText,
                text: richPlain40KB,
                rtfData: richRTF40KB,
                html: richHTML40KB,
                copiedAt: baseTime.addingTimeInterval(30)
            )
            var seededImage = ClipboardItem.fixture(
                id: imageID,
                kind: .image,
                text: "Image OCR",
                assetPath: imageURL.path,
                copiedAt: baseTime.addingTimeInterval(20)
            )
            seededImage.imageWidth = 64
            seededImage.imageHeight = 48
            let seededFile = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: [sampleFileURL.path],
                copiedAt: baseTime.addingTimeInterval(10)
            )

            try harness.seedHistory([seededText, seededRich, seededImage, seededFile])
            #expect(harness.model.items.allSatisfy { !$0.isContentLoaded && $0.searchText.isEmpty })

            let textHeader = try #require(harness.currentItem(seededText.id))
            let richHeader = try #require(harness.currentItem(seededRich.id))
            let imageHeader = try #require(harness.currentItem(seededImage.id))
            let fileHeader = try #require(harness.currentItem(seededFile.id))

            // 1. History row drag minimal scope verification (.body for plain-text drag, .full for rich drag, 0 for image/file).
            let historyView = History(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
            historyView.preferDraggingAsPlainText = true
            historyView.loadContent = { [weak coordinator = harness.coordinator] item, scope in
                try coordinator?.loadingContent(of: item, scope: scope) ?? item
            }
            historyView.reload(
                items: [textHeader, richHeader, imageHeader, fileHeader],
                availableTags: [],
                selectedItemID: textHeader.id,
                selectedItemIDs: [textHeader.id],
                searchQuery: "",
                showCommandNumberShortcut: true,
                showPreviewForLinks: false,
                detectSensitiveContent: true,
                showDividers: false,
                preferPastingAsPlainText: true,
                groupPinnedFavorites: false,
                sectionDate: nil,
                showsTiles: false,
                showsCompactRows: false,
                onSelectDefaultItem: {}
            )

            // Row 1 is richHeader: plain-text drag (no Option key) requests .body, skipping html/rtf!
            spyStore.resetRecordedCalls()
            let plainRichDragPayload = try #require(historyView.tableView.dragPayloadForRow?(1, []))
            #expect(spyStore.loadingContentCalls == [.init(id: richHeader.id, scope: .body)])
            TestSupport.withUniquePasteboard { pb in
                pb.clearContents()
                #expect(pb.writeObjects(plainRichDragPayload.entries.map(\.writer)))
                #expect(pb.string(forType: .string) == richPlain40KB)
                #expect(pb.data(forType: .rtf) == nil)
                #expect(pb.string(forType: .html) == nil)
            }

            // Option-drag on richHeader requests .full and writes RTF + HTML!
            spyStore.resetRecordedCalls()
            let fullRichDragPayload = try #require(historyView.tableView.dragPayloadForRow?(1, [.option]))
            #expect(spyStore.loadingContentCalls == [.init(id: richHeader.id, scope: .full)])
            TestSupport.withUniquePasteboard { pb in
                pb.clearContents()
                #expect(pb.writeObjects(fullRichDragPayload.entries.map(\.writer)))
                #expect(pb.string(forType: .string) == richPlain40KB)
                #expect(pb.data(forType: .rtf) == richRTF40KB)
                #expect(pb.string(forType: .html) == richHTML40KB)
            }

            // Image (row 2) and File (row 3) drags perform 0 loadContent calls!
            spyStore.resetRecordedCalls()
            _ = try #require(historyView.tableView.dragPayloadForRow?(2, []))
            _ = try #require(historyView.tableView.dragPayloadForRow?(3, []))
            #expect(spyStore.loadingContentCalls.isEmpty)

            // 2. ItemPreviewDialogController requests .preview on .richText (leaving html == nil) and 0 calls on .image/.file!
            var observedRichHydrated: ClipboardItem?
            spyStore.resetRecordedCalls()
            let richSheetPreview = ItemPreviewDialogController(
                item: richHeader,
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                presentation: .sheet,
                showsPreview: true,
                loadContent: { [weak coordinator = harness.coordinator] item, scope in
                    let loaded = try coordinator?.loadingContent(of: item, scope: scope) ?? item
                    observedRichHydrated = loaded
                    return loaded
                }
            )
            defer { TestSupport.drainDelayedPerforms([richSheetPreview]) }
            _ = richSheetPreview.view
            richSheetPreview.view.layoutSubtreeIfNeeded()
            #expect(spyStore.loadingContentCalls == [.init(id: richHeader.id, scope: .preview)])
            let capturedRichHydrated = try #require(observedRichHydrated)
            #expect(capturedRichHydrated.isContentLoaded)
            #expect(capturedRichHydrated.isPreviewFormattingLoaded)
            #expect(!capturedRichHydrated.isFormattingLoaded)
            #expect(capturedRichHydrated.rtfData == richRTF40KB)
            #expect(capturedRichHydrated.html == nil)
            let renderedRichString = Self.allTextStrings(in: richSheetPreview.view)
            #expect(renderedRichString.contains("RTFOnly_"))
            #expect(renderedRichString.contains(Self.sentinel))

            spyStore.resetRecordedCalls()
            let imagePreview = ItemPreviewDialogController(
                item: imageHeader,
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { [weak coordinator = harness.coordinator] item, scope in
                    try coordinator?.loadingContent(of: item, scope: scope) ?? item
                }
            )
            defer { TestSupport.drainDelayedPerforms([imagePreview]) }
            let filePreview = ItemPreviewDialogController(
                item: fileHeader,
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { [weak coordinator = harness.coordinator] item, scope in
                    try coordinator?.loadingContent(of: item, scope: scope) ?? item
                }
            )
            defer { TestSupport.drainDelayedPerforms([filePreview]) }
            _ = imagePreview.view
            _ = filePreview.view
            #expect(spyStore.loadingContentCalls.isEmpty)

            // 3. Details-only .pane (presentation == .pane && showsPreview == false && showsDetails == true):
            //    0 loadContent calls across init, loadView, and update, with exact 40,020 characterCount!
            spyStore.resetRecordedCalls()
            let detailsOnlyPane = ItemPreviewDialogController(
                item: textHeader,
                maximumContentSize: NSSize(width: 600, height: 480),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                presentation: .pane,
                showsPreview: false,
                loadContent: { [weak coordinator = harness.coordinator] item, scope in
                    try coordinator?.loadingContent(of: item, scope: scope) ?? item
                }
            )
            defer { TestSupport.drainDelayedPerforms([detailsOnlyPane]) }
            _ = detailsOnlyPane.view
            detailsOnlyPane.showsDetails = true
            detailsOnlyPane.view.layoutSubtreeIfNeeded()
            #expect(spyStore.loadingContentCalls.isEmpty, "init + loadView with showsPreview == false must perform 0 loadContent calls")

            let expectedCharCountText = NumberFormatter.localizedString(from: NSNumber(value: 40_020), number: .decimal)
            #expect(Self.allTextStrings(in: detailsOnlyPane.view).contains(expectedCharCountText))

            detailsOnlyPane.update(item: richHeader, revealsSensitiveContent: false)
            detailsOnlyPane.update(item: textHeader, revealsSensitiveContent: false)
            #expect(spyStore.loadingContentCalls.isEmpty, "Navigating items while showsPreview == false must perform 0 loadContent calls")

            // Toggling showsPreview false -> true hydrates once on demand (.body for .text), and CachedBody serves metadata updates!
            detailsOnlyPane.showsPreview = true
            detailsOnlyPane.view.layoutSubtreeIfNeeded()
            #expect(spyStore.loadingContentCalls == [.init(id: textHeader.id, scope: .body)])
            #expect(Self.allTextStrings(in: detailsOnlyPane.view).contains(Self.sentinel))

            spyStore.resetRecordedCalls()
            var favoritedTextHeader = textHeader
            favoritedTextHeader.isFavorite = true
            detailsOnlyPane.update(item: favoritedTextHeader, revealsSensitiveContent: false)
            #expect(spyStore.loadingContentCalls.isEmpty, "Metadata-only update must reuse CachedBody with 0 extra DB reads")

            // 4. Editing >8 KB text while the live HistoryContentViewController preview pane is open updates preview & characterCount immediately!
            var panePrefs = harness.model.preferences
            panePrefs.showPreviewPane = true
            panePrefs.showPreviewPaneDetails = true
            harness.model.preferences = panePrefs
            harness.model.selectedItemID = textHeader.id
            harness.model.selectedItemIDs = [textHeader.id]
            harness.model.selectedItemIDsInSelectionOrder = [textHeader.id]

            var livePaneRef: ItemPreviewDialogController?
            let hostWindow = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 820, height: 540),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            hostWindow.isReleasedWhenClosed = false
            hostWindow.alphaValue = 0
            let contentVC = HistoryContentViewController(model: harness.model, coordinator: harness.coordinator)
            hostWindow.contentViewController = contentVC
            defer {
                TestSupport.drainDelayedPerforms([hostWindow, contentVC] + contentVC.children + [livePaneRef].compactMap { $0 })
                hostWindow.orderOut(nil)
                hostWindow.contentViewController = nil
                TestSupport.drainDelayedPerforms([contentVC] + [livePaneRef].compactMap { $0 })
            }
            contentVC.view.layoutSubtreeIfNeeded()

            let mountedPaneLoaded = await TestSupport.waitUntil(timeout: .seconds(5)) {
                contentVC.children.contains { $0 is ItemPreviewDialogController }
            }
            #expect(mountedPaneLoaded)
            let livePane = try #require(contentVC.children.compactMap { $0 as? ItemPreviewDialogController }.first)
            livePaneRef = livePane
            livePane.view.layoutSubtreeIfNeeded()
            #expect(Self.allTextStrings(in: livePane.view).contains(Self.sentinel))

            livePane.beginEditing()
            #expect(livePane.isEditing)
            let editor = try #require(findEditableTextView(in: livePane.view))
            #expect(editor.string == text40KB)

            let edited42KB = String(repeating: "e", count: 42_000) + "LIVE_PANE_EDITED_SENTINEL"
            editor.string = edited42KB
            livePane.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
            livePane.saveEditing()
            #expect(!livePane.isEditing)

            let updatedModelHeader = try #require(harness.currentItem(textHeader.id))
            #expect(!updatedModelHeader.isContentLoaded)
            #expect(updatedModelHeader.characterCount == edited42KB.count)
            let livePaneRendered = Self.allTextStrings(in: livePane.view)
            #expect(livePaneRendered.contains("LIVE_PANE_EDITED_SENTINEL"))
            let expectedEditedCountText = NumberFormatter.localizedString(from: NSNumber(value: edited42KB.count), number: .decimal)
            #expect(livePaneRendered.contains(expectedEditedCountText))
        }

        @Test
        @MainActor
        func concealedImageTileAndRowCmdUToggleAnd12KBUnloadedSVGSharedCacheHit() async throws {
            TestSupport.ensureAppKitInitialized()

            // 1. Unregistered SVG ID does NOT poison cache with nil; GRDBHistoryStore [weak self] loader shares cache between unloaded row & hydrated preview and unregisters on close().
            let transientUnregisteredSVGText = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"40\" height=\"40\"><!-- "
                + String(repeating: "u", count: 12_000)
                + " --><circle cx=\"20\" cy=\"20\" r=\"18\" fill=\"#22AA66\"/></svg>"
            let unregisteredHeader = ClipboardItem.fixture(
                kind: .text,
                text: transientUnregisteredSVGText
            ).unloadingContent()
            #expect(!unregisteredHeader.isContentLoaded)
            #expect(unregisteredHeader.isSVGText)

            // With no store holding unregisteredHeader.id, sync & async rendering return nil without caching nil.
            #expect(SVGImageRenderer.shared.rendering(for: unregisteredHeader) == nil)
            var asyncMissCompleted = false
            var asyncMissResult: SVGImageRenderer.Rendering?
            _ = SVGImageRenderer.shared.rendering(for: unregisteredHeader) { result in
                asyncMissResult = result
                asyncMissCompleted = true
            }
            #expect(await TestSupport.waitUntil { asyncMissCompleted })
            #expect(asyncMissResult == nil)

            let manualLoaderOwner = UUID()
            let loaderCallCount = OSAllocatedUnfairLock(initialState: 0)
            SVGImageRenderer.registerTextLoader(
                { id in
                    guard id == unregisteredHeader.id else { return nil }
                    loaderCallCount.withLock { $0 += 1 }
                    return transientUnregisteredSVGText
                },
                ownerID: manualLoaderOwner
            )
            defer { SVGImageRenderer.unregisterTextLoader(ownerID: manualLoaderOwner) }

            let recoveredRendering = SVGImageRenderer.shared.rendering(for: unregisteredHeader)
            #expect(recoveredRendering != nil, "Previous unavailable-text nil must not have poisoned SVGImageRenderer cache")
            #expect(loaderCallCount.withLock { $0 } == 1)

            // Verify GRDBHistoryStore [weak self] registration does not leak store instances and shares 1 cache entry across unloaded row & hydrated preview.
            weak var weakStoreRef: GRDBHistoryStore?
            try await TestSupport.withTemporaryDirectory { svgSupportDir in
                let svg12KB = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"64\" height=\"48\"><!-- "
                    + String(repeating: "v", count: 12_200)
                    + " --><rect width=\"64\" height=\"48\" fill=\"#CC3366\"/></svg>"
                let svgClipID = UUID()
                do {
                    let store = GRDBHistoryStore(directory: svgSupportDir, keyProvider: InMemoryDatabaseKeyProvider())
                    weakStoreRef = store
                    let spy = SpyHistoryStore(base: store)
                    _ = try spy.saveAndReconcileItem(
                        ClipboardItem.fixture(id: svgClipID, kind: .text, text: svg12KB),
                        convertingExternalAssets: true
                    )
                    let unloadedSVGHeader = try #require(try spy.fetchAll().first { $0.id == svgClipID })
                    #expect(!unloadedSVGHeader.isContentLoaded)
                    #expect(unloadedSVGHeader.isSVGText)
                    #expect(!(unloadedSVGHeader.textPreview?.hasSuffix("</svg>") ?? true))

                    spy.resetRecordedCalls()
                    var rowRendered: SVGImageRenderer.Rendering?
                    var rowDone = false
                    if let immediate = SVGImageRenderer.shared.rendering(for: unloadedSVGHeader, completion: { res in
                        rowRendered = res
                        rowDone = true
                    }) {
                        rowRendered = immediate
                        rowDone = true
                    }
                    #expect(await TestSupport.waitUntil { rowDone })
                    let firstRendering = try #require(rowRendered)
                    #expect(spy.loadingContentCalls.isEmpty, "SVGImageRenderer must project only clip_contents.text without full loadingContent")

                    // Hydrating the item preserves (id, searchRevision) and hits the exact same cached NSImage in preview!
                    let hydratedSVG = try spy.base.loadingContent(of: unloadedSVGHeader, scope: .body)
                    #expect(hydratedSVG.searchRevision == unloadedSVGHeader.searchRevision)
                    let previewRendering = try #require(SVGImageRenderer.shared.rendering(for: hydratedSVG))
                    #expect(previewRendering.image === firstRendering.image)

                    store.close()
                }
                #expect(weakStoreRef == nil, "SVGImageRenderer static registry must hold [weak self] so GRDBHistoryStore deallocates")
            }

            // 2. Concealed image row & HistoryTileView hide screenshot while hidden, reveal on Cmd+U, and re-hide on second Cmd+U!
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.preferences.hideOnFocusLoss = false
            harness.model.preferences.showImagesAsTiles = true
            harness.model.selectedHistoryFilterContentTypes = [.images]

            let pngData = try TestSupport.makePNGData(pixelWidth: 72, pixelHeight: 54, color: .systemPurple)
            let concealedImgID = UUID()
            let concealedImgURL = try harness.historyStore.writeManagedAsset(
                pngData: pngData,
                role: .image,
                clipID: concealedImgID,
                encrypted: true
            )
            var concealedImg = ClipboardItem.fixture(
                id: concealedImgID,
                kind: .image,
                text: "Concealed badge text",
                assetPath: concealedImgURL.path,
                sensitivity: .sensitive
            )
            concealedImg.imageWidth = 72
            concealedImg.imageHeight = 54
            try harness.seedHistory([concealedImg])
            #expect(harness.model.items.allSatisfy { !$0.isContentLoaded })

            let historyWindow = HistoryWindow(model: harness.model, coordinator: harness.coordinator)
            historyWindow.window.alphaValue = 0
            historyWindow.show()
            defer { TestSupport.tearDownHistoryWindow(historyWindow) }

            func findTileView(in root: NSView) -> HistoryTileView? {
                allViewDescendants(in: root).compactMap { $0 as? HistoryTileView }.first { !$0.isHidden }
            }
            func hasDecodedTileScreenshot(in tile: HistoryTileView) -> Bool {
                allViewDescendants(in: tile)
                    .compactMap { $0 as? NSImageView }
                    .contains { !$0.isHidden && $0.image?.isTemplate == false && ($0.image?.size.width ?? 0) >= 40 }
            }

            let contentRoot = try #require(historyWindow.window.contentView)
            contentRoot.layoutSubtreeIfNeeded()
            let tile = try #require(findTileView(in: contentRoot))
            #expect(!hasDecodedTileScreenshot(in: tile), "Hidden concealed tile must show placeholder rather than screenshot")

            // Press Cmd+U -> reveals tile screenshot!
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 32, modifiers: [.command]))
            let revealed = await TestSupport.waitUntil(timeout: .seconds(5)) {
                guard let currentTile = findTileView(in: contentRoot) else { return false }
                return hasDecodedTileScreenshot(in: currentTile)
            }
            #expect(revealed)

            // Press Cmd+U again -> re-hides tile back to placeholder while model.items stays unloaded!
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 32, modifiers: [.command]))
            contentRoot.layoutSubtreeIfNeeded()
            let rehiddenTile = try #require(findTileView(in: contentRoot))
            #expect(!hasDecodedTileScreenshot(in: rehiddenTile), "Re-hiding concealed tile via Cmd+U must clear screenshot back to placeholder")
            #expect(harness.model.items.allSatisfy { !$0.isContentLoaded })
        }

        @Test
        @MainActor
        func activeSearchRefreshUpdatesListPaneForLongTailAndQRCodeCapturesAndStoreUnlock() async throws {
            TestSupport.ensureAppKitInitialized()

            let (harness, spyStore, _) = try TestSupport.makeSpiedTestCoordinator()
            defer { harness.cleanup() }
            let store = spyStore.base
            harness.model.preferences.showPreviewPane = false

            let baseTime = Date(timeIntervalSince1970: 1_705_000_000)
            let initialItem = ClipboardItem.fixture(
                kind: .text,
                text: "Unrelated baseline clip",
                copiedAt: baseTime
            )
            try harness.seedHistory([initialItem])

            let hostWindow = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            hostWindow.isReleasedWhenClosed = false
            hostWindow.alphaValue = 0
            let contentVC = HistoryContentViewController(model: harness.model, coordinator: harness.coordinator)
            hostWindow.contentViewController = contentVC
            let toolbar = HistoryToolbar()
            toolbar.delegate = contentVC
            contentVC.attachToolbar(toolbar)
            defer {
                TestSupport.drainDelayedPerforms([hostWindow, contentVC] + contentVC.children)
                hostWindow.orderOut(nil)
                hostWindow.contentViewController = nil
                TestSupport.drainDelayedPerforms([contentVC])
            }
            contentVC.view.layoutSubtreeIfNeeded()

            let listPane = try #require(
                allViewDescendants(in: contentVC.view).compactMap { $0 as? History }.first
            )
            #expect(listPane.items.map(\.id) == [initialItem.id])

            let query = "deep_refresh_needle_901"
            contentVC.historyToolbar(toolbar, didChangeSearchQuery: query)
            let initialSearchSettled = await TestSupport.waitUntil(timeout: .seconds(5)) {
                harness.model.searchQuery == query
                    && harness.model.searchResult?.terms == HistorySearchTerms(query: query)
                    && listPane.items.isEmpty
            }
            #expect(initialSearchSettled)

            // 1. Insert unloaded >8,096-char text item whose matching token sits past textPreview.
            let longTextBody = String(repeating: "a", count: 12_400) + " " + query
            let savedLongText = try spyStore.saveAndReconcileItem(
                ClipboardItem.fixture(
                    kind: .text,
                    text: longTextBody,
                    copiedAt: baseTime.addingTimeInterval(10)
                ),
                convertingExternalAssets: true
            )
            let unloadedLongText = savedLongText.unloadingContent()
            #expect(!unloadedLongText.isContentLoaded)
            #expect(!(unloadedLongText.textPreview?.contains(query) ?? false))
            harness.model.items.insert(unloadedLongText, at: 0)

            let longTailMatchedInList = await TestSupport.waitUntil(timeout: .seconds(5)) {
                listPane.items.map(\.id) == [savedLongText.id]
            }
            #expect(longTailMatchedInList, "listPaneView must reload once searchRefreshJob hydrates >8,096-char body")

            // 2. Insert unloaded image item whose matching token lives solely in qrCodeText.
            let pngData = try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 24, color: .systemGreen)
            let qrImgID = UUID()
            let qrImgURL = try spyStore.writeManagedAsset(pngData: pngData, role: .image, clipID: qrImgID, encrypted: false)
            let savedQRImg = try spyStore.saveAndReconcileItem(
                ClipboardItem.fixture(
                    id: qrImgID,
                    kind: .image,
                    text: "Benign screenshot caption",
                    qrCodeText: "https://qr.example/\(query)",
                    assetPath: qrImgURL.path,
                    imageDigest: spyStore.computeImageDigest(forPNGData: pngData),
                    copiedAt: baseTime.addingTimeInterval(20)
                ),
                convertingExternalAssets: true
            )
            let unloadedQRImg = savedQRImg.unloadingContent()
            #expect(!unloadedQRImg.isContentLoaded)
            #expect(unloadedQRImg.qrCodeText == nil)
            harness.model.items.insert(unloadedQRImg, at: 0)

            let qrMatchedInList = await TestSupport.waitUntil(timeout: .seconds(5)) {
                listPane.items.map(\.id) == [savedQRImg.id, savedLongText.id]
            }
            #expect(qrMatchedInList, "listPaneView must reload once searchRefreshJob hydrates qrCodeText")

            // 3. Simulate fetchSearchTexts failure (hasCompleteTexts == false): must NOT spin a refresh loop, and must recover on unlock!
            spyStore.shouldThrowOnFetchSearchTexts = true
            harness.model.storeLockState = .locked(.userCanceled)
            spyStore.resetRecordedCalls()

            let thirdLongBody = String(repeating: "b", count: 12_400) + " " + query
            let savedThirdLong = try store.saveAndReconcileItem(
                ClipboardItem.fixture(
                    kind: .text,
                    text: thirdLongBody,
                    copiedAt: baseTime.addingTimeInterval(30)
                ),
                convertingExternalAssets: true
            ).unloadingContent()
            harness.model.items.insert(savedThirdLong, at: 0)

            let degradedSettled = await TestSupport.waitUntil(timeout: .seconds(5)) {
                harness.model.searchResult?.revision == harness.model.sortedListRevision
                    && harness.model.searchResult?.corpus.hasCompleteTexts == false
            }
            #expect(degradedSettled)
            let callsAfterLockedDegraded = spyStore.fetchSearchTextsCalls.count
            try await Task.sleep(for: .milliseconds(160))
            #expect(
                spyStore.fetchSearchTextsCalls.count == callsAfterLockedDegraded,
                "Locked store with hasCompleteTexts == false must not spin background refresh retries"
            )

            // Even if unlocked while DB still throws, one refresh attempt runs without spinning an infinite loop.
            harness.model.storeLockState = .unlocked
            try await Task.sleep(for: .milliseconds(220))
            let callsAfterUnlockedError = spyStore.fetchSearchTextsCalls.count
            #expect(callsAfterUnlockedError <= callsAfterLockedDegraded + 2)
            try await Task.sleep(for: .milliseconds(160))
            #expect(
                spyStore.fetchSearchTextsCalls.count == callsAfterUnlockedError,
                "Persistent DB error while unlocked must not spin an infinite refresh loop"
            )

            // Once the store recovers and unlocks cleanly, hasCompleteTexts == false re-arms and updates listPaneView!
            spyStore.shouldThrowOnFetchSearchTexts = false
            harness.model.storeLockState = .locked(.userCanceled)
            try await Task.sleep(for: .milliseconds(20))
            harness.model.storeLockState = .unlocked

            let recoveredAllThree = await TestSupport.waitUntil(timeout: .seconds(5)) {
                harness.model.searchResult?.corpus.hasCompleteTexts == true
                    && listPane.items.map(\.id) == [savedThirdLong.id, savedQRImg.id, savedLongText.id]
            }
            #expect(recoveredAllThree, "Unlocking store must re-arm incomplete search corpus and reload listPaneView")
        }

        @Test
        @MainActor
        func hydratedSVGRenderingsEvictOnClearAndCloseAndRehidingSensitiveItemsEvictsMediaCaches() async throws {
            TestSupport.ensureAppKitInitialized()

            // (a) Hydrated SVG renderings (inlineText != nil) evict from SVGImageRenderer.shared on clear(), clear(keepingFavoritesAndTaggedItems: true), and close().
            try TestSupport.withTemporaryDirectory { svgDir in
                let makeSVG = { (fill: String, padChar: Character) in
                    "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"48\" height=\"48\"><!-- "
                        + String(repeating: String(padChar), count: 12_100)
                        + " --><rect width=\"48\" height=\"48\" fill=\"\(fill)\"/></svg>"
                }

                let clearAllID = UUID()
                let keptFavID = UUID()
                let clearedRegularID = UUID()

                do {
                    let store = GRDBHistoryStore(directory: svgDir, keyProvider: InMemoryDatabaseKeyProvider())
                    let savedClearAll = try store.saveAndReconcileItem(
                        ClipboardItem.fixture(id: clearAllID, kind: .text, text: makeSVG("#1155AA", "c")),
                        convertingExternalAssets: true
                    )
                    let unloadedClearAll = savedClearAll.unloadingContent()
                    let hydratedClearAll = try store.loadingContent(of: unloadedClearAll, scope: .body)
                    #expect(hydratedClearAll.isContentLoaded)

                    _ = try #require(SVGImageRenderer.shared.rendering(for: hydratedClearAll))
                    #expect(SVGImageRenderer.shared.hasCachedRendering(for: clearAllID))

                    try store.clear()
                    #expect(!SVGImageRenderer.shared.hasCachedRendering(for: clearAllID))
                    #expect(SVGImageRenderer.shared.rendering(for: unloadedClearAll) == nil)

                    let savedFav = try store.saveAndReconcileItem(
                        ClipboardItem.fixture(id: keptFavID, kind: .text, text: makeSVG("#22AA55", "f"), isFavorite: true),
                        convertingExternalAssets: true
                    )
                    let savedRegular = try store.saveAndReconcileItem(
                        ClipboardItem.fixture(id: clearedRegularID, kind: .text, text: makeSVG("#DD4422", "r"), isFavorite: false),
                        convertingExternalAssets: true
                    )
                    let unloadedFav = savedFav.unloadingContent()
                    let unloadedRegular = savedRegular.unloadingContent()
                    let hydratedFav = try store.loadingContent(of: unloadedFav, scope: .body)
                    let hydratedRegular = try store.loadingContent(of: unloadedRegular, scope: .body)

                    _ = try #require(SVGImageRenderer.shared.rendering(for: hydratedFav))
                    _ = try #require(SVGImageRenderer.shared.rendering(for: hydratedRegular))
                    #expect(SVGImageRenderer.shared.hasCachedRendering(for: keptFavID))
                    #expect(SVGImageRenderer.shared.hasCachedRendering(for: clearedRegularID))

                    try store.clear(keepingFavoritesAndTaggedItems: true)
                    #expect(!SVGImageRenderer.shared.hasCachedRendering(for: clearedRegularID))
                    #expect(SVGImageRenderer.shared.rendering(for: unloadedRegular) == nil)
                    #expect(SVGImageRenderer.shared.hasCachedRendering(for: keptFavID))

                    // A rolled-back performInTransaction must not remove deleted SVG IDs or retain inserted SVG IDs in knownSVGClipIDs.
                    struct RollbackError: Error {}
                    let rolledBackInsertID = UUID()
                    let rolledBackInsertItem = ClipboardItem.fixture(
                        id: rolledBackInsertID,
                        kind: .text,
                        text: makeSVG("#9933FF", "x")
                    )
                    #expect(throws: RollbackError.self) {
                        try store.performInTransaction {
                            try store.delete(keptFavID)
                            _ = try store.saveAndReconcileItem(rolledBackInsertItem, convertingExternalAssets: true)
                            throw RollbackError()
                        }
                    }
                    let unloadedRolledBack = rolledBackInsertItem.unloadingContent()
                    #expect(SVGImageRenderer.shared.rendering(for: unloadedRolledBack) == nil)
                    SVGImageRenderer.shared.removeRendering(for: keptFavID)
                    #expect(SVGImageRenderer.shared.rendering(for: unloadedFav) != nil)
                    #expect(SVGImageRenderer.shared.hasCachedOwnerAssociation(for: keptFavID))

                    // Deleting and re-upserting the same SVG UUID inside one committed performInTransaction preserves knownSVGClipIDs membership.
                    try store.performInTransaction {
                        try store.delete(keptFavID)
                        _ = try store.saveAndReconcileItem(
                            ClipboardItem.fixture(id: keptFavID, kind: .text, text: makeSVG("#22AA55", "f"), isFavorite: true),
                            convertingExternalAssets: true
                        )
                    }
                    #expect(!SVGImageRenderer.shared.hasCachedRendering(for: keptFavID))
                    _ = try #require(SVGImageRenderer.shared.rendering(for: hydratedFav))
                    #expect(SVGImageRenderer.shared.hasCachedRendering(for: keptFavID))
                    #expect(SVGImageRenderer.shared.hasCachedOwnerAssociation(for: keptFavID))

                    store.close()
                    #expect(!SVGImageRenderer.shared.hasCachedRendering(for: keptFavID))
                    #expect(SVGImageRenderer.shared.rendering(for: unloadedFav) == nil)
                }
            }

            // (b) Re-hiding temporarily revealed sensitive image & SVG items (both via Cmd+U and hideRevealedSensitiveContent()) evicts decrypted NSImage / Rendering caches.
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.preferences.hideOnFocusLoss = false
            harness.model.preferences.showImagesAsTiles = false

            let baseTime = Date(timeIntervalSince1970: 1_706_000_000)
            let pngData = try TestSupport.makePNGData(pixelWidth: 64, pixelHeight: 48, color: .systemOrange)
            let sensitiveImgID = UUID()
            let sensitiveImgURL = try harness.historyStore.writeManagedAsset(
                pngData: pngData,
                role: .image,
                clipID: sensitiveImgID,
                encrypted: true
            )
            var sensitiveImg = ClipboardItem.fixture(
                id: sensitiveImgID,
                kind: .image,
                text: "Sensitive badge screenshot",
                assetPath: sensitiveImgURL.path,
                copiedAt: baseTime.addingTimeInterval(20),
                sensitivity: .sensitive
            )
            sensitiveImg.imageWidth = 64
            sensitiveImg.imageHeight = 48

            let sensitiveSVGID = UUID()
            let sensitiveSVGMarkup = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"48\" height=\"48\"><!-- "
                + String(repeating: "s", count: 12_000)
                + " --><circle cx=\"24\" cy=\"24\" r=\"20\" fill=\"#AA2288\"/></svg>"
            let sensitiveSVG = ClipboardItem.fixture(
                id: sensitiveSVGID,
                kind: .text,
                text: sensitiveSVGMarkup,
                copiedAt: baseTime.addingTimeInterval(10),
                sensitivity: .sensitive
            )

            try harness.seedHistory([sensitiveSVG, sensitiveImg])
            ImageAssetThumbnailLoader.shared.removeThumbnails(forPath: sensitiveImgURL.path)
            SVGImageRenderer.shared.removeRendering(for: sensitiveSVGID)

            let historyWindow = HistoryWindow(model: harness.model, coordinator: harness.coordinator)
            historyWindow.window.alphaValue = 0
            historyWindow.show()
            defer { TestSupport.tearDownHistoryWindow(historyWindow) }
            historyWindow.window.contentView?.layoutSubtreeIfNeeded()

            #expect(harness.model.selectedItemID == sensitiveImgID)
            #expect(!ImageAssetThumbnailLoader.shared.hasCachedThumbnails(forPath: sensitiveImgURL.path))

            // Reveal sensitive image via Cmd+U -> populates ImageAssetThumbnailLoader.shared.
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 32, modifiers: [.command]))
            let imgCachedOnReveal = await TestSupport.waitUntil(timeout: .seconds(5)) {
                ImageAssetThumbnailLoader.shared.hasCachedThumbnails(forPath: sensitiveImgURL.path)
            }
            #expect(imgCachedOnReveal)

            // Second Cmd+U re-hides -> evicts ImageAssetThumbnailLoader.shared immediately.
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 32, modifiers: [.command]))
            #expect(!ImageAssetThumbnailLoader.shared.hasCachedThumbnails(forPath: sensitiveImgURL.path))

            // Reveal again via Cmd+U, then close/hide window -> hideRevealedSensitiveContent() evicts ImageAssetThumbnailLoader.shared.
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 32, modifiers: [.command]))
            let imgCachedSecondReveal = await TestSupport.waitUntil(timeout: .seconds(5)) {
                ImageAssetThumbnailLoader.shared.hasCachedThumbnails(forPath: sensitiveImgURL.path)
            }
            #expect(imgCachedSecondReveal)
            historyWindow.hide()
            #expect(!ImageAssetThumbnailLoader.shared.hasCachedThumbnails(forPath: sensitiveImgURL.path))

            // Show window again, select the sensitive SVG row, and test both Cmd+U re-hide and hide() eviction on SVGImageRenderer.shared.
            historyWindow.window.alphaValue = 0
            historyWindow.show()
            harness.model.selectedItemID = sensitiveSVGID
            harness.model.selectedItemIDs = [sensitiveSVGID]
            harness.model.selectedItemIDsInSelectionOrder = [sensitiveSVGID]
            let svgSelectionSynced = await TestSupport.waitUntil(timeout: .seconds(5)) {
                !SVGImageRenderer.shared.hasCachedRendering(for: sensitiveSVGID)
                    && harness.model.selectedItemID == sensitiveSVGID
            }
            #expect(svgSelectionSynced)
            try await Task.sleep(for: .milliseconds(30))

            // Reveal sensitive SVG via Cmd+U -> populates SVGImageRenderer.shared.
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 32, modifiers: [.command]))
            let svgCachedOnReveal = await TestSupport.waitUntil(timeout: .seconds(5)) {
                SVGImageRenderer.shared.hasCachedRendering(for: sensitiveSVGID)
            }
            #expect(svgCachedOnReveal)

            // Second Cmd+U re-hides -> evicts SVGImageRenderer.shared immediately.
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 32, modifiers: [.command]))
            #expect(!SVGImageRenderer.shared.hasCachedRendering(for: sensitiveSVGID))

            // Reveal again via Cmd+U, then hide window -> hideRevealedSensitiveContent() evicts SVGImageRenderer.shared.
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 32, modifiers: [.command]))
            let svgCachedSecondReveal = await TestSupport.waitUntil(timeout: .seconds(5)) {
                SVGImageRenderer.shared.hasCachedRendering(for: sensitiveSVGID)
            }
            #expect(svgCachedSecondReveal)
            historyWindow.hide()
            #expect(!SVGImageRenderer.shared.hasCachedRendering(for: sensitiveSVGID))

            // (c) Upgrading an existing plain > 8 KB SVG clip to Sensitive evicts its cached plaintext rendering
            //     while preserving knownSVGClipIDs membership so Cmd+U reveal and hydrated preview renders still work and associate ownerID.
            let plainUpgradeSVGID = UUID()
            let plainUpgradeSVGMarkup = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"48\" height=\"48\"><!-- "
                + String(repeating: "u", count: 12_200)
                + " --><rect width=\"48\" height=\"48\" fill=\"#0088AA\"/></svg>"
            let savedPlainUpgrade = try harness.historyStore.saveAndReconcileItem(
                ClipboardItem.fixture(
                    id: plainUpgradeSVGID,
                    kind: .text,
                    text: plainUpgradeSVGMarkup,
                    copiedAt: baseTime.addingTimeInterval(30)
                ),
                convertingExternalAssets: true
            ).unloadingContent()
            #expect(!savedPlainUpgrade.isContentLoaded)
            harness.model.items.insert(savedPlainUpgrade, at: 0)

            historyWindow.window.alphaValue = 0
            historyWindow.show()
            harness.model.selectedItemID = plainUpgradeSVGID
            harness.model.selectedItemIDs = [plainUpgradeSVGID]
            harness.model.selectedItemIDsInSelectionOrder = [plainUpgradeSVGID]
            let plainUpgradeCached = await TestSupport.waitUntil(timeout: .seconds(5)) {
                SVGImageRenderer.shared.hasCachedRendering(for: plainUpgradeSVGID)
            }
            #expect(plainUpgradeCached)

            harness.coordinator.setSensitive(true, for: try #require(harness.currentItem(plainUpgradeSVGID)))
            #expect(!SVGImageRenderer.shared.hasCachedRendering(for: plainUpgradeSVGID))

            let upgradedItem = try #require(harness.currentItem(plainUpgradeSVGID))
            #expect(upgradedItem.sensitivity == .sensitive)
            #expect(!upgradedItem.isContentLoaded)

            let selectionSettledOnUpgraded = await TestSupport.waitUntil(timeout: .seconds(5)) {
                harness.model.selectedItemID == plainUpgradeSVGID
                    && !SVGImageRenderer.shared.hasCachedRendering(for: plainUpgradeSVGID)
            }
            #expect(selectionSettledOnUpgraded)
            try await Task.sleep(for: .milliseconds(30))

            // Cmd+U reveal on the unloaded upgraded SVG row loads decrypted SVG text from store and associates ownerID.
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 32, modifiers: [.command]))
            let upgradedRevealedAndCached = await TestSupport.waitUntil(timeout: .seconds(5)) {
                SVGImageRenderer.shared.hasCachedRendering(for: plainUpgradeSVGID)
            }
            #expect(upgradedRevealedAndCached)
            #expect(SVGImageRenderer.shared.hasCachedOwnerAssociation(for: plainUpgradeSVGID))

            // Re-hide via Cmd+U evicts the revealed rendering, and a hydrated preview render also still associates ownerID.
            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 32, modifiers: [.command]))
            #expect(!SVGImageRenderer.shared.hasCachedRendering(for: plainUpgradeSVGID))

            let hydratedUpgraded = try harness.historyStore.loadingContent(of: upgradedItem, scope: .body)
            #expect(hydratedUpgraded.isContentLoaded)
            _ = try #require(SVGImageRenderer.shared.rendering(for: hydratedUpgraded))
            #expect(SVGImageRenderer.shared.hasCachedRendering(for: plainUpgradeSVGID))
            #expect(SVGImageRenderer.shared.hasCachedOwnerAssociation(for: plainUpgradeSVGID))
            SVGImageRenderer.shared.removeRendering(for: plainUpgradeSVGID)
            historyWindow.hide()
        }

        @Test
        func linkPreviewFetcherDefaultSessionIsEphemeralWithoutCacheOrCookies() {
            let configuration = LinkPreviewFetcher().session.configuration
            #expect(configuration.urlCache == nil)
            #expect(configuration.httpCookieStorage == nil)
            #expect(configuration.httpShouldSetCookies == false)
            #expect(configuration.requestCachePolicy == .reloadIgnoringLocalCacheData)
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func linkPreviewFetcherTruncatesOversizedHTMLStreamsAndRejectsOversizedImages() async throws {
            BoundedLinkPreviewTestURLProtocol.reset()
            defer {
                BoundedLinkPreviewTestURLProtocol.reset()
            }

            let validPNG = try TestSupport.makePNGData(pixelWidth: 24, pixelHeight: 24, color: .systemTeal)
            let host = BoundedLinkPreviewTestURLProtocol.host

            BoundedLinkPreviewTestURLProtocol.setRoute(
                path: "/valid-og.png",
                route: .complete(
                    statusCode: 200,
                    headers: ["Content-Type": "image/png", "Content-Length": "\(validPNG.count)"],
                    body: validPNG
                )
            )
            BoundedLinkPreviewTestURLProtocol.setRoute(
                path: "/valid-icon.png",
                route: .complete(
                    statusCode: 200,
                    headers: ["Content-Type": "image/png", "Content-Length": "\(validPNG.count)"],
                    body: validPNG
                )
            )

            // 1. Streaming > 512 KB HTML (up to 4 MB if uncanceled) cancels early once 512 KB is reached and parses prefix metadata.
            let streamingHTMLHeader = """
            <!doctype html>
            <html>
            <head>
              <title>Bounded Stream Title</title>
              <meta property="og:description" content="Within 512KB Limit">
              <meta property="og:image" content="https://\(host)/valid-og.png">
              <link rel="icon" href="https://\(host)/valid-icon.png">
            </head>
            <body>
            """
            BoundedLinkPreviewTestURLProtocol.setRoute(
                path: "/streaming-page",
                route: .chunkedStream(
                    statusCode: 200,
                    headers: ["Content-Type": "text/html; charset=utf-8"],
                    initialChunk: Data(streamingHTMLHeader.utf8),
                    repeatingChunk: Data(repeating: UInt8(ascii: "a"), count: 32 * 1024),
                    maxAdditionalChunks: 128,
                    interChunkDelay: 0.002
                )
            )

            let testConfig = URLSessionConfiguration.ephemeral
            testConfig.protocolClasses = [BoundedLinkPreviewTestURLProtocol.self]
            let testSession = URLSession(configuration: testConfig)
            defer { testSession.invalidateAndCancel() }
            let fetcher = LinkPreviewFetcher(session: testSession)
            let streamingURL = try #require(URL(string: "https://\(host)/streaming-page"))
            let streamedPreview = try #require(await fetcher.fetchPreview(for: streamingURL))
            #expect(streamedPreview.title == "Bounded Stream Title")
            #expect(streamedPreview.description == "Within 512KB Limit")
            #expect(streamedPreview.image != nil)
            #expect(streamedPreview.favicon != nil)
            #expect(streamedPreview.imagePNGData != nil)
            #expect(streamedPreview.faviconPNGData != nil)

            #expect(await TestSupport.waitUntil {
                BoundedLinkPreviewTestURLProtocol.metrics(forPath: "/streaming-page").didStopLoading
            }, "LinkPreviewFetcher must cancel HTML stream once 512 KB limit is reached")
            let htmlStreamMetrics = BoundedLinkPreviewTestURLProtocol.metrics(forPath: "/streaming-page")
            #expect(htmlStreamMetrics.emittedBytes >= 512 * 1024)
            #expect(htmlStreamMetrics.emittedBytes < 2 * 1024 * 1024, "Cancelled HTML stream must stop well before 4 MB payload completes")

            // 2. Burst > 512 KB HTML ignoring Range header strictly truncates at 512 KB so tags past 512 KB are ignored.
            let prefixHTML = "<html><head><title>Prefix Title</title>"
            let paddingCount = (512 * 1024) - prefixHTML.utf8.count + 4096
            let burstOversizedHTML = prefixHTML
                + String(repeating: " ", count: paddingCount)
                + #"<meta property="og:description" content="Past512KBBoundary"></head></html>"#
            BoundedLinkPreviewTestURLProtocol.setRoute(
                path: "/burst-oversized",
                route: .complete(
                    statusCode: 200,
                    headers: ["Content-Type": "text/html; charset=utf-8"],
                    body: Data(burstOversizedHTML.utf8)
                )
            )
            let burstURL = try #require(URL(string: "https://\(host)/burst-oversized"))
            let burstPreview = try #require(await fetcher.fetchPreview(for: burstURL))
            #expect(burstPreview.title == "Prefix Title")
            #expect(burstPreview.description == nil)

            // 3. Oversized > 5 MB Content-Length image header is rejected immediately without reading the 6 MB body.
            BoundedLinkPreviewTestURLProtocol.setRoute(
                path: "/oversized-header.png",
                route: .chunkedStream(
                    statusCode: 200,
                    headers: [
                        "Content-Type": "image/png",
                        "Content-Length": "\(6 * 1024 * 1024)"
                    ],
                    initialChunk: Data(),
                    repeatingChunk: Data(repeating: 0xAB, count: 64 * 1024),
                    maxAdditionalChunks: 96,
                    interChunkDelay: 0.005
                )
            )
            BoundedLinkPreviewTestURLProtocol.setRoute(
                path: "/page-oversized-header-image",
                route: .complete(
                    statusCode: 200,
                    headers: ["Content-Type": "text/html; charset=utf-8"],
                    body: Data("""
                    <html><head>
                      <title>Header Guard Page</title>
                      <meta property="og:image" content="https://\(host)/oversized-header.png">
                    </head></html>
                    """.utf8)
                )
            )
            let headerGuardURL = try #require(URL(string: "https://\(host)/page-oversized-header-image"))
            let headerRejectedPreview = try #require(await fetcher.fetchPreview(for: headerGuardURL))
            #expect(headerRejectedPreview.title == "Header Guard Page")
            #expect(headerRejectedPreview.image == nil)
            #expect(await TestSupport.waitUntil {
                BoundedLinkPreviewTestURLProtocol.metrics(forPath: "/oversized-header.png").didStopLoading
            })
            let headerImageMetrics = BoundedLinkPreviewTestURLProtocol.metrics(forPath: "/oversized-header.png")
            #expect(headerImageMetrics.emittedBytes < 512 * 1024, "Oversized Content-Length image must cancel before streaming 6 MB")

            // 4. Chunked/unknown-length > 5 MB image stream and > 512 KB favicon stream are rejected cleanly at their byte limits.
            BoundedLinkPreviewTestURLProtocol.setRoute(
                path: "/oversized-stream.png",
                route: .chunkedStream(
                    statusCode: 200,
                    headers: ["Content-Type": "image/png"],
                    initialChunk: Data(),
                    repeatingChunk: Data(repeating: 0xCD, count: 256 * 1024),
                    maxAdditionalChunks: 32,
                    interChunkDelay: 0.001
                )
            )
            BoundedLinkPreviewTestURLProtocol.setRoute(
                path: "/oversized-favicon.png",
                route: .chunkedStream(
                    statusCode: 200,
                    headers: ["Content-Type": "image/png"],
                    initialChunk: Data(),
                    repeatingChunk: Data(repeating: 0xEF, count: 64 * 1024),
                    maxAdditionalChunks: 16,
                    interChunkDelay: 0.001
                )
            )
            BoundedLinkPreviewTestURLProtocol.setRoute(
                path: "/page-oversized-stream-image",
                route: .complete(
                    statusCode: 200,
                    headers: ["Content-Type": "text/html; charset=utf-8"],
                    body: Data("""
                    <html><head>
                      <title>Stream Guard Page</title>
                      <meta property="og:image" content="https://\(host)/oversized-stream.png">
                      <link rel="apple-touch-icon" href="https://\(host)/oversized-favicon.png">
                      <link rel="icon" href="https://\(host)/valid-icon.png">
                    </head></html>
                    """.utf8)
                )
            )
            let streamGuardURL = try #require(URL(string: "https://\(host)/page-oversized-stream-image"))
            let streamRejectedPreview = try #require(await fetcher.fetchPreview(for: streamGuardURL))
            #expect(streamRejectedPreview.title == "Stream Guard Page")
            #expect(streamRejectedPreview.image == nil, "Chunked image exceeding 5 MB must be rejected")
            #expect(streamRejectedPreview.favicon != nil, "Rejected > 512 KB favicon must fall back to subsequent valid favicon")
            #expect(await TestSupport.waitUntil {
                BoundedLinkPreviewTestURLProtocol.metrics(forPath: "/oversized-stream.png").didStopLoading
                    && BoundedLinkPreviewTestURLProtocol.metrics(forPath: "/oversized-favicon.png").didStopLoading
            })

            // 5. Multi-frame favicon selects largest pixel-area frame (64x64 over 16x16) and normalizes to PNG off-main.
            let frame16PNG = try TestSupport.makePNGData(pixelWidth: 16, pixelHeight: 16, color: .systemRed)
            let frame64PNG = try TestSupport.makePNGData(pixelWidth: 64, pixelHeight: 64, color: .systemGreen)
            let src16 = try #require(CGImageSourceCreateWithData(frame16PNG as CFData, nil))
            let src64 = try #require(CGImageSourceCreateWithData(frame64PNG as CFData, nil))
            let img16 = try #require(CGImageSourceCreateImageAtIndex(src16, 0, nil))
            let img64 = try #require(CGImageSourceCreateImageAtIndex(src64, 0, nil))
            let multiFrameTIFF = NSMutableData()
            let tiffDest = try #require(CGImageDestinationCreateWithData(multiFrameTIFF, UTType.tiff.identifier as CFString, 2, nil))
            CGImageDestinationAddImage(tiffDest, img16, nil)
            CGImageDestinationAddImage(tiffDest, img64, nil)
            #expect(CGImageDestinationFinalize(tiffDest))

            BoundedLinkPreviewTestURLProtocol.setRoute(
                path: "/multi-icon.tiff",
                route: .complete(statusCode: 200, headers: ["Content-Type": "image/tiff"], body: multiFrameTIFF as Data)
            )
            BoundedLinkPreviewTestURLProtocol.setRoute(
                path: "/multi-icon-page",
                route: .complete(
                    statusCode: 200,
                    headers: ["Content-Type": "text/html"],
                    body: Data("<html><head><title>Multi</title><link rel=\"icon\" href=\"https://\(host)/multi-icon.tiff\"></head></html>".utf8)
                )
            )
            let multiPageURL = try #require(URL(string: "https://\(host)/multi-icon-page"))
            let multiPreview = try #require(await fetcher.fetchPreview(for: multiPageURL))
            let encodedFaviconPNG = try #require(multiPreview.faviconPNGData)
            #expect(encodedFaviconPNG.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
            let decodedFavSrc = try #require(CGImageSourceCreateWithData(encodedFaviconPNG as CFData, nil))
            let decodedFavProps = try #require(CGImageSourceCopyPropertiesAtIndex(decodedFavSrc, 0, nil) as? [CFString: Any])
            #expect((decodedFavProps[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue == 64)
            #expect((decodedFavProps[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue == 64)

            // 6. Non-2xx/3xx HTTP response is rejected cleanly.
            BoundedLinkPreviewTestURLProtocol.setRoute(
                path: "/error-page",
                route: .complete(statusCode: 500, headers: ["Content-Type": "text/html"], body: Data("<title>Err</title>".utf8))
            )
            let errorURL = try #require(URL(string: "https://\(host)/error-page"))
            let failedPreview = await fetcher.fetchPreview(for: errorURL)
            #expect(failedPreview == nil)
        }

        @Test(.timeLimit(.minutes(1)))
        @MainActor
        func itemPreviewDialogWebViewBlocksUnsafeSchemesAndUsesNonPersistentDataStore() async throws {
            TestSupport.ensureAppKitInitialized()

            var openedURLs: [URL] = []
            let linkItem = ClipboardItem.fixture(
                kind: .link,
                text: "https://preview-test.clipbook.invalid/article"
            )
            let controller = ItemPreviewDialogController(
                item: linkItem,
                maximumContentSize: NSSize(width: 900, height: 640),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                presentation: .sheet,
                showsPreview: true,
                loadContent: { item, _ in item },
                openExternalURL: { url in
                    openedURLs.append(url)
                }
            )
            defer {
                controller.tearDownContent()
                TestSupport.drainDelayedPerforms([controller])
            }

            _ = controller.view

            func findWebView(in root: NSView) -> WKWebView? {
                if let webView = root as? WKWebView {
                    return webView
                }
                for subview in root.subviews {
                    if let found = findWebView(in: subview) {
                        return found
                    }
                }
                return nil
            }

            let webView = try #require(findWebView(in: controller.view))
            #expect(webView.configuration.websiteDataStore.isPersistent == false)
            #expect(webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically == false)
            #expect(webView.navigationDelegate === controller)
            #expect(webView.uiDelegate === controller)
            #expect(
                controller.responds(
                    to: #selector(
                        WKNavigationDelegate.webView(
                            _:decidePolicyFor:decisionHandler:
                        ) as (WKNavigationDelegate) -> ((WKWebView, WKNavigationAction, @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) -> Void)?
                    )
                )
            )

            let navigationDelegate = try #require(webView.navigationDelegate)
            let uiDelegate = try #require(webView.uiDelegate)

            func decidePolicy(for request: URLRequest) throws -> WKNavigationActionPolicy {
                var recordedPolicy: WKNavigationActionPolicy?
                navigationDelegate.webView?(
                    webView,
                    decidePolicyFor: StubWebNavigationAction(request: request),
                    decisionHandler: { policy in
                        recordedPolicy = policy
                    }
                )
                return try #require(recordedPolicy)
            }

            let blockedURLStrings = [
                "file:///etc/passwd",
                "smb://fileserver.local/share",
                "ssh://git@example.com/repo",
                "custom-app://open?action=launch",
                "javascript:alert(1)",
                "mailto:user@example.com"
            ]

            for rawURL in blockedURLStrings {
                let url = try #require(URL(string: rawURL))
                let request = URLRequest(url: url)
                #expect(try decidePolicy(for: request) == .cancel, "decidePolicyFor must cancel \(rawURL)")
                let childWebView = uiDelegate.webView?(
                    webView,
                    createWebViewWith: webView.configuration,
                    for: StubWebNavigationAction(request: request),
                    windowFeatures: WKWindowFeatures()
                )
                #expect(childWebView == nil)
            }
            #expect(openedURLs.isEmpty, "Blocked non-http(s) schemes must never invoke openExternalURL")

            var nilURLRequest = URLRequest(url: try #require(URL(string: "https://example.com")))
            nilURLRequest.url = nil
            #expect(try decidePolicy(for: nilURLRequest) == .cancel)
            #expect(
                uiDelegate.webView?(
                    webView,
                    createWebViewWith: webView.configuration,
                    for: StubWebNavigationAction(request: nilURLRequest),
                    windowFeatures: WKWindowFeatures()
                ) == nil
            )
            #expect(openedURLs.isEmpty)

            // about:blank is allowed inside the preview web view, but never dispatched to an external opener.
            for blankString in ["about:blank", "ABOUT:BLANK"] {
                let blankURL = try #require(URL(string: blankString))
                let blankRequest = URLRequest(url: blankURL)
                #expect(try decidePolicy(for: blankRequest) == .allow)
                let blankChild = uiDelegate.webView?(
                    webView,
                    createWebViewWith: webView.configuration,
                    for: StubWebNavigationAction(request: blankRequest),
                    windowFeatures: WKWindowFeatures()
                )
                #expect(blankChild == nil)
            }
            #expect(openedURLs.isEmpty)

            // Standard http(s) navigations are allowed in-place and forwarded to the injected opener for target="_blank".
            let httpsURL = try #require(URL(string: "https://example.com/docs"))
            let httpURL = try #require(URL(string: "http://example.com/docs"))
            #expect(try decidePolicy(for: URLRequest(url: httpsURL)) == .allow)
            #expect(try decidePolicy(for: URLRequest(url: httpURL)) == .allow)

            #expect(
                uiDelegate.webView?(
                    webView,
                    createWebViewWith: webView.configuration,
                    for: StubWebNavigationAction(request: URLRequest(url: httpsURL)),
                    windowFeatures: WKWindowFeatures()
                ) == nil
            )
            #expect(
                uiDelegate.webView?(
                    webView,
                    createWebViewWith: webView.configuration,
                    for: StubWebNavigationAction(request: URLRequest(url: httpURL)),
                    windowFeatures: WKWindowFeatures()
                ) == nil
            )
            #expect(openedURLs == [httpsURL, httpURL])

            // Ungestured on-load JS window.open(...) and synthetic target="_blank" click must never auto-invoke openExternalURL.
            openedURLs.removeAll()
            let autoPopupHTML = """
            <!doctype html>
            <html><body>
            <a id="autoLink" href="https://example.com/synthetic-click" target="_blank">go</a>
            <script>
              window.open("https://example.com/window-open");
              document.getElementById("autoLink").click();
              window.__popupProbeDone = true;
            </script>
            </body></html>
            """
            webView.loadHTMLString(autoPopupHTML, baseURL: try #require(URL(string: "https://example.com")))
            var probeCompleted = false
            for _ in 0..<100 {
                if (try? await webView.evaluateJavaScript("window.__popupProbeDone === true") as? Bool) == true {
                    probeCompleted = true
                    break
                }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            #expect(probeCompleted)
            #expect(openedURLs.isEmpty, "Ungestured JavaScript popups must be blocked by javaScriptCanOpenWindowsAutomatically == false")
        }
    }

    @Suite(.serialized)
    struct ItemPreviewHiddenUnicodeTests {
        @MainActor
        private func makePreviewTextView(for string: String, attributes: [NSAttributedString.Key: Any]? = nil) -> ItemPreviewTextView {
            let textView = ItemPreviewTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
            textView.isRichText = true
            let input = NSAttributedString(string: string, attributes: attributes)
            let tokenized = HiddenUnicodeAttributes.tokenized(input, cachesResult: false)
            textView.textStorage?.setAttributedString(tokenized)
            return textView
        }

        @MainActor
        @Test
        func itemPreviewTextViewWriteSelectionRestoresOriginalsWithoutLeakingStyles() throws {
            TestSupport.ensureAppKitInitialized()

            let textView = makePreviewTextView(for: "pay\u{200B}pal")
            #expect(textView.string == "pay[ZWSP]pal")

            // (1) Full selection with writablePasteboardTypes
            do {
                let pboard = NSPasteboard(name: .init(UUID().uuidString))
                defer { pboard.releaseGlobally() }
                textView.setSelectedRange(NSRange(location: 0, length: 12))
                #expect(textView.writeSelection(to: pboard, types: textView.writablePasteboardTypes))
                #expect(pboard.string(forType: .string) == "pay\u{200B}pal")
            }

            // (2) Full selection with [.string]
            do {
                let pboard = NSPasteboard(name: .init(UUID().uuidString))
                defer { pboard.releaseGlobally() }
                textView.setSelectedRange(NSRange(location: 0, length: 12))
                #expect(textView.writeSelection(to: pboard, types: [.string]))
                #expect(pboard.string(forType: .string) == "pay\u{200B}pal")
            }

            // (3) Selection strictly inside the chip
            do {
                let pboard = NSPasteboard(name: .init(UUID().uuidString))
                defer { pboard.releaseGlobally() }
                textView.setSelectedRange(NSRange(location: 4, length: 2))
                #expect(textView.writeSelection(to: pboard, types: [.string]))
                #expect(pboard.string(forType: .string) == "\u{200B}")
            }

            // (4) Plain prefix selection
            do {
                let pboard = NSPasteboard(name: .init(UUID().uuidString))
                defer { pboard.releaseGlobally() }
                textView.setSelectedRange(NSRange(location: 0, length: 3))
                #expect(textView.writeSelection(to: pboard, types: [.string]))
                #expect(pboard.string(forType: .string) == "pay")
            }

            // (5) [.string, .rtf] over stale .string without leaking .backgroundColor
            do {
                let pboard = NSPasteboard(name: .init(UUID().uuidString))
                defer { pboard.releaseGlobally() }
                pboard.clearContents()
                pboard.setString("stale", forType: .string)
                textView.setSelectedRange(NSRange(location: 0, length: 12))
                #expect(textView.writeSelection(to: pboard, types: [.string, .rtf]))
                #expect(pboard.string(forType: .string) == "pay\u{200B}pal")
                let rtfData = try #require(pboard.data(forType: .rtf))
                let rtfAttr = try #require(NSAttributedString(rtf: rtfData, documentAttributes: nil))
                #expect(rtfAttr.string == "pay\u{200B}pal")
                var hasBackground = false
                rtfAttr.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: rtfAttr.length), options: []) { value, _, _ in
                    if value != nil { hasBackground = true }
                }
                #expect(!hasBackground)
            }

            // (6) Services send types: [.rtfd, .rtf, public.plain-text]
            do {
                let pboard = NSPasteboard(name: .init(UUID().uuidString))
                defer { pboard.releaseGlobally() }
                textView.setSelectedRange(NSRange(location: 0, length: 12))
                #expect(textView.writeSelection(to: pboard, types: [.rtfd, .rtf, .init("public.plain-text")]))
                #expect(pboard.string(forType: .string) == "pay\u{200B}pal")
                let rtfData = try #require(pboard.data(forType: .rtf))
                let rtfAttr = try #require(NSAttributedString(rtf: rtfData, documentAttributes: nil))
                #expect(rtfAttr.string == "pay\u{200B}pal")
                let rtfdData = try #require(pboard.data(forType: .rtfd))
                let rtfdAttr = try #require(NSAttributedString(rtfd: rtfdData, documentAttributes: nil))
                #expect(rtfdAttr.string == "pay\u{200B}pal")
            }

            // (7) Discontiguous selectedRanges across two tokens
            do {
                let discontiguousView = makePreviewTextView(for: "a\u{200B}b c\u{200B}d")
                #expect(discontiguousView.string == "a[ZWSP]b c[ZWSP]d")
                let pboard = NSPasteboard(name: .init(UUID().uuidString))
                defer { pboard.releaseGlobally() }
                discontiguousView.selectedRanges = [
                    NSValue(range: NSRange(location: 0, length: 8)),
                    NSValue(range: NSRange(location: 9, length: 8))
                ]
                #expect(discontiguousView.writeSelection(to: pboard, types: [.string]))
                #expect(pboard.string(forType: .string) == "a\u{200B}b\nc\u{200B}d")
            }

            // (8) Lookalike span copied as [.string, .rtf] strips .systemRed and .underlineStyle
            do {
                let lookalikeView = makePreviewTextView(for: "https://p\u{0430}ypal.com")
                let pboard = NSPasteboard(name: .init(UUID().uuidString))
                defer { pboard.releaseGlobally() }
                lookalikeView.setSelectedRange(NSRange(location: 0, length: (lookalikeView.string as NSString).length))
                #expect(lookalikeView.writeSelection(to: pboard, types: [.string, .rtf]))
                #expect(pboard.string(forType: .string) == "https://p\u{0430}ypal.com")
                let rtfData = try #require(pboard.data(forType: .rtf))
                let rtfAttr = try #require(NSAttributedString(rtf: rtfData, documentAttributes: nil))
                let aRange = (rtfAttr.string as NSString).range(of: "\u{0430}")
                #expect(aRange.location != NSNotFound)
                #expect(rtfAttr.attribute(.underlineStyle, at: aRange.location, effectiveRange: nil) == nil)
                let copiedColor = rtfAttr.attribute(.foregroundColor, at: aRange.location, effectiveRange: nil) as? NSColor
                #expect(copiedColor != .systemRed)
            }

            // Adjacent chips restore original font and color
            do {
                let origFont = NSFont.systemFont(ofSize: 16)
                let origColor = NSColor.systemBlue
                let adjacentView = makePreviewTextView(
                    for: "a\u{200B}\u{200B}b",
                    attributes: [.font: origFont, .foregroundColor: origColor]
                )
                let pboard = NSPasteboard(name: .init(UUID().uuidString))
                defer { pboard.releaseGlobally() }
                adjacentView.setSelectedRange(NSRange(location: 0, length: (adjacentView.string as NSString).length))
                #expect(adjacentView.writeSelection(to: pboard, types: [.string, .rtf]))
                let rtfData = try #require(pboard.data(forType: .rtf))
                let rtfAttr = try #require(NSAttributedString(rtf: rtfData, documentAttributes: nil))
                #expect(rtfAttr.string == "a\u{200B}\u{200B}b")
                let restoredFont = try #require(rtfAttr.attribute(.font, at: 1, effectiveRange: nil) as? NSFont)
                #expect(abs(restoredFont.pointSize - 16) < 0.01)
                let restoredColor = rtfAttr.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor
                #expect(restoredColor != .systemOrange && restoredColor != .systemRed)
            }

            // TextKit 2 scrollableTextView and inactive-app tooltips on sheet window
            let scrollView = ItemPreviewTextView.scrollableTextView()
            let docTextView = try #require(scrollView.documentView as? ItemPreviewTextView)
            #expect(docTextView.textLayoutManager != nil)

            let dialogWindow = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            ItemPreviewDialogController.configureWindow(dialogWindow)
            #expect(dialogWindow.allowsToolTipsWhenApplicationIsInactive)
        }

        @MainActor
        @Test
        func previewTokenizesLongTextAfterBackgroundScan() async throws {
            TestSupport.ensureAppKitInitialized()

            let longText = String(repeating: "a", count: 20_000) + "\u{200B}b"
            let controller = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .text, text: longText),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([controller]) }
            _ = controller.view
            let textView = try #require(allViewDescendants(in: controller.view).compactMap { $0 as? ItemPreviewTextView }.first)
            #expect(!textView.string.contains("[ZWSP]"))

            let task = try #require(controller.hiddenUnicodeTokenizingTask)
            await task.value

            #expect(textView.string.hasSuffix("a[ZWSP]b"))
            #expect(controller.hiddenUnicodeTokenizingTask == nil)
        }

        @MainActor
        @Test
        func previewKeepsSelectionWhenLongTextTokensArrive() async throws {
            TestSupport.ensureAppKitInitialized()

            let longText = String(repeating: "a", count: 10_000) + "\u{200B}" + String(repeating: "c", count: 10_000) + "b"
            let controller = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .text, text: longText),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([controller]) }
            _ = controller.view
            let textView = try #require(allViewDescendants(in: controller.view).compactMap { $0 as? ItemPreviewTextView }.first)
            // The last "b", after the hidden character, and a run spanning it.
            let lastB = NSRange(location: 20_001, length: 1)
            let spanning = NSRange(location: 9_999, length: 3)
            textView.selectedRanges = [NSValue(range: spanning), NSValue(range: lastB)]

            let task = try #require(controller.hiddenUnicodeTokenizingTask)
            await task.value

            let shown = textView.string as NSString
            let selected = textView.selectedRanges.map(\.rangeValue)
            #expect(selected.count == 2)
            #expect(selected.first.map { shown.substring(with: $0) } == "a[ZWSP]c")
            #expect(selected.last.map { shown.substring(with: $0) } == "b")
        }

        @MainActor
        @Test
        func previewDropsStaleBackgroundScanAfterItemChange() async throws {
            TestSupport.ensureAppKitInitialized()

            let longText = String(repeating: "a", count: 20_000) + "\u{200B}b"
            let controller = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .text, text: longText),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([controller]) }
            _ = controller.view
            let staleTask = try #require(controller.hiddenUnicodeTokenizingTask)

            controller.update(
                item: ClipboardItem.fixture(kind: .text, text: "x\u{202E}y"),
                revealsSensitiveContent: false
            )
            #expect(staleTask.isCancelled)
            #expect(controller.hiddenUnicodeTokenizingTask == nil)
            await staleTask.value

            let textView = try #require(allViewDescendants(in: controller.view).compactMap { $0 as? ItemPreviewTextView }.first)
            #expect(textView.string == "x[RLO]y")
        }

        @MainActor
        private func makeLongLinkSheet(_ url: String) -> ItemPreviewDialogController {
            let controller = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .link, text: url),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                presentation: .sheet,
                showsPreview: true,
                loadContent: { item, _ in item },
                openExternalURL: { _ in }
            )
            controller.showsWebPages = true
            return controller
        }

        @MainActor
        @Test
        func previewShowsLongCleanLinkPageAfterBackgroundCheck() async throws {
            TestSupport.ensureAppKitInitialized()

            let url = "https://example.com/?q=" + String(repeating: "a", count: 20_000)
            #expect(url.utf16.count > HiddenUnicodeCache.synchronousScanUTF16Limit)
            let controller = makeLongLinkSheet(url)
            defer {
                controller.tearDownContent()
                TestSupport.drainDelayedPerforms([controller])
            }
            _ = controller.view
            #expect(!allViewDescendants(in: controller.view).contains { $0 is WKWebView })
            #expect(allViewDescendants(in: controller.view).contains { $0 is ItemPreviewTextView })

            let task = try #require(controller.hiddenUnicodeLinkCheckTask)
            await task.value

            #expect(allViewDescendants(in: controller.view).contains { $0 is WKWebView })
        }

        @MainActor
        @Test
        func previewKeepsLongFlaggedLinkAsTextAfterBackgroundCheck() async throws {
            TestSupport.ensureAppKitInitialized()

            let url = "https://" + String(repeating: "u", count: 20_000) + "@p\u{0430}ypal.com/late-homoglyph-preview"
            let controller = makeLongLinkSheet(url)
            defer {
                controller.tearDownContent()
                TestSupport.drainDelayedPerforms([controller])
            }
            var changedIDs: [UUID] = []
            controller.onHiddenUnicodeReportChange = { changedIDs.append($0) }
            let context = HiddenUnicodeCache.context
            _ = controller.view

            let task = try #require(controller.hiddenUnicodeLinkCheckTask)
            await task.value

            #expect(!allViewDescendants(in: controller.view).contains { $0 is WKWebView })
            #expect(allViewDescendants(in: controller.view).contains { $0 is ItemPreviewTextView })
            // Like the history's own check, the alert is remembered and the row told.
            #expect(changedIDs == [controller.item.id])
            #expect(HiddenUnicodeCache.isKnownAlertingLink(itemID: controller.item.id, context: context))
            HiddenUnicodeCache.invalidate(itemID: controller.item.id)
        }

        @MainActor
        @Test
        func previewDropsStaleLinkCheckAfterItemChange() async throws {
            TestSupport.ensureAppKitInitialized()

            let url = "https://example.com/?q=" + String(repeating: "a", count: 20_000)
            let controller = makeLongLinkSheet(url)
            defer {
                controller.tearDownContent()
                TestSupport.drainDelayedPerforms([controller])
            }
            _ = controller.view
            let staleTask = try #require(controller.hiddenUnicodeLinkCheckTask)

            controller.update(
                item: ClipboardItem.fixture(kind: .text, text: "x\u{202E}y"),
                revealsSensitiveContent: false
            )
            #expect(staleTask.isCancelled)
            #expect(controller.hiddenUnicodeLinkCheckTask == nil)
            await staleTask.value

            #expect(!allViewDescendants(in: controller.view).contains { $0 is WKWebView })
            let textView = try #require(allViewDescendants(in: controller.view).compactMap { $0 as? ItemPreviewTextView }.first)
            #expect(textView.string == "x[RLO]y")
        }

        /// The words only a schedule puts on screen, in a sheet for `text`.
        @MainActor
        private func scheduleWords(inSheetFor text: String) throws -> (strings: [String], showsSchedule: Bool) {
            let item = ClipboardItem.fixture(kind: .text, text: text)
            let controller = ItemPreviewDialogController(
                item: item,
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([controller]) }
            controller.view.layoutSubtreeIfNeeded()
            var strings: [String] = []
            for view in allViewDescendants(in: controller.view) {
                if let textView = view as? NSTextView {
                    strings.append(textView.string)
                }
                if let field = view as? NSTextField {
                    strings += [field.stringValue, field.toolTip].compactMap { $0 }
                }
                strings += [view.toolTip, view.accessibilityLabel()].compactMap { $0 }
            }
            let markers = [L10n.string("Schedule"), L10n.string("Next Runs"), try #require(CronExpression(text)).humanDescription]
            return (strings, strings.contains { string in markers.contains { string.contains($0) } })
        }

        /// `CharacterSet.whitespacesAndNewlines` holds U+200B, so a schedule with one at its end is read by
        /// the parser, while the text view marks the character. The preview shows the text, marks and all.
        @MainActor
        @Test(arguments: [1, 8])
        func aScheduleWithHiddenCharactersStaysATextWithItsMarksAndNoSchedule(count: Int) throws {
            TestSupport.ensureAppKitInitialized()
            let clean = "0 9 * * *"
            let marked = clean + String(repeating: "\u{200B}", count: count)
            #expect(CronExpression(marked) != nil, "the parser reads the text, so only the check for hidden characters is left")

            let shown = try scheduleWords(inSheetFor: clean)
            #expect(shown.showsSchedule, "a clean expression has a schedule, so the other has none for another reason")
            let hidden = try scheduleWords(inSheetFor: marked)
            #expect(!hidden.showsSchedule)
            // One is marked as "[ZWSP]", and a run of them as "[ZW ×8]".
            #expect(hidden.strings.contains { $0.contains("[ZW") })
            #expect(ItemPreviewDetailsView.cronExpression(for: ClipboardItem.fixture(kind: .text, text: marked), hidesSensitiveContent: false) == nil)
        }

        @MainActor
        @Test
        func previewDialogTokenizesTextAndRichTextWhileKeepingSecretsMasked() throws {
            TestSupport.ensureAppKitInitialized()

            // Plain text
            let textController = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .text, text: "pay\u{200B}pal"),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([textController]) }
            _ = textController.view
            let plainTextView = try #require(allViewDescendants(in: textController.view).compactMap { $0 as? ItemPreviewTextView }.first)
            #expect(plainTextView.string == "pay[ZWSP]pal")

            // Rich text RTF
            let rtfSource = NSAttributedString(string: "x\u{202E}y")
            let rtfData = try rtfSource.data(
                from: NSRange(location: 0, length: rtfSource.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            )
            let richController = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .richText, text: "x\u{202E}y", rtfData: rtfData),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([richController]) }
            _ = richController.view
            let richTextView = try #require(allViewDescendants(in: richController.view).compactMap { $0 as? ItemPreviewTextView }.first)
            #expect(richTextView.string == "x[RLO]y")

            // Balanced RTL prose RTF with sourceText is exempt and emits zero chips
            let balancedRTL = "\u{202B}مرحبا\u{202C}"
            let balancedRTFSource = NSAttributedString(string: balancedRTL)
            let balancedRTFData = try balancedRTFSource.data(
                from: NSRange(location: 0, length: balancedRTFSource.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            )
            let balancedController = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .richText, text: balancedRTL, rtfData: balancedRTFData),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([balancedController]) }
            _ = balancedController.view
            let balancedTextView = try #require(allViewDescendants(in: balancedController.view).compactMap { $0 as? ItemPreviewTextView }.first)
            #expect(balancedTextView.string == balancedRTL)

            // Balanced non-RTL embedding RTF with sourceText closes LRE+PDF without false unbalancedBidi
            let balancedNonRTL = "a\u{202A}b\u{202C}"
            let balancedNonRTLRTFSource = NSAttributedString(string: balancedNonRTL)
            let balancedNonRTLRTFData = try balancedNonRTLRTFSource.data(
                from: NSRange(location: 0, length: balancedNonRTLRTFSource.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            )
            let balancedNonRTLController = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .richText, text: balancedNonRTL, rtfData: balancedNonRTLRTFData),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([balancedNonRTLController]) }
            _ = balancedNonRTLController.view
            let balancedNonRTLTextView = try #require(allViewDescendants(in: balancedNonRTLController.view).compactMap { $0 as? ItemPreviewTextView }.first)
            #expect(balancedNonRTLTextView.string == "a[LRE]b[PDF]")
            let lreRange = (balancedNonRTLTextView.string as NSString).range(of: "[LRE]")
            try #require(lreRange.location != NSNotFound)
            let lreColor = balancedNonRTLTextView.textStorage?.attribute(.foregroundColor, at: lreRange.location, effectiveRange: nil) as? NSColor
            #expect(lreColor == .systemOrange)

            // Explicitly sensitive item
            let sensitiveController = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .text, text: "secret\u{200B}value", sensitivity: .sensitive),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([sensitiveController]) }
            _ = sensitiveController.view
            let sensitiveTextView = try #require(allViewDescendants(in: sensitiveController.view).compactMap { $0 as? ItemPreviewTextView }.first)
            #expect(!sensitiveTextView.string.contains("[ZWSP]"))
            #expect(!sensitiveTextView.string.contains("secret"))

            // Auto-masked secret
            let autoSecret = ["sk", "-", "\u{200B}proj-1234567890abcdef1234567890abcdef"].joined()
            let autoMaskedController = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .text, text: autoSecret),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([autoMaskedController]) }
            _ = autoMaskedController.view
            let autoMaskedTextView = try #require(allViewDescendants(in: autoMaskedController.view).compactMap { $0 as? ItemPreviewTextView }.first)
            #expect(!autoMaskedTextView.string.contains("[ZWSP]"))
            #expect(!autoMaskedTextView.string.contains("proj"))
        }

        @MainActor
        @Test
        func syntaxHighlightingKeepsTokenAndLookalikeForegroundColors() throws {
            TestSupport.ensureAppKitInitialized()

            // ZWSP inside string literal
            let zwspCode = "let s = \"a\u{200B}b\"\nvar n = nil"
            let zwspController = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .text, text: zwspCode),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            zwspController.highlightsSyntax = true
            defer { TestSupport.drainDelayedPerforms([zwspController]) }
            _ = zwspController.view
            let zwspView = try #require(allViewDescendants(in: zwspController.view).compactMap { $0 as? ItemPreviewTextView }.first)
            let zwspStorage = try #require(zwspView.textStorage)
            let zwspNS = zwspStorage.string as NSString
            let chipRange = zwspNS.range(of: "[ZWSP]")
            #expect(chipRange.location != NSNotFound)
            let chipColor = zwspStorage.attribute(.foregroundColor, at: chipRange.location, effectiveRange: nil) as? NSColor
            #expect(chipColor == .systemOrange)
            let aIndex = zwspNS.range(of: "\"a").location + 1
            let bIndex = zwspNS.range(of: "b\"").location
            let letIndex = zwspNS.range(of: "let").location
            let aColor = try #require(zwspStorage.attribute(.foregroundColor, at: aIndex, effectiveRange: nil) as? NSColor)
            let bColor = try #require(zwspStorage.attribute(.foregroundColor, at: bIndex, effectiveRange: nil) as? NSColor)
            let letColor = try #require(zwspStorage.attribute(.foregroundColor, at: letIndex, effectiveRange: nil) as? NSColor)
            #expect(aColor == bColor)
            #expect(aColor != letColor)

            // Lookalikes inside string and identifier
            let lookalikeCode = "let url = \"https://p\u{0430}ypal.com\"\nfunc getUs\u{0435}rName() {}"
            let lookalikeController = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .text, text: lookalikeCode),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { item, _ in item }
            )
            lookalikeController.highlightsSyntax = true
            defer { TestSupport.drainDelayedPerforms([lookalikeController]) }
            _ = lookalikeController.view
            let lookalikeView = try #require(allViewDescendants(in: lookalikeController.view).compactMap { $0 as? ItemPreviewTextView }.first)
            let lookalikeStorage = try #require(lookalikeView.textStorage)
            let lookalikeNS = lookalikeStorage.string as NSString

            #expect(lookalikeStorage.attribute(.foregroundColor, at: 20, effectiveRange: nil) as? NSColor == .systemRed)
            #expect(lookalikeStorage.attribute(.underlineStyle, at: 20, effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue)
            #expect(lookalikeStorage.attribute(.foregroundColor, at: 41, effectiveRange: nil) as? NSColor == .systemRed)
            #expect(lookalikeStorage.attribute(.underlineStyle, at: 41, effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue)

            let prefixColor = try #require(lookalikeStorage.attribute(.foregroundColor, at: 11, effectiveRange: nil) as? NSColor)
            let suffixColor = try #require(lookalikeStorage.attribute(.foregroundColor, at: 21, effectiveRange: nil) as? NSColor)
            let kwLetColor = try #require(lookalikeStorage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
            let funcIndex = lookalikeNS.range(of: "func").location
            let kwFuncColor = try #require(lookalikeStorage.attribute(.foregroundColor, at: funcIndex, effectiveRange: nil) as? NSColor)
            #expect(prefixColor == suffixColor)
            #expect(kwLetColor == kwFuncColor)
            #expect(prefixColor != kwLetColor)
        }

        @MainActor
        @Test
        func flaggedLinksFileListsAndToolbarLabelsShowHiddenUnicodeSafely() throws {
            TestSupport.ensureAppKitInitialized()

            // .sheet flagged link -> ItemPreviewTextView, no WKWebView
            let flaggedLink = ClipboardItem.fixture(kind: .link, text: "https://p\u{0430}ypal.com")
            let flaggedSheet = ItemPreviewDialogController(
                item: flaggedLink,
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                presentation: .sheet,
                showsPreview: true,
                loadContent: { item, _ in item },
                openExternalURL: { _ in }
            )
            flaggedSheet.showsWebPages = true
            defer {
                flaggedSheet.tearDownContent()
                TestSupport.drainDelayedPerforms([flaggedSheet])
            }
            _ = flaggedSheet.view
            #expect(!allViewDescendants(in: flaggedSheet.view).contains { $0 is WKWebView })
            #expect(allViewDescendants(in: flaggedSheet.view).contains { $0 is ItemPreviewTextView })

            // .sheet clean link -> WKWebView
            let cleanLink = ClipboardItem.fixture(kind: .link, text: "https://example.com")
            let cleanSheet = ItemPreviewDialogController(
                item: cleanLink,
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                presentation: .sheet,
                showsPreview: true,
                loadContent: { item, _ in item },
                openExternalURL: { _ in }
            )
            cleanSheet.showsWebPages = true
            defer {
                cleanSheet.tearDownContent()
                TestSupport.drainDelayedPerforms([cleanSheet])
            }
            _ = cleanSheet.view
            #expect(allViewDescendants(in: cleanSheet.view).contains { $0 is WKWebView })

            // .pane with linkPreviewDetails for flagged link -> suppresses .linkCard, installs ItemPreviewTextView
            var flaggedPaneItem = ClipboardItem.fixture(kind: .link, text: "https://p\u{0430}ypal.com")
            flaggedPaneItem.linkPreviewDetails = LinkPreviewDetails(
                url: "https://p\u{0430}ypal.com",
                title: "Suppressed Card Title",
                description: "Suppressed Card Description",
                imagePath: nil,
                faviconPath: nil,
                fetchedAt: Date()
            )
            let flaggedPane = ItemPreviewDialogController(
                item: flaggedPaneItem,
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                presentation: .pane,
                showsPreview: true,
                loadContent: { item, _ in item },
                openExternalURL: { _ in }
            )
            flaggedPane.showsWebPages = true
            defer {
                flaggedPane.tearDownContent()
                TestSupport.drainDelayedPerforms([flaggedPane])
            }
            _ = flaggedPane.view
            #expect(allViewDescendants(in: flaggedPane.view).contains { $0 is ItemPreviewTextView })
            #expect(!allViewDescendants(in: flaggedPane.view).contains { $0 is WKWebView })
            let cardTitlePresent = allViewDescendants(in: flaggedPane.view)
                .compactMap { $0 as? NSTextField }
                .contains { $0.stringValue == "Suppressed Card Title" }
            #expect(!cardTitlePresent)

            // .file list shows [RLO] in name field
            let multiFileItem = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: ["/Users/x/a\u{202E}b.txt", "/Users/x/c.txt"]
            )
            let fileController = ItemPreviewDialogController(
                item: multiFileItem,
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                presentation: .pane,
                showsPreview: true,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([fileController]) }
            _ = fileController.view
            // The list is a table that makes row views on demand, so ask it for the first row.
            let fileList = try #require(
                allViewDescendants(in: fileController.view).compactMap { $0 as? ItemPreviewFileListView }.first
            )
            let firstFileRow = try #require(fileList.tableView(fileList, viewFor: nil, row: 0))
            let fileNameFields = allViewDescendants(in: firstFileRow).compactMap { $0 as? NSTextField }
            #expect(fileNameFields.contains { $0.attributedStringValue.string == "a[RLO]b.txt" })

            // ItemPreviewToolbar for link with U+FE00 shows [VS1], and updating from .file RLO to .text restores font/color
            let vsLink = ClipboardItem.fixture(kind: .link, text: "https://example.com/\u{FE00}")
            let toolbar = ItemPreviewToolbar(
                item: vsLink,
                sensitiveContent: SensitiveContentPresentation(isMasked: false, isRevealed: false)
            )
            let accessory = toolbar.makeCloseAccessory()
            let fields = allViewDescendants(in: accessory.view).compactMap { $0 as? NSTextField }
            let titleField = try #require(fields.first)
            #expect(titleField.attributedStringValue.string.contains("[VS1]"))

            let rloFile = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: ["/Users/x/\u{202E}invoice.pdf"]
            )
            toolbar.update(
                item: rloFile,
                sensitiveContent: SensitiveContentPresentation(isMasked: false, isRevealed: false)
            )
            #expect(titleField.attributedStringValue.string.contains("[RLO]"))

            let plainText = ClipboardItem.fixture(kind: .text, text: "Plain note")
            toolbar.update(
                item: plainText,
                sensitiveContent: SensitiveContentPresentation(isMasked: false, isRevealed: false)
            )
            #expect(titleField.font == .systemFont(ofSize: 12, weight: .semibold))
            #expect(titleField.textColor == .labelColor)
        }

        @MainActor
        @Test
        func writingDirectionMaterializationAndDetailsViewReusePreserveBidiAndStyling() throws {
            TestSupport.ensureAppKitInitialized()

            // Unbalanced LRE before newline in RTL prose must stay unbalanced (no fabricated PDF)
            let rtlUnbalanced = NSAttributedString(
                string: "مرحبا\n",
                attributes: [.writingDirection: [NSNumber(value: 0)]]
            )
            // Construct attributed string where AppKit drops .writingDirection on \n
            let rtlDropped = NSMutableAttributedString(attributedString: rtlUnbalanced)
            rtlDropped.removeAttribute(.writingDirection, range: NSRange(location: 5, length: 1))
            let rtlMaterialized = HiddenUnicodeAttributes.materializingWritingDirectionControls(
                in: rtlDropped,
                sourceText: "\u{202A}مرحبا\n"
            )
            #expect(rtlMaterialized.string == "\u{202A}مرحبا\n")
            let rtlTokenized = HiddenUnicodeAttributes.tokenized(rtlMaterialized)
            #expect(rtlTokenized.string == "[LRE]مرحبا\n")
            #expect(rtlTokenized.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemRed)

            // Unbalanced LRE before newline in LTR prose must show [LRE]hello\n without [PDF] and copy without \u{202C}
            let ltrDropped = NSMutableAttributedString(string: "hello\n")
            ltrDropped.addAttribute(.writingDirection, value: [NSNumber(value: 0)], range: NSRange(location: 0, length: 5))
            let ltrMaterialized = HiddenUnicodeAttributes.materializingWritingDirectionControls(
                in: ltrDropped,
                sourceText: "\u{202A}hello\n"
            )
            #expect(ltrMaterialized.string == "\u{202A}hello\n")
            let ltrTokenized = HiddenUnicodeAttributes.tokenized(ltrMaterialized)
            #expect(ltrTokenized.string == "[LRE]hello\n")
            #expect(ltrTokenized.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemRed)
            #expect(HiddenUnicodeAttributes.originalString(of: ltrTokenized) == "\u{202A}hello\n")

            // Balanced RLE..PDF before newline in RTL prose should close before \n and show zero chips
            let rtlBalancedDropped = NSMutableAttributedString(string: "مرحبا\n")
            rtlBalancedDropped.addAttribute(.writingDirection, value: [NSNumber(value: 1)], range: NSRange(location: 0, length: 5))
            let rtlBalancedMaterialized = HiddenUnicodeAttributes.materializingWritingDirectionControls(
                in: rtlBalancedDropped,
                sourceText: "\u{202B}مرحبا\u{202C}\n"
            )
            #expect(rtlBalancedMaterialized.string == "\u{202B}مرحبا\u{202C}\n")
            let rtlBalancedTokenized = HiddenUnicodeAttributes.tokenized(rtlBalancedMaterialized)
            #expect(!rtlBalancedTokenized.string.contains("["))

            // ItemPreviewDetailsListRowView keeps .right alignment on hidden-Unicode path,
            // and ItemPreviewDetailsView restores base font & .labelColor after index-0 chip reuse.
            let rloFileItem = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: ["\u{202E}/Users/x/invoice.pdf"]
            )
            let detailsView = ItemPreviewDetailsView(
                item: rloFileItem,
                style: .docked,
                hidesSensitiveContent: false
            )
            detailsView.arrangement = .list
            detailsView.update(item: rloFileItem)
            let rowValueFields = allViewDescendants(in: detailsView).compactMap { $0 as? NSTextField }
            let pathField = try #require(rowValueFields.first { $0.attributedStringValue.string.contains("[RLO]") })
            #expect(pathField.alignment == .right)
            let pStyle = pathField.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
            #expect(pStyle?.alignment == .right)

            let cleanFileItem = ClipboardItem.fixture(
                kind: .file,
                text: nil,
                filePaths: ["/Users/x/invoice.pdf"]
            )
            detailsView.update(item: cleanFileItem)
            #expect(pathField.stringValue == "/Users/x/invoice.pdf")
            #expect(pathField.font == NSFont.systemFont(ofSize: NSFont.smallSystemFontSize))
            #expect(pathField.textColor == NSColor.labelColor)
            #expect(pathField.alignment == .right)
        }
    }

    @Suite(.serialized)
    struct ItemRevisionUITests {
        private static let rowFrame = NSRect(x: 0, y: 0, width: 480, height: HistoryRow.height)
        private static let modifiedDate = Date(timeIntervalSince1970: 1_700_100_000)

        private static func item(
            kind: ClipboardKind = .text,
            text: String? = "Sample clipboard text",
            filePaths: [String] = [],
            modified: Bool,
            revisionCount: Int = 1
        ) -> ClipboardItem {
            var item = ClipboardItem.fixture(kind: kind, text: text, filePaths: filePaths, sourceAppName: nil, sourceBundleIdentifier: nil)
            if modified {
                item.setRevisionMetadata(modifiedAt: modifiedDate, revisionCount: revisionCount, hasSensitiveRevisions: false)
            }
            return item
        }

        private static func tag() -> ClipBook.Tag {
            ClipBook.Tag(id: 1, name: "Work", color: "#3B84ED")
        }

        private static func sheetWindow() -> NSWindow {
            let sheet = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            sheet.isReleasedWhenClosed = false
            return sheet
        }

        // MARK: - Tooltips while the app is inactive

        @Test
        @MainActor
        func historyWindowAndItsSheetsAllowToolTipsWhileTheApplicationIsInactive() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let historyWindow = HistoryWindow(model: harness.model, coordinator: harness.coordinator)
            defer { TestSupport.tearDownHistoryWindow(historyWindow) }
            #expect(historyWindow.window.allowsToolTipsWhenApplicationIsInactive)

            let sheet = Self.sheetWindow()
            #expect(!sheet.allowsToolTipsWhenApplicationIsInactive)
            historyWindow.window.beginSheet(sheet, completionHandler: nil)
            #expect(sheet.allowsToolTipsWhenApplicationIsInactive)
            historyWindow.window.endSheet(sheet)
            sheet.orderOut(nil)

            let criticalSheet = Self.sheetWindow()
            historyWindow.window.beginCriticalSheet(criticalSheet, completionHandler: nil)
            #expect(criticalSheet.allowsToolTipsWhenApplicationIsInactive)
            historyWindow.window.endSheet(criticalSheet)
            criticalSheet.orderOut(nil)
        }

        @Test
        @MainActor
        func aReplacedHistoryWindowStillAllowsToolTipsWhileTheApplicationIsInactive() throws {
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            let historyWindow = HistoryWindow(model: harness.model, coordinator: harness.coordinator)
            defer { TestSupport.tearDownHistoryWindow(historyWindow) }
            let originalWindow = historyWindow.window

            // Showing the window to screen sharing and hiding it again takes a new window.
            harness.model.preferences.showDuringScreenSharing = true
            harness.model.preferences.showDuringScreenSharing = false

            try #require(historyWindow.window !== originalWindow, "the window was replaced")
            #expect(historyWindow.window.allowsToolTipsWhenApplicationIsInactive)
        }

        // MARK: - Row indicator

        @Test
        @MainActor
        func anUnmodifiedRowHasNoIndicatorAndNoAccessoryWidth() {
            let row = HistoryItemRowTextView(frame: Self.rowFrame)
            row.configureForTest(item: Self.item(modified: false), quickPasteIndex: nil)
            #expect(row.modifiedIndicatorView == nil)
            #expect(row.accessoryControlsWidth == 0)
        }

        @Test
        @MainActor
        func aModifiedRowShowsTheIndicator() throws {
            let row = HistoryItemRowTextView(frame: Self.rowFrame)
            row.configureForTest(item: Self.item(modified: true), quickPasteIndex: nil)
            let indicator = try #require(row.modifiedIndicatorView)
            #expect(!indicator.isHidden)
            #expect(row.accessoryControlsWidth > 0)
        }

        @Test
        @MainActor
        func theIndicatorComesBeforeTagIconsEvenWhenTagsWereConfiguredFirst() throws {
            let row = HistoryItemRowTextView(frame: Self.rowFrame)
            row.configureForTest(item: Self.item(modified: false), quickPasteIndex: nil, itemTags: [Self.tag()])
            #expect(row.modifiedIndicatorView == nil)

            row.configureForTest(item: Self.item(modified: true), quickPasteIndex: nil, itemTags: [Self.tag()])
            let indicator = try #require(row.modifiedIndicatorView)
            let stack = try #require(indicator.superview as? NSStackView)
            let tagIcons = try #require(stack.arrangedSubviews.first { $0 is NSStackView })
            let indicatorIndex = try #require(stack.arrangedSubviews.firstIndex { $0 === indicator })
            let tagIndex = try #require(stack.arrangedSubviews.firstIndex { $0 === tagIcons })
            #expect(indicatorIndex < tagIndex)
            #expect(!indicator.isHidden)
            #expect(!tagIcons.isHidden)
        }

        @Test
        @MainActor
        func theIndicatorComesBeforeTagIconsWhenBothAreConfiguredTogether() throws {
            let row = HistoryItemRowTextView(frame: Self.rowFrame)
            row.configureForTest(item: Self.item(modified: true), quickPasteIndex: nil, itemTags: [Self.tag()])
            let indicator = try #require(row.modifiedIndicatorView)
            let stack = try #require(indicator.superview as? NSStackView)
            let tagIcons = try #require(stack.arrangedSubviews.first { $0 is NSStackView })
            let indicatorIndex = try #require(stack.arrangedSubviews.firstIndex { $0 === indicator })
            let tagIndex = try #require(stack.arrangedSubviews.firstIndex { $0 === tagIcons })
            #expect(indicatorIndex < tagIndex)
        }

        @Test
        @MainActor
        func theToolTipTellsWhenTheItemChangedAndHowManyVersionsAreSaved() {
            let formatted = ClipboardRevisionSummary.formattedTimestamp(Self.modifiedDate)
            #expect(
                ModifiedIndicatorView.toolTip(modifiedAt: Self.modifiedDate, revisionCount: 0)
                    == L10n.string("Modified %@", formatted)
            )
            #expect(
                ModifiedIndicatorView.toolTip(modifiedAt: Self.modifiedDate, revisionCount: 1)
                    == L10n.string("Modified %@ (original saved)", formatted)
            )
            for count in [2, 5] {
                #expect(
                    ModifiedIndicatorView.toolTip(modifiedAt: Self.modifiedDate, revisionCount: count)
                        == L10n.string("Modified %@ (%d saved versions)", formatted, count)
                )
            }
        }

        @Test
        @MainActor
        func theIndicatorToolTipIsWorkedOutFromItsState() {
            let indicator = ModifiedIndicatorView()
            #expect(indicator.isHidden)
            #expect(indicator.view(indicator, stringForToolTip: 0, point: .zero, userData: nil) == "")
            indicator.state = (Self.modifiedDate, 3)
            #expect(!indicator.isHidden)
            #expect(
                indicator.view(indicator, stringForToolTip: 0, point: .zero, userData: nil)
                    == ModifiedIndicatorView.toolTip(modifiedAt: Self.modifiedDate, revisionCount: 3)
            )
        }

        @Test
        @MainActor
        func reusingOrReconfiguringARowWithAnUnmodifiedItemHidesTheIndicator() throws {
            let row = HistoryItemRowTextView(frame: Self.rowFrame)
            row.configureForTest(item: Self.item(modified: true), quickPasteIndex: nil)
            let indicator = try #require(row.modifiedIndicatorView)
            #expect(row.accessoryControlsWidth > 0)

            row.prepareForReuse()
            #expect(indicator.isHidden)
            #expect(row.accessoryControlsWidth == 0)

            row.configureForTest(item: Self.item(modified: true), quickPasteIndex: nil)
            #expect(!indicator.isHidden)
            #expect(row.accessoryControlsWidth > 0)

            row.configureForTest(item: Self.item(modified: false), quickPasteIndex: nil)
            #expect(indicator.isHidden)
            #expect(row.accessoryControlsWidth == 0)
        }

        @Test
        @MainActor
        func reconfiguringATaggedRowWithAnUnmodifiedItemKeepsTheTagsAndHidesTheIndicator() throws {
            let row = HistoryItemRowTextView(frame: Self.rowFrame)
            row.configureForTest(item: Self.item(modified: true), quickPasteIndex: nil, itemTags: [Self.tag()])
            let indicator = try #require(row.modifiedIndicatorView)
            let widthWithIndicator = row.accessoryControlsWidth

            row.configureForTest(item: Self.item(modified: false), quickPasteIndex: nil, itemTags: [Self.tag()])
            #expect(indicator.isHidden)
            #expect(row.accessoryControlsWidth > 0)
            #expect(row.accessoryControlsWidth < widthWithIndicator)
        }

        @Test
        @MainActor
        func clearingTheQuickPasteIndexKeepsTheIndicatorVisible() throws {
            let row = HistoryItemRowTextView(frame: Self.rowFrame)
            row.configureForTest(item: Self.item(modified: true), quickPasteIndex: 1)
            let indicator = try #require(row.modifiedIndicatorView)
            #expect(!indicator.isHidden)

            _ = row.updateQuickPasteIndex(nil)
            #expect(!indicator.isHidden)
            #expect(row.accessoryControlsWidth > 0)
        }

        // MARK: - Preview details

        @MainActor
        private static func titles(of details: ItemPreviewDetailsView) -> [String] {
            details.frame = NSRect(x: 0, y: 0, width: 640, height: 180)
            details.layoutSubtreeIfNeeded()
            return allViewDescendants(in: details).compactMap { ($0 as? NSTextField)?.stringValue }
        }

        @Test
        @MainActor
        func anUnmodifiedItemHasNoModifiedDetail() {
            let title = L10n.string("Modified")
            let item = Self.item(modified: false)
            for style in [ItemPreviewDetailsView.Style.floating, .docked] {
                let details = ItemPreviewDetailsView(item: item, style: style)
                #expect(!Self.titles(of: details).contains(title), "style=\(style)")
            }
        }

        @Test
        @MainActor
        func aModifiedItemShowsTheModifiedDetailInBothStyles() {
            let title = L10n.string("Modified")
            let item = Self.item(modified: true)
            for style in [ItemPreviewDetailsView.Style.floating, .docked] {
                let details = ItemPreviewDetailsView(item: item, style: style)
                #expect(Self.titles(of: details).contains(title), "style=\(style)")
            }

            let list = ItemPreviewDetailsView(item: item, style: .docked)
            list.arrangement = .list
            #expect(Self.titles(of: list).contains(title))
        }

        @Test
        @MainActor
        func aModifiedFileItemShowsTheModifiedDetailAlongsideThePath() {
            let title = L10n.string("Modified")
            let item = Self.item(kind: .file, text: nil, filePaths: ["/Users/x/invoice.pdf"], modified: true)
            let details = ItemPreviewDetailsView(item: item, style: .docked)
            details.arrangement = .list
            let titles = Self.titles(of: details)
            #expect(titles.contains(L10n.string("Path")))
            #expect(titles.contains(title))
        }

        @Test
        @MainActor
        func updatingTheDetailsToAnUnmodifiedItemRemovesTheModifiedDetail() {
            let title = L10n.string("Modified")
            let details = ItemPreviewDetailsView(item: Self.item(modified: true), style: .floating)
            #expect(Self.titles(of: details).contains(title))
            details.update(item: Self.item(modified: false))
            #expect(!Self.titles(of: details).contains(title))
        }

        // MARK: - Revert menus, Command Palette and Preview Sheet

        @MainActor
        private final class StubLicensingBackend: LicensingService.Backend {
            var state: LicensingService.State = .unavailable

            func refresh(licenseKey: String) -> LicensingService.State { state }
            func recordTrialUsage(licenseKey: String) {}
            func activate(licenseKey: String) async throws {}
            func deactivate(licenseKey: String) async throws {}
            func sendFeedback(text: String) async {}
        }

        /// The kinds of item the context menu and the palette build differently.
        enum Scenario: String, CaseIterable, CustomTestStringConvertible {
            case text, link, image, singleFile, multipleFiles, missingFile

            var testDescription: String { rawValue }

            @MainActor
            func makeItem(in harness: TestCoordinatorHarness, name: String) throws -> ClipboardItem {
                switch self {
                case .text:
                    return ClipboardItem.fixture(kind: .text, text: "text \(name)")
                case .link:
                    return ClipboardItem.fixture(kind: .link, text: "https://example.com/\(name)")
                case .image:
                    let id = UUID()
                    let png = try TestSupport.makePNGData(pixelWidth: 8, pixelHeight: 8, color: .systemGreen)
                    let url = try harness.historyStore.writeManagedAsset(pngData: png, role: .image, clipID: id, encrypted: false)
                    var item = ClipboardItem.fixture(id: id, kind: .image, text: nil, assetPath: url.path)
                    item.imageWidth = 8
                    item.imageHeight = 8
                    return item
                case .singleFile:
                    let url = harness.supportDirectory.appendingPathComponent("\(name).dat")
                    try Data("file".utf8).write(to: url)
                    return ClipboardItem.fixture(kind: .file, text: nil, filePaths: [url.path])
                case .multipleFiles:
                    let paths = try (0..<2).map { index -> String in
                        let url = harness.supportDirectory.appendingPathComponent("\(name)-\(index).dat")
                        try Data("file".utf8).write(to: url)
                        return url.path
                    }
                    return ClipboardItem.fixture(kind: .file, text: nil, filePaths: paths)
                case .missingFile:
                    return ClipboardItem.fixture(kind: .file, text: nil, filePaths: ["/nonexistent/\(name).dat"])
                }
            }
        }

        @MainActor
        private final class RevertFixture {
            let harness: TestCoordinatorHarness
            let viewController: HistoryContentViewController
            let builder: HistoryItemContextMenu
            let backend: StubLicensingBackend

            init() throws {
                TestSupport.ensureAppKitInitialized()
                backend = StubLicensingBackend()
                harness = try TestSupport.makeTestCoordinator(licensingBackend: backend)
                viewController = HistoryContentViewController(model: harness.model, coordinator: harness.coordinator)
                _ = viewController.view
                builder = HistoryItemContextMenu(
                    target: viewController,
                    availableTags: [],
                    preferences: harness.model.preferences
                )
            }

            /// Stores an item and renames it `changes` times, which saves one revision per change.
            func seed(_ scenario: Scenario, name: String, changes: Int) throws -> ClipboardItem {
                let item = try scenario.makeItem(in: harness, name: name)
                try harness.seedHistory([item])
                for index in 0..<changes {
                    harness.coordinator.rename(try #require(harness.currentItem(item.id)), title: "\(name) \(index)")
                }
                return try #require(harness.currentItem(item.id))
            }

            func select(_ item: ClipboardItem) {
                harness.model.selectedItemID = item.id
                harness.model.selectedItemIDs = [item.id]
                harness.model.selectedItemIDsInSelectionOrder = [item.id]
            }

            func makeReadOnly() {
                backend.state = .trialExpired
                harness.licensingService.refresh(licenseKey: "")
            }

            func cleanup() {
                TestSupport.drainDelayedPerforms([viewController] + viewController.children)
                harness.cleanup()
            }
        }

        private static let revertSelectors: [Selector] = [
            #selector(HistoryContentViewController.revertLastChangeMenuItem(_:)),
            #selector(HistoryContentViewController.revertToOriginalMenuItem(_:)),
            #selector(HistoryContentViewController.revertToRevisionMenuItem(_:)),
            #selector(HistoryContentViewController.clearChangeHistoryMenuItem(_:))
        ]

        @MainActor
        private static func revertItem(in menu: NSMenu) -> NSMenuItem? {
            menu.items.first { $0.title == L10n.string("Revert") && $0.submenu != nil }
        }

        private static func allItems(in menu: NSMenu) -> [NSMenuItem] {
            menu.items.flatMap { [$0] + ($0.submenu.map(allItems(in:)) ?? []) }
        }

        @MainActor
        private static func actions(of revertItem: NSMenuItem) -> [Selector] {
            (revertItem.submenu?.items ?? []).compactMap(\.action)
        }

        // MARK: Context menu

        @Test(arguments: Scenario.allCases)
        @MainActor
        func theRevertSubmenuFollowsTheNumberOfSavedVersions(scenario: Scenario) throws {
            let fixture = try RevertFixture()
            defer { fixture.cleanup() }
            let unchanged = try fixture.seed(scenario, name: "none", changes: 0)
            let once = try fixture.seed(scenario, name: "once", changes: 1)
            let twice = try fixture.seed(scenario, name: "twice", changes: 2)
            try #require(!unchanged.hasRevisions)
            try #require(once.revisionCount == 1)
            try #require(twice.revisionCount == 2)

            #expect(Self.revertItem(in: fixture.builder.makeMenu(for: unchanged)) == nil)

            let onceMenu = fixture.builder.makeMenu(for: once)
            let onceRevert = try #require(Self.revertItem(in: onceMenu))
            let onceActions = Self.actions(of: onceRevert)
            #expect(onceActions.first == #selector(HistoryContentViewController.revertLastChangeMenuItem(_:)))
            #expect(onceActions.contains(#selector(HistoryContentViewController.clearChangeHistoryMenuItem(_:))))
            #expect(!onceActions.contains(#selector(HistoryContentViewController.revertToOriginalMenuItem(_:))))
            #expect(!onceActions.contains(#selector(HistoryContentViewController.revertToRevisionMenuItem(_:))))

            let twiceRevert = try #require(Self.revertItem(in: fixture.builder.makeMenu(for: twice)))
            let twiceActions = Self.actions(of: twiceRevert)
            #expect(twiceActions.first == #selector(HistoryContentViewController.revertLastChangeMenuItem(_:)))
            #expect(twiceActions.contains(#selector(HistoryContentViewController.revertToOriginalMenuItem(_:))))
            #expect(twiceActions.filter { $0 == #selector(HistoryContentViewController.revertToRevisionMenuItem(_:)) }.count == 2)
            #expect(twiceActions.last == #selector(HistoryContentViewController.clearChangeHistoryMenuItem(_:)))
            for subitem in twiceRevert.submenu?.items ?? [] where subitem.action != nil {
                #expect(subitem.target === fixture.viewController)
            }
        }

        @Test(arguments: Scenario.allCases)
        @MainActor
        func theRevertItemSitsRightAfterTransformOrRename(scenario: Scenario) throws {
            let fixture = try RevertFixture()
            defer { fixture.cleanup() }
            let item = try fixture.seed(scenario, name: "placed", changes: 1)
            let menu = fixture.builder.makeMenu(for: item)
            let revertIndex = try #require(menu.items.firstIndex { $0.title == L10n.string("Revert") && $0.submenu != nil })

            let transformIndex = menu.items.firstIndex {
                $0.submenu?.items.first?.action == #selector(HistoryContentViewController.applyTransformMenuItem(_:))
            }
            let renameIndex = menu.items.firstIndex {
                $0.action == #selector(HistoryContentViewController.renameMenuItem(_:))
            }
            let anchor = try #require(transformIndex ?? renameIndex, "the menu has a Transform or Rename item")
            #expect(revertIndex == anchor + 1)
            if let deleteIndex = menu.items.lastIndex(where: {
                $0.action == #selector(HistoryContentViewController.deleteMenuItem(_:))
            }) {
                #expect(revertIndex < deleteIndex)
            }
        }

        @Test
        @MainActor
        func versionsHoldingASecretAreMaskedEvenWhenTheItemIsNotSensitive() throws {
            let fixture = try RevertFixture()
            defer { fixture.cleanup() }
            let secret = "sk-" + "proj-" + "abcdefghijklmnopqrstuvwxyz0123456789ABCDEF"
            let item = ClipboardItem.fixture(kind: .text, text: "token \(secret) end")
            try fixture.harness.seedHistory([item])
            fixture.harness.coordinator.editContent(try #require(fixture.harness.currentItem(item.id)), text: "plain visible one")
            fixture.harness.coordinator.editContent(try #require(fixture.harness.currentItem(item.id)), text: "plain visible two")

            var current = try #require(fixture.harness.currentItem(item.id))
            let summaries = fixture.harness.coordinator.fetchRevisions(for: current)
            try #require(summaries.count == 2)
            let secretSummary = try #require(summaries.first { $0.isSensitive })
            let plainSummary = try #require(summaries.first { !$0.isSensitive })

            // The item itself says nothing in it is sensitive.
            current.sensitivity = .notSensitive
            try #require(current.sensitivity == .notSensitive)
            let revert = try #require(Self.revertItem(in: fixture.builder.makeMenu(for: current)))
            let versionTitles = (revert.submenu?.items ?? [])
                .filter { $0.action == #selector(HistoryContentViewController.revertToRevisionMenuItem(_:)) }
                .map(\.title)
            #expect(versionTitles.count == 2)
            #expect(versionTitles.contains(secretSummary.menuTitle(isItemHidden: false)))
            #expect(secretSummary.menuTitle(isItemHidden: false).hasSuffix(SensitiveContent.wholeMask))
            #expect(versionTitles.contains(plainSummary.menuTitle(isItemHidden: false)))
            #expect(versionTitles.allSatisfy { !$0.contains(secret) })

            let paletteCommands = fixture.viewController.makeRevertCommandPaletteCommands(for: current)
            let maskedCommand = try #require(paletteCommands.first { $0.title == secretSummary.paletteHeading })
            #expect(maskedCommand.description == SensitiveContent.wholeMask)
            let plainCommand = try #require(paletteCommands.first { $0.title == plainSummary.paletteHeading })
            #expect(plainCommand.description == "plain visible one")
            #expect(paletteCommands.allSatisfy { $0.title != secret && $0.description?.contains(secret) != true })
        }

        @Test(arguments: Scenario.allCases)
        @MainActor
        func readOnlyHistoryDisablesTheRevertActions(scenario: Scenario) throws {
            let fixture = try RevertFixture()
            defer { fixture.cleanup() }
            let item = try fixture.seed(scenario, name: "locked", changes: 2)
            for selector in Self.revertSelectors {
                #expect(fixture.viewController.isMenuActionAvailable(selector, representedObject: item), "\(selector) while editable")
            }

            fixture.makeReadOnly()
            try #require(fixture.harness.coordinator.isHistoryReadOnly)
            let revert = try #require(Self.revertItem(in: fixture.builder.makeMenu(for: item)))
            for subitem in revert.submenu?.items ?? [] {
                guard let action = subitem.action else { continue }
                #expect(
                    !fixture.viewController.isMenuActionAvailable(action, representedObject: subitem.representedObject),
                    "\(action) while read-only"
                )
            }

            fixture.select(item)
            let titles = fixture.viewController.availableCommandPaletteCommands().map(\.title)
            #expect(!titles.contains(L10n.string("Revert...")))
        }

        // MARK: Command Palette

        @Test(arguments: Scenario.allCases)
        @MainActor
        func thePaletteOffersRevertOnlyForAnItemWithSavedVersions(scenario: Scenario) throws {
            let fixture = try RevertFixture()
            defer { fixture.cleanup() }
            let unchanged = try fixture.seed(scenario, name: "plain", changes: 0)
            let changed = try fixture.seed(scenario, name: "changed", changes: 1)
            let revertTitle = L10n.string("Revert...")

            fixture.select(unchanged)
            #expect(!fixture.viewController.availableCommandPaletteCommands().contains { $0.title == revertTitle })
            #expect(fixture.viewController.makeRevertCommandPaletteCommands(for: unchanged).isEmpty)

            fixture.select(changed)
            let commands = fixture.viewController.availableCommandPaletteCommands()
            let revertIndex = try #require(commands.firstIndex { $0.title == revertTitle })
            #expect(commands[revertIndex].section == (scenario == .link ? 2 : 1))
            #expect(commands[revertIndex].systemImageName == "arrow.uturn.backward.circle")
            let anchorIndex = try #require(
                commands.firstIndex { $0.title == L10n.string("Transform...") }
                    ?? commands.firstIndex { $0.title == L10n.string("Rename...") }
            )
            #expect(revertIndex == anchorIndex + 1)
        }

        @Test(arguments: Scenario.allCases)
        @MainActor
        func theRevertPaletteListsTheSavedVersionsInSections(scenario: Scenario) throws {
            let fixture = try RevertFixture()
            defer { fixture.cleanup() }
            let once = try fixture.seed(scenario, name: "once", changes: 1)
            let twice = try fixture.seed(scenario, name: "twice", changes: 2)

            let onceCommands = fixture.viewController.makeRevertCommandPaletteCommands(for: once)
            #expect(onceCommands.map(\.title) == [L10n.string("Revert Last Change"), L10n.string("Clear Change History")])
            #expect(onceCommands.map(\.section) == [0, 2])
            #expect(onceCommands.last?.isDestructive == true)

            let summaries = fixture.harness.coordinator.fetchRevisions(for: twice)
            let commands = fixture.viewController.makeRevertCommandPaletteCommands(for: twice)
            #expect(commands.count == 3 + summaries.count)
            #expect(commands.prefix(2).map(\.title) == [L10n.string("Revert Last Change"), L10n.string("Revert to Original")])
            #expect(commands.prefix(2).allSatisfy { $0.section == 0 })
            let versions = commands.filter { $0.section == 1 }
            #expect(versions.map(\.title) == summaries.map(\.paletteHeading))
            #expect(versions.allSatisfy { $0.sectionTitle == L10n.string("Saved versions") })
            #expect(commands.last?.title == L10n.string("Clear Change History"))
            #expect(commands.last?.section == 2)
            #expect(commands.last?.isDestructive == true)
        }

        @Test
        @MainActor
        func theTrashOffersNoRevertCommand() throws {
            let fixture = try RevertFixture()
            defer { fixture.cleanup() }
            var trashed = try fixture.seed(.text, name: "trashed", changes: 1)
            trashed.deletedAt = Date()
            fixture.harness.model.trashedItems = [trashed]
            fixture.harness.model.selectedHistoryFilterContentTypes = [.trash]
            try #require(fixture.harness.model.isShowingTrash)
            fixture.select(trashed)

            let titles = fixture.viewController.availableCommandPaletteCommands().map(\.title)
            #expect(titles.contains(L10n.string("Put Back")))
            #expect(!titles.contains(L10n.string("Revert...")))
        }

        // MARK: Preview toolbar and More Actions menu

        @Test
        @MainActor
        func everyKindOfItemGetsTheMoreActionsToolbarItem() {
            TestSupport.ensureAppKitInitialized()
            let items = [
                ClipboardItem.fixture(kind: .text),
                ClipboardItem.fixture(kind: .richText, html: "<b>x</b>"),
                ClipboardItem.fixture(kind: .link, text: "https://example.com"),
                ClipboardItem.fixture(kind: .email, text: "a@example.com"),
                ClipboardItem.fixture(kind: .color, text: "#336699"),
                ClipboardItem.fixture(kind: .image, text: nil),
                ClipboardItem.fixture(kind: .file, text: nil, filePaths: ["/nonexistent/one.dat"]),
                ClipboardItem.fixture(kind: .file, text: nil, filePaths: ["/nonexistent/one.dat", "/nonexistent/two.dat"])
            ]
            #expect(Set(items.map(\.kind)) == Set(ClipboardKind.allCases))
            for item in items {
                #expect(
                    ItemPreviewToolbar.actionIdentifiers(for: item).contains(ItemPreviewToolbar.moreActionsIdentifier),
                    "\(item.kind) \(item.filePaths.count)"
                )
            }
        }

        @Test
        @MainActor
        func aReadOnlyPreviewToolbarKeepsTagsAndDropsMoreActions() {
            TestSupport.ensureAppKitInitialized()
            let controller = ItemPreviewDialogController(
                item: ClipboardItem.fixture(kind: .text),
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                isReadOnly: true,
                loadContent: { item, _ in item }
            )
            defer { TestSupport.drainDelayedPerforms([controller]) }
            let toolbar = controller.makeToolbar()
            let identifiers = toolbar.delegate?.toolbarDefaultItemIdentifiers?(toolbar) ?? []
            #expect(identifiers.contains(ItemPreviewToolbar.tagsIdentifier))
            #expect(!identifiers.contains(ItemPreviewToolbar.moreActionsIdentifier))
        }

        @Test(arguments: Scenario.allCases)
        @MainActor
        func theMoreActionsMenuShowsRevertOnlyForAnItemWithSavedVersions(scenario: Scenario) throws {
            let fixture = try RevertFixture()
            defer { fixture.cleanup() }
            let unchanged = try fixture.seed(scenario, name: "plain", changes: 0)
            let changed = try fixture.seed(scenario, name: "changed", changes: 1)
            let actionsMenu = ItemPreviewActionsMenu(
                makeItemMenu: { [builder = fixture.builder] in builder.makeMenu(for: $0) },
                dismissPreview: {}
            )

            #expect(Self.revertItem(in: actionsMenu.makeMenu(for: unchanged)) == nil)
            let revert = try #require(Self.revertItem(in: actionsMenu.makeMenu(for: changed)))
            let titles = (revert.submenu?.items ?? []).map(\.title)
            #expect(titles.contains(L10n.string("Revert Last Change")))
            #expect(titles.contains(L10n.string("Clear Change History")))
        }

        @Test
        @MainActor
        func theMoreActionsMenuOfALinkLeavesOutOpenInBrowser() throws {
            let fixture = try RevertFixture()
            defer { fixture.cleanup() }
            let link = try fixture.seed(.link, name: "browse", changes: 0)
            let fullMenu = fixture.builder.makeMenu(for: link)
            let openInBrowser = try #require(
                fullMenu.items.first { $0.action == #selector(HistoryContentViewController.openInBrowserMenuItem(_:)) }
            )

            let actionsMenu = ItemPreviewActionsMenu(
                makeItemMenu: { [builder = fixture.builder] in builder.makeMenu(for: $0) },
                dismissPreview: {}
            )
            let titles = Self.allItems(in: actionsMenu.makeMenu(for: link)).map(\.title)
            #expect(!titles.contains(openInBrowser.title))
        }

        @Test
        @MainActor
        func revertingFromTheMoreActionsMenuUpdatesAnOpenPreviewInPlace() throws {
            let fixture = try RevertFixture()
            defer { fixture.cleanup() }
            let harness = fixture.harness
            let rtf = Data("{\\rtf1\\ansi Formatted body}".utf8)
            let html = "<p>Formatted <b>body</b></p>"
            let item = ClipboardItem.fixture(kind: .richText, text: "Formatted body", rtfData: rtf, html: html)
            try harness.seedHistory([item])
            harness.coordinator.editContent(try #require(harness.currentItem(item.id)), text: "https://example.com")
            let edited = try #require(harness.currentItem(item.id))
            try #require(edited.kind == .link)

            let dialogController = ItemPreviewDialogController(
                item: edited,
                maximumContentSize: NSSize(width: 800, height: 600),
                detectsSensitiveContent: true,
                revealsSensitiveContent: false,
                loadContent: { [store = harness.historyStore] item, scope in
                    try store.loadingContent(of: item, scope: scope)
                }
            )
            defer { TestSupport.drainDelayedPerforms([dialogController]) }
            var dismissCount = 0
            let actionsMenu = ItemPreviewActionsMenu(
                makeItemMenu: { [builder = fixture.builder] in builder.makeMenu(for: $0) },
                dismissPreview: { dismissCount += 1 }
            )
            let menu = actionsMenu.makeMenu(for: edited)
            let revertLast = try #require(
                Self.allItems(in: menu).first { $0.title == L10n.string("Revert Last Change") }
            )
            NSApp.sendAction(try #require(revertLast.action), to: revertLast.target, from: revertLast)
            dialogController.update(item: try #require(harness.currentItem(item.id)), revealsSensitiveContent: false)

            #expect(dismissCount == 0)
            #expect(dialogController.item.kind == .richText)
            #expect(dialogController.item.hasFormatting)
            #expect(try harness.historyStore.loadingContent(of: dialogController.item).html != nil)
        }

        // MARK: Preview Sheet undo and redo

        @Test
        @MainActor
        func commandZInAnOpenPreviewSheetUndoesAndRedoesOnlyWhileNotEditing() async throws {
            TestSupport.ensureAppKitInitialized()
            let harness = try TestSupport.makeTestCoordinator()
            defer { harness.cleanup() }
            harness.model.preferences.hideOnFocusLoss = false
            let item = ClipboardItem.fixture(kind: .text, text: "Undo me")
            try harness.seedHistory([item])
            harness.coordinator.rename(try #require(harness.currentItem(item.id)), title: "Renamed")
            try #require(harness.currentItem(item.id)?.title == "Renamed")

            let historyWindow = HistoryWindow(model: harness.model, coordinator: harness.coordinator)
            historyWindow.window.alphaValue = 0
            historyWindow.show()
            defer { TestSupport.tearDownHistoryWindow(historyWindow) }

            historyWindow.window.sendEvent(try TestSupport.keyDownEvent(keyCode: 49))
            let sheet = try #require(historyWindow.window.attachedSheet)
            let controller = try #require(sheet.contentViewController as? ItemPreviewDialogController)
            defer {
                TestSupport.drainDelayedPerforms([sheet, controller])
                if historyWindow.window.attachedSheet === sheet {
                    historyWindow.window.endSheet(sheet)
                }
                TestSupport.drainDelayedPerforms([sheet, controller])
            }
            try #require(!controller.isEditing)

            let undo = try TestSupport.keyDownEvent(keyCode: 6, modifiers: [.command], windowNumber: sheet.windowNumber)
            let redo = try TestSupport.keyDownEvent(keyCode: 6, modifiers: [.command, .shift], windowNumber: sheet.windowNumber)

            sheet.sendEvent(undo)
            #expect(harness.currentItem(item.id)?.title == nil)
            sheet.sendEvent(redo)
            #expect(harness.currentItem(item.id)?.title == "Renamed")

            controller.beginEditing()
            try #require(controller.isEditing)
            sheet.sendEvent(undo)
            #expect(harness.currentItem(item.id)?.title == "Renamed")

            harness.coordinator.undoHistoryChange()
            try #require(harness.currentItem(item.id)?.title == nil)
            sheet.sendEvent(redo)
            #expect(harness.currentItem(item.id)?.title == nil)
        }
    }
}

@MainActor
private final class ToolbarDelegateSpy: HistoryToolbarDelegate {
    var selectedTags: [(ClipBook.Tag.ID, Bool)] = []

    func historyToolbar(_ toolbar: HistoryToolbar, didChangeSearchQuery query: String) {}
    func historyToolbar(_ toolbar: HistoryToolbar, didRequestMoveSelection direction: HistorySelectionDirection) {}
    func historyToolbar(_ toolbar: HistoryToolbar, didSelectSortOption sortOption: HistorySortOption) {}
    func historyToolbar(_ toolbar: HistoryToolbar, didSetFilterContentType contentType: HistoryFilterContentType, isSelected: Bool) {}

    func historyToolbar(_ toolbar: HistoryToolbar, didSetFilterTagID tagID: ClipBook.Tag.ID, isSelected: Bool) {
        selectedTags.append((tagID, isSelected))
    }

    func historyToolbar(
        _ toolbar: HistoryToolbar,
        didSetFilterSourceApplicationID sourceApplicationID: HistorySourceApplication.ID,
        isSelected: Bool
    ) {}

    func historyToolbar(_ toolbar: HistoryToolbar, didRequestClearFilterGroup group: SearchTokenGroup) {}
    func historyToolbarDidRequestClearFilters(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestToggleSortOrder(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestPaste(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestCopy(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestCopyTextFromImage(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestCopyTextFromQRCode(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestOpenInBrowser(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestMergeSelection(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestTogglePin(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestToggleCopySequenceMode(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestTogglePreviewPane(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestToggleDetails(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestToggleImageTiles(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestToggleCompactHistory(_ toolbar: HistoryToolbar) {}
    func historyToolbarDidRequestCommandDialog(_ toolbar: HistoryToolbar) {}
}

extension HistoryItemRowView {
    /// Configures the row with no quick paste shortcut when `quickPasteIndex` is nil.
    @MainActor
    fileprivate func configureForTest(item: ClipboardItem, quickPasteIndex: Int?, itemTags: [ClipBook.Tag] = []) {
        configure(
            item: item,
            quickPasteIndex: quickPasteIndex,
            tableWidth: 480,
            itemTags: itemTags,
            detectsSensitiveContent: true,
            revealsSensitiveContent: false
        )
    }
}

@MainActor
func allViewDescendants(in root: NSView, includeGlassContentView: Bool = true) -> [NSView] {
    var visited = Set<ObjectIdentifier>()
    var ordered: [NSView] = []
    func walk(_ view: NSView) {
        guard visited.insert(ObjectIdentifier(view)).inserted else { return }
        ordered.append(view)
        if includeGlassContentView,
           #available(macOS 26.0, *),
           let glassView = view as? NSGlassEffectView,
           let contentView = glassView.contentView {
            walk(contentView)
        }
        for subview in view.subviews {
            walk(subview)
        }
    }
    walk(root)
    return ordered
}

@MainActor
private func findEditableTextView(in root: NSView) -> NSTextView? {
    if let textView = root as? NSTextView, textView.isEditable {
        return textView
    }
    for subview in root.subviews {
        if let found = findEditableTextView(in: subview) {
            return found
        }
    }
    return nil
}

@MainActor
private func findEditableTextField(in root: NSView) -> NSTextField? {
    if let field = root as? NSTextField, field.isEditable {
        return field
    }
    for subview in root.subviews {
        if let found = findEditableTextField(in: subview) {
            return found
        }
    }
    return nil
}

@MainActor
private final class StubWebNavigationAction: WKNavigationAction {
    private let stubbedRequest: URLRequest

    init(request: URLRequest) {
        self.stubbedRequest = request
        super.init()
    }

    override var request: URLRequest {
        stubbedRequest
    }
}

private nonisolated final class BoundedLinkPreviewTestURLProtocol: URLProtocol {
    nonisolated static let host = "linkpreview-bounds-test.clipbook.invalid"

    nonisolated enum Route: Sendable {
        case complete(statusCode: Int, headers: [String: String], body: Data)
        case chunkedStream(
            statusCode: Int,
            headers: [String: String],
            initialChunk: Data,
            repeatingChunk: Data,
            maxAdditionalChunks: Int,
            interChunkDelay: TimeInterval
        )
    }

    nonisolated struct RouteMetrics: Sendable {
        var emittedBytes = 0
        var didStopLoading = false
    }

    private nonisolated struct RegistryState: Sendable {
        var routes: [String: Route] = [:]
        var metricsByPath: [String: RouteMetrics] = [:]
    }

    private nonisolated static let registry = OSAllocatedUnfairLock(initialState: RegistryState())
    private nonisolated static let streamQueue = DispatchQueue(
        label: "com.ikryanov.clipbook.tests.bounded-link-preview-stream",
        attributes: .concurrent
    )

    private nonisolated let instanceLock = NSLock()
    private nonisolated var isStopped = false

    nonisolated static func reset() {
        registry.withLock { state in
            state.routes.removeAll()
            state.metricsByPath.removeAll()
        }
    }

    nonisolated static func setRoute(path: String, route: Route) {
        registry.withLock { state in
            state.routes[path] = route
            state.metricsByPath[path] = RouteMetrics()
        }
    }

    nonisolated static func metrics(forPath path: String) -> RouteMetrics {
        registry.withLock { state in
            state.metricsByPath[path] ?? RouteMetrics()
        }
    }

    override nonisolated class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == host
    }

    override nonisolated class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override nonisolated func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let path = url.path.isEmpty ? "/" : url.path
        let route = Self.registry.withLock { $0.routes[path] }

        guard let route else {
            if let notFound = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil) {
                client?.urlProtocol(self, didReceive: notFound, cacheStoragePolicy: .notAllowed)
            }
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        switch route {
        case let .complete(statusCode, headers, body):
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !body.isEmpty {
                Self.registry.withLock { $0.metricsByPath[path, default: RouteMetrics()].emittedBytes += body.count }
                client?.urlProtocol(self, didLoad: body)
            }
            client?.urlProtocolDidFinishLoading(self)

        case let .chunkedStream(statusCode, headers, initialChunk, repeatingChunk, maxAdditionalChunks, interChunkDelay):
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !initialChunk.isEmpty {
                let delivered = deliverIfActive(initialChunk, forPath: path)
                if !delivered {
                    return
                }
            }
            emitRemainingChunks(
                index: 0,
                maxCount: maxAdditionalChunks,
                chunk: repeatingChunk,
                delay: interChunkDelay,
                path: path
            )
        }
    }

    private nonisolated func emitRemainingChunks(
        index: Int,
        maxCount: Int,
        chunk: Data,
        delay: TimeInterval,
        path: String
    ) {
        instanceLock.lock()
        let alreadyStopped = isStopped
        instanceLock.unlock()
        if alreadyStopped {
            return
        }
        guard index < maxCount else {
            instanceLock.lock()
            let canFinish = !isStopped
            if canFinish {
                client?.urlProtocolDidFinishLoading(self)
            }
            instanceLock.unlock()
            return
        }

        nonisolated(unsafe) weak let weakSelf = self
        let work: @Sendable () -> Void = {
            guard let strongSelf = weakSelf else { return }
            guard strongSelf.deliverIfActive(chunk, forPath: path) else { return }
            strongSelf.emitRemainingChunks(
                index: index + 1,
                maxCount: maxCount,
                chunk: chunk,
                delay: delay,
                path: path
            )
        }

        if delay > 0 {
            Self.streamQueue.asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            Self.streamQueue.async(execute: work)
        }
    }

    private nonisolated func deliverIfActive(_ chunk: Data, forPath path: String) -> Bool {
        instanceLock.lock()
        let canSend = !isStopped
        if canSend {
            client?.urlProtocol(self, didLoad: chunk)
        }
        instanceLock.unlock()
        if canSend {
            Self.registry.withLock {
                $0.metricsByPath[path, default: RouteMetrics()].emittedBytes += chunk.count
            }
        }
        return canSend
    }

    override nonisolated func stopLoading() {
        let path = request.url.map { $0.path.isEmpty ? "/" : $0.path } ?? "/"
        instanceLock.lock()
        isStopped = true
        instanceLock.unlock()
        Self.registry.withLock {
            $0.metricsByPath[path, default: RouteMetrics()].didStopLoading = true
        }
    }
}
