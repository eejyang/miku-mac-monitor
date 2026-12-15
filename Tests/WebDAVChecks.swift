// Standalone checks. No server, user credentials or admin privileges required.
// swiftc -parse-as-library App/WebDAV*.swift Tests/WebDAVChecks.swift -o /tmp/miku-dav-checks
import Foundation
import Darwin

@main
enum WebDAVChecks {
    static func rejects<T>(_ work: () throws -> T) {
        do {
            _ = try work()
            fatalError("Expected validation to fail")
        } catch {}
    }

    static func main() throws {
        let config = try DriveSettings(address: "HTTPS://EXAMPLE.ORG:443/dav", volumeName: "我的网盘").validated()
        precondition(config.address == "https://example.org/dav/")
        precondition(config.mountPoint.lastPathComponent == config.folder)
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        precondition(config.mountPoint.deletingLastPathComponent().path == desktop.path)
        let renamed = try DriveSettings(address: config.address, folder: "资料", volumeName: "网盘").validated()
        precondition(renamed.mountPoint.path == desktop.appendingPathComponent("资料", isDirectory: true).path)
        precondition(WebDAVMount.matches("https://example.org/dav", settings: config))
        precondition(!WebDAVMount.matches("https://example.org/dav2", settings: config))

        precondition(config.access == .readOnly)
        let legacy = Data(#"{"address":"https://example.org/dav/","folder":"资料","volumeName":"云盘","mountAtLaunch":false,"reconnect":true}"#.utf8)
        let migrated = try JSONDecoder().decode(DriveSettings.self, from: legacy)
        precondition(migrated.access == .readWrite && !migrated.mountAtLaunch && migrated.reconnect)
        precondition(migrated.folder == "资料" && migrated.volumeName == "云盘")
        let invalid = String(decoding: legacy, as: UTF8.self).dropLast() + #","access":"unknown"}"#
        rejects { try JSONDecoder().decode(DriveSettings.self, from: Data(invalid.utf8)) }
        for access in [DriveAccess.readOnly, .readWrite] {
            var policy = config
            policy.access = access
            let savedPolicy = try JSONEncoder().encode(policy)
            let restored = try JSONDecoder().decode(DriveSettings.self, from: savedPolicy).validated()
            precondition(restored == policy)
            let args = WebDAVMount.arguments(for: restored)
            let options = args[args.firstIndex(of: "-o")! + 1]
            precondition(options == (access == .readOnly ? "rdonly,nodev,noexec,nosuid" : "rw,nodev,noexec,nosuid"))
            precondition(args.suffix(2) == [config.address, config.mountPoint.path])
            let mounted = DriveState.mounted(access)
            precondition(mounted.isMounted && !mounted.needsRemount(for: access))
            precondition(mounted.needsRemount(for: access == .readOnly ? .readWrite : .readOnly))
            for state in [DriveState.offline, .occupied, .elsewhere] {
                precondition(!state.isMounted && !state.needsRemount(for: access))
            }
        }
        let baseFlags = UInt32(MNT_NODEV | MNT_NOEXEC | MNT_NOSUID)
        precondition(WebDAVMount.access(flags: baseFlags) == .readWrite)
        precondition(WebDAVMount.access(flags: baseFlags | UInt32(MNT_RDONLY)) == .readOnly)

        for address in ["http://example.org/", "https://user@example.org/", "https:///dav/",
                        "https://example.org/?q", "https://example.org/#fragment", "https://example.org:0/",
                        "https://example.org:65536/", "https://example.org/%00", "file:///tmp/"] {
            rejects { try DriveSettings(address: address).validated() }
        }
        for name in ["", "  ", "..", "../other", "a/b", ".", ".hidden", "-o", "a:b", "a,b", "a\nb"] {
            rejects { try DriveSettings(address: config.address, folder: name).validated() }
            rejects { try DriveSettings(address: config.address, volumeName: name).validated() }
        }

        let login = DriveLogin(address: config.address, username: UUID().uuidString, password: UUID().uuidString)
        try login.check(for: config)
        rejects { try login.check(for: DriveSettings(address: "https://other.example.org/")) }
        let saved = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
        precondition(!saved.contains(login.username) && !saved.contains(login.password))

        let file = try WebDAVMount.authenticationFile(login)
        defer { fclose(file) }
        var info = stat()
        precondition(fstat(fileno(file), &info) == 0 && info.st_nlink == 0 && info.st_mode & 0o777 == 0o600)
        let reader = FileHandle(fileDescriptor: fileno(file), closeOnDealloc: false)
        for field in [login.username, login.password, "", "", ""] {
            let size = try reader.read(upToCount: 4)!.reduce(0) { ($0 << 8) | Int($1) }
            precondition(size == field.utf8.count)
            if size > 0 {
                let data = try reader.read(upToCount: size)
                precondition(data == Data(field.utf8))
            }
        }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let folder = root.appendingPathComponent("volume", isDirectory: true)
        try WebDAVMount.prepareFolder(folder)
        try WebDAVMount.prepareFolder(folder)
        let link = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: link, withDestinationURL: folder)
        rejects { try WebDAVMount.prepareFolder(link) }
        let document = folder.appendingPathComponent("existing")
        try Data([7]).write(to: document)
        rejects { try WebDAVMount.prepareFolder(folder) }
        let preserved = try Data(contentsOf: document)
        precondition(preserved == Data([7]))
        print("WebDAV checks passed")
    }
}
