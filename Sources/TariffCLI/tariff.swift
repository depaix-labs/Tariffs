import Arguments
import Foundation
import Tariffs

@main
enum TariffCommand: ArgumentCommand {
    static let name = "tariff"
    static let defaultChild = ShowCommand.self

    static let children: [ArgumentCommandType] = [
        ShowCommand.self,
        SweepCommand.self,
        CheckCommand.self,
        VariantsCommand.self,
    ]
}

/// `tariff show [menu]`: the menu priced, its table, the solution of its pins,
/// its surcharges and its diagnostics.
enum ShowCommand: BoundArgumentCommand {
    static let name = "show"

    struct Options: ArgumentGroup, Sendable {
        @Arg("menu", help: "a menu file, frame or JSON", default: "")
        var path: String

        var file: String? { path.isEmpty ? nil : path }

        @Group("menu")
        var flags: MenuFlags

        init() {}
    }

    static func run(
        _ options: Options,
        invocation: ParsedInvocation
    ) async throws {
        let (menu, notes) = try options.flags.menu(file: options.file)
        let render = Render(menu: menu)
        let priced = try menu.priced()
        notes.forEach { print($0) }
        if let solution = priced.solution {
            print("\(menu.name): " + render.scheduleLine(solution.schedule) + (menu.unit.map { " (unit: \($0))" } ?? ""))
            render.solutionLines(solution).forEach { print($0) }
        } else {
            print(menu.name)
        }
        print("")
        let analysis = Analysis(priced, measure: menu.schedule?.on ?? menu.unit, tax: menu.tax, terms: menu.terms)
        render.table(analysis).forEach { print($0) }
        if let summary = render.summary(analysis) {
            print("")
            print("  " + summary)
        }
        if priced.children.contains(where: { !$0.children.isEmpty }) {
            print("")
            print("options")
            render.tree(priced).forEach { print($0) }
        }
        if !menu.surcharges.isEmpty {
            print("")
            for surcharge in menu.surcharges {
                let prices = try analysis.rows.map { row in render.money(try menu.price(of: [row.id], surcharges: [surcharge.id])) }
                print("with \(surcharge.name): " + prices.joined(separator: " / "))
            }
        }
        let diagnostics = try menu.diagnose()
        if !diagnostics.isEmpty {
            print("")
            render.diagnostics(diagnostics).forEach { print($0) }
        }
    }
}

/// `tariff sweep [menu] --range step=350..650/50`: menus around this one.
enum SweepCommand: BoundArgumentCommand {
    static let name = "sweep"

    struct Options: ArgumentGroup, Sendable {
        @Arg("menu", help: "a menu file, frame or JSON", default: "")
        var path: String

        var file: String? { path.isEmpty ? nil : path }

        @Group("menu")
        var flags: MenuFlags

        @Opts("range", help: "a parameter's range, name=low..high/increment (repeatable)")
        var ranges: [String]

        @Opt("increment", default: 50, help: "the increment of a range that gives none")
        var increment: Double

        @Opt("ending", help: "keep menus whose prices all end in these digits: 90")
        var ending: Int?

        @Flag("valid", help: "keep only menus that pass every check")
        var valid: Bool

        @Opt("sort", help: "sort by ratio, top, spread, entry or price")
        var sort: String?

        init() {}
    }

