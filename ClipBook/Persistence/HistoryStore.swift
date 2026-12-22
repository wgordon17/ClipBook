import Foundation

nonisolated enum StoreLockState: Equatable, Sendable {
    case unlocked
    case locked(KeyUnavailableReason)
    case keyMismatch
}

nonisolated struct HistoryStoreCacheHooks: Sendable {
    var registerSVGTextLoader: @Sendable (
        _ loader: @escaping @Sendable (UUID) -> String?,
        _ ownsClip: @escaping @Sendable (UUID) -> Bool,
        _ ownerID: UUID
    ) -> Void
    var unregisterSVGTextLoader: @Sendable (_ ownerID: UUID) -> Void
    var removeSVGRendering: @Sendable (_ clipID: UUID) -> Void
    var removeOwnerSVGRenderings: @Sendable (_ ownerID: UUID) -> Void
    var removeThumbnailsForPath: @Sendable (_ path: String) -> Void
    var removeThumbnailsInDirectory: @Sendable (_ directory: URL) -> Void
    var removeDragCopiesInDirectory: @Sendable (_ directory: URL) -> Void
    var removeAllSensitiveContentCaches: @Sendable () -> Void
}

nonisolated protocol HistoryStore: Sendable {
    var lockState: StoreLockState { get }
    var isOpen: Bool { get }
    func retryUnlock() throws
    func flushPendingFreePageRelease()
    func close()

    func computeImageDigest(forPNGData pngData: Data) -> String
    func writeManagedAsset(
        pngData: Data,
        role: AssetRole,
        clipID: UUID,
        encrypted: Bool,
        preferredPlainExtension: String?,
        sync: Bool
    ) throws -> URL
    func finalizeRecognizedImage(
        id: UUID,
        content: RecognizedImageContent,
        sensitiveContentLifetime: Int
    ) throws -> (updated: ClipboardItem?, previous: ClipboardItem?, isTrashed: Bool, purged: Bool)

    /// The items in the history. Items in the Trash are left out of this and
    /// of every other fetch unless it says otherwise.
    func fetchAll() throws -> [ClipboardItem]
    /// The items in the Trash, the most recently deleted first.
    func fetchTrashedItems() throws -> [ClipboardItem]
    /// The items that were moved to the Trash before `date`.
    func fetchItems(trashedBefore date: Date) throws -> [ClipboardItem]
    /// Marks the items as deleted at `date`. They stay in the store, with
    /// their files, until they are deleted for good.
    func moveToTrash(ids: [UUID], at date: Date) throws
    /// Brings items in the Trash back to the history.
    func restoreFromTrash(ids: [UUID]) throws
    func fetchTags() throws -> [Tag]
    /// Saves a captured item, or updates the item that already holds its
    /// content. An item in the Trash that holds it comes back to the history.
    func capture(_ item: ClipboardItem, updatesCopySequence: Bool) throws -> ClipboardItem
    /// Saves the item. An existing item stays in or out of the Trash.
    func upsert(_ item: ClipboardItem) throws
    @discardableResult
    func saveAndReconcileItem(_ item: ClipboardItem, convertingExternalAssets: Bool) throws -> ClipboardItem
    func setSensitivity(_ sensitivity: ItemSensitivity?, for id: UUID) throws -> ClipboardItem?
    /// Reads the item's stored body and/or formatting for the requested scope.
    func loadingContent(of item: ClipboardItem, scope: ClipboardContentScope) throws -> ClipboardItem
    func createTag(name: String, color: String) throws -> Tag
    func updateTag(id: Tag.ID, name: String, color: String) throws -> Tag
    func deleteTag(id: Tag.ID) throws
    /// Deletes items for good, whether they are in the history or the Trash.
    func delete(_ id: UUID) throws
    func delete(ids: [UUID]) throws
    /// Deletes everything, the Trash included.
    func clear() throws
    /// Deletes the history and the whole Trash, sparing the favorites and
    /// tagged items in the history when asked to.
    func clear(keepingFavoritesAndTaggedItems: Bool) throws
    func recordAction(_ id: UUID, copiedAt: Date?, incrementsCopyCount: Bool) throws -> ClipboardItem?
    func fetchItems(expiredBy policy: HistoryRetentionPolicy) throws -> [ClipboardItem]
    /// The items whose own expiry date is at or before `date`, the items in
    /// the Trash included.
    func fetchItems(expiringBy date: Date) throws -> [ClipboardItem]
    /// The earliest expiry date of an item in the store, if any item has one.
    func nextExpiryDate() throws -> Date?
    /// The latest item of the kind with the content key, the one a capture of
    /// that content updates. It may be in the Trash, which a capture brings
    /// it back from, but an item in the history comes first.
    func fetchItem(kind: ClipboardKind, contentKey: String, htmlDigest: String?) throws -> ClipboardItem?
    /// The files every item in the store refers to, its image and its link
    /// preview pictures, the items in the Trash included.
    func fetchStoredFilePaths() throws -> Set<String>
    /// The asset paths referenced by items currently in the Trash.
    func fetchTrashedAssetPaths() throws -> Set<String>
    func fetchSearchTexts(
        for ids: [UUID],
        trashed: Bool,
        tagNamesByID: [Tag.ID: String],
        isCancelled: () -> Bool
    ) throws -> [String?]?
    func fetchItems(where isIncluded: (ClipboardItem) -> Bool) throws -> [ClipboardItem]
    /// The item copied last among those `isIncluded` accepts. Items are read
    /// from the latest one back and only until one is accepted, so asking
    /// about the top of the history does not read the rest of it.
    func fetchMostRecentItem(where isIncluded: (ClipboardItem) -> Bool) throws -> ClipboardItem?
    /// Runs `body` as a single transaction, so a loop of writes commits once.
    /// Rolls back and rethrows if `body` throws. Nested calls join the
    /// enclosing transaction.
    func performInTransaction(_ body: () throws -> Void) throws

    /// The revisions kept for the item, the latest first, read without opening
    /// any revision body. A sensitive revision comes back masked, with no title
    /// or preview.
    func fetchRevisions(for clipID: UUID) throws -> [ClipboardRevisionSummary]
    /// The header of the item as it is stored, or nil when it is not in the
    /// history, which includes the Trash.
    func fetchActiveItemHeader(id clipID: UUID) throws -> ClipboardItem?

    /// Changes the item with `mutate` and, under `limit`, records the state it
    /// had before as a revision, all in one transaction. `mutate` runs inside
    /// that transaction, so it must not touch anything outside the item.
    /// Returns nil when the item is not in the history, and `.unchanged` when
    /// `mutate` left the title, kind, text and formatting as they were.
    /// `marksConfidentialContent` makes the result count as new confidential
    /// content of a sensitive item, so its expiry is kept.
    func applyTrackedMutation(
        to clipID: UUID,
        action: ClipboardModificationAction,
        transformRawValue: String?,
        limit: RevisionHistoryLimit,
        modifiedAt: Date,
        convertingExternalAssets: Bool,
        marksConfidentialContent: Bool,
        mutating mutate: (inout ClipboardItem) throws -> Void
    ) throws -> ClipMutationOutcome?
    /// Puts the item back in the state of the revision at `targetSequence`, and
    /// removes that revision and every later one. Returns the state the item
    /// had and the revisions removed, so the revert can be undone, or nil when
    /// the item is not in the history or has no such revision. A later revision
    /// that cannot be read is removed too and is not among those returned. The
    /// state the item had is nil when its body is too large to keep, and then
    /// the revert cannot be undone.
    func revert(
        clipID: UUID,
        toSequence targetSequence: Int,
        convertingExternalAssets: Bool
    ) throws -> (
        previousItem: ClipboardItem,
        item: ClipboardItem,
        preRevertSnapshot: EncodedRevisionSnapshot?,
        poppedRevisions: [EncodedRevisionSnapshot]
    )?
    /// Puts an item back in the state a session's undo or redo holds. Returns
    /// nil when the item is not in the history.
    func restoreMutationState(
        _ request: ClipboardRevisionRestoreRequest,
        convertingExternalAssets: Bool
    ) throws -> ClipboardItem?
    /// The item, and its revisions when asked, as one consistent read, for
    /// exporting. Returns nil when the item is in the Trash or expires.
    func fetchExportableItemBundle(
        id clipID: UUID,
        includesRevisions: Bool
    ) throws -> (
        item: ClipboardItem,
        revisions: [ClipboardRevisionSnapshot],
        lastAction: ClipboardModificationAction?,
        lastTransformRawValue: String?
    )?

    /// Deletes the revisions of the item, and returns the state it had and the
    /// revisions deleted, so the clearing can be undone. With
    /// `hydratingSnapshots` the revisions are read first, which is refused with
    /// `HistoryStoreError.requiresSensitiveConfirmation`, deleting nothing,
    /// when any of them is sensitive. Without it nothing is read, so a
    /// sensitive revision is never opened, and no revision is returned.
    /// Returns nil when there is no such item.
    func clearRevisions(for clipID: UUID, hydratingSnapshots: Bool) throws -> (
        previousItem: ClipboardItem,
        item: ClipboardItem,
        previousAction: ClipboardModificationAction?,
        previousTransformRawValue: String?,
        clearedRevisions: [EncodedRevisionSnapshot]
    )?
    /// Makes the revisions of the items keep until they are deleted, and
    /// returns the headers of the items that had revisions that expired.
    func clearRevisionExpiries(for clipIDs: [UUID]) throws -> [ClipboardItem]
    /// Whether any item keeps a revision that holds sensitive content.
    func hasAnySensitiveRevisions() throws -> Bool
    /// The items among `clipIDs` that keep a revision holding sensitive content,
    /// read from the store rather than from an item's cached header.
    func clipIDsHoldingSensitiveRevisions(among clipIDs: Set<UUID>) throws -> Set<UUID>
    /// Whether any item keeps more revisions after its original than `limit` allows.
    func hasRevisionsExceeding(limit: RevisionHistoryLimit) throws -> Bool
    /// The most revisions after the original any item keeps.
    func maxStoredIntermediateRevisions() throws -> Int
    /// Deletes the revisions `limit` does not keep, from the items in the
    /// history and in the Trash alike, and returns the headers of the items
    /// that lost any. No limit but `.off` deletes an original.
    func pruneRevisions(to limit: RevisionHistoryLimit) throws -> [ClipboardItem]
    /// Deletes the sensitive revisions of the items, or of every item when
    /// `clipIDs` is nil, and returns the headers of the items that lost any.
    func purgeSensitiveRevisions(for clipIDs: Set<UUID>?) throws -> [ClipboardItem]
    /// Deletes the revisions that expired by `date`, never the item, and
    /// returns the headers of the items that lost any.
    func purgeExpiredRevisions(by date: Date) throws -> [ClipboardItem]
    /// Replaces all revisions of the item, in the history or in the Trash,
    /// with the given ones, the first of which becomes the original.
    func replaceRevisions(
        _ revisions: [ClipboardRevisionSnapshot],
        for clipID: UUID,
        modifiedAt: Date?,
        lastAction: ClipboardModificationAction?,
        lastTransformRawValue: String?
    ) throws -> ClipboardItem?
}

