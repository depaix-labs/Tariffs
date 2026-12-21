import Foundation
import Tariffs

/// Text output: amounts, tables, the solution and the diagnostics.
struct Render {
    let menu: Menu

    func money(
        _ value: Double
    ) -> String {
        let rounded = Int(value.rounded())
        let separator: Character = menu.currency == "€" ? "." : ","
        var grouped = ""
        for (index, character) in String(abs(rounded)).reversed().enumerated() {
            if index > 0, index % 3 == 0 { grouped.append(separator) }
            grouped.append(character)
        }
        return (rounded < 0 ? "-" : "") + menu.currency + String(grouped.reversed())
    }

    func percent(
        _ fraction: Double,
        signed: Bool = false
    ) -> String {
        String(format: signed ? "%+.0f%%" : "%.0f%%", fraction * 100)
    }

    func number(
        _ value: Double
    ) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.3g", value)
    }

    func parameter(
        _ name: String,
        _ value: Double,
        kind: Schedule.Kind
    ) -> String {
        switch (kind, name) {
        case (.power, "exponent"): String(format: "%.3f", value)
        case (.geometric, "ratio"): String(format: "%.3f", value)
        default: money(value)
        }
    }

    func scheduleLine(
        _ schedule: Schedule
    ) -> String {
        let values = schedule.kind.parameterNames.map { "\($0) \(parameter($0, schedule.value($0), kind: schedule.kind))" }
        return "\(schedule.kind.rawValue): " + values.joined(separator: ", ")
    }

    func solutionLines(
        _ solution: Solution
    ) -> [String] {
        guard solution.fit != .given else { return [] }
        let kind = solution.schedule.kind
        var lines: [String] = []
        let pins = solution.landings.map { landing -> String in
            let target = landing.pin.unitPrice.map { "\(money($0))/unit = \(money(landing.target))" } ?? money(landing.target)
            return "\(landing.pin.option) at \(target)"
        }
        lines.append("pinned " + pins.joined(separator: ", ") + "; solved \(solution.solved.joined(separator: ", "))"
            + (solution.kept.isEmpty ? "" : ", kept \(solution.kept.joined(separator: ", "))")
            + (solution.fit == .fitted ? " (least squares)" : ""))
        for (name, exact) in solution.unrounded.sorted(by: { $0.key < $1.key }) {
            lines.append("  \(name) rounded \(parameter(name, exact, kind: kind)) → \(parameter(name, solution.schedule.value(name), kind: kind))")
        }
        for landing in solution.landings where abs(landing.drift) >= 0.5 {
            lines.append("  \(landing.pin.option) lands at \(money(landing.landed)) (\(landing.drift > 0 ? "+" : "")\(money(landing.drift)))")
        }
        if solution.schedule.kind == .arithmetic, solution.schedule.value("step") <= 0 {
            lines.append("  warning: step \(money(solution.schedule.value("step"))) is not positive")
        }
        return lines
    }

    func table(
        _ analysis: Analysis,
        margins: [Margin?] = [],
        captures: [Captured?] = []
    ) -> [String] {
        let unit = analysis.measure ?? "units"
        let instalments = analysis.rows.first?.instalments
        var columns: [(header: String, left: Bool, cells: [String])] = [
            ("option", true, analysis.rows.map(\.name)),
            (unit, false, analysis.rows.map { $0.units.map(number) ?? "" }),
            ("price", false, analysis.rows.map { money($0.price) }),
        ]
        if menu.tax != nil {
            columns.append(("excl.", false, analysis.rows.map { $0.excludingTax.map(money) ?? "" }))
        }
        columns += [
            ("/unit", false, analysis.rows.map { $0.unitPrice.map(money) ?? "" }),
            ("vs entry", false, analysis.rows.map { $0.versusEntry.map { percent($0, signed: true) } ?? "" }),
            ("upgrade", false, analysis.rows.map { $0.upgrade.map { "+" + money($0) } ?? "" }),
            ("step", false, analysis.rows.map { $0.relativeStep.map { percent($0, signed: true) } ?? "" }),
            ("/extra", false, analysis.rows.map { $0.marginalRate.map(money) ?? "" }),
        ]
        if let instalments {
            let header = analysis.rows.allSatisfy({ $0.instalments == instalments }) ? "\(instalments)×" : "terms"
            columns.append((header, false, analysis.rows.map { row in
                guard let count = row.instalments, let each = row.instalment else { return "" }
                return header == "terms" ? "\(count)×\(money(each))" : money(each)
            }))
        }
        if margins.contains(where: { $0 != nil }) {
            let margin = { (index: Int) in index < margins.count ? margins[index] : nil }
            columns += [
                ("cost", false, analysis.rows.indices.map { margin($0).map { money($0.cost) } ?? "" }),
                ("margin", false, analysis.rows.indices.map { margin($0).map { money($0.margin) } ?? "" }),
                ("%", false, analysis.rows.indices.map { margin($0).map { percent($0.share) } ?? "" }),
                ("/hour", false, analysis.rows.indices.map { margin($0)?.perHour.map(money) ?? "" }),
                ("floor", false, analysis.rows.indices.map { margin($0)?.floor.map(money) ?? "" }),
            ]
        }
        if captures.contains(where: { $0 != nil }) {
            let capture = { (index: Int) in index < captures.count ? captures[index] : nil }
            columns += [
                ("value", false, analysis.rows.indices.map { capture($0).map { money($0.value) } ?? "" }),
                ("captured", false, analysis.rows.indices.map { capture($0)?.share.map { percent($0) } ?? "" }),
                ("buyer keeps", false, analysis.rows.indices.map { capture($0).map { money($0.surplus) } ?? "" }),
            ]
        }
        columns = columns.filter { column in column.cells.contains { !$0.isEmpty } || column.header == "option" }
        let widths = columns.map { column in max(column.header.count, column.cells.map(\.count).max() ?? 0) }
        func line(_ cells: [String]) -> String {
            zip(zip(cells, widths), columns).map { pair, column in
                let (cell, width) = pair
                let padding = String(repeating: " ", count: max(0, width - cell.count))
                return column.left ? cell + padding : padding + cell
            }.joined(separator: "  ")
        }
        var lines = [line(columns.map(\.header))]
        for index in analysis.rows.indices {
            lines.append(line(columns.map { $0.cells[index] }))
        }
        return lines
    }

    func summary(
        _ analysis: Analysis
    ) -> String? {
        var parts: [String] = []
        let ratios = analysis.marginalRatios
        if !ratios.isEmpty {
            parts.append("upgrade unit at " + ratios.map { percent($0) }.joined(separator: "/") + " of the entry rate")
        }
        if let top = analysis.topDiscount { parts.append("top \(percent(top)) under the entry rate") }
        if let spread = analysis.spread { parts.append(String(format: "spread top/entry %.2f×", spread)) }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }

    func tree(
        _ priced: Priced,
        depth: Int = 0
    ) -> [String] {
        var lines: [String] = []
        for child in priced.children {
            let indent = String(repeating: "  ", count: depth + 1)
            let price = child.price.map(money)
                ?? (child.source == .formula ? "= \(child.option.formula?.source ?? "")" : "(\(child.option.choice.rawValue) of \(child.children.count)\(child.option.limit.map { ", up to \($0)" } ?? ""))")
            lines.append(indent + child.name + "  " + price + (child.source == .bundle ? "  bundle" : ""))
            lines += tree(child, depth: depth + 1)
        }
        return lines
    }

    func diagnostics(
        _ diagnostics: [Diagnostic]
    ) -> [String] {
        diagnostics.map { diagnostic in
            let mark = diagnostic.severity == .failure ? "✗" : "·"
            return "  \(mark) \(diagnostic.check.rawValue): \(diagnostic.message)"
        }
    }

    func decimal(
        _ value: Double
    ) -> String {
        if value == value.rounded(), Swift.abs(value) < 1e12 { return String(Int(value)) }
        return Swift.abs(value) >= 100 ? String(format: "%.1f", value) : String(format: "%.4g", value)
    }

    /// The steps as an indented tree: label, value, and where it came from.
    func steps(
        _ steps: [Step],
        depth: Int = 1
    ) -> [String] {
        var lines: [String] = []
        for step in steps {
            let value: String = switch step.value {
            // A name read from a parameter, measure or input is a plain
            // number unless it is a price; computed steps are amounts.
            case .number(let number):
                step.note != nil && step.steps.isEmpty && step.label != "price" && step.label != "priceExcludingTax"
                    ? decimal(number)
                    : Swift.abs(number) >= 50 ? money(number) : decimal(number)
            case .text(let text): text
            }
            let indent = String(repeating: "  ", count: depth)
            lines.append(indent + step.label + " = " + value + (step.note.map { "   (\($0))" } ?? ""))
            lines += self.steps(step.steps, depth: depth + 1)
        }
        return lines
    }

    /// Rows as columns: text left, amounts right.
    func grid(
        _ rows: [[String]]
    ) -> [String] {
        let columns = rows.map(\.count).max() ?? 0
        let widths = (0..<columns).map { column in rows.map { column < $0.count ? $0[column].count : 0 }.max() ?? 0 }
        return rows.map { row in
            row.enumerated().map { column, cell in
                let padding = String(repeating: " ", count: max(0, widths[column] - cell.count))
                let amount = cell.first == "€" || cell.first == "-" && cell.dropFirst().first == "€"
                return amount ? padding + cell : cell + padding
            }.joined(separator: "  ").replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }
    }
}
