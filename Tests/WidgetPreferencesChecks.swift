// swiftc -parse-as-library SystemMonitor/WidgetPreferences.swift Tests/WidgetPreferencesChecks.swift -o /tmp/miku-widget-checks
import Foundation

@main
enum WidgetPreferencesChecks {
    static func main() throws {
        let defaults = WidgetPreferences()
        precondition(defaults.metrics == [.cpu, .memory, .disk, .network])
        precondition(defaults.usesTemperature && defaults.refreshInterval == 2)

        var preferences = defaults
        preferences.move(.cpu, by: -1)
        preferences.move(.network, by: 1)
        precondition(preferences == defaults)
        preferences.move(.network, by: -1)
        preferences.setVisible(false, for: .cpu)
        precondition(preferences.metrics == [.memory, .network, .disk])
        precondition(!preferences.usesTemperature)
        preferences.setVisible(true, for: .cpu)
        precondition(preferences.usesTemperature)
        preferences.showTemperature = false
        precondition(!preferences.usesTemperature)

        for mask in 0..<16 {
            var selection = preferences
            for (i, metric) in selection.order.enumerated() {
                selection.setVisible(mask & (1 << i) != 0, for: metric)
            }
            precondition(selection.metrics.count == max(mask.nonzeroBitCount, 1))
            for interval in WidgetPreferences.intervals {
                selection.refreshInterval = interval
                let data = try PropertyListEncoder().encode(selection)
                precondition(WidgetPreferences.decode(data) == selection)
            }
        }

        preferences.refreshInterval = 0
        let invalid = try PropertyListEncoder().encode(preferences)
        precondition(WidgetPreferences.decode(invalid) == defaults)
        precondition(WidgetPreferences.decode(Data()) == defaults)
        precondition(WidgetPreferences.decode(nil) == defaults)
        print("Widget preferences checks passed")
    }
}