nonisolated extension HistoryStore {
    var isOpen: Bool {
        lockState == .unlocked
    }

    func writeManagedAsset(
        pngData: Data,
        role: AssetRole,
        clipID: UUID,
        encrypted: Bool,
        preferredPlainExtension: String? = nil
    ) throws -> URL {
        try writeManagedAsset(
            pngData: pngData,
            role: role,
            clipID: clipID,
            encrypted: encrypted,
            preferredPlainExtension: preferredPlainExtension,
            sync: true
        )
    }

    func fetchTrashedAssetPaths() throws -> Set<String> {
        Set(try fetchTrashedItems().compactMap(\.assetPath))
    }

    func fetchItem(kind: ClipboardKind, contentKey: String) throws -> ClipboardItem? {
        try fetchItem(kind: kind, contentKey: contentKey, htmlDigest: nil)
    }

    func loadingContent(of item: ClipboardItem) throws -> ClipboardItem {
        try loadingContent(of: item, scope: .full)
    }

    @discardableResult
    func saveAndReconcileItem(_ item: ClipboardItem) throws -> ClipboardItem {
        try saveAndReconcileItem(item, convertingExternalAssets: true)
    }

    func applyTrackedMutation(
        to clipID: UUID,
        action: ClipboardModificationAction,
        transformRawValue: String?,
        limit: RevisionHistoryLimit,
        modifiedAt: Date,
        marksConfidentialContent: Bool = false,
        mutating mutate: (inout ClipboardItem) throws -> Void
    ) throws -> ClipMutationOutcome? {
        try applyTrackedMutation(
            to: clipID,
            action: action,
            transformRawValue: transformRawValue,
            limit: limit,
            modifiedAt: modifiedAt,
            convertingExternalAssets: true,
            marksConfidentialContent: marksConfidentialContent,
            mutating: mutate
        )
    }

    func applyTrackedMutation(
        to clipID: UUID,
        action: ClipboardModificationAction,
        transformRawValue: String?,
        limit: RevisionHistoryLimit,
        modifiedAt: Date,
        convertingExternalAssets: Bool,
        mutating mutate: (inout ClipboardItem) throws -> Void
    ) throws -> ClipMutationOutcome? {
        try applyTrackedMutation(
            to: clipID,
            action: action,
            transformRawValue: transformRawValue,
            limit: limit,
            modifiedAt: modifiedAt,
            convertingExternalAssets: convertingExternalAssets,
            marksConfidentialContent: false,
            mutating: mutate
        )
    }

    func revert(clipID: UUID, toSequence targetSequence: Int) throws -> (
        previousItem: ClipboardItem,
        item: ClipboardItem,
        preRevertSnapshot: EncodedRevisionSnapshot?,
        poppedRevisions: [EncodedRevisionSnapshot]
    )? {
        try revert(clipID: clipID, toSequence: targetSequence, convertingExternalAssets: true)
    }

    func restoreMutationState(_ request: ClipboardRevisionRestoreRequest) throws -> ClipboardItem? {
        try restoreMutationState(request, convertingExternalAssets: true)
    }
}
