import Foundation
import Darwin

enum DriveState: Equatable {
    case offline, mounted(DriveAccess), elsewhere, occupied

    var isMounted: Bool {
        if case .mounted = self { return true }
        return false
    }

    func needsRemount(for requested: DriveAccess) -> Bool {
        guard case .mounted(let current) = self else { return false }
        return current != requested
    }
}

enum WebDAVMount {
    static func access(flags: UInt32) -> DriveAccess {
        flags & UInt32(MNT_RDONLY) == 0 ? .readWrite : .readOnly
    }

    // A network volume can hang on stat() when offline. Inspect the cached mount table instead.
    static func state(for settings: DriveSettings) throws -> DriveState {
        let n = getfsstat(nil, 0, MNT_NOWAIT)
        guard n >= 0 else { throw DriveError("无法读取已挂载的卷。") }
        var entries: [statfs] = Array(repeating: statfs(), count: Int(n) + 8)
        let capacity = Int32(entries.count * MemoryLayout<statfs>.stride)
        let count = getfsstat(&entries, capacity, MNT_NOWAIT)
        guard count >= 0, count < entries.count else { throw DriveError("无法确认挂载状态。") }
        let target = settings.mountPoint.path
        var result = DriveState.offline
        for entry in entries.prefix(Int(count)) {
            let path = string(entry.f_mntonname)
            let isWebDAV = string(entry.f_fstypename) == "webdav"
            let same = isWebDAV && matches(string(entry.f_mntfromname), settings: settings)
            if path == target {
                return same && entry.f_owner == getuid() ? .mounted(access(flags: entry.f_flags)) : .occupied
            }
            if same { result = .elsewhere }
        }
        return result
    }

    private static func string<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
    }

    static func matches(_ source: String, settings: DriveSettings) -> Bool {
        var candidate = settings
        candidate.address = source
        return (try? candidate.validated().address) == settings.address
    }

    static func prepareFolder(_ url: URL) throws {
        let path = url.path
        if mkdir(path, 0o700) != 0 && errno != EEXIST {
            throw DriveError("无法创建桌面目录，请检查 Miku Tools 的桌面文件夹权限。")
        }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid(), info.st_mode & 0o022 == 0,
              let files = try? FileManager.default.contentsOfDirectory(atPath: path), files.isEmpty else {
            throw DriveError("桌面目录已被占用、不是空目录或权限不合适。请换一个名称。")
        }
    }

    static func arguments(for config: DriveSettings) -> [String] {
        let access = config.access == .readOnly ? "rdonly" : "rw"
        return ["/sbin/mount_webdav", "-s", "-S", "-a", "7", "-v", config.volumeName,
                "-o", "\(access),nodev,noexec,nosuid", config.address, config.mountPoint.path]
    }

    static func mount(_ settings: DriveSettings, interactive: Bool, login: DriveLogin? = nil) throws {
        let config = try settings.validated()
        guard try state(for: config) == .offline else { return }
        let login = try login ?? DriveKeychain.read(for: config, interactive: interactive)
        try login.check(for: config)
        try prepareFolder(config.mountPoint)
        let file = try authenticationFile(login)
        defer { fclose(file) }
        try run(arguments(for: config), input: fileno(file))
        guard case .mounted(let actual) = try state(for: config) else {
            throw DriveError("未能确认网盘已经挂载。")
        }
        if config.access == .readOnly && actual == .readWrite {
            do { try eject(config) } catch {
                throw DriveError("只读限制未生效，当前卷仍可写。请关闭使用中的文件并推出网盘。")
            }
            throw DriveError("系统未应用只读限制，已推出网盘。")
        }
    }

    static func eject(_ settings: DriveSettings) throws {
        let config = try settings.validated()
        guard try state(for: config).isMounted else { throw DriveError("没有找到本应用挂载的网盘。") }
        try run(["/sbin/umount", config.mountPoint.path], input: nil)
    }

    // Apple's mount_webdav -a rewinds the descriptor. tmpfile is unlinked before
    // writing and contains five fields with big-endian byte counts, like WebDAVPlugin.
    static func authenticationFile(_ login: DriveLogin) throws -> UnsafeMutablePointer<FILE> {
        let error = DriveError("无法安全传递网盘登录信息。")
        guard let file = tmpfile() else { throw error }
        let fd = fileno(file)
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_nlink == 0, st.st_uid == getuid(), fchmod(fd, 0o600) == 0,
              fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else {
            fclose(file)
            throw error
        }
        var data = Data()
        for field in [login.username, login.password, "", "", ""] {
            var length = UInt32(field.utf8.count).bigEndian
            withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
            data.append(contentsOf: field.utf8)
        }
        let bytes = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        guard bytes == data.count, lseek(fd, 0, SEEK_SET) == 0 else {
            fclose(file)
            throw error
        }
        return file
    }

    private static func run(_ arguments: [String], input: Int32?) throws {
        let failed = DriveError(input == nil ? "无法推出网盘，请先关闭正在使用的文件。" : "挂载失败，请检查网络、登录信息和桌面权限。")
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw failed }
        defer { posix_spawn_file_actions_destroy(&actions) }
        if let input, posix_spawn_file_actions_adddup2(&actions, input, 7) != 0 { throw failed }
        var argv = arguments.map { strdup($0) }
        defer { argv.forEach { free($0) } }
        guard !argv.contains(where: { $0 == nil }) else { throw failed }
        argv.append(nil)
        var pid: pid_t = 0
        guard posix_spawn(&pid, arguments[0], &actions, nil, &argv, environ) == 0 else { throw failed }
        var status: Int32 = 0
        let deadline = ProcessInfo.processInfo.systemUptime + 40
        while true {
            let result = waitpid(pid, &status, WNOHANG)
            if result == pid {
                guard status == 0 else { throw failed }
                return
            }
            if result < 0 && errno != EINTR { throw failed }
            if ProcessInfo.processInfo.systemUptime > deadline {
                kill(pid, SIGTERM)
                DispatchQueue.global(qos: .utility).async { [pid] in
                    while waitpid(pid, nil, 0) < 0 && errno == EINTR {}
                }
                throw DriveError("系统操作超时，请检查网络连接。")
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }
}
