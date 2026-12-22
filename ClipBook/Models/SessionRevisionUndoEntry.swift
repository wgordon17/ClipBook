import Foundation

/// What one undo or redo step of an item's change holds for the session: the
/// item before and after the change, and every revision body the step could
/// bring back. Bodies are held compressed, which keeps them small and does not
/// protect them: a body that is short or does not compress is held as it is,
/// and the titles and previews of the revisions are held as text. Nothing is
/// encrypted in memory. A step that holds sensitive content has the buffers of
/// its bodies overwritten when it is dropped. A step belongs to one item, and
/// the coordinator drops it when the item or the revisions it relies on go away.
struct SessionRevisionUndoEntry {
    enum Direction {
        case undo
        case redo

        var opposite: Direction {
            self == .undo ? .redo : .undo
        }
    }

    enum Operation {
        /// An edit, a transform, a rename or a merge.
        case change
        /// Going back to an earlier revision.
        case revert
        /// Deleting the item's saved revisions.
        case clear
    }

    let itemID: UUID
    let operation: Operation
    var previousItem: ClipboardItem
    var postItem: ClipboardItem

    /// The sequence the store gave the revision it recorded for a change, or
    /// nil when it recorded none, as with the history turned off.
    var recordedSequence: Int?

    /// The action and transform that made the item what it is after a change.
    var action: ClipboardModificationAction?
    var transformRawValue: String?

    /// The state before a change, with the action and transform that had
    /// produced it, so undoing the change gives them back.
    var previousAction: ClipboardModificationAction?
    var previousTransformRawValue: String?
    var previousSnapshot: EncodedRevisionSnapshot?
    /// The state after a change. It is nil when that state is too large to
    /// hold, and then the change can be undone but not redone.
    var postPayload: EncodedRevisionPayload?
    var postConfidentialContentKey: Data?
    /// Revisions the change pushed out of the history's limit.
    var evictedRevisions: [EncodedRevisionSnapshot] = []

    /// What a revert holds: the state the item had before it, and the revisions
    /// it removed, the first of which is the state it went back to.
    var preRevertSnapshot: EncodedRevisionSnapshot?
    var poppedRevisions: [EncodedRevisionSnapshot] = []

    /// The revisions deleted when the item's change history was cleared.
    var clearedRevisions: [EncodedRevisionSnapshot] = []

    init(
        itemID: UUID,
        operation: Operation = .change,
        previousItem: ClipboardItem,
        postItem: ClipboardItem,
        recordedSequence: Int? = nil
    ) {
        self.itemID = itemID
        self.operation = operation
        self.previousItem = previousItem
        self.postItem = postItem
        self.recordedSequence = recordedSequence
    }

    // MARK: - Making entries

    static func change(
        action: ClipboardModificationAction,
        transformRawValue: String?,
        previousItem: ClipboardItem,
        item: ClipboardItem,
        previousAction: ClipboardModificationAction?,
        previousTransformRawValue: String?,
        previousSnapshot: EncodedRevisionSnapshot,
        postPayload: EncodedRevisionPayload?,
        postConfidentialContentKey: Data?,
        recordedSequence: Int?,
        evictedRevisions: [EncodedRevisionSnapshot]
    ) -> SessionRevisionUndoEntry {
        var entry = SessionRevisionUndoEntry(
            itemID: item.id,
            operation: .change,
            previousItem: previousItem,
            postItem: item
        )
        entry.recordedSequence = recordedSequence
        entry.action = action
        entry.transformRawValue = transformRawValue
        entry.previousAction = previousAction
        entry.previousTransformRawValue = previousTransformRawValue
        entry.previousSnapshot = previousSnapshot
        entry.postPayload = postPayload
        entry.postConfidentialContentKey = postConfidentialContentKey
        entry.evictedRevisions = evictedRevisions
        return entry
    }

