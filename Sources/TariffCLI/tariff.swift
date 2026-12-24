import Arguments
import Foundation
import TariffMenus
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
        ExplainCommand.self,
        FitCommand.self,
        PlansCommand.self,
        LeversCommand.self,
        DemandCommand.self,
        MarketCommand.self,
        MenusCommand.self,
    ]
}

/// `tariff show [menu]`: the menu priced, its table, the solution of its pins,
/// its surcharges and its diagnostics.
enum ShowCommand: BoundArgumentCommand {
    static let name = "show"

    struct Options: ArgumentGroup, Sendable {
        @Arg("menu", help: "a menu: a name in the roots (tariff menus) or a file, frame or JSON", default: "")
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
        render.table(analysis, margins: try menu.margins(), captures: try menu.captures()).forEach { print($0) }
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
        if !menu.travel.isEmpty {
            print("")
            print("travel per visit: " + menu.travel.map { "\($0.name) \($0.perVisit.map(render.money) ?? "by agreement")" }.joined(separator: " / "))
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
        @Arg("menu", help: "a menu: a name in the roots (tariff menus) or a file, frame or JSON", default: "")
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

        @Opt("sort", help: "sort by ratio, top, spread, entry, price or profit (with demands)")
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
            case "profit": { -($0.profit ?? 0) }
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
                candidate.profit.map(render.money) ?? "",
                candidate.failures.isEmpty ? "" : "✗ " + Set(candidate.failures.map(\.check.rawValue)).sorted().joined(separator: ","),
                candidate.isCentre ? "← given" : "",
            ]
        }
        let headers = ["prices", "entry/u", "extra/u", "ratio", "top -%", "spread", "profit", "checks", ""]
        let widths = headers.indices.map { column in max(headers[column].count, rows.map { $0[column].count }.max() ?? 0) }
        func line(_ cells: [String]) -> String {
            cells.enumerated().map { column, cell in
                let padding = String(repeating: " ", count: max(0, widths[column] - cell.count))
                return column == 0 || column >= 7 ? cell + padding : padding + cell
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
        @Arg("menu", help: "a menu: a name in the roots (tariff menus) or a file, frame or JSON", default: "")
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
        @Arg("menu", help: "a menu: a name in the roots (tariff menus) or a file, frame or JSON", default: "")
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

/// `tariff explain menu --option programme --pick a:level=3,k=2 --input zone=near`:
/// a selection priced, step by step.
enum ExplainCommand: BoundArgumentCommand {
    static let name = "explain"

    struct Options: ArgumentGroup, Sendable {
        @Arg("menu", help: "a menu: a name in the roots (tariff menus) or a file, frame or JSON", default: "")
        var path: String

        var file: String? { path.isEmpty ? nil : path }

        @Group("menu")
        var flags: MenuFlags

        @Opt("option", help: "the option to price, ids or positions joined by / (default: the menu)")
        var option: String?

        @Opts("pick", help: "a picked child, id or id:name=value,name=value (repeatable)")
        var picks: [String]

        @Opts("input", help: "an input for the whole selection, name=value (repeatable)")
        var inputs: [String]

        @Opts("surcharge", help: "a surcharge by id (repeatable, in order)")
        var surcharges: [String]

        @Opt("plan", help: "the buyer's plan, by id")
        var plan: String?

        @Opt("travel", help: "the buyer's travel zone, by id")
        var travel: String?

        @Opt("visits", help: "visits to the buyer (default: one per unit, every session)")
        var visits: Int?

        init() {}
    }

    static func run(
        _ options: Options,
        invocation: ParsedInvocation
    ) async throws {
        let (menu, notes) = try options.flags.menu(file: options.file)
        if options.visits != nil, options.travel == nil { throw CLIError.visitsWithoutZone }
        notes.forEach { print($0) }
        var inputs: [String: Value] = [:]
        for text in options.inputs {
            let pair = text.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { throw TariffError.badSetting(text) }
            inputs[pair[0]] = Value(parsing: pair[1])
        }
        let selection = Selection(
            option: options.option ?? "",
            picks: try options.picks.map(Pick.init(parsing:)),
            inputs: inputs,
            surcharges: options.surcharges,
            plan: options.plan,
            travel: options.travel.map { Travel(zone: $0, visits: options.visits) }
        )
        let quote = try menu.quote(selection)
        let render = Render(menu: menu)
        print(quote.option.name + (quote.picks.isEmpty ? "" : ": " + quote.picks.map(\.name).joined(separator: ", ")))
        print("")
        render.steps(quote.steps).forEach { print($0) }
        for line in quote.added {
            print("  + \(line.name)  \(render.money(line.price))")
        }
        for applied in quote.surcharges {
            print("  \(applied.surcharge.name): \(render.money(applied.before)) → \(render.money(applied.after))")
        }
        if let discount = quote.discount {
            print("  \(discount.plan.name): −\(render.number(discount.plan.discount))% on \(render.money(discount.covered)) = −\(render.money(discount.amount))")
        }
        if let travel = quote.travel {
            print("  + travel, \(travel.zone.name): \(render.number(travel.visits)) × \(render.money(travel.zone.perVisit ?? 0)) = \(render.money(travel.amount))")
        }
        if let margin = quote.margin {
            print("")
            render.steps(margin.steps).forEach { print($0) }
        }
        if let captured = quote.captured {
            print("")
            render.steps(captured.steps).forEach { print($0) }
        }
        print("")
        var total = "total \(render.money(quote.total))"
        if let excluding = quote.excludingTax { total += " (excl. \(render.money(excluding)))" }
        if let count = quote.instalments { total += ", \(count) × \(render.money(quote.total / Double(count)))" }
        print(total)
        if let margin = quote.margin {
            var line = "margin \(render.money(margin.margin)) (\(render.percent(margin.share)) of \(render.money(margin.priceExcludingTax)))"
            if let perHour = margin.perHour { line += ", \(render.money(perHour)) an hour" }
            if let floor = margin.floor { line += "; floor \(render.money(floor))" + (margin.price + 0.5 < floor ? " ✗ under it" : "") }
            print(line)
        }
        if let captured = quote.captured {
            print("value \(render.money(captured.value)) to the buyer: the price captures \(captured.share.map { render.percent($0) } ?? "all"), the buyer keeps \(render.money(captured.surplus))" + (captured.surplus < 0 ? " ✗ more than it's worth" : ""))
        }
    }
}

/// `tariff fit menu --param base --param overlap`: values fitted to the menu's observations.
enum FitCommand: BoundArgumentCommand {
    static let name = "fit"

    struct Options: ArgumentGroup, Sendable {
        @Arg("menu", help: "a menu: a name in the roots (tariff menus) or a file, frame or JSON", default: "")
        var path: String

        var file: String? { path.isEmpty ? nil : path }

        @Group("menu")
        var flags: MenuFlags

        @Opts("param", help: "a value to fit: a parameter, table.key or option.measure (repeatable)")
        var names: [String]

        init() {}
    }

    static func run(
        _ options: Options,
        invocation: ParsedInvocation
    ) async throws {
        let (menu, notes) = try options.flags.menu(file: options.file)
        notes.forEach { print($0) }
        let result = try menu.fit(options.names)
        let render = Render(menu: menu)
        let width = result.names.map(\.count).max() ?? 0
        for (index, name) in result.names.enumerated() {
            let padding = String(repeating: " ", count: width - name.count)
            print("\(name)\(padding)  \(render.decimal(result.start[index])) → \(render.decimal(result.values[index]))")
        }
        print(String(format: "error (rms, unrounded): %.1f → %.1f after %d iterations", result.errorBefore, result.errorAfter, result.iterations))
        print("")
        for row in result.residuals {
            let label = row.observation.note.isEmpty ? row.observation.selection.summary : row.observation.note
            print("  \(render.money(row.observation.price)) observed, \(render.money(row.fitted)) fitted (\(row.residual >= 0 ? "+" : "")\(render.money(row.residual)))  \(label)")
        }
    }
}

extension Selection {
    var summary: String {
        var parts: [String] = []
        if !option.isEmpty { parts.append(option) }
        parts += picks.map { pick in
            pick.inputs.isEmpty ? pick.id : pick.id + ":" + pick.inputs.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.description)" }.joined(separator: ",")
        }
        parts += inputs.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.description)" }
        return parts.joined(separator: " ")
    }
}

/// `tariff plans menu`: the plans, where they pay off, and what each kind of
/// buyer pays a year under each.
enum PlansCommand: BoundArgumentCommand {
    static let name = "plans"

