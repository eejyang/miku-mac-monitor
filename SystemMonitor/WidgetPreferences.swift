import Foundation

enum MonitorMetric: String, CaseIterable, Codable, Identifiable, Sendable {
    case cpu = "CPU", memory = "RAM", disk = "DISK", network = "NET"
    var id: String { rawValue }
}

struct WidgetPreferences: Codable, Equatable, Sendable {
    static let intervals = [1, 2, 5, 10, 30, 60]

    private(set) var order = MonitorMetric.allCases
    private(set) var hidden = Set<MonitorMetric>()
    var showTemperature = true
    var refreshInterval = 2

    var metrics: [MonitorMetric] { order.filter { !hidden.contains($0) } }
    var usesTemperature: Bool { showTemperature && !hidden.contains(.cpu) }

    mutating func setVisible(_ visible: Bool, for metric: MonitorMetric) {
        if visible {
            hidden.remove(metric)
        } else if metrics.count > 1 {
            hidden.insert(metric)
        }
    }

    mutating func move(_ metric: MonitorMetric, by offset: Int) {
        guard let index = order.firstIndex(of: metric), order.indices.contains(index + offset) else { return }
        order.swapAt(index, index + offset)
    }

    static func decode(_ data: Data?) -> Self {
        guard let data, let preferences = try? PropertyListDecoder().decode(Self.self, from: data),
              preferences.order.count == MonitorMetric.allCases.count,
              Set(preferences.order) == Set(MonitorMetric.allCases),
              !preferences.metrics.isEmpty, intervals.contains(preferences.refreshInterval)
        else { return Self() }
        return preferences
    }
}
