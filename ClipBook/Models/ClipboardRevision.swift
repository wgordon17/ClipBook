import Foundation

// MARK: - Compressed payloads

/// How the bytes of a stored revision body are held.
nonisolated enum RevisionBlobCompression: Int, Codable, Hashable, Sendable {
    case raw = 0
    case lzfse = 1
}

/// The text, HTML and RTF of a revision, each held compressed to keep large
/// bodies small in memory. Compression is not protection: a short body, or one
/// that does not shrink, is held as it is.
nonisolated struct EncodedRevisionPayload: Hashable, Sendable {
    nonisolated struct Slot: Hashable, Sendable {
        let compression: RevisionBlobCompression
        private(set) var bytes: Data
        let rawByteLength: Int

        fileprivate mutating func zeroBytes() {
            if !bytes.isEmpty {
                bytes.resetBytes(in: 0..<bytes.count)
            }
        }
    }

    private(set) var text: Slot?
    private(set) var html: Slot?
    private(set) var rtfData: Slot?

    /// Overwrites the bytes held, for when the payload is let go of.
    mutating func zeroBytes() {
        text?.zeroBytes()
        html?.zeroBytes()
        rtfData?.zeroBytes()
    }
}

/// A revision and its body, with the body held compressed.
nonisolated struct EncodedRevisionSnapshot: Hashable, Sendable {
    var summary: ClipboardRevisionSummary
    var payload: EncodedRevisionPayload
}

// MARK: - Modification actions

nonisolated enum ClipboardModificationAction: String, Codable, Hashable, CaseIterable, Sendable {
    case edit
    case transform
    case copyAndMerge
    case rename

    @MainActor
    func title(transformRawValue: String? = nil) -> String {
        switch self {
        case .edit:
            return L10n.string("Edited")
        case .copyAndMerge:
            return L10n.string("Merged")
        case .rename:
            return L10n.string("Renamed")
        case .transform:
            if let transform = transformRawValue.flatMap(ClipboardTextTransform.init(rawValue:)) {
                return L10n.string("Transformed (%@)", transform.title)
            }
            return L10n.string("Transformed")
        }
    }
}

// MARK: - History limit

/// How many revisions of an item the history keeps. The original is kept apart
/// from the revisions after it, and no limit ever removes it.
nonisolated enum RevisionHistoryLimit: Equatable, Hashable, Sendable {
    case off
    case originalOnly
    case revisions(Int)
    case unlimited

    static let presetOptions = [-2, 0, 5, 10, 25, 50, -1]

    private static let revisionCounts = [5, 10, 25, 50]

    init(rawValue: Int) {
        switch Self.sanitized(rawValue) {
        case -2:
            self = .off
        case -1:
            self = .unlimited
        case 0:
            self = .originalOnly
        case let count:
            self = .revisions(count)
        }
    }

    var rawValue: Int {
        switch self {
        case .off:
            return -2
        case .originalOnly:
            return 0
        case .revisions(let count):
            return count
        case .unlimited:
            return -1
        }
    }

    /// Keeps the values that mean something on their own, rounds a count up to
    /// the next one on offer, and reads anything above the largest as unlimited.
    static func sanitized(_ rawValue: Int) -> Int {
        switch rawValue {
        case ..<(-2):
            return -2
        case -2, -1, 0:
            return rawValue
        default:
            return revisionCounts.first(where: { rawValue <= $0 }) ?? -1
        }
    }

    /// The smallest limit on offer that keeps the given number of revisions
    /// after the original.
    static func minimumPresetCovering(intermediateCount: Int) -> Int {
        if intermediateCount <= 0 {
            return 0
        }
        return revisionCounts.first(where: { intermediateCount <= $0 }) ?? -1
    }

    var isTrackingEnabled: Bool {
        self != .off
    }

    /// How many of the given revisions after the original the limit keeps.
    func retainedIntermediateCount(from count: Int) -> Int {
        let available = max(count, 0)
        switch self {
        case .off, .originalOnly:
            return 0
        case .revisions(let limit):
            return min(available, max(limit, 0))
        case .unlimited:
            return available
        }
    }

    @MainActor
    var title: String {
        switch self {
        case .off:
            return L10n.string("Off")
        case .originalOnly:
            return L10n.string("Original only")
        case .revisions(let count):
            return L10n.string("%d revisions", count)
        case .unlimited:
            return L10n.string("Unlimited")
        }
    }
}