    struct Options: ArgumentGroup, Sendable {
        @Arg("menu", help: "a menu: a name in the roots (tariff menus) or a file, frame or JSON", default: "")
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
        notes.forEach { print($0) }
        guard !menu.plans.isEmpty else { throw TariffError.unknownPlan("(the menu has no plans)") }
        let render = Render(menu: menu)

        var rows: [[String]] = [["plan", "fee", "a year", "discount", "on", "pays off at", "allowances", "grants"]]
        for plan in menu.plans {
            rows.append([
                plan.name,
                "\(render.money(plan.fee))/\(plan.period.rawValue)",
                render.money(plan.feePerYear),
                plan.discount > 0 ? "\(render.number(plan.discount))%" : "",
                plan.on.isEmpty ? (plan.discount > 0 ? "everything" : "") : plan.on.joined(separator: ", "),
                plan.breakEven.map { render.money($0) + " a year" } ?? "",
                plan.allowances.sorted { $0.key < $1.key }.map { id, allowance in
                    "\(id) \(render.number(allowance.included))/\(plan.period.rawValue)" + (allowance.overage.map { " then \(render.decimal($0)) each" } ?? " (cap)")
                }.joined(separator: "; "),
                plan.grants.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.description)" }.joined(separator: ", "),
            ])
        }
        render.grid(rows).forEach { print($0) }
        let comparison = try menu.compare()
        if !comparison.crossings.isEmpty {
            print("")
            for crossing in comparison.crossings {
                print("\(crossing.higher.name) beats \(crossing.lower.name) above \(render.money(crossing.spend)) a year on what both cover")
            }
        }
        if !comparison.rows.isEmpty {
            print("")
            var table: [[String]] = [["buyer", "no plan"] + menu.plans.map(\.name) + ["cheapest", ""]]
            for row in comparison.rows {
                let cells = row.costs.map { cost in
                    cost.fits ? render.money(cost.total) : "✗ " + cost.meters.filter { $0.blocked > 0 }.map(\.id).joined(separator: ",")
                }
                let verdict: String = switch row.selfSelects {
                case true?: "✓ as meant"
                case false?: "✗ meant: \(row.profile.expects ?? "")"
                case nil: ""
                }
                table.append([row.profile.name] + cells + [row.cheapest?.plan?.name ?? (row.cheapest == nil ? "" : "no plan"), verdict])
            }
            render.grid(table).forEach { print($0) }
            print("")
            print("a year: the fee, purchases after the discount, and metered use beyond the allowance; ✗ = use the plan doesn't allow")
            if menu.costs != nil {
                print("")
                var margins: [[String]] = [["margin a year", "no plan"] + menu.plans.map(\.name)]
                for row in comparison.rows {
                    let cells = try row.costs.map { cost -> String in
                        guard let margin = try menu.buyerMargin(row.profile, plan: cost.plan) else { return "" }
                        guard margin.fits else { return "✗" }
                        let text = render.money(margin.margin)
                        return cost.id == row.cheapest?.id ? text + " ←" : text
                    }
                    margins.append([row.profile.name] + cells)
                }
                render.grid(margins).forEach { print($0) }
                print("")
                print("margin: revenue excluding VAT minus the cost of the purchases and of the metered use; ← the plan they would choose")
            }
        }
    }
}

