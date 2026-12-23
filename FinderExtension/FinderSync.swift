import AppKit
import FinderSync
import UniformTypeIdentifiers

final class FinderSync: FIFinderSync {
    private var lastMenuKind = FIMenuKind.contextualMenuForItems
    private var menuURLs: [URL] = []
    private var icons: [String: NSImage] = [:]
    private var iconsLoaded = false

    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/", isDirectory: true)]
        preloadIcons()
    }

    private func preloadIcons() {
        // Finder waits for menu(for:) to return. Launch Services and Icon
        // Services must run outside that callback, including lazy image drawing.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let workspace = NSWorkspace.shared
            var icons: [String: NSImage] = [:]
            for opener in FinderOpener.allCases {
                guard let appURL = workspace.urlForApplication(withBundleIdentifier: opener.bundleID) else { continue }
                icons[opener.rawValue] = Self.menuIcon(Self.applicationIcon(at: appURL))
            }
            if let copyPathIcon = Bundle.main.url(forResource: FinderCopyPath.iconResource, withExtension: "svg")
                .flatMap({ NSImage(contentsOf: $0) }) {
                icons[FinderCopyPath.key] = Self.menuIcon(copyPathIcon)
            } else if let symbol = NSImage(systemSymbolName: FinderCopyPath.symbol, accessibilityDescription: FinderCopyPath.title) {
                let icon = Self.menuIcon(symbol)
                icon.isTemplate = true
                icons[FinderCopyPath.key] = icon
            }
            for type in NewFileType.allCases {
                let contentType = UTType(filenameExtension: type.rawValue) ?? .data
                icons[type.rawValue] = Self.menuIcon(workspace.icon(for: contentType))
            }
            let newFileIcon = Bundle.main.url(forResource: "new-file2", withExtension: "svg")
                .flatMap { NSImage(contentsOf: $0) }
            icons["new-file"] = Self.menuIcon(newFileIcon ?? workspace.icon(for: .folder))
            DispatchQueue.main.async { [weak self] in
                self?.icons = icons
                self?.iconsLoaded = true
            }
        }
    }

    private static func applicationIcon(at appURL: URL) -> NSImage {
        // Read the installed app's original artwork. Workspace icons may include
        // a system-added frame that looks heavy at menu size.
        if let bundle = Bundle(url: appURL),
           let name = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
           let iconURL = bundle.url(forResource: name, withExtension: nil)
                ?? bundle.url(forResource: name, withExtension: "icns"),
           let image = NSImage(contentsOf: iconURL) {
            return image
        }
        return NSWorkspace.shared.icon(forFile: appURL.path)
    }

    private static func menuIcon(_ source: NSImage) -> NSImage {
        // Cache a rendered 16 pt / 2x icon so sending the menu to Finder
        // doesn't defer icon-service work until the user right-clicks.
        let size = NSSize(width: 16, height: 16)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                           isPlanar: false, colorSpaceName: .deviceRGB,
                                           bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            source.size = size
            return source
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        source.draw(in: NSRect(x: 0, y: 0, width: 32, height: 32),
                    from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        bitmap.size = size
        let icon = NSImage(size: size)
        icon.addRepresentation(bitmap)
        return icon
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind != .toolbarItemMenu else { return nil }
        lastMenuKind = menuKind
        let controller = FIFinderSyncController.default()
        let urls: [URL]
        if menuKind == .contextualMenuForItems,
           let selected = controller.selectedItemURLs(), !selected.isEmpty {
            urls = selected
        } else if let target = controller.targetedURL() {
            // Background and sidebar menus must not reuse an unrelated selection.
            urls = [target]
        } else {
            return nil
        }
        menuURLs = urls.filter(\.isFileURL)
        guard !menuURLs.isEmpty else { return nil }
        let preferences = FinderMenuPreferences.read()
        let menu = NSMenu()
        menu.autoenablesItems = false
        for opener in preferences.openers {
            let action: Selector
            switch opener {
            case .vscode: action = #selector(openInVSCode(_:))
            case .cursor: action = #selector(openInCursor(_:))
            case .iterm: action = #selector(openInITerm(_:))
            }
            let item = makeItem(opener.title, key: opener.rawValue, action: action)
            item.isEnabled = !iconsLoaded || item.image != nil
            menu.addItem(item)
        }
        if !preferences.hidden.contains(FinderCopyPath.key) {
            menu.addItem(makeItem(FinderCopyPath.title, key: FinderCopyPath.key, action: #selector(copyPath(_:))))
        }
        if menuURLs.count == 1, !preferences.fileTypes.isEmpty {
            let parent = NSMenuItem(title: "新建文件", action: nil, keyEquivalent: "")
            parent.image = icons["new-file"]
            let submenu = NSMenu(title: parent.title)
            submenu.autoenablesItems = false
            for type in preferences.fileTypes {
                let action: Selector
                switch type {
                case .docx: action = #selector(newWord(_:))
                case .xlsx: action = #selector(newExcel(_:))
                case .pptx: action = #selector(newPresentation(_:))
                case .pdf: action = #selector(newPDF(_:))
                }
                submenu.addItem(makeItem(type.menuTitle, key: type.rawValue, action: action))
            }
            parent.submenu = submenu
            menu.addItem(parent)
        }
        return menu.items.isEmpty ? nil : menu
    }

    private func makeItem(_ title: String, key: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = icons[key]
        return item
    }

    private func actionURLs() -> [URL] {
        // Finder copies menu items across processes. representedObject isn't
        // preserved, so ask Finder for the live selection in the action itself.
        let controller = FIFinderSyncController.default()
        if lastMenuKind == .contextualMenuForItems,
           let selected = controller.selectedItemURLs(), !selected.isEmpty {
            return selected
        }
        if let target = controller.targetedURL() { return [target] }
        return menuURLs
    }

    // Separate selectors survive Finder's cross-process menu copy.
    @objc private func openInVSCode(_ sender: NSMenuItem) { open(.vscode) }
    @objc private func openInCursor(_ sender: NSMenuItem) { open(.cursor) }
    @objc private func openInITerm(_ sender: NSMenuItem) { open(.iterm) }
    @objc private func newWord(_ sender: NSMenuItem) { create(.docx) }
    @objc private func newExcel(_ sender: NSMenuItem) { create(.xlsx) }
    @objc private func newPresentation(_ sender: NSMenuItem) { create(.pptx) }
    @objc private func newPDF(_ sender: NSMenuItem) { create(.pdf) }

    @objc private func copyPath(_ sender: NSMenuItem) {
        // Keep the targets of the original right-click, including a folder's background.
        let paths = menuURLs.map(\.path).joined(separator: "\n")
        guard !paths.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if !pasteboard.setString(paths, forType: .string) { NSSound.beep() }
    }

    private func open(_ opener: FinderOpener) {
        guard let request = opener.request(for: actionURLs()) else { return }
        sendToApp(request)
    }

    private func create(_ type: NewFileType) {
        guard menuURLs.count == 1, let target = menuURLs.first else { return }
        do {
            guard let inbox = NewFileRequest.inbox else { throw CocoaError(.fileWriteNoPermission) }
            let request = try NewFileRequest(type: type, target: target).enqueue(in: inbox)
            sendToApp(request)
        } catch {
            showError("无法向 Miku Tools 请求新建文件", error: error)
        }
    }

    private func sendToApp(_ request: URL) {
        // Target the containing app explicitly so the URL handler works even
        // when this build has not yet been registered with Launch Services.
        let appURL = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open([request], withApplicationAt: appURL, configuration: configuration) { _, error in
            if let error {
                if request.host == "new-file", let inbox = NewFileRequest.inbox {
                    _ = NewFileRequest.consume(request, in: inbox)
                }
                self.showError("无法将请求交给 Miku Tools", error: error)
            }
        }
    }

    private func showError(_ message: String, error: Error) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = message
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
        }
    }
}