// MARK: - Revisions

nonisolated extension ClipboardKind {
    /// Whether a revision of this kind keeps the text and formatting. A picture
    /// or a file keeps none, since what it holds is read in again whenever it
    /// is wanted.
    var keepsBodyInRevision: Bool {
        self != .image && self != .file
    }
}

/// A revision of an item without its body. It is not `Codable`: archives carry
/// their own revision type, so a preview or a confidential-content key never
/// reaches a file by way of this one.
nonisolated struct ClipboardRevisionSummary: Identifiable, Hashable, Sendable {
    var sequence: Int
    var action: ClipboardModificationAction?
    var transformRawValue: String?
    var createdAt: Date
    var kind: ClipboardKind
    var title: String?
    var byteSize: Int
    var preview: String?
    var isSensitive: Bool
    var sensitivity: ItemSensitivity?
    var expiresAt: Date?
    var confidentialContentKey: Data? = nil

    var id: Int { sequence }

    var isOriginal: Bool { sequence == 0 }

    @MainActor private static let timestampFormatter = DateFormatter()

    @MainActor
    static func formattedTimestamp(_ date: Date) -> String {
        timestampFormatter.locale = L10n.currentLocale
        timestampFormatter.dateStyle = .short
        timestampFormatter.timeStyle = .short
        return timestampFormatter.string(from: date)
    }

    @MainActor
    var displayTitle: String {
        guard sequence != 0, let action else {
            return L10n.string("Original")
        }
        return action.title(transformRawValue: transformRawValue)
    }

    @MainActor
    var paletteHeading: String {
        "\(displayTitle) · \(Self.formattedTimestamp(createdAt))"
    }

    /// A one-line excerpt of the revision for a menu or the command palette.
    /// The revision's own text can hold line breaks, control characters and
    /// characters that reverse the direction of the text around them, so those
    /// are left out. A sensitive revision, or any revision of a hidden item,
    /// shows the mask instead.
    @MainActor
    func displaySnippet(isItemHidden: Bool, maxLength: Int? = nil) -> String? {
        if isSensitive || isItemHidden {
            return SensitiveContent.wholeMask
        }
        let source = action == .rename ? (title ?? preview) : (preview ?? title)
        guard let collapsed = Self.collapsedSingleLine(source)?.nilIfEmpty else {
            return nil
        }
        guard let maxLength, collapsed.count > maxLength else {
            return collapsed
        }
        return String(collapsed.prefix(maxLength)) + "…"
    }

    @MainActor
    func menuTitle(isItemHidden: Bool) -> String {
        displaySnippet(isItemHidden: isItemHidden, maxLength: 60)
            .map { "\(paletteHeading) — \($0)" } ?? paletteHeading
    }

    private static func collapsedSingleLine(_ value: String?) -> String? {
        guard let value else {
            return nil
        }
        var result = String.UnicodeScalarView()
        var pendingSpace = false
        for scalar in value.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                pendingSpace = !result.isEmpty
                continue
            }
            if scalar.properties.generalCategory == .control || isBidirectionalControl(scalar) {
                continue
            }
            if pendingSpace {
                result.append(" ")
                pendingSpace = false
            }
            result.append(scalar)
        }
        return String(result)
    }

    private static func isBidirectionalControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069:
            return true
        default:
            return false
        }
    }
}

/// A revision with its body, for reading from and writing to the store. It is
/// not `Codable` for the same reason as the summary.
nonisolated struct ClipboardRevisionSnapshot: Hashable, Sendable {
    var summary: ClipboardRevisionSummary
    var text: String?
    var html: String?
    var rtfData: Data?
}

/// The copy count and last copy time an item takes back when a mutation is undone.
nonisolated struct ClipboardRevisionCopyMetadata: Hashable, Sendable {
    var copiedAt: Date
    var copyCount: Int
}

