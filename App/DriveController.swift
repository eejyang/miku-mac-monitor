import AppKit
import Combine

@MainActor
final class DriveController: ObservableObject {
    @Published private(set) var settings: DriveSettings?
    @Published private(set) var state = DriveState.offline
    @Published private(set) var operation: String?
    @Published private(set) var error: String?

    private let defaultsKey = "webdav.settings"
    private var retry = false
    private var timer: Timer?
    private var volumeChanges: AnyCancellable?

    init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode(DriveSettings.self, from: data) {
            settings = try? saved.validated()
        }
    }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        volumeChanges = center.publisher(for: NSWorkspace.didMountNotification)
            .merge(with: center.publisher(for: NSWorkspace.didUnmountNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                if self?.operation == nil { self?.refresh() }
            }
        refresh()
        if settings?.mountAtLaunch == true && state == .offline { mount(interactive: false) }
        updateTimer()
    }

    private func updateTimer() {
        timer?.invalidate()
        timer = nil
        guard settings != nil else { return }
        let poll = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.operation == nil else { return }
                self.refresh()
                if self.retry && self.state == .offline { self.mount(interactive: false) }
            }
        }
        poll.tolerance = 3
        RunLoop.main.add(poll, forMode: .common)
        timer = poll
    }

    func refresh() {
        guard let settings else {
            state = .offline
            return
        }
        do {
            state = try WebDAVMount.state(for: settings)
            if state.isMounted { retry = settings.reconnect }
        } catch {
            state = .occupied
            self.error = error.localizedDescription
        }
    }

    func save(_ draft: DriveSettings, username: String, password: String, allowRemount: Bool) {
        guard operation == nil else { return }
        let config: DriveSettings
        do { config = try draft.validated() } catch {
            self.error = error.localizedDescription
            return
        }
        refresh()
        let reuse = username.isEmpty && password.isEmpty && settings?.address == config.address
        if state.isMounted && (settings?.address != config.address || settings?.folder != config.folder ||
                                settings?.volumeName != config.volumeName || !reuse) {
            error = "请先推出当前网盘，再修改连接或挂载信息。"
            return
        }
        let remount = state.needsRemount(for: config.access)
        guard !remount || allowRemount else {
            error = "挂载状态已变化。请确认权限后重新挂载。"
            return
        }
        error = nil
        operation = "正在保存"
        Task {
            defer { operation = nil }
            do {
                let data = try JSONEncoder().encode(config)
                var preparedLogin: DriveLogin?
                if remount {
                    // Check that we can reconnect before attempting a normal (never forced)
                    // eject. A busy volume keeps both its current mount and saved policy.
                    operation = "正在重新挂载"
                    preparedLogin = try await Task.detached {
                        let login = try DriveKeychain.read(for: config, interactive: true)
                        try WebDAVMount.eject(config)
                        return login
                    }.value
                }
                if !reuse {
                    let login = DriveLogin(address: config.address, username: username, password: password)
                    try login.check(for: config)
                    operation = "正在验证连接"
                    try await WebDAV.verify(config, login: login)
                    try await Task.detached { try DriveKeychain.save(login) }.value
                    preparedLogin = login
                }
                UserDefaults.standard.set(data, forKey: defaultsKey)
                settings = config
                retry = false
                refresh()
                updateTimer()
                if state == .offline {
                    await performMount(config, interactive: true, login: preparedLogin)
                }
            } catch {
                refresh()
                self.error = error.localizedDescription
            }
        }
    }

    func mount(interactive: Bool = true) {
        guard operation == nil, let settings else { return }
        operation = "正在挂载"
        Task {
            defer { operation = nil }
            await performMount(settings, interactive: interactive)
        }
    }

    private func performMount(_ config: DriveSettings, interactive: Bool, login: DriveLogin? = nil) async {
        operation = "正在挂载"
        retry = config.reconnect
        error = nil
        do {
            try await Task.detached(priority: .utility) {
                try WebDAVMount.mount(config, interactive: interactive, login: login)
            }.value
        } catch { self.error = error.localizedDescription }
        refresh()
    }

    func eject() {
        guard operation == nil, let settings, state.isMounted else { return }
        operation = "正在推出"
        error = nil
        retry = false
        Task {
            defer { operation = nil }
            do {
                try await Task.detached { try WebDAVMount.eject(settings) }.value
            } catch { self.error = error.localizedDescription }
            refresh()
        }
    }

    func forget() {
        guard operation == nil else { return }
        refresh()
        guard !state.isMounted else { error = "请先推出网盘。"; return }
        operation = "正在移除设置"
        error = nil
        Task {
            defer { operation = nil }
            do {
                try await Task.detached { try DriveKeychain.delete() }.value
                UserDefaults.standard.removeObject(forKey: defaultsKey)
                settings = nil
                retry = false
                refresh()
                updateTimer()
            } catch { self.error = error.localizedDescription }
        }
    }
}
