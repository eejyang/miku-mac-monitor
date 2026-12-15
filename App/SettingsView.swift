import SwiftUI

struct SettingsView: View {
    let drive: DriveController
    let monitor: SystemMonitor

    private enum Pane: String { case drive, widget }
    @AppStorage("settingsPane") private var pane = Pane.drive

    var body: some View {
        VStack(spacing: 0) {
            Picker("设置", selection: $pane) {
                Text("WebDAV 网盘").tag(Pane.drive)
                Text("监控小组件").tag(Pane.widget)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.large)
            .frame(width: 290)
            .padding(.top, 18)

            // Keep the drive draft alive when switching panes.
            ZStack(alignment: .top) {
                DriveSettingsView(drive: drive)
                    .opacity(pane == .drive ? 1 : 0)
                    .disabled(pane != .drive)
                    .accessibilityHidden(pane != .drive)
                WidgetSettingsView(monitor: monitor, active: pane == .widget)
                    .opacity(pane == .widget ? 1 : 0)
                    .disabled(pane != .widget)
                    .accessibilityHidden(pane != .widget)
            }
        }
        .frame(width: 530)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct WidgetSettingsView: View {
    let monitor: SystemMonitor
    let active: Bool
    @State private var preferences = SharedMonitorStore.readPreferences()

    var body: some View {
        VStack(spacing: 14) {
            TimelineView(.periodic(from: .now, by: active ? 1 : 3600)) { _ in
                let snapshot = SharedMonitorStore.read() ?? .placeholder
                HStack(spacing: 16) {
                    preview(snapshot, compact: true)
                    preview(snapshot, compact: false)
                }
            }

            VStack(spacing: 8) {
                HStack {
                    Text("显示与排序").font(.headline)
                    Spacer()
                    Button("恢复默认") { preferences = WidgetPreferences() }
                        .disabled(preferences == WidgetPreferences())
                }
                group {
                    ForEach(preferences.order) { metric in
                        if metric != preferences.order.first { Divider() }
                        metricRow(metric)
                    }
                }
            }

            group {
                HStack {
                    Text("显示 CPU 温度")
                    Text("仅限支持的机型").foregroundStyle(.secondary).font(.callout)
                    Spacer()
                    Toggle("显示 CPU 温度", isOn: $preferences.showTemperature)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(preferences.hidden.contains(.cpu))
                }
                .frame(height: 34)
                Divider()
                HStack {
                    Text("请求刷新间隔")
                    Spacer()
                    Picker("请求刷新间隔", selection: $preferences.refreshInterval) {
                        ForEach(WidgetPreferences.intervals, id: \.self) { seconds in
                            Text("每 \(seconds) 秒").tag(seconds)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 108)
                }
                .frame(height: 34)
            }
            Text("小型和中型小组件共用这些设置。实际刷新时间由 macOS 调度。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(24)
        .frame(width: 530)
        .onChange(of: preferences) { _, newValue in monitor.updatePreferences(newValue) }
    }

    private func preview(_ snapshot: MonitorSnapshot, compact: Bool) -> some View {
        MonitorView(monitor: snapshot, preferences: preferences, compact: compact)
            .frame(width: compact ? 148 : 318, height: 148)
            .background(Color(white: 0.1), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(compact ? "小型预览" : "中型预览")
    }

    private func metricRow(_ metric: MonitorMetric) -> some View {
        let visible = !preferences.hidden.contains(metric)
        return HStack(spacing: 12) {
            Toggle(metric.rawValue, isOn: Binding(
                get: { !preferences.hidden.contains(metric) },
                set: { preferences.setVisible($0, for: metric) }
            ))
            .toggleStyle(.checkbox)
            .frame(width: 72, alignment: .leading)
            .disabled(visible && preferences.metrics.count == 1)
            .help(visible && preferences.metrics.count == 1 ? "至少保留一项指标" : "切换指标显示")
            Text(metric.title).foregroundStyle(.secondary)
            Spacer()
            Button { preferences.move(metric, by: -1) } label: {
                Image(systemName: "chevron.up").frame(width: 16, height: 18)
            }
            .accessibilityLabel("上移" + metric.title)
            .disabled(preferences.order.first == metric)
            Button { preferences.move(metric, by: 1) } label: {
                Image(systemName: "chevron.down").frame(width: 16, height: 18)
            }
            .accessibilityLabel("下移" + metric.title)
            .disabled(preferences.order.last == metric)
        }
        .buttonStyle(.borderless)
        .frame(height: 32)
    }

    private func group<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, 14)
            .padding(.vertical, 3)
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
    }
}

private extension MonitorMetric {
    var title: String {
        switch self {
        case .cpu: return "处理器"
        case .memory: return "内存"
        case .disk: return "系统盘"
        case .network: return "网速"
        }
    }
}
