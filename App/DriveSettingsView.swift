import SwiftUI

struct DriveSettingsView: View {
    @ObservedObject var drive: DriveController
    @State private var draft: DriveSettings
    @State private var username = ""
    @State private var password = ""
    @State private var confirmForget = false

    init(drive: DriveController) {
        self.drive = drive
        _draft = State(initialValue: drive.settings ?? DriveSettings())
    }

    private var savedLogin: Bool {
        guard let saved = drive.settings, let normalized = try? draft.validated() else { return false }
        return saved.address == normalized.address
    }

    private var changed: Bool {
        drive.settings != draft || !username.isEmpty || !password.isEmpty
    }

    private var remount: Bool { drive.state.needsRemount(for: draft.access) }

    private var saveTitle: String {
        if remount { return changed ? "保存并重新挂载" : "重新挂载" }
        return drive.state == .offline ? "保存并挂载" : "保存设置"
    }

    private var status: String {
        if let operation = drive.operation { return operation }
        if drive.settings == nil { return "未配置" }
        switch drive.state {
        case .mounted(let access): return "已挂载 · \(access.title)"
        case .offline: return "未挂载"
        case .elsewhere: return "已在其他位置挂载"
        case .occupied: return "目录已占用"
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "externaldrive.connected.to.line.below.fill")
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Color.blue.gradient, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text("WebDAV 网盘").font(.title2.weight(.semibold))
                    HStack(spacing: 6) {
                        if drive.operation != nil {
                            ProgressView().controlSize(.small)
                        } else {
                            Circle().fill(drive.state.isMounted ? Color.green : Color.secondary).frame(width: 7, height: 7)
                        }
                        Text(status).foregroundStyle(.secondary)
                    }.font(.callout)
                }
                Spacer()
                if drive.state.isMounted, let settings = drive.settings {
                    Button("在访达中打开") { NSWorkspace.shared.open(settings.mountPoint) }
                    Button(action: drive.eject) { Label("推出", systemImage: "eject").labelStyle(.iconOnly) }
                        .help("推出并暂停自动重连")
                }
            }

            section {
                row("服务器地址") {
                    TextField("https://example.com/dav/", text: $draft.address)
                        .textContentType(.URL)
                }
                Divider()
                row("账号") {
                    TextField(savedLogin ? "已存入钥匙串" : "WebDAV 用户名", text: $username)
                        .autocorrectionDisabled()
                }
                Divider()
                row("密码") { SecureField(savedLogin ? "保留原密码请将账号和密码都留空" : "WebDAV 密码", text: $password) }
            }
            .disabled(drive.state.isMounted)
            .accessibilityElement(children: .contain)

            section {
                row("桌面目录") {
                    TextField("目录名", text: $draft.folder).disabled(drive.state.isMounted)
                }
                Divider()
                row("访达显示名称") {
                    TextField("显示名称", text: $draft.volumeName).disabled(drive.state.isMounted)
                }
                Divider()
                row("挂载权限") {
                    Toggle("读取", isOn: .constant(true))
                        .disabled(true)
                        .help("挂载网盘必须允许读取")
                    Toggle("写入", isOn: Binding(
                        get: { draft.access == .readWrite },
                        set: { draft.access = $0 ? .readWrite : .readOnly }
                    ))
                    .help("取消勾选即以只读方式挂载")
                    Text("含新建、修改和删除").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                }
                .toggleStyle(.checkbox)
            }

            section {
                toggle("Miku Tools 启动时挂载", isOn: $draft.mountAtLaunch)
                Divider()
                toggle("断开后自动重连", isOn: $draft.reconnect)
            }

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: drive.error == nil ? "lock.fill" : "exclamationmark.triangle.fill")
                Text(hint).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .font(.callout)
            .foregroundStyle(drive.error == nil ? Color.secondary : Color.orange)

            HStack {
                if drive.settings != nil {
                    Button("忘记网盘…", role: .destructive) { confirmForget = true }
                        .disabled(drive.state.isMounted)
                }
                Spacer()
                if !changed && drive.state == .offline {
                    Button("挂载") { drive.mount() }.keyboardShortcut(.defaultAction)
                } else {
                    Button(saveTitle) {
                        drive.save(draft, username: username, password: password, allowRemount: remount)
                        password = ""
                    }
                    .disabled((!changed && !remount) || draft.address.isEmpty)
                    .keyboardShortcut(.defaultAction)
                }
            }.controlSize(.large)
        }
        .padding(24)
        .frame(width: 530)
        .fixedSize(horizontal: false, vertical: true)
        .textFieldStyle(.plain)
        .disabled(drive.operation != nil)
        .onReceive(drive.$settings) { settings in
            draft = settings ?? DriveSettings()
            username = ""
            password = ""
        }
        .alert("忘记此网盘？", isPresented: $confirmForget) {
            Button("取消", role: .cancel) {}
            Button("忘记网盘", role: .destructive, action: drive.forget)
        } message: {
            Text("移除本应用保存的设置和钥匙串登录信息，保留网盘文件。")
        }
    }

    private var hint: String {
        if let error = drive.error { return error }
        switch drive.state {
        case .elsewhere: return "这个地址已挂载。先在访达推出原卷，再挂载到桌面。"
        case .occupied: return "目标位置已有其他卷。请更换桌面目录名。"
        case .mounted(let current):
            if remount {
                if !changed && current == .readOnly {
                    return "已请求读写，系统实际按只读挂载。请检查服务器的写入权限和文件锁支持。"
                }
                return "切换为\(draft.access.title)会先推出网盘再重新挂载，请先关闭正在使用的文件。"
            }
            return current == .readOnly ? "此 Mac 只能读取网盘。勾选写入后重新挂载即可请求读写。"
                : "此 Mac 以读写方式挂载。能否上传、修改或删除文件仍取决于服务器权限。"
        case .offline: return "账号和密码保存在本机钥匙串。首次挂载时，请允许应用访问桌面。"
        }
    }

    private func row<Content: View>(_ name: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(name).frame(width: 92, alignment: .leading)
            content()
        }
        .frame(height: 36)
    }

    private func toggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack { Text(title); Spacer() }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .frame(height: 36)
    }

    private func section<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, 14)
            .padding(.vertical, 3)
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
    }
}
