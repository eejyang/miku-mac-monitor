import Foundation
import WidgetKit

// The main actor owns the sampler lifecycle. Sampling and widget actions use the serial queue.
final class SystemMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "MikuTools.monitor", qos: .utility)
    private let cpuReader = CPUReader()
    private lazy var cpuTemperatureReader = CPUTemperatureReader()
    private let networkReader = NetworkReader()
    private var timer: DispatchSourceTimer?
    private var activity: NSObjectProtocol?
    private var cpuTemperature: Double?
    private var lastCPUTemperatureRead: TimeInterval = -.infinity
    private var disk: Double?
    private var lastDiskRead: TimeInterval = -.infinity
    private let controls = MonitorControls()
    private var controlState: MonitorControlState?
    private var lastControlRead: TimeInterval = -.infinity
    private var ticks = 0
    private let reloadWidget: () -> Void

    init(reloadWidget: @escaping () -> Void = {
        WidgetCenter.shared.reloadTimelines(ofKind: SharedMonitorStore.widgetKind)
    }) {
        self.reloadWidget = reloadWidget
    }

    @MainActor func start() {
        guard timer == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                        reason: "采集系统监控数据")
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in self?.sample() }
        self.timer = timer
        timer.resume()
    }

    @MainActor func stop() {
        timer?.cancel()
        timer = nil
        queue.sync { SharedMonitorStore.flush() }
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    func requestWidgetRefresh() {
        queue.async { self.reloadWidget() }
    }

    func setControl(_ control: MonitorControl, enabled: Bool) async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.controls.set(control, enabled: enabled)
                self.sample(afterControlChange: true)
                continuation.resume()
            }
        }
    }

    private func sample(afterControlChange: Bool = false) {
        let cpu = cpuReader.read()
        let memory = MemoryReader.read()
        let rates = networkReader.read()
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastCPUTemperatureRead >= 5 {
            cpuTemperature = cpuTemperatureReader?.read()
            lastCPUTemperatureRead = now
        }
        if now - lastDiskRead >= 15 {
            disk = DiskReader.read()
            lastDiskRead = now
        }
        if afterControlChange || now - lastControlRead >= 5 {
            controlState = controls.read()
            lastControlRead = now
        }
        SharedMonitorStore.save(MonitorSnapshot(date: Date(), cpu: cpu, cpuTemperature: cpuTemperature,
                                              memory: memory, disk: disk, download: rates?.download,
                                              upload: rates?.upload, controls: controlState))
        // The same serial timer writes the latest sample before requesting a reload.
        // Calls are requests only; WidgetKit can throttle their actual rendering.
        if afterControlChange || ticks % 2 == 0 {
            reloadWidget()
        }
        if !afterControlChange { ticks += 1 }
    }
}
