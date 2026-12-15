import SwiftUI

struct MonitorView: View {
    let monitor: MonitorSnapshot
    let preferences: WidgetPreferences
    let compact: Bool

    private var count: Int { preferences.metrics.count }
    private var dense: Bool { compact && count >= 3 }
    private var gaugeWidth: CGFloat {
        if dense { return 48 }
        if compact && count == 2 { return 60 }
        if count == 1 { return 106 }
        return count == 4 ? 60 : 82
    }
    private var gaugeHeight: CGFloat { gaugeWidth / 2 + 4 }
    private var cpuTemperatureLabel: String? {
        guard preferences.usesTemperature, let celsius = monitor.cpuTemperature, celsius.isFinite else { return nil }
        return String(format: "%.0f°C", celsius)
    }

    var body: some View {
        let metrics = preferences.metrics
        VStack(spacing: 6) {
            if compact && metrics.count > 1 {
                let split = (metrics.count + 1) / 2
                row(metrics.prefix(split))
                row(metrics.dropFirst(split))
            } else {
                row(metrics[...])
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, compact ? 8 : 14)
        .padding(.vertical, compact ? 8 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ metrics: ArraySlice<MonitorMetric>) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(metrics) { metric in
                switch metric {
                case .cpu: gauge(value: monitor.cpu, label: metric.rawValue, detail: cpuTemperatureLabel)
                case .memory: gauge(value: monitor.memory, label: metric.rawValue)
                case .disk: gauge(value: monitor.disk, label: metric.rawValue)
                case .network: network
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var network: some View {
        VStack(spacing: compact ? 6 : 8) {
            VStack(alignment: .leading, spacing: compact ? 4 : 5) {
                rate("↑", value: monitor.upload, title: "上传速度")
                rate("↓", value: monitor.download, title: "下载速度")
            }
            .font(.system(size: count == 1 ? 15 : (dense ? 9.5 : (count == 4 ? 10 : 11)), weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(height: gaugeHeight)
            label("NET")
        }
        .frame(maxWidth: .infinity)
    }

    private func gauge(value: Double?, label title: String, detail: String? = nil) -> some View {
        let percentage = value.map { "\(Int(($0 * 100).rounded()))%" }
        let accessibilityValue = [percentage, detail].compactMap { $0 }.joined(separator: ", ")
        let fontSize: CGFloat = count == 1 ? 25 : (dense ? 14 : 18)
        return VStack(spacing: compact ? 6 : 8) {
            ZStack(alignment: .bottom) {
                Arc().stroke(Color(white: 0.42), style: StrokeStyle(lineWidth: dense ? 4 : 5, lineCap: .round))
                Arc().trim(from: 0, to: min(1, max(0, value ?? 0)))
                    .stroke(.white, style: StrokeStyle(lineWidth: dense ? 4 : 5, lineCap: .round))
                Text(percentage ?? "--")
                    .font(.system(size: percentage == "100%" ? fontSize - 2 : fontSize, weight: .medium))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: (value ?? 0) * 100))
                    .animation(.easeInOut(duration: 0.25), value: value)
                    .offset(y: 2)
            }
            .frame(width: gaugeWidth, height: gaugeHeight)
            label(detail.map { "\(title) · \($0)" } ?? title)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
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

private struct Arc: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = min(rect.width / 2, rect.height)
        path.addArc(center: CGPoint(x: rect.midX, y: rect.maxY), radius: radius,
                    startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
        return path
    }
}
