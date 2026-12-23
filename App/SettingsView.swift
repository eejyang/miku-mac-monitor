import SwiftUI
import FinderSync
import UniformTypeIdentifiers

struct SettingsView: View {
    let drive: DriveController
    let monitor: SystemMonitor

    private enum Pane: String { case drive, widget, finder }
    private static let paneKey = "settingsPane"
    @AppStorage(paneKey) private var pane = Pane.drive

    static func selectWidgetPane() {
        UserDefaults.standard.set(Pane.widget.rawValue, forKey: paneKey)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("设置", selection: $pane) {
                Text("WebDAV 网盘").tag(Pane.drive)
                Text("监控小组件").tag(Pane.widget)
                Text("右键菜单").tag(Pane.finder)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.large)
            .frame(width: 408)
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
                if pane == .finder { FinderSettingsView() }
            }
        }
        .frame(width: 530)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct FinderSettingsView: View {
    @State private var preferences = FinderMenuPreferences.read()
    @State private var enabled = FIFinderSyncController.isExtensionEnabled
    @State private var icons: [String: NSImage] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 7) {
                Circle().fill(enabled ? Color.green : .orange).frame(width: 7, height: 7)
                Text(enabled ? "访达扩展已启用" : "请启用 Miku Tools Finder 扩展")
                Spacer()
                Button("管理扩展…") { FIFinderSyncController.showExtensionManagementInterface() }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("常用操作").font(.headline)
                    Spacer()
                    Button("恢复默认") { preferences = FinderMenuPreferences() }
                        .disabled(preferences.hidden.isEmpty)
                }
                settingsGroup {
                    ForEach(FinderOpener.allCases, id: \.self) { opener in
                        if opener != FinderOpener.allCases.first { Divider() }
                        row(opener.title, key: opener.rawValue, detail: icons[opener.rawValue] == nil ? "未安装" : "")
                    }
                    Divider()
                    row(FinderCopyPath.title, key: FinderCopyPath.key, detail: "多选时每行一个路径")
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("新建文件").font(.headline)
                settingsGroup {
                    ForEach(NewFileType.allCases, id: \.self) { type in
                        if type != NewFileType.allCases.first { Divider() }
                        row(type.name, key: type.rawValue, detail: "." + type.rawValue)
                    }
                }
            }
            Text("右键单个文件夹或窗口空白处，在其中新建文件。右键单个文件时，在同一目录新建。重名时自动添加序号。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 530)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onChange(of: preferences) { _, updated in updated.save() }
    }

    private func refresh() {
        enabled = FIFinderSyncController.isExtensionEnabled
        let workspace = NSWorkspace.shared
        var images: [String: NSImage] = [:]
        for opener in FinderOpener.allCases {
            if let url = workspace.urlForApplication(withBundleIdentifier: opener.bundleID) {
                images[opener.rawValue] = workspace.icon(forFile: url.path)
            }
        }
        images[FinderCopyPath.key] = Bundle.main.url(forResource: FinderCopyPath.iconResource, withExtension: "svg")
            .flatMap { NSImage(contentsOf: $0) }
            ?? NSImage(systemSymbolName: FinderCopyPath.symbol, accessibilityDescription: FinderCopyPath.title)
        for type in NewFileType.allCases {
            images[type.rawValue] = workspace.icon(for: UTType(filenameExtension: type.rawValue) ?? .data)
        }
        icons = images
    }

    private func row(_ title: String, key: String, detail: String) -> some View {
        HStack(spacing: 10) {
            if let image = icons[key] {
                Image(nsImage: image).resizable().scaledToFit().frame(width: 22, height: 22)
            } else {
                Image(systemName: "app.dashed").frame(width: 22)
            }
            Text(title)
            Spacer()
            Text(detail).font(.callout).foregroundStyle(.secondary)
            Toggle(title, isOn: Binding(
                get: { !preferences.hidden.contains(key) },
                set: { visible in
                    if visible { preferences.hidden.remove(key) }
                    else { preferences.hidden.insert(key) }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .frame(height: 36)
    }
}

private func settingsGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 0, content: content)
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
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
                settingsGroup {
                    ForEach(preferences.order) { metric in
                        if metric != preferences.order.first { Divider() }
                        metricRow(metric)
                    }
                }
            }

            settingsGroup {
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
