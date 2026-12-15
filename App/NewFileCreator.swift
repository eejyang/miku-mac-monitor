import Foundation

enum NewFileCreator {
    static func create(_ request: NewFileRequest, templates: URL? = Bundle.main.resourceURL?
        .appendingPathComponent("Templates", isDirectory: true)) throws -> URL {
        guard let templates else { throw CocoaError(.fileReadNoSuchFile) }
        let type = request.type
        let template = templates.appendingPathComponent("Blank").appendingPathExtension(type.rawValue)
        let contents = try Data(contentsOf: template)
        let target = request.target
        let values = try target.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        // Finder presents bundles (including .app directories) as files.
        let folder = values.isDirectory == true && values.isPackage != true
            ? target : target.deletingLastPathComponent()
        var number = 1
        while true {
            let name = number == 1 ? "空白" : "空白\(number)"
            let url = folder.appendingPathComponent(name, isDirectory: false)
                .appendingPathExtension(type.rawValue)
            do {
                // Exclusive creation also covers concurrent clicks and dangling symlinks.
                try contents.write(to: url, options: .withoutOverwriting)
                return url
            } catch CocoaError.fileWriteFileExists {
                number += 1
            }
        }
    }
}
