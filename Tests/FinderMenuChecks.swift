// swiftc -parse-as-library Shared/*.swift App/NewFileCreator.swift Tests/FinderMenuChecks.swift -o /tmp/miku-finder-checks
import Foundation
import CoreGraphics

@main
enum FinderMenuChecks {
    static func main() throws {
        let suite = "test.miku.finder.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var prefs = FinderMenuPreferences.read(from: defaults)
        precondition(prefs.openers == [.vscode, .cursor, .iterm])
        precondition(prefs.fileTypes == [.docx, .xlsx, .pptx, .pdf])
        prefs.hidden = ["open-cursor", "pdf"]
        prefs.save(to: defaults)
        precondition(FinderMenuPreferences.read(from: defaults) == prefs)
        precondition(prefs.openers == [.vscode, .iterm] && prefs.fileTypes == [.docx, .xlsx, .pptx])
        prefs.hidden.formUnion(NewFileType.allCases.map(\.rawValue))
        precondition(prefs.fileTypes.isEmpty)

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let inbox = root.appendingPathComponent("Inbox", isDirectory: true)
        let folder = root.appendingPathComponent("目录 #1 & 2 + %20", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let selected = folder.appendingPathComponent("a ?x=1&你好.txt")
        try Data([42]).write(to: selected)
        for opener in FinderOpener.allCases {
            let url = opener.request(for: [selected, folder])!
            precondition(url.host == opener.rawValue)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            precondition(items.compactMap(\.value) == [selected.path, folder.path])
        }

        let templates = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "App/Templates",
                            isDirectory: true)
        for type in NewFileType.allCases {
            let request = NewFileRequest(type: type, target: folder)
            let ticket = try request.enqueue(in: inbox)
            precondition(!ticket.absoluteString.contains("path"))
            let fake = URL(string: ticket.absoluteString + "?path=/tmp")!
            precondition(NewFileRequest.consume(fake, in: inbox) == nil)
            let consumed = NewFileRequest.consume(ticket, in: inbox)!
            precondition(consumed.type == type && consumed.target == folder)
            precondition(NewFileRequest.consume(ticket, in: inbox) == nil)
            let created = try NewFileCreator.create(consumed, templates: templates)
            precondition(created.lastPathComponent == "空白.\(type.rawValue)")
            precondition(created.deletingLastPathComponent() == folder && created.pathExtension == type.rawValue)
            let bytes = try Data(contentsOf: created)
            precondition(!bytes.isEmpty)
            if type == .pdf {
                precondition(CGPDFDocument(created as CFURL)?.numberOfPages == 1)
            } else {
                precondition(bytes.starts(with: [0x50, 0x4b, 3, 4]))
            }
            try Data([12, 13]).write(to: created)
            let sibling = try NewFileCreator.create(NewFileRequest(type: type, target: selected), templates: templates)
            precondition(sibling.deletingLastPathComponent() == folder)
            precondition(sibling.lastPathComponent == "空白2.\(type.rawValue)")
            let original = try Data(contentsOf: created)
            let second = try Data(contentsOf: sibling)
            precondition(original == Data([12, 13]) && second == bytes)
        }

        let link = folder.appendingPathComponent("空白3.pdf")
        let destination = root.appendingPathComponent("never-created.pdf")
        try fm.createSymbolicLink(at: link, withDestinationURL: destination)
        let next = try NewFileCreator.create(NewFileRequest(type: .pdf, target: folder), templates: templates)
        precondition(next.lastPathComponent == "空白4.pdf" && !fm.fileExists(atPath: destination.path))
        let expired = NewFileRequest(type: .docx, target: folder, date: Date(timeIntervalSinceNow: -120))
        let old = try expired.enqueue(in: inbox)
        precondition(NewFileRequest.consume(old, in: inbox) == nil)
        let pending = try fm.contentsOfDirectory(atPath: inbox.path)
        precondition(pending.isEmpty)
        print("Finder menu checks passed")
    }
}
