import SwiftUI
import WidgetKit

struct MonitorView: View {
    @Environment(\.widgetFamily) private var family
    let monitor: MonitorSnapshot

    private var compact: Bool { family == .systemSmall }
    private var cpuTemperatureLabel: String? {
        guard let celsius = monitor.cpuTemperature, celsius.isFinite else { return nil }
        return String(format: "%.0f°C", celsius)
    }

    var body: some View {
        VStack(spacing: compact ? 6 : 12) {
            controls
            if compact {
                HStack(spacing: 0) {
                    gauge(value: monitor.cpu, label: "CPU", detail: cpuTemperatureLabel)
                    gauge(value: monitor.memory, label: "RAM")
                }
                .frame(maxHeight: .infinity)
                HStack(spacing: 0) {
                    gauge(value: monitor.disk, label: "DISK")
                    network
                }
                .frame(maxHeight: .infinity)
            } else {
                HStack(alignment: .bottom, spacing: 0) {
                    gauge(value: monitor.cpu, label: "CPU", detail: cpuTemperatureLabel)
                    gauge(value: monitor.memory, label: "RAM")
                    gauge(value: monitor.disk, label: "DISK")
                    network
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, compact ? 9 : 18)
        .padding(.vertical, compact ? 8 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var controls: some View {
        VStack(spacing: 3) {
            HStack(spacing: compact ? 14 : 24) {
                control(.naturalScrolling, title: "自然滚动", isOn: monitor.controls?.naturalScrolling) {
                    trackpadIcon
                }
                control(.frpc, title: "frpc 内网穿透", isOn: monitor.controls?.frpcRunning) {
                    Image(systemName: "network")
                        .font(.system(size: compact ? 14 : 16, weight: .medium))
                }
            }
            if let error = monitor.controls?.error {
                Text(error)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private var trackpadIcon: some View {
        RoundedRectangle(cornerRadius: 2.5)
            .strokeBorder(lineWidth: 1.3)
            .overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    Rectangle().frame(height: 1.2)
                    Rectangle().frame(width: 1.2, height: 2.5)
                }
                .padding(.horizontal, 1)
                .padding(.bottom, 1)
            }
            .frame(width: compact ? 17 : 20, height: compact ? 12 : 14)
    }

    @ViewBuilder
    private func control<Icon: View>(_ control: MonitorControl, title: String, isOn: Bool?,
                                    @ViewBuilder icon: () -> Icon) -> some View {
        let label = icon()
            .frame(width: compact ? 20 : 24)
            .accessibilityLabel(title)

        if let isOn {
            Toggle(isOn: isOn, intent: SetMonitorControlIntent(control, enabled: !isOn)) {
                label
            }
            .toggleStyle(MonitorToggleStyle(compact: compact))
            .accessibilityLabel(title)
        } else {
            HStack(spacing: 4) {
                label
                Text("—")
                    .font(.system(size: compact ? 9 : 11, weight: .medium))
            }
            .foregroundStyle(Color(white: 0.65))
            .frame(height: compact ? 20 : 24)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue("状态未读取")
        }
    }

    private var network: some View {
        VStack(spacing: compact ? 6 : 8) {
            VStack(alignment: .leading, spacing: compact ? 4 : 5) {
                rate("↓", value: monitor.download, title: "下载速度")
                rate("↑", value: monitor.upload, title: "上传速度")
            }
            .font(.system(size: compact ? 9.5 : 10, weight: .medium))
            // Match the gauge area so all four labels share a baseline.
            .frame(height: compact ? 28 : 40)
            label("NET")
        }
        .frame(maxWidth: .infinity)
    }

    private func gauge(value: Double?, label title: String, detail: String? = nil) -> some View {
        let percentage = value.map { "\(Int(($0 * 100).rounded()))%" }
        let accessibilityValue = [percentage, detail].compactMap { $0 }.joined(separator: ", ")
        return VStack(spacing: compact ? 6 : 8) {
            ZStack(alignment: .bottom) {
                Arc().stroke(Color(white: 0.42), style: StrokeStyle(lineWidth: compact ? 4 : 5, lineCap: .round))
                Arc().trim(from: 0, to: min(1, max(0, value ?? 0)))
                    .stroke(.white, style: StrokeStyle(lineWidth: compact ? 4 : 5, lineCap: .round))
                Text(percentage ?? "--")
                    .font(.system(size: compact ? 14 : 18, weight: .medium))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: (value ?? 0) * 100))
                    .animation(.easeInOut(duration: 0.25), value: value)
                    .offset(y: 2)
            }
            .frame(width: compact ? 48 : 70, height: compact ? 28 : 40)
            label(detail.map { "\(title) · \($0)" } ?? title)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue.isEmpty ? "暂无数据" : accessibilityValue)
    }

    private func rate(_ arrow: String, value: Double?, title: String) -> some View {
        Text(arrow + " " + MonitorSnapshot.formattedRate(value))
            .monospacedDigit()
            .contentTransition(.numericText(value: value ?? 0))
            .animation(.easeInOut(duration: 0.25), value: value)
            .accessibilityLabel(title)
            .accessibilityValue(MonitorSnapshot.formattedRate(value))
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color(white: 0.65))
    }
}

private struct MonitorToggleStyle: ToggleStyle {
    let compact: Bool

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: compact ? 4 : 6) {
                configuration.label
                Capsule()
                    .fill(configuration.isOn ? .green.opacity(0.7) : Color(white: 0.35))
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle()
                            .fill(.white)
                            .frame(width: compact ? 9 : 11, height: compact ? 9 : 11)
                            .padding(2)
                    }
                    .frame(width: compact ? 24 : 28, height: compact ? 13 : 15)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, compact ? 4 : 6)
            .frame(height: compact ? 20 : 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "开启" : "关闭")
    }
}

private struct Arc: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = min(rect.width / 2, rect.height)
        path.addArc(center: CGPoint(x: rect.midX, y: rect.maxY), radius: radius,
                    startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
        return path
    }
}
