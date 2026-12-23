// swiftc -parse-as-library Shared/FinderMenu.swift FinderExtension/FinderSync.swift Tests/FinderExtensionChecks.swift -o /tmp/miku-extension-checks
import AppKit
import FinderSync

// Supply an isolated selection and defaults for the extension's real menu(for:) implementation.
enum AppGroup {
    static let identifier = "test.miku.finder." + UUID().uuidString
    static let defaults = UserDefaults(suiteName: identifier)
}
// Exercise the actual selector without replacing the user's clipboard.
enum NSPasteboard {
    static let general = AppKit.NSPasteboard.withUniqueName()
}

final class FIFinderSyncController {
    static let shared = FIFinderSyncController()
    static func `default`() -> FIFinderSyncController { shared }
    var directoryURLs: Set<URL> = []
    var selection: [URL]?
    var container: URL?
    func selectedItemURLs() -> [URL]? { selection }
    func targetedURL() -> URL? { container }
}

@main
enum MenuTest {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        defer { AppGroup.defaults?.removePersistentDomain(forName: AppGroup.identifier) }
        let clipboard = NSPasteboard.general
        defer { clipboard.releaseGlobally() }
        func checkCopyPath(_ menu: NSMenu, expected: String) {
            let item = menu.item(withTitle: "复制路径")!
            precondition(item.isEnabled && item.image != nil)
            let previous = clipboard.changeCount
            menu.performActionForItem(at: menu.index(of: item))
            precondition(clipboard.changeCount != previous)
            precondition(clipboard.string(forType: .string) == expected)
        }

        let ext = FinderSync()
        let controller = FIFinderSyncController.shared
        let folder = URL(fileURLWithPath: "/tmp", isDirectory: true)
        let first = folder.appendingPathComponent("你好 #1 & %20.txt", isDirectory: false)
        let second = folder.appendingPathComponent("目录 B", isDirectory: true)
        precondition(ext.menu(for: .toolbarItemMenu) == nil)
        precondition(ext.menu(for: .contextualMenuForContainer) == nil)
        controller.container = folder
        controller.selection = [first, second]
        let limit = Date(timeIntervalSinceNow: 3)
        while Date() < limit {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            if ext.menu(for: .contextualMenuForContainer)?.items.last?.image != nil { break }
        }
        let menu = ext.menu(for: .contextualMenuForContainer)!
        print(menu.items.map(\.title))
        precondition(menu.items.map(\.title) == ["在 VS Code 中打开", "在 Cursor 中打开", "在 iTerm2 中打开", "复制路径", "新建文件"])
        let documents = menu.items.last!.submenu!.items
        print(documents.map(\.title))
        precondition(documents.map(\.title) == ["Word 文档 (.docx)", "Excel 表格 (.xlsx)", "PPT 文稿 (.pptx)", "PDF 文档 (.pdf)"])
        let actions = menu.items.dropLast() + documents
        precondition(actions.allSatisfy { $0.target === ext && $0.action != nil && ext.responds(to: $0.action) })
        precondition(Set(actions.map { NSStringFromSelector($0.action!) }).count == 8)
        precondition(documents.allSatisfy { $0.isEnabled && $0.image != nil })
        for (opener, item) in zip(FinderOpener.allCases, menu.items) {
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: opener.bundleID) != nil
            precondition(item.isEnabled == installed && (item.image != nil) == installed)
        }
        checkCopyPath(menu, expected: "/tmp")
        let multiple = ext.menu(for: .contextualMenuForItems)!
        precondition(multiple.items.count == 4 && multiple.item(withTitle: "新建文件") == nil)
        checkCopyPath(multiple, expected: "/tmp/你好 #1 & %20.txt\n/tmp/目录 B")
        controller.selection = [first]
        let single = ext.menu(for: .contextualMenuForItems)!
        precondition(single.items.count == 5)
        controller.selection = nil
        checkCopyPath(single, expected: "/tmp/你好 #1 & %20.txt")
        controller.selection = [second]
        checkCopyPath(ext.menu(for: .contextualMenuForItems)!, expected: "/tmp/目录 B")
        var prefs = FinderMenuPreferences(hidden: ["open-cursor", "pdf"])
        prefs.save()
        let filtered = ext.menu(for: .contextualMenuForItems)!
        precondition(filtered.items.count == 4 && filtered.items.last?.submenu?.items.count == 3)
        precondition(!filtered.items.contains { $0.title.contains("Cursor") })
        prefs.hidden.insert(FinderCopyPath.key)
        prefs.save()
        precondition(ext.menu(for: .contextualMenuForItems)?.item(withTitle: "复制路径") == nil)
        prefs.hidden.formUnion(NewFileType.allCases.map(\.rawValue))
        prefs.save()
        precondition(ext.menu(for: .contextualMenuForContainer)?.items.count == 2)
        prefs.hidden.formUnion(FinderOpener.allCases.map(\.rawValue))
        prefs.save()
        precondition(ext.menu(for: .contextualMenuForContainer) == nil)
        prefs.hidden.remove(FinderCopyPath.key)
        prefs.save()
        let copyOnly = ext.menu(for: .contextualMenuForContainer)!
        precondition(copyOnly.items.count == 1)
        checkCopyPath(copyOnly, expected: "/tmp")
        print("All Finder menu layout, visibility and copy path checks passed")
    }
}