/// The stored state an item has to be in for an undo or a redo to apply. The
/// step was recorded against that state, so an item that has changed since,
/// through a change the step does not know about, is left as it is.
nonisolated struct ClipboardRevisionExpectedState: Hashable, Sendable {
    var storedContentKey: Data?
    var modifiedAt: Date?
    var revisionCount: Int?

    init(of item: ClipboardItem) {
        storedContentKey = item.storedContentKey
        modifiedAt = item.modifiedAt
        revisionCount = item.revisionCount
    }

    func matches(_ item: ClipboardItem) -> Bool {
        storedContentKey == item.storedContentKey
            && modifiedAt == item.modifiedAt
            && revisionCount == item.revisionCount
    }
}

/// What the store needs to put an item back in an earlier state, whether the
/// user reverts it or undoes or redoes a change. `target` holds the state to
/// return to, from which the kind, title, size, sensitivity, expiry and body
/// are taken. It is nil when `restoresBodyAndFormatting` is false, and the
/// store reads it only when that flag is true. Undoing or redoing the clearing
/// of a non-sensitive change history carries only the cleared revisions.
/// `expectedState` is the state the stored item has to be in, or the store
/// restores nothing.
nonisolated struct ClipboardRevisionRestoreRequest: Hashable, Sendable {
    var clipID: UUID
    var expectedState: ClipboardRevisionExpectedState
    var restoresBodyAndFormatting: Bool
    var target: EncodedRevisionSnapshot?
    var linkPreviewDetails: LinkPreviewDetails?
    var targetCopyMetadata: ClipboardRevisionCopyMetadata?
    var modifiedAt: Date?
    var lastAction: ClipboardModificationAction?
    var lastTransformRawValue: String?
    var insertingRevisions: [EncodedRevisionSnapshot]
    var deletingSequences: [Int]
}

/// A change to an item that was recorded as a revision, with what is needed to
/// undo it.
nonisolated struct TrackedMutationUpdate: Equatable, Sendable {
    var previousItem: ClipboardItem
    var item: ClipboardItem
    var previousAction: ClipboardModificationAction?
    var previousTransformRawValue: String?
    var previousSnapshot: EncodedRevisionSnapshot
    /// The state after the change, or nil when its body is too large to hold,
    /// and then the change cannot be redone.
    var postPayload: EncodedRevisionPayload?
    var postConfidentialContentKey: Data?
    var recordedSequence: Int?
    var evictedRevisions: [EncodedRevisionSnapshot]
}

/// The result of changing an item and recording the change.
nonisolated enum ClipMutationOutcome: Equatable, Sendable {
    case unchanged(ClipboardItem)
    /// The item was changed, but the change could not be recorded because the
    /// body before it is too large to keep. Nothing was added to the
    /// item's revisions, and there is no state to undo the change with.
    case updatedWithoutRecord(previousItem: ClipboardItem, item: ClipboardItem)
    case updated(TrackedMutationUpdate)

    /// The item as it is after the change, without its body.
    var resultingItem: ClipboardItem {
        switch self {
        case .unchanged(let item), .updatedWithoutRecord(_, let item):
            return item
        case .updated(let update):
            return update.item
        }
    }

    /// The item as it was before the change, or nil when nothing changed.
    var previousItem: ClipboardItem? {
        switch self {
        case .unchanged:
            return nil
        case .updatedWithoutRecord(let previousItem, _):
            return previousItem
        case .updated(let update):
            return update.previousItem
        }
    }
}

/// What a revert took from an item and what it left: the state the item had,
/// the state it has now, and the revisions the revert removed.
nonisolated struct RevisionRevertResult: Sendable {
    var previousItem: ClipboardItem
    var item: ClipboardItem
    /// The state the item had, nil when its body is too large to keep.
    var preRevertSnapshot: EncodedRevisionSnapshot?
    var poppedRevisions: [EncodedRevisionSnapshot]
}

/// What clearing the revisions of an item took from it and what it left.
nonisolated struct RevisionClearResult: Sendable {
    var previousItem: ClipboardItem
    var item: ClipboardItem
    var previousAction: ClipboardModificationAction?
    var previousTransformRawValue: String?
    var clearedRevisions: [EncodedRevisionSnapshot]
}

/// An item as an export reads it from the store, with its revisions and the
/// action that made its current state.
nonisolated struct ExportableItemBundle: Sendable {
    var item: ClipboardItem
    var revisions: [ClipboardRevisionSnapshot]
    var lastAction: ClipboardModificationAction?
    var lastTransformRawValue: String?
}