    static func run(
        _ options: Options,
        invocation: ParsedInvocation
    ) async throws {
        let (menu, notes) = try options.flags.menu(file: options.file)
        let render = Render(menu: menu)
        notes.forEach { print($0) }
        guard let kind = menu.schedule?.kind else { throw TariffError.nothingToSolve }
        let ranges = try options.ranges.isEmpty
            ? kind.parameterNames.map { name in
                let centre = try menu.priced().solution?.schedule.value(name) ?? 0
                return try SweepRange(parameter: name, low: centre - 3 * options.increment, high: centre + 3 * options.increment, increment: options.increment)
            }
            : options.ranges.map { try SweepRange(parsing: $0, increment: options.increment) }
        var candidates = try menu.sweep(ranges, ending: options.ending, valid: options.valid)
        if let sort = options.sort {
            let key: (Candidate) -> Double = switch sort {
            case "ratio": { $0.analysis.marginalRatios.first ?? 0 }
            case "top": { -($0.analysis.topDiscount ?? 0) }
            case "spread": { $0.analysis.spread ?? 0 }
            case "entry": { $0.analysis.entryRate ?? 0 }
            case "price": { $0.prices.first ?? 0 }
            default: throw CLIError.unreadable("--sort", "unknown key \(sort)")
            }
            candidates.sort { key($0) < key($1) }
        }

        print("sweep \(kind.rawValue): " + ranges.map { "\($0.parameter) \(render.parameter($0.parameter, $0.low, kind: kind))–\(render.parameter($0.parameter, $0.high, kind: kind)) by \(render.number($0.increment))" }.joined(separator: ", ")
            + (options.ending.map { ", prices ending in \($0)" } ?? "") + (options.valid ? ", passing every check" : ""))
        print("")
        let rows: [[String]] = candidates.map { candidate in
            [
                candidate.prices.map(render.money).joined(separator: " / "),
                candidate.analysis.entryRate.map(render.money) ?? "",
                candidate.analysis.rows.dropFirst().first?.marginalRate.map(render.money) ?? "",
                candidate.analysis.marginalRatios.first.map { String(format: "%.2f", $0) } ?? "",
                candidate.analysis.topDiscount.map { render.percent($0) } ?? "",
                candidate.analysis.spread.map { String(format: "%.2f×", $0) } ?? "",
                candidate.failures.isEmpty ? "" : "✗ " + Set(candidate.failures.map(\.check.rawValue)).sorted().joined(separator: ","),
                candidate.isCentre ? "← given" : "",
            ]
        }
        let headers = ["prices", "entry/u", "extra/u", "ratio", "top -%", "spread", "checks", ""]
        let widths = headers.indices.map { column in max(headers[column].count, rows.map { $0[column].count }.max() ?? 0) }
        func line(_ cells: [String]) -> String {
            cells.enumerated().map { column, cell in
                let padding = String(repeating: " ", count: max(0, widths[column] - cell.count))
                return column == 0 || column >= 6 ? cell + padding : padding + cell
            }.joined(separator: "  ").replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }
        print(line(headers))
        rows.forEach { print(line($0)) }
        print("")
        print("ratio = the first upgrade's unit rate / the entry rate (1.00: no reward for going up)")
    }
}

/// `tariff check [menu]`: the diagnostics; exits non-zero on a failure.
enum CheckCommand: BoundArgumentCommand {
    static let name = "check"

    struct Options: ArgumentGroup, Sendable {
        @Arg("menu", help: "a menu file, frame or JSON", default: "")
        var path: String

        var file: String? { path.isEmpty ? nil : path }

        @Group("menu")
        var flags: MenuFlags

        @Opt("ending", help: "require scheduled prices to end in these digits")
        var ending: Int?

        init() {}
    }

    static func run(
        _ options: Options,
        invocation: ParsedInvocation
    ) async throws {
        let (menu, _) = try options.flags.menu(file: options.file)
        let diagnostics = try menu.diagnose(ending: options.ending)
        if diagnostics.isEmpty {
            print("\(menu.name): every check passes")
            return
        }
        Render(menu: menu).diagnostics(diagnostics).forEach { print($0) }
        let failures = diagnostics.filter { $0.severity == .failure }.count
        if failures > 0 { throw CLIError.failed(failures) }
    }
}

/// `tariff variants menu`: the menu's variants.
enum VariantsCommand: BoundArgumentCommand {
    static let name = "variants"

    struct Options: ArgumentGroup, Sendable {
        @Arg("menu", help: "a menu file, frame or JSON", default: "")
        var path: String

        var file: String? { path.isEmpty ? nil : path }

        init() {}
    }

    static func run(
        _ options: Options,
        invocation: ParsedInvocation
    ) async throws {
        guard let file = options.file else { throw CLIError.noMenu }
        let menu = try MenuFile.load(file)
        let width = menu.variants.map(\.id.count).max() ?? 0
        for variant in menu.variants {
            let padding = String(repeating: " ", count: width - variant.id.count)
            print(variant.id + padding + "  " + variant.summary + (variant.note.isEmpty ? "" : "   (\(variant.note))"))
        }
    }
}
