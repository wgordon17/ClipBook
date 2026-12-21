import Foundation

final class PreferencesStore {
    static let kernelBootTimeKey = "ClipBookLastKnownKernelBootTime"
    static let legacyUptimeBootTimeKey = "ClipBookLastKnownBootTime"

    let userDefaults: UserDefaults
    private let key = "ClipBookPreferencesV2"
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    func load() -> AppPreferences {
        guard let data = userDefaults.data(forKey: key),
              let preferences = try? decoder.decode(AppPreferences.self, from: data) else {
            return AppPreferences()
        }
        return preferences
    }

    func save(_ preferences: AppPreferences) {
        if let data = try? encoder.encode(preferences) {
            userDefaults.set(data, forKey: key)
        }
    }

    func lastKnownKernelBootTime() -> Double? {
        userDefaults.object(forKey: Self.kernelBootTimeKey) as? Double
    }

    /// The boot time earlier builds stored, estimated as `Date() - systemUptime`.
    /// Uptime pauses while the Mac sleeps, so the estimate runs later than the
    /// real boot time by the time spent asleep. While the Mac is awake, the wall
    /// clock also drifts from the uptime clock, so the estimate can end up
    /// earlier or later than `kern.boottime` by an amount that has no bound.
    func lastKnownUptimeRelativeBootTime() -> Double? {
        userDefaults.object(forKey: Self.legacyUptimeBootTimeKey) as? Double
    }

    func recordBootTimes(kernelBootTime: TimeInterval, uptimeRelativeBootTime: TimeInterval) {
        userDefaults.set(kernelBootTime, forKey: Self.kernelBootTimeKey)
        userDefaults.set(uptimeRelativeBootTime, forKey: Self.legacyUptimeBootTimeKey)
    }
}