/// `tariff menus`: the menus every root holds, private first.
enum MenusCommand: BoundArgumentCommand {
    static let name = "menus"

    struct Options: ArgumentGroup, Sendable {
        init() {}
    }

    static func run(
        _ options: Options,
        invocation: ParsedInvocation
    ) async throws {
        for entry in MenuFile.list() {
            print("\(entry.root.name)  \(entry.folder.path)")
            if entry.menus.isEmpty { print("  (none)") }
            for menu in entry.menus {
                print("  " + menu.replacingOccurrences(of: ".frame", with: ""))
            }
            for issue in entry.issues { print("  ! " + issue) }
        }
    }
}

/// `tariff levers menu`: what 1% on price, volume and costs does to a year's
/// profit, and the volume a price change needs to keep it.
enum LeversCommand: BoundArgumentCommand {
    static let name = "levers"

    struct Options: ArgumentGroup, Sendable {
        @Arg("menu", help: "a menu: a name in the roots (tariff menus) or a file, frame or JSON", default: "")
        var path: String

        var file: String? { path.isEmpty ? nil : path }

        @Group("menu")
        var flags: MenuFlags

        @Opt("percent", default: 1, help: "the size of each lever's move, in percent")
        var percent: Double

        init() {}
    }

    static func run(
        _ options: Options,
        invocation: ParsedInvocation
    ) async throws {
        let (menu, notes) = try options.flags.menu(file: options.file)
        notes.forEach { print($0) }
        let levers = try menu.levers()
        let render = Render(menu: menu)

        var lines: [[String]] = [["buyer", "a year", "plan", "revenue", "cost", "margin"]]
        for line in levers.lines {
            lines.append([
                line.profile.name,
                "×" + render.number(line.profile.count),
                line.plan?.name ?? "no plan",
                render.money(line.revenue * line.profile.count),
                render.money(line.cost * line.profile.count),
                render.money(line.margin * line.profile.count),
            ])
        }
        render.grid(lines).forEach { print($0) }
        print("")
        print("revenue \(render.money(levers.revenue)) − variable \(render.money(levers.variable)) − fixed \(render.money(levers.fixed)) = profit \(render.money(levers.profit)) (contribution \(render.percent(levers.marginShare)) of revenue, excl. VAT)")
        print("")
        let size = render.number(options.percent)
        let labels: [(Levers.Lever, String)] = [
            (.price, "price +\(size)%"),
            (.volume, "volume +\(size)%"),
            (.variableCost, "variable cost −\(size)%"),
            (.fixedCost, "fixed cost −\(size)%"),
        ]
        var table: [[String]] = [["lever", "profit", "of profit"]]
        for (lever, label) in labels {
            table.append([
                label,
                "+" + render.money(levers.change(lever, by: options.percent)),
                levers.relativeChange(lever, by: options.percent).map { render.percent($0, signed: true) } ?? "",
            ])
        }
        render.grid(table).forEach { print($0) }
        print("")
        print("to keep contribution after a price change, volume must move by:")
        for change in [-20.0, -10, -5, 5, 10, 20] {
            let needed = Levers.volumeToOffset(priceChange: change / 100, margin: levers.marginShare)
            print("  price \(change > 0 ? "+" : "")\(render.number(change))%  →  volume " + (needed.map { render.percent($0, signed: true) } ?? "can't: the cut exceeds the margin"))
        }
    }
}

