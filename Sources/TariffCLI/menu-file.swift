import Foundation
import Frame
import Readers
import Tariffs

/// Reads a menu: a `.json` file as JSON, anything else as a frame file whose
/// bindings are the menu's fields (`let unit = "sessions"; let options = […];`).
enum MenuFile {
    static func load(
        _ path: String
    ) throws -> Menu {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let source: String
        do {
            source = try TextFileReader(url).read().text
        } catch {
            throw CLIError.unreadable(path, String(describing: error))
        }
        if url.pathExtension.lowercased() == "json" {
            return try JSONDecoder().decode(Menu.self, from: Data(source.utf8))
        }
        return try Frame.decode(Menu.self, from: source, filePath: url.path)
    }
}