    static func revert(
        previousItem: ClipboardItem,
        item: ClipboardItem,
        preRevertSnapshot: EncodedRevisionSnapshot,
        poppedRevisions: [EncodedRevisionSnapshot]
    ) -> SessionRevisionUndoEntry {
        var entry = SessionRevisionUndoEntry(
            itemID: item.id,
            operation: .revert,
            previousItem: previousItem,
            postItem: item
        )
        entry.preRevertSnapshot = preRevertSnapshot
        entry.poppedRevisions = poppedRevisions
        return entry
    }

    static func clear(
        previousItem: ClipboardItem,
        item: ClipboardItem,
        previousAction: ClipboardModificationAction?,
        previousTransformRawValue: String?,
        clearedRevisions: [EncodedRevisionSnapshot]
    ) -> SessionRevisionUndoEntry {
        var entry = SessionRevisionUndoEntry(
            itemID: item.id,
            operation: .clear,
            previousItem: previousItem,
            postItem: item
        )
        entry.previousAction = previousAction
        entry.previousTransformRawValue = previousTransformRawValue
        entry.clearedRevisions = clearedRevisions
        return entry
    }

    /// Whether the step can be done again after it is undone.
    var isRedoable: Bool {
        operation != .change || postPayload != nil
    }

    // MARK: - Held states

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

    /// Whether the step has to go because the history is off. A change made
    /// while it was off records no revision, so such a step stays. For a limit
    /// that keeps some revisions, whether a step fits depends on the revisions
    /// the store holds, so `AppCoordinator.itemIDsExceedingUndoLimit` decides
    /// it from `intermediateRevisionDelta(_:)`.
    func exceedsUndoLimit(_ limit: RevisionHistoryLimit) -> Bool {
        guard limit == .off else {
            return false
        }
        return recordedSequence != nil
            || !poppedRevisions.isEmpty
            || !clearedRevisions.isEmpty
            || !evictedRevisions.isEmpty
    }

    /// How many more revisions after the original the store holds once the
    /// step is undone or redone. Revisions are counted, not compared by
    /// sequence number, which only grows and leaves gaps as the oldest
    /// revisions are deleted.
    func intermediateRevisionDelta(_ direction: Direction) -> Int {
        let request = restoreRequest(direction)
        let inserted = request.insertingRevisions.filter { $0.summary.sequence > 0 }.count
        let deleted = request.deletingSequences.filter { $0 > 0 }.count
        return inserted - deleted
    }

    /// Overwrites the bodies the step holds, for when the step is dropped. Each
    /// payload is overwritten through the step's own copy of it, so storage
    /// that a copy held outside the step still refers to is not cleared.
    mutating func zeroPayloads() {
        previousSnapshot?.payload.zeroBytes()
        postPayload?.zeroBytes()
        preRevertSnapshot?.payload.zeroBytes()
        for index in evictedRevisions.indices {
            evictedRevisions[index].payload.zeroBytes()
        }
        for index in poppedRevisions.indices {
            poppedRevisions[index].payload.zeroBytes()
        }
        for index in clearedRevisions.indices {
            clearedRevisions[index].payload.zeroBytes()
        }
    }

    // MARK: - Restoring

