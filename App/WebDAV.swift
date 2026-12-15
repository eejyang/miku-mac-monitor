import Foundation
import LocalAuthentication
import Security

struct DriveError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum DriveAccess: String, Codable, Sendable {
    case readOnly, readWrite

    var title: String { self == .readOnly ? "只读" : "读写" }
}

// Only these non-secret preferences are written to the main app's defaults.
struct DriveSettings: Codable, Equatable, Sendable {
    var address = ""
    var folder = "cloud"
    var volumeName = "cloud"
    var mountAtLaunch = true
    var reconnect = true
    var access = DriveAccess.readOnly

    var desktop: URL {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }
    var mountPoint: URL { desktop.appendingPathComponent(folder, isDirectory: true) }

    func validated() throws -> Self {
        var result = self
        let trim = CharacterSet.whitespacesAndNewlines
        let input = address.trimmingCharacters(in: trim)
        guard var parts = URLComponents(string: input), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, (1...65535).contains(parts.port ?? 443),
              !input.contains("\\"), !parts.path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw DriveError("请输入完整的 HTTPS 地址，地址中不能包含账号、密码、查询参数或片段。") }
        parts.scheme = "https"
        parts.host = host.lowercased()
        if parts.port == 443 { parts.port = nil }
        if !parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath += "/" }
        guard let url = parts.url, url.absoluteString.utf8.count < 1024 else {
            throw DriveError("请检查 WebDAV 地址。")
        }
        result.address = url.absoluteString
        result.folder = folder.trimmingCharacters(in: trim).precomposedStringWithCanonicalMapping
        result.volumeName = volumeName.trimmingCharacters(in: trim).precomposedStringWithCanonicalMapping
        for value in [result.folder, result.volumeName] {
            let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:,\\"))
            guard !value.isEmpty, value.utf8.count <= 128, !value.hasPrefix("."),
                  !value.hasPrefix("-"), value.rangeOfCharacter(from: invalid) == nil else {
                throw DriveError("请使用简短的目录名和显示名称，避免斜杠、冒号、逗号或以点、短横线开头。")
            }
        }
        return result
    }
}

extension DriveSettings {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        address = try values.decode(String.self, forKey: .address)
        folder = try values.decode(String.self, forKey: .folder)
        volumeName = try values.decode(String.self, forKey: .volumeName)
        mountAtLaunch = try values.decode(Bool.self, forKey: .mountAtLaunch)
        reconnect = try values.decode(Bool.self, forKey: .reconnect)
        // Before 1.15 the app always requested a writable mount. Preserve that
        // behavior only for legacy records. New connections start read-only.
        access = values.contains(.access) ? try values.decode(DriveAccess.self, forKey: .access) : .readWrite
    }
}

struct DriveLogin: Codable, Sendable {
    let address: String
    let username: String
    let password: String

    func check(for settings: DriveSettings) throws {
        guard address == settings.address, !username.isEmpty, !password.isEmpty,
              !username.contains(":"), !username.contains("\0"), !password.contains("\0"),
              username.utf8.count <= 255, password.utf8.count <= 1024 else {
            throw DriveError("请为当前地址填写有效的账号和密码。")
        }
    }
}

// Keep both fields inside the protected payload. Never forward a saved login to an edited URL.
enum DriveKeychain {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "local.mac-tools") + ".webdav",
         kSecAttrAccount as String: "WebDAV"]
    }

    static func read(for settings: DriveSettings, interactive: Bool) throws -> DriveLogin {
        var request = query
        request[kSecReturnData as String] = true
        if !interactive {
            let context = LAContext()
            context.interactionNotAllowed = true
            request[kSecUseAuthenticationContext as String] = context
        }
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data,
              let login = try? JSONDecoder().decode(DriveLogin.self, from: data) else {
            throw DriveError("无法读取钥匙串。请解锁后手动挂载，或重新填写账号和密码。")
        }
        try login.check(for: settings)
        return login
    }

    static func save(_ login: DriveLogin) throws {
        let values: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(login),
                                     kSecAttrLabel as String: "Miku Tools · WebDAV"]
        let record = query.merging(values) { _, new in new }
        var status = SecItemAdd(record as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        }
        guard status == errSecSuccess else { throw DriveError("登录信息未能保存到钥匙串。") }
    }

    static func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DriveError("无法移除钥匙串中的网盘登录信息。")
        }
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum WebDAV {
    static func verify(_ settings: DriveSettings, login: DriveLogin) async throws {
        let config = try settings.validated()
        try login.check(for: config)
        guard let url = URL(string: config.address) else { throw DriveError("无法解析地址。") }
        var request = URLRequest(url: url)
        request.httpMethod = "PROPFIND"
        request.setValue("0", forHTTPHeaderField: "Depth")
        let auth = Data("\(login.username):\(login.password)".utf8).base64EncodedString()
        request.setValue("Basic \(auth)", forHTTPHeaderField: "Authorization")
        let options = URLSessionConfiguration.ephemeral
        options.urlCredentialStorage = nil
        options.httpShouldSetCookies = false
        options.urlCache = nil
        options.timeoutIntervalForResource = 15
        let session = URLSession(configuration: options, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let response: URLResponse
        do {
            (_, response) = try await session.bytes(for: request)
        } catch {
            throw DriveError("无法连接服务器，请检查网络、地址和 HTTPS 证书。")
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 207: return
        case 401, 403: throw DriveError("登录失败，请检查账号、密码和 WebDAV 权限。")
        case 300..<400: throw DriveError("服务器要求跳转，请直接填写最终的 WebDAV 地址。")
        default: throw DriveError("该地址没有返回 WebDAV 目录，请检查服务器路径。")
        }
    }
}
