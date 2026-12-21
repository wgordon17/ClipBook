import Foundation

/// What one undo or redo step of an item's change holds for the session: the
/// item before and after the change, and every revision body the step could
/// bring back. All bodies are held compressed, so no text, HTML or RTF of an
/// item sits in memory in the clear. A step belongs to one item, and the
/// coordinator drops it when the item or the revisions it relies on go away.
struct SessionRevisionUndoEntry {
    let itemID: UUID
    var previousItem: ClipboardItem
    var postItem: ClipboardItem

    /// The sequence the store gave the revision it recorded for the change,
    /// or nil when it recorded none, as with the history turned off.
    var recordedSequence: Int?

    /// The state before a change, with the action and transform that had
    /// produced it, so undoing the change gives them back.
    var previousAction: ClipboardModificationAction?
    var previousTransformRawValue: String?
    var previousSnapshot: EncodedRevisionSnapshot?
    /// The state after a change.
    var postPayload: EncodedRevisionPayload?
    var postConfidentialContentKey: Data?
    /// Revisions the change pushed out of the history's limit.
    var evictedRevisions: [EncodedRevisionSnapshot] = []

    /// What a revert holds: the state the item had before it, the state it
    /// went back to, and the revisions it removed.
    var preRevertSnapshot: EncodedRevisionSnapshot?
    var targetPayload: EncodedRevisionPayload?
    var targetConfidentialContentKey: Data?
    var poppedRevisions: [EncodedRevisionSnapshot] = []

    /// The revisions deleted when the item's change history was cleared.
    var clearedRevisions: [EncodedRevisionSnapshot] = []
    /// Whether undoing or redoing the step puts the item's body and
    /// formatting back. Clearing the change history leaves the body as it is.
    var restoresBodyAndFormatting = true

    init(
        itemID: UUID,
        previousItem: ClipboardItem,
        postItem: ClipboardItem,
        recordedSequence: Int? = nil
    ) {
        self.itemID = itemID
        self.previousItem = previousItem
        self.postItem = postItem
        self.recordedSequence = recordedSequence
    }

    var prePayload: EncodedRevisionPayload? {
        previousSnapshot?.payload
    }

    var preConfidentialContentKey: Data? {
        previousSnapshot?.summary.confidentialContentKey
    }

    private var heldSnapshots: [EncodedRevisionSnapshot] {
        (previousSnapshot.map { [$0] } ?? [])
            + evictedRevisions
            + (preRevertSnapshot.map { [$0] } ?? [])
            + poppedRevisions
            + clearedRevisions
    }

    /// The earliest moment the step has to go, because the item or one of the
    /// revisions it holds expires then.
    var earliestExpiresAt: Date? {
        let dates = [previousItem.expiresAt, postItem.expiresAt]
            + heldSnapshots.map(\.summary.expiresAt)
        return dates.compactMap { $0 }.min()
    }

    /// Whether the step holds content that is sensitive or looks like a secret.
    var holdsSensitiveState: Bool {
        SensitiveContent.shouldEncryptAtRest(previousItem)
            || SensitiveContent.shouldEncryptAtRest(postItem)
            || heldSnapshots.contains { $0.summary.isSensitive || $0.summary.sensitivity == .sensitive }
    }

    /// Whether the step holds more revisions than `limit` keeps. A history
    /// that is off keeps none, but a change made while it was off records no
    /// revision, so such a step stays.
    func exceedsUndoLimit(_ limit: RevisionHistoryLimit) -> Bool {
        switch limit {
        case .unlimited:
            return false
        case .off:
            return recordedSequence != nil
                || !poppedRevisions.isEmpty
                || !clearedRevisions.isEmpty
                || !evictedRevisions.isEmpty
        case .originalOnly:
            return holdsRevision(above: 0)
        case .revisions(let count):
            return holdsRevision(above: count)
        }
    }

    private func holdsRevision(above sequence: Int) -> Bool {
        if let recordedSequence, recordedSequence > sequence {
            return true
        }
        return heldSnapshots.contains { $0.summary.sequence > sequence }
    }

    /// Makes the step keep until it is dropped, as it does for an item the
    /// user starred or tagged.
    mutating func clearExpiry() {
        previousItem.expiresAt = nil
        postItem.expiresAt = nil
        modifySnapshots { $0.summary.expiresAt = nil }
    }

    /// Forgets the link preview, once its files are gone.
    mutating func clearLinkPreviewDetails() {
        if previousItem.linkPreviewDetails != nil {
            previousItem.linkPreviewDetails = nil
        }
        if postItem.linkPreviewDetails != nil {
            postItem.linkPreviewDetails = nil
        }
    }

    /// Marks everything the step holds as sensitive, so bringing it back
    /// stores it encrypted.
    mutating func markSensitive() {
        previousItem.sensitivity = .sensitive
        postItem.sensitivity = .sensitive
        modifySnapshots {
            $0.summary.isSensitive = true
            $0.summary.sensitivity = .sensitive
        }
    }

    private mutating func modifySnapshots(_ body: (inout EncodedRevisionSnapshot) -> Void) {
        if var snapshot = previousSnapshot {
            body(&snapshot)
            previousSnapshot = snapshot
        }
        if var snapshot = preRevertSnapshot {
            body(&snapshot)
            preRevertSnapshot = snapshot
        }
        for index in evictedRevisions.indices {
            body(&evictedRevisions[index])
        }
        for index in poppedRevisions.indices {
            body(&poppedRevisions[index])
        }
        for index in clearedRevisions.indices {
            body(&clearedRevisions[index])
        }
    }
}
