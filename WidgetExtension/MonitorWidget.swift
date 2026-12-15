import SwiftUI
import WidgetKit

struct MonitorEntry: TimelineEntry {
    let date: Date
    let monitor: MonitorSnapshot
    let preferences: WidgetPreferences
    let compact: Bool
}

struct MonitorProvider: TimelineProvider {
    func placeholder(in context: Context) -> MonitorEntry {
        MonitorEntry(date: Date(), monitor: .placeholder, preferences: WidgetPreferences(),
                     compact: context.family == .systemSmall)
    }

    func getSnapshot(in context: Context, completion: @escaping (MonitorEntry) -> Void) {
        completion(currentEntry(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MonitorEntry>) -> Void) {
        completion(Timeline(entries: [currentEntry(in: context)], policy: .never))
    }

    private func currentEntry(in context: Context) -> MonitorEntry {
        MonitorEntry(date: Date(), monitor: SharedMonitorStore.read() ?? .unavailable,
                     preferences: SharedMonitorStore.readPreferences(), compact: context.family == .systemSmall)
    }
}

@main
struct MonitorWidget: Widget {
    let kind = SharedMonitorStore.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MonitorProvider()) { entry in
            MonitorView(monitor: entry.monitor, preferences: entry.preferences, compact: entry.compact)
                .containerBackground(for: .widget) { Color(white: 0.10) }
                .widgetURL(URL(string: "mac-tools://refresh-monitor"))
        }
        .configurationDisplayName("系统监控")
        .description("在 Miku Tools 中设置指标、顺序、CPU 温度和刷新间隔。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false)
    }
}
