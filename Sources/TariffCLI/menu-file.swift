import Foundation
import Frame
import IO
import Readers
import Roots
import Tariffs

/// Reads a menu: a `.json` file as JSON, anything else as a frame file whose
/// bindings are the menu's fields (`let unit = "sessions"; let options = […];`).
///
/// A bare name (`pakketten`) is looked up in every root's
/// `.config/tariff/menus/`, your home first, then the shared roots
/// (`~/.config/roots.frame`), so a private copy shadows a shared one.
enum MenuFile {
    static let location = RootLocation([".config", "tariff", "menus"])

    static func load(
        _ reference: String
    ) throws -> Menu {
        let url = try resolve(reference)
        let source: String
        do {
            source = try TextFileReader(url).read().text
        } catch {
            throw CLIError.unreadable(url.path, String(describing: error))
        }
        if url.pathExtension.lowercased() == "json" {
            return try JSONDecoder().decode(Menu.self, from: Data(source.utf8))
        }
        return try Frame.decode(Menu.self, from: source, filePath: url.path)
    }

    /// A path as given, else a menu name through the roots.
    static func resolve(
        _ reference: String
    ) throws -> URL {
        let expanded = (reference as NSString).expandingTildeInPath
        let direct = URL(fileURLWithPath: expanded)
        if reference.contains("/") || FileSystem.default.exists(direct) {
            return direct
        }
        let roots = Roots.load()
        var evicted: [URL] = []
        for root in roots.roots {
            let folder = root.url(location)
            for name in names(for: reference) {
                let candidate = folder.appendingPathComponent(name)
                if FileSystem.default.exists(candidate) { return candidate }
                let placeholder = folder.appendingPathComponent(".\(name).icloud")
                if FileSystem.default.exists(placeholder) { evicted.append(candidate) }
            }
        }
        if let first = evicted.first {
            throw CLIError.unreadable(first.path, "not downloaded from iCloud; run brctl download '\(first.path)'")
        }
        throw CLIError.noSuchMenu(reference, roots.roots.map { $0.url(location).path })
    }

    private static func names(
        for reference: String
    ) -> [String] {
        let lowered = reference.lowercased()
        if lowered.hasSuffix(".frame") || lowered.hasSuffix(".json") { return [reference] }
        return [reference + ".frame", reference + ".json"]
    }

    /// Every root's menus, private first.
    static func list() -> [(root: Root, folder: URL, menus: [String], issues: [String])] {
        let roots = Roots.load()
        return roots.roots.map { root in
            let folder = root.url(location)
            let files = (try? FileSystem.default.directory.contents(folder)) ?? []
            let menus = files.map(\.lastPathComponent)
                .filter { !$0.hasPrefix(".") && ($0.hasSuffix(".frame") || $0.hasSuffix(".json")) }
                .sorted()
            return (root, folder, menus, RootFileIssues.scan(folder).descriptions)
        }
    }
}
