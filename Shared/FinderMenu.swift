import Foundation

enum FinderOpener: String, CaseIterable {
    case vscode = "open-vscode"
    case cursor = "open-cursor"
    case iterm = "open-iterm"

    var name: String {
        switch self {
        case .vscode: return "VS Code"
        case .cursor: return "Cursor"
        case .iterm: return "iTerm2"
        }
    }

    var bundleID: String {
        switch self {
        case .vscode: return "com.microsoft.VSCode"
        case .cursor: return "com.todesktop.230313mzl4w4u92"
        case .iterm: return "com.googlecode.iterm2"
        }
    }

    var title: String { "在 \(name) 中打开" }

    func request(for urls: [URL]) -> URL? {
        let paths = urls.filter(\.isFileURL).map { URLQueryItem(name: "path", value: $0.path) }
        guard !paths.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "mac-tools"
        components.host = rawValue
        components.queryItems = paths
        return components.url
    }
}

enum FinderCopyPath {
    static let key = "copy-path"
    static let title = "复制路径"
    static let iconResource = "copy-path"
    static let symbol = "doc.on.doc"
}

enum NewFileType: String, CaseIterable, Codable {
    case docx, xlsx, pptx, pdf

    var name: String {
        switch self {
        case .docx: return "Word 文档"
        case .xlsx: return "Excel 表格"
        case .pptx: return "PPT 文稿"
        case .pdf: return "PDF 文档"
        }
    }

    var menuTitle: String { "\(name) (.\(rawValue))" }
}

struct FinderMenuPreferences: Equatable {
    private static let key = "hiddenFinderMenuItems"
    var hidden = Set<String>()

    var openers: [FinderOpener] { FinderOpener.allCases.filter { !hidden.contains($0.rawValue) } }
    var fileTypes: [NewFileType] { NewFileType.allCases.filter { !hidden.contains($0.rawValue) } }

    static func read(from defaults: UserDefaults? = AppGroup.defaults) -> Self {
        Self(hidden: Set(defaults?.stringArray(forKey: key) ?? []))
    }

    func save(to defaults: UserDefaults? = AppGroup.defaults) {
        defaults?.set(hidden.sorted(), forKey: Self.key)
        defaults?.synchronize()
    }
}

// A public URL alone must never authorize a file write. The extension deposits
// a short-lived request in the shared container and sends only its random ID.
struct NewFileRequest: Codable {
    let type: NewFileType
    let target: URL
    var date = Date()

    static var inbox: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)?
            .appendingPathComponent("Library/Caches/FinderRequests", isDirectory: true)
    }

    func enqueue(in folder: URL) throws -> URL {
        let id = UUID().uuidString
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try PropertyListEncoder().encode(self).write(to: folder.appendingPathComponent(id), options: .withoutOverwriting)
        return URL(string: "mac-tools://new-file/\(id)")!
    }

    static func consume(_ url: URL, in folder: URL) -> Self? {
        guard url.scheme == "mac-tools", url.host == "new-file",
              let id = UUID(uuidString: url.lastPathComponent),
              url.absoluteString == "mac-tools://new-file/\(id.uuidString)" else { return nil }
        let file = folder.appendingPathComponent(id.uuidString)
        guard let data = try? Data(contentsOf: file),
              (try? FileManager.default.removeItem(at: file)) != nil,
              let request = try? PropertyListDecoder().decode(Self.self, from: data),
              request.target.isFileURL, abs(request.date.timeIntervalSinceNow) < 60 else { return nil }
        return request
    }
}
