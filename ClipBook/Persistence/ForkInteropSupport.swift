import Foundation

enum HistorySelectionPreference: String, Codable, CaseIterable, Identifiable {
    case firstItem
    case latestNonFavorite
    case lastSelected

    var id: String { rawValue }

    var title: String {
        switch self {
        case .firstItem:
            L10n.string("First item")
        case .latestNonFavorite:
            L10n.string("Latest non-favorite item")
        case .lastSelected:
            L10n.string("Last selected item")
        }
    }

    init(preferenceValue: String) {
        self = Self(rawValue: preferenceValue) ?? .firstItem
    }
}

struct ForkPreferences: Equatable {
    static let userDefaultsKey = "ClipBookForkPreferencesV1"
    static let defaultRevisionHistoryLimit = 10

    var schemaVersion: Int = 1
    var warnsAboutSuspiciousUnicode: Bool = false
    var suspiciousUnicodeAlertSound: String = "Basso"
    var historySelection = HistorySelectionPreference.firstItem.rawValue
    var revisionHistoryLimit = ForkPreferences.defaultRevisionHistoryLimit
    var includeRevisionsInExport = false

    var historySelectionPreference: HistorySelectionPreference {
        HistorySelectionPreference(preferenceValue: historySelection)
    }

    /// Pushes the sidecar selection preference into the Upstream-compatible
    /// preferences. Only `.lastSelected` maps to `rememberHistorySelection`, and
    /// it excludes `updateHistoryAfterAction`.
    func applySelectionPreference(to preferences: inout AppPreferences) {
        if historySelectionPreference == .lastSelected {
            preferences.updateHistoryAfterAction = false
            preferences.rememberHistorySelection = true
        } else {
            preferences.rememberHistorySelection = false
        }
    }

    /// Reconciles the sidecar selection preference with the Upstream-compatible
    /// preferences, which may have been changed by another build.
    static func reconcile(_ forkPreferences: inout ForkPreferences, with preferences: inout AppPreferences) {
        let normalized = forkPreferences.historySelectionPreference
        let withoutLastSelected = normalized == .lastSelected ? HistorySelectionPreference.firstItem : normalized
        if preferences.updateHistoryAfterAction {
            preferences.rememberHistorySelection = false
            forkPreferences.historySelection = withoutLastSelected.rawValue
        } else if preferences.rememberHistorySelection {
            forkPreferences.historySelection = HistorySelectionPreference.lastSelected.rawValue
        } else {
            forkPreferences.historySelection = withoutLastSelected.rawValue
        }
    }
}

extension ForkPreferences: Codable {
    init(from decoder: Decoder) throws {
        let defaults = ForkPreferences()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? defaults.schemaVersion
        warnsAboutSuspiciousUnicode = try container.decodeIfPresent(Bool.self, forKey: .warnsAboutSuspiciousUnicode) ?? defaults.warnsAboutSuspiciousUnicode
        suspiciousUnicodeAlertSound = try container.decodeIfPresent(String.self, forKey: .suspiciousUnicodeAlertSound) ?? defaults.suspiciousUnicodeAlertSound
        let storedSelection = try? container.decodeIfPresent(String.self, forKey: .historySelection)
        historySelection = HistorySelectionPreference(preferenceValue: storedSelection ?? defaults.historySelection).rawValue
        let storedRevisionHistoryLimit = try? container.decodeIfPresent(Int.self, forKey: .revisionHistoryLimit)
        revisionHistoryLimit = RevisionHistoryLimit.sanitized(storedRevisionHistoryLimit ?? defaults.revisionHistoryLimit)
        includeRevisionsInExport = try container.decodeIfPresent(Bool.self, forKey: .includeRevisionsInExport) ?? defaults.includeRevisionsInExport
    }
}

extension PreferencesStore {
    func loadForkPreferences() -> ForkPreferences {
        guard let data = userDefaults.data(forKey: ForkPreferences.userDefaultsKey),
              let preferences = try? decoder.decode(ForkPreferences.self, from: data) else {
            return ForkPreferences()
        }
        return preferences
    }

    func saveForkPreferences(_ preferences: ForkPreferences) {
        if let data = try? encoder.encode(preferences) {
            userDefaults.set(data, forKey: ForkPreferences.userDefaultsKey)
        }
    }
}