    /// What the store needs to put the item in the state this step leads to
    /// when it is undone or redone. The item has to be in the state the step
    /// leaves it in the other way: the one after the change to undo it, the
    /// one before the change to redo it.
    func restoreRequest(_ direction: Direction) -> ClipboardRevisionRestoreRequest {
        let expectedState = ClipboardRevisionExpectedState(of: direction == .undo ? postItem : previousItem)
        switch (operation, direction) {
        case (.change, .undo):
            return ClipboardRevisionRestoreRequest(
                clipID: itemID,
                expectedState: expectedState,
                restoresBodyAndFormatting: true,
                target: previousSnapshot,
                linkPreviewDetails: previousItem.linkPreviewDetails,
                targetCopyMetadata: action == .copyAndMerge ? copyMetadata(of: previousItem) : nil,
                modifiedAt: previousItem.modifiedAt,
                lastAction: previousAction,
                lastTransformRawValue: previousTransformRawValue,
                insertingRevisions: evictedRevisions,
                deletingSequences: recordedSequence.map { [$0] } ?? []
            )
        case (.change, .redo):
            return ClipboardRevisionRestoreRequest(
                clipID: itemID,
                expectedState: expectedState,
                restoresBodyAndFormatting: true,
                target: postSnapshot,
                linkPreviewDetails: postItem.linkPreviewDetails,
                targetCopyMetadata: action == .copyAndMerge ? copyMetadata(of: postItem) : nil,
                modifiedAt: postItem.modifiedAt,
                lastAction: action,
                lastTransformRawValue: transformRawValue,
                insertingRevisions: recordedSequence == nil ? [] : (previousSnapshot.map { [$0] } ?? []),
                deletingSequences: evictedRevisions.map(\.summary.sequence)
            )
        case (.revert, .undo):
            let keepsModification = previousItem.modifiedAt != nil
            return ClipboardRevisionRestoreRequest(
                clipID: itemID,
                expectedState: expectedState,
                restoresBodyAndFormatting: true,
                target: preRevertSnapshot,
                linkPreviewDetails: previousItem.linkPreviewDetails,
                targetCopyMetadata: nil,
                modifiedAt: previousItem.modifiedAt,
                lastAction: keepsModification ? preRevertSnapshot?.summary.action : nil,
                lastTransformRawValue: keepsModification ? preRevertSnapshot?.summary.transformRawValue : nil,
                insertingRevisions: poppedRevisions,
                deletingSequences: []
            )
        case (.revert, .redo):
            let target = poppedRevisions.first
            let keepsModification = postItem.modifiedAt != nil
            return ClipboardRevisionRestoreRequest(
                clipID: itemID,
                expectedState: expectedState,
                restoresBodyAndFormatting: true,
                target: target,
                linkPreviewDetails: postItem.linkPreviewDetails,
                targetCopyMetadata: nil,
                modifiedAt: postItem.modifiedAt,
                lastAction: keepsModification ? target?.summary.action : nil,
                lastTransformRawValue: keepsModification ? target?.summary.transformRawValue : nil,
                insertingRevisions: [],
                deletingSequences: poppedRevisions.map(\.summary.sequence)
            )
        case (.clear, .undo):
            return ClipboardRevisionRestoreRequest(
                clipID: itemID,
                expectedState: expectedState,
                restoresBodyAndFormatting: false,
                target: nil,
                linkPreviewDetails: nil,
                targetCopyMetadata: nil,
                modifiedAt: previousItem.modifiedAt,
                lastAction: previousAction,
                lastTransformRawValue: previousTransformRawValue,
                insertingRevisions: clearedRevisions,
                deletingSequences: []
            )
        case (.clear, .redo):
            return ClipboardRevisionRestoreRequest(
                clipID: itemID,
                expectedState: expectedState,
                restoresBodyAndFormatting: false,
                target: nil,
                linkPreviewDetails: nil,
                targetCopyMetadata: nil,
                modifiedAt: nil,
                lastAction: nil,
                lastTransformRawValue: nil,
                insertingRevisions: [],
                deletingSequences: clearedRevisions.map(\.summary.sequence)
            )
        }
    }

    private func copyMetadata(of item: ClipboardItem) -> ClipboardRevisionCopyMetadata {
        ClipboardRevisionCopyMetadata(copiedAt: item.copiedAt, copyCount: item.copyCount)
    }

    /// The item after a change, as a state the store can restore it to.
    private var postSnapshot: EncodedRevisionSnapshot? {
        guard let postPayload else {
            return nil
        }
        let summary = ClipboardRevisionSummary(
            sequence: (recordedSequence ?? 0) + 1,
            action: action,
            transformRawValue: transformRawValue,
            createdAt: postItem.modifiedAt ?? postItem.copiedAt,
            kind: postItem.kind,
            title: postItem.title,
            byteSize: postItem.byteSize,
            preview: nil,
            isSensitive: postItem.sensitivity == .sensitive,
            sensitivity: postItem.sensitivity,
            expiresAt: postItem.expiresAt,
            confidentialContentKey: postConfidentialContentKey
        )
        return EncodedRevisionSnapshot(summary: summary, payload: postPayload)
    }

    // MARK: - Editing held states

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
