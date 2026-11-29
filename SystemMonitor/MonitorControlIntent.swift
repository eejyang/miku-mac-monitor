import AppIntents
import Foundation

enum MonitorControl: String, AppEnum {
    case naturalScrolling
    case frpc

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "监控开关"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .naturalScrolling: "自然滚动",
        .frpc: "frpc"
    ]
}

struct SetMonitorControlIntent: AppIntent {
    static let title: LocalizedStringResource = "设置监控开关"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    #if compiler(>=6.2)
    @available(macOS 26.0, *)
    static let supportedModes: IntentModes = .foreground
    #endif

    #if compiler(>=6.4)
    @available(macOS 27.0, *)
    static let allowedExecutionTargets: ExecutionTargets = .main
    #endif

    @Parameter(title: "开关")
    var control: MonitorControl

    @Parameter(title: "开启")
    var enabled: Bool

    init() {}

    init(_ control: MonitorControl, enabled: Bool) {
        self.control = control
        self.enabled = enabled
    }

    func perform() async throws -> some IntentResult {
        #if MONITOR_APP
        try await AppDelegate.setMonitorControl(control, enabled: enabled)
        #else
        try requireMainApp()
        #endif
        return .result()
    }

    #if !MONITOR_APP
    private func requireMainApp() throws {
        throw CocoaError(.featureUnsupported)
    }
    #endif
}
