import Foundation
import Security

struct MonitorSnapshot: Codable, Equatable {
    let date: Date
    let cpu: Double?
    let cpuTemperature: Double?
    let memory: Double?
    let disk: Double?
    let download: Double?
    let upload: Double?

    static var placeholder: MonitorSnapshot {
        MonitorSnapshot(date: Date(), cpu: 0.12, cpuTemperature: 47, memory: 0.63, disk: 0.71,
                        download: 32_600_000, upload: 4_210_000)
    }

    static let unavailable = MonitorSnapshot(date: .distantPast, cpu: nil, cpuTemperature: nil, memory: nil,
                                              disk: nil, download: nil, upload: nil)

    static func formattedRate(_ bytesPerSecond: Double?) -> String {
        guard let bytesPerSecond, bytesPerSecond.isFinite else { return "--" }
        let units = ["B/s", "KB/s", "MB/s", "GB/s"]
        var value = max(0, bytesPerSecond)
        var unit = 0
        while value >= 1_000, unit < units.count - 1 {
            value /= 1_000
            unit += 1
        }
        let digits = unit == 0 || value >= 100 ? 0 : (value >= 10 ? 1 : 2)
        return String(format: "%.*f %@", locale: Locale(identifier: "en_US_POSIX"), digits, value, units[unit])
    }
}

enum SharedMonitorStore {
    private static let fallbackAppGroupIdentifier = "25X5LNW6BS.local.mikutools.monitor"
    static let appGroupIdentifier: String = {
        if let task = SecTaskCreateFromSelf(nil),
           let groups = SecTaskCopyValueForEntitlement(
               task,
               "com.apple.security.application-groups" as CFString,
               nil
           ) as? [String],
           let first = groups.first(where: { !$0.isEmpty }) {
            return first
        }
        return fallbackAppGroupIdentifier
    }()
    static let widgetKind = "MacToolsSystemMonitor"
    private static let snapshotKey = "latestMonitorSnapshot"
    private static let preferencesKey = "widgetPreferences"
    private static let defaults = UserDefaults(suiteName: appGroupIdentifier)

    static func readPreferences() -> WidgetPreferences {
        WidgetPreferences.decode(defaults?.data(forKey: preferencesKey))
    }

    static func savePreferences(_ preferences: WidgetPreferences) {
        guard let data = try? PropertyListEncoder().encode(preferences) else { return }
        defaults?.set(data, forKey: preferencesKey)
        // Make the new layout available to the extension before requesting its timeline.
        defaults?.synchronize()
    }

    static func read() -> MonitorSnapshot? {
        guard let data = defaults?.data(forKey: snapshotKey) else { return nil }
        return try? PropertyListDecoder().decode(MonitorSnapshot.self, from: data)
    }

    static func save(_ snapshot: MonitorSnapshot) {
        guard let data = try? PropertyListEncoder().encode(snapshot) else { return }
        // One value keeps the timestamp and metrics consistent across processes.
        defaults?.set(data, forKey: snapshotKey)
    }

    static func flush() {
        // Retain the final sample on exit.
        defaults?.synchronize()
    }
}
