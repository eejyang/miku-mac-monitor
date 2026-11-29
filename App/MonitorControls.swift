import Foundation
import OSLog

/// Called on the monitor's serial queue so two widget interactions cannot start duplicate clients.
final class MonitorControls {
    private static let scrollKey = "com.apple.swipescrolldirection" as CFString
    private static let binPaths = [".local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin",
                                   "/bin", "/usr/sbin", "/sbin"]
    private let home: URL
    private let logger = Logger(subsystem: "local.mac-tools", category: "MonitorControls")
    private var error: String?
    private var expectedFRPCRunning: Bool?

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    func read() -> MonitorControlState {
        let scrolling = readNaturalScrolling()
        let frpc = try? !matchingFRPCProcesses().isEmpty
        if let expectedFRPCRunning, frpc == expectedFRPCRunning {
            error = nil
            self.expectedFRPCRunning = nil
        }
        return MonitorControlState(naturalScrolling: scrolling, frpcRunning: frpc, error: error)
    }

    func set(_ control: MonitorControl, enabled: Bool) {
        error = nil
        expectedFRPCRunning = nil
        do {
            switch control {
            case .naturalScrolling: try setNaturalScrolling(enabled)
            case .frpc: try setFRPC(enabled)
            }
        } catch {
            self.error = (error as? ControlError)?.message
                ?? (control == .frpc ? "frpc 操作失败" : "自然滚动操作失败")
            if control == .frpc { expectedFRPCRunning = enabled }
            logger.error("\(String(describing: error), privacy: .private)")
        }
    }

    private func readNaturalScrolling() -> Bool? {
        guard CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
                                       kCFPreferencesAnyHost) else { return nil }
        guard let value = CFPreferencesCopyValue(Self.scrollKey, kCFPreferencesAnyApplication,
                                                 kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else { return true }
        return (value as? NSNumber)?.boolValue
    }

    private func setNaturalScrolling(_ enabled: Bool) throws {
        CFPreferencesSetValue(Self.scrollKey, enabled ? kCFBooleanTrue : kCFBooleanFalse,
                              kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
                                       kCFPreferencesAnyHost) else {
            throw ControlError("自然滚动写入失败")
        }
        let activation = Process()
        activation.executableURL = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings")
        activation.arguments = ["-u"]
        try activation.run()
        activation.waitUntilExit()
        guard activation.terminationStatus == 0 else { throw ControlError("自然滚动应用失败") }
    }

    private var configURL: URL { home.appendingPathComponent(".config/frpc/frpc.toml") }
    private var logURL: URL { home.appendingPathComponent(".config/frpc/frpc.log") }

    private func setFRPC(_ enabled: Bool) throws {
        let pids = try matchingFRPCProcesses()
        guard enabled == pids.isEmpty else { return }
        if enabled {
            try startFRPC()
            // Give the executable time to read its config and report immediate failures.
            Thread.sleep(forTimeInterval: 0.5)
            guard try !matchingFRPCProcesses().isEmpty else { throw ControlError("frpc 启动失败，见日志") }
            appendFRPCStatus("frpc 已启动")
        } else {
            for pid in pids where try usesFRPCConfig(pid) {
                if kill(pid, SIGTERM) != 0, errno != ESRCH { throw ControlError("frpc 无法停止") }
            }
            for _ in 0..<20 {
                if try matchingFRPCProcesses().isEmpty {
                    appendFRPCStatus("frpc 已关闭")
                    return
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
            throw ControlError("frpc 停止超时")
        }
    }

    private func startFRPC() throws {
        let files = FileManager.default
        guard files.isReadableFile(atPath: configURL.path) else { throw ControlError("frpc 缺少可读配置") }
        let paths = Self.binPaths.map { $0.hasPrefix("/") ? $0 : home.appendingPathComponent($0).path }
        guard let executable = paths.map({ $0 + "/frpc" }).first(where: files.isExecutableFile(atPath:)) else {
            throw ControlError("找不到 frpc")
        }

        let log = try openFRPCLog()
        defer { try? log.close() }
        if try log.seekToEnd() > 1_048_576 {
            try log.truncate(atOffset: 0)
            try log.seek(toOffset: 0)
        }
        try writeFRPCStatus("frpc 正在启动", to: log)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        process.arguments = [executable, "-c", configURL.path]
        process.environment = ProcessInfo.processInfo.environment.merging(["PATH": paths.joined(separator: ":")]) { _, path in path }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = log
        process.standardError = log
        try process.run()
    }

    private func openFRPCLog() throws -> FileHandle {
        // O_APPEND keeps status lines and child output from overwriting each other.
        let fd = open(logURL.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw ControlError("frpc 无法打开日志") }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    private func appendFRPCStatus(_ message: String) {
        do {
            let log = try openFRPCLog()
            defer { try? log.close() }
            try writeFRPCStatus(message, to: log)
        } catch {
            logger.error("\(String(describing: error), privacy: .private)")
        }
    }

    private func writeFRPCStatus(_ message: String, to log: FileHandle) throws {
        let date = Date().formatted(Date.ISO8601FormatStyle(dateTimeSeparator: .space, timeZone: .current)
            .year().month().day().time(includingFractionalSeconds: false))
        try log.write(contentsOf: Data("[\(date)] \(message)\n".utf8))
    }

    private func matchingFRPCProcesses() throws -> [pid_t] {
        let size = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
        guard size > 0 else { throw ControlError("frpc 状态读取失败") }
        let stride = MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: Int(size) / stride + 64)
        let bytes = pids.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_UID_ONLY), getuid(), $0.baseAddress, Int32($0.count))
        }
        guard bytes > 0 else { throw ControlError("frpc 状态读取失败") }
        return try pids.prefix(Int(bytes) / stride).filter { try $0 > 0 && usesFRPCConfig($0) }
    }

    private func usesFRPCConfig(_ pid: pid_t) throws -> Bool {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size,
              info.pbsi_uid == getuid(), info.pbsi_status != UInt32(SZOMB),
              withUnsafeBytes(of: info.pbsi_comm, { $0.prefix(while: { $0 != 0 }).elementsEqual("frpc".utf8) }) else {
            return false
        }
        // Match complete arguments so similarly named configs and paths containing spaces stay distinct.
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var args = [UInt8](repeating: 0, count: Int(ARG_MAX))
        var length = args.count
        let result = args.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &length, nil, 0) }
        if result != 0 {
            if errno == ESRCH || errno == EINVAL { return false }
            throw ControlError("frpc 参数读取失败")
        }
        let headerSize = MemoryLayout<Int32>.size
        guard length > headerSize else { return false }
        let count = args.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard count > 0, let pathEnd = args[headerSize..<length].firstIndex(of: 0) else { return false }
        let arguments = args[(pathEnd + 1)..<length].drop(while: { $0 == 0 })
            .split(separator: 0, maxSplits: count, omittingEmptySubsequences: false)
            .prefix(count).map { String(decoding: $0, as: UTF8.self) }
        let path = configURL.path
        for index in arguments.indices.dropFirst().reversed() {
            let argument = arguments[index]
            if argument == "-c" || argument == "--config" {
                return index + 1 < arguments.count && arguments[index + 1] == path
            }
            if argument.hasPrefix("-c=") || argument.hasPrefix("--config=") {
                return argument == "-c=\(path)" || argument == "--config=\(path)"
            }
        }
        return false
    }

    private struct ControlError: Error {
        let message: String

        init(_ message: String) { self.message = message }
    }
}
