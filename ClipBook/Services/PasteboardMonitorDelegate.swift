import Foundation
import AppKit
import UniformTypeIdentifiers

protocol PasteboardMonitorDelegate: AnyObject {
    @MainActor func pasteboardMonitor(
        _ monitor: PasteboardMonitor,
        didCapture item: ClipboardItem,
        updatedItems: [ClipboardItem]
    )

    /// An item taken into the history, with what the store did to an existing
    /// item when the copy was merged into it. The outcome is nil for a copy
    /// that is not a merge.
    @MainActor func pasteboardMonitor(
        _ monitor: PasteboardMonitor,
        didCapture item: ClipboardItem,
        updatedItems: [ClipboardItem],
        mutationOutcome: ClipMutationOutcome?
    )

    /// The text and QR codes read from the image of a captured item, which
    /// arrive after the item is in the history.
    @MainActor func pasteboardMonitor(
        _ monitor: PasteboardMonitor,
        didRecognize content: RecognizedImageContent,
        inItemWithID itemID: ClipboardItem.ID
    )
}

extension PasteboardMonitorDelegate {
    @MainActor func pasteboardMonitor(
        _ monitor: PasteboardMonitor,
        didCapture item: ClipboardItem,
        updatedItems: [ClipboardItem],
        mutationOutcome: ClipMutationOutcome?
    ) {
        pasteboardMonitor(monitor, didCapture: item, updatedItems: updatedItems)
    }
}