/// `tariff demand menu`: each option's price-response curve, fitted to its
/// estimates, and the price that maximises profit.
enum DemandCommand: BoundArgumentCommand {
    static let name = "demand"

    struct Options: ArgumentGroup, Sendable {
        @Arg("menu", help: "a menu: a name in the roots (tariff menus) or a file, frame or JSON", default: "")
        var path: String

        var file: String? { path.isEmpty ? nil : path }

        @Group("menu")
        var flags: MenuFlags

        @Opt("option", help: "one option, ids or positions joined by / (default: every option with a demand)")
        var option: String?

        @Opt("range", help: "prices to search, low..high")
        var range: String?

        init() {}
    }

    static func run(
        _ options: Options,
        invocation: ParsedInvocation
    ) async throws {
        let (menu, notes) = try options.flags.menu(file: options.file)
        notes.forEach { print($0) }
        let render = Render(menu: menu)
        var range: ClosedRange<Double>?
        if let text = options.range {
            let bounds = text.components(separatedBy: "..")
            guard bounds.count == 2, let low = Double(bounds[0]), let high = Double(bounds[1]), low < high else {
                throw TariffError.badRange(text)
            }
            range = low...high
        }
        let paths = options.option.map { [$0.split(separator: "/").map(String.init)] } ?? menu.demandPaths
        guard !paths.isEmpty else { throw TariffError.demand("no option in the menu has a demand") }
        for (index, path) in paths.enumerated() {
            if index > 0 { print("") }
            let optimum = try menu.optimize(path, range: range)
            let demand = optimum.demand
            let parameters = demand.kind.parameterNames.map { "\($0) \(render.decimal(demand.value($0)))" }
                + (demand.kind == .gutenberg ? ["reference \(render.decimal(demand.value("reference")))"] : [])
            print("\(optimum.option.name): \(demand.kind.rawValue) (\(parameters.joined(separator: ", ")))"
                + (optimum.fitError.map { ", fitted to \(demand.points.count) estimates, error \(render.decimal($0)) a year" } ?? ""))
            func row(_ label: String, _ point: ProfitPoint) -> [String] {
                [
                    label,
                    render.money(point.price),
                    render.decimal(point.volume),
                    render.money(point.unitMargin),
                    render.money(point.profit),
                    demand.elasticity(at: point.price).map { String(format: "%.2f", $0) } ?? "",
                ]
            }
            var rows: [[String]] = [["", "price", "a year", "margin each", optimum.costed ? "profit" : "revenue excl.", "elasticity"]]
            if let current = optimum.current { rows.append(row("now", current)) }
            rows.append(row("best", optimum.best))
            if let rounded = optimum.rounded { rows.append(row("rounded", rounded)) }
            render.grid(rows).forEach { print("  " + $0) }
            if let current = optimum.current, current.profit != 0 {
                let gain = optimum.best.profit - current.profit
                print("  best against now: \(gain >= 0 ? "+" : "")\(render.money(gain)) a year (\(render.percent(gain / Swift.abs(current.profit), signed: true)))")
            }
            if optimum.atEdge {
                print("  ! the best price is at the edge of \(render.money(optimum.range.lowerBound))–\(render.money(optimum.range.upperBound)): profit keeps rising past it; widen --range or doubt the curve")
            }
            if !optimum.costed {
                print("  (the menu has no costs: this maximises revenue excluding VAT)")
            }
            let peak = optimum.curve.map(\.profit).max() ?? 1
            for point in optimum.curve {
                let bar = String(repeating: "█", count: peak > 0 ? Swift.max(0, Int((point.profit / peak * 30).rounded())) : 0)
                print("  \(render.money(point.price).padding(toLength: 8, withPad: " ", startingAt: 0)) \(bar)")
            }
        }
    }
}

