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
public enum MenuFile {
    public static let location = RootLocation([".config", "tariff", "menus"])

    public static func load(
        _ reference: String
    ) throws -> Menu {
        let url = try resolve(reference)
        let source: String
        do {
            source = try read(url)
        } catch {
            throw MenuFileError.unreadable(url.path, String(describing: error))
        }
        if url.pathExtension.lowercased() == "json" {
            return try JSONDecoder().decode(Menu.self, from: Data(source.utf8))
        }
        return try Frame.decode(Menu.self, from: source, filePath: url.path)
    }

    /// Reads a file, fetching it first when iCloud keeps only a placeholder
    /// here: such a file exists, but some processes get an error (EDEADLK)
    /// instead of its content.
    private static func read(
        _ url: URL
    ) throws -> String {
        do {
            return try TextFileReader(url).read().text
        } catch {
            guard FileManager.default.isUbiquitousItem(at: url) else { throw error }
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
            for _ in 0..<40 {
                Thread.sleep(forTimeInterval: 0.25)
                if let text = try? TextFileReader(url).read().text { return text }
            }
            throw error
        }
    }

    /// A path as given, else a menu name through the roots.
    public static func resolve(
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
            throw MenuFileError.unreadable(first.path, "not downloaded from iCloud; run brctl download '\(first.path)'")
        }
        throw MenuFileError.noSuchMenu(reference, roots.roots.map { $0.url(location).path })
    }

    private static func names(
        for reference: String
    ) -> [String] {
        let lowered = reference.lowercased()
        if lowered.hasSuffix(".frame") || lowered.hasSuffix(".json") { return [reference] }
        return [reference + ".frame", reference + ".json"]
    }

    /// Every root's menus, private first.
    public static func list() -> [(root: Root, folder: URL, menus: [String], issues: [String])] {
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

public enum MenuFileError: Error, CustomStringConvertible, LocalizedError {
    case unreadable(String, String)
    case noSuchMenu(String, [String])

    public var description: String {
        switch self {
        case .unreadable(let file, let reason):
            "can't read \(file): \(reason)"
        case .noSuchMenu(let name, let folders):
            "no menu \(name) as a path or in \(folders.joined(separator: ", "))"
        }
    }

    public var errorDescription: String? { description }
}