/// `tariff market menu`: how the options share their buyers, where buyers go
/// when a price rises, and the prices that maximise profit together.
enum MarketCommand: BoundArgumentCommand {
    static let name = "market"

    struct Options: ArgumentGroup, Sendable {
        @Arg("menu", help: "a menu: a name in the roots (tariff menus) or a file, frame or JSON", default: "")
        var path: String

        var file: String? { path.isEmpty ? nil : path }

        @Group("menu")
        var flags: MenuFlags

        @Opts("price", help: "a what-if price, option=value (repeatable): the market read there")
        var prices: [String]

        @Opt("sensitivity", help: "try another price sensitivity (choice, with scenarios): appeal is fitted again, so the scenarios' volumes stay")
        var sensitivity: Double?

        @Opt("spread", default: 0.5, help: "search each price within this share of its current value")
        var spread: Double

        init() {}
    }

    static func run(
        _ options: Options,
        invocation: ParsedInvocation
    ) async throws {
        var (menu, notes) = try options.flags.menu(file: options.file)
        notes.forEach { print($0) }
        guard let declared = menu.market else { throw TariffError.demand("the menu has no market") }
        if let sensitivity = options.sensitivity {
            guard declared.kind == .choice, !declared.scenarios.isEmpty else {
                throw TariffError.demand("--sensitivity needs a choice market with scenarios")
            }
            menu.market?.sensitivity = sensitivity
        }
        var given: [String: Double] = [:]
        for text in options.prices {
            let (id, value) = try MenuFlags.assignment(text)
            given[id] = value
        }
        let report = try menu.marketReport(prices: given, spread: options.spread)
        let render = Render(menu: menu)
        let market = report.market
        let names = Dictionary(uniqueKeysWithValues: report.now.map { ($0.id, $0.name) })

        switch market.kind {
        case .choice:
            let appeal = report.ids.map { "\(names[$0] ?? $0) \(String(format: "%.2f", market.appeal[$0] ?? 0))" }.joined(separator: ", ")
            print("choice: \(render.number((market.size ?? 0).rounded())) buyers a year, sensitivity \(String(format: "%.5f", market.sensitivity ?? 0)) per €, appeal \(appeal)"
                + (report.fitError.map { ", fitted to \(market.scenarios.count) scenarios, error \(render.decimal($0)) a year" } ?? ""))
        case .crossElasticity:
            print("cross-elasticity: each option's own demand × (other price / reference)^ε")
        }
        print("")
        let buyers = market.kind == .choice ? (market.size ?? 0) : report.now.map(\.point.volume).reduce(0, +)
        var rows: [[String]] = [[given.isEmpty ? "now" : "at these prices", "price", "a year", "share", "margin each", report.costed ? "profit" : "revenue excl.", "elasticity"]]
        for row in report.now {
            rows.append([
                row.name,
                render.money(row.point.price),
                render.decimal((row.point.volume * 10).rounded() / 10),
                buyers > 0 ? render.percent(row.point.volume / buyers) : "",
                render.money(row.point.unitMargin),
                render.money(row.point.profit),
                row.ownElasticity.map { String(format: "%.2f", $0) } ?? "",
            ])
        }
        if let none = report.none {
            rows.append(["nothing", "", render.decimal((none * 10).rounded() / 10), buyers > 0 ? render.percent(none / buyers) : "", "", "", ""])
        }
        render.grid(rows).forEach { print("  " + $0) }
        print("")
        for row in report.now {
            var parts = row.diversion.sorted { $0.value > $1.value }.map { "\(render.percent($0.value)) to \(names[$0.key] ?? $0.key)" }
            if let none = row.divertedToNone { parts.append("\(render.percent(none)) to nothing") }
            print("  \(row.name) +1%: of the buyers it loses, " + parts.joined(separator: ", "))
        }
        print("")
        var table: [[String]] = [["best prices", "now", "each alone", "together"] + (report.rounded != nil ? ["rounded"] : [])]
        for id in report.ids {
            let now = report.now.first { $0.id == id }?.point.price ?? 0
            table.append([names[id] ?? id, render.money(now), render.money(report.alone[id] ?? 0), render.money(report.together[id] ?? 0)]
                + (report.rounded.map { [render.money($0[id] ?? 0)] } ?? []))
        }
        table.append(["profit a year", render.money(report.nowProfit), render.money(report.aloneProfit), render.money(report.togetherProfit)]
            + (report.roundedProfit.map { [render.money($0)] } ?? []))
        render.grid(table).forEach { print("  " + $0) }
        print("")
        print("  each alone: every price set for its own option's profit, as if the others didn't react; together: for the total.")
        let lost = report.togetherProfit - report.aloneProfit
        if lost > 0.5 {
            print("  pricing each alone and ignoring the cannibalisation costs \(render.money(lost)) a year against pricing them together.")
        }
        if !report.atEdge.isEmpty {
            print("  ! at the edge of the search (±\(render.percent(options.spread))): \(report.atEdge.map { names[$0] ?? $0 }.joined(separator: ", ")); profit keeps rising past it, so widen --spread or doubt the inputs")
        }
        if !report.costed { print("  (the menu has no costs: these maximise revenue excluding VAT; without a cost per session every package tends to one price)") }
    }
}
