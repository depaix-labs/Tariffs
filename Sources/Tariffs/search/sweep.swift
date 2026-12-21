import Foundation

/// One parameter's range in a sweep: `step=350..650/50`.
public struct SweepRange: Sendable, Equatable {
    public let parameter: String
    public let low: Double
    public let high: Double
    public let increment: Double

    public init(
        parameter: String,
        low: Double,
        high: Double,
        increment: Double
    ) throws {
        guard low <= high, increment > 0 else {
            throw TariffError.badRange("\(parameter)=\(low.plain)..\(high.plain)/\(increment.plain)")
        }
        self.parameter = parameter
        self.low = low
        self.high = high
        self.increment = increment
    }

    /// `name=low..high/increment`; the increment may be left out with a default.
    public init(
        parsing text: String,
        increment fallback: Double
    ) throws {
        let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw TariffError.badRange(text) }
        let spanAndStep = parts[1].split(separator: "/", maxSplits: 1).map(String.init)
        let bounds = spanAndStep[0].components(separatedBy: "..")
        guard bounds.count == 2, let low = Double(bounds[0]), let high = Double(bounds[1]) else {
            throw TariffError.badRange(text)
        }
        let increment = spanAndStep.count == 2 ? Double(spanAndStep[1]) : fallback
        guard let increment else { throw TariffError.badRange(text) }
        try self.init(parameter: parts[0], low: low, high: high, increment: increment)
    }

    /// The values, on a grid through `centre` so the centre is one of them.
    func values(
        around centre: Double
    ) -> [Double] {
        var value = centre - ((centre - low) / increment).rounded(.down) * increment
        var values: [Double] = []
        while value <= high + 1e-9 {
            if value >= low - 1e-9 { values.append(value) }
            value += increment
        }
        return values
    }
}

/// One menu of a sweep: its parameters and its figures.
public struct Candidate: Sendable, Equatable {
    public let parameters: [String: Double]
    public let analysis: Analysis
    public let diagnostics: [Diagnostic]
    /// The menu's own parameters (after its pins).
    public let isCentre: Bool
    /// The year's profit of the options with a demand; nil without demands.
    public let profit: Double?

    public var prices: [Double] { analysis.rows.map(\.price) }
    public var failures: [Diagnostic] { diagnostics.filter { $0.severity == .failure } }
}

extension Menu {
    /// Every combination of the ranges' values, as menus around this one:
    /// the top schedule's pins are solved first and their result is the
    /// centre of each range's grid. `ending` keeps only menus whose prices
    /// all end in it; `valid` only those without failures.
    public func sweep(
        _ ranges: [SweepRange],
        ending: Int? = nil,
        valid: Bool = false,
        checks: [Check] = Check.allCases
    ) throws -> [Candidate] {
        guard let schedule else { throw TariffError.nothingToSolve }
        let measure = schedule.on ?? unit
        let row = try Self.row(of: root, schedule).map { options[$0] }
        let ids = row.map(\.id)
        let quantities = row.map { option in measure.flatMap { option.measure($0) } ?? 0 }
        let centre = try schedule.solve(ids: ids, quantities: quantities).schedule
        for range in ranges where !schedule.kind.parameterNames.contains(range.parameter) {
            throw TariffError.unknownParameter(range.parameter, kind: schedule.kind)
        }

        var grids: [[String: Double]] = [[:]]
        for range in ranges {
            let values = range.values(around: centre.value(range.parameter))
            grids = grids.flatMap { partial in values.map { partial.merging([range.parameter: $0]) { $1 } } }
        }

        var candidates: [Candidate] = []
        for grid in grids {
            var menu = self
            var swept = centre
            swept.pins = []
            for (name, value) in grid { swept.parameters[name] = value }
            menu.schedule = swept
            let analysis = try menu.analysis()
            if let ending, !analysis.rows.allSatisfy({ Rounding.ends($0.price, in: ending) }) { continue }
            let diagnostics = try menu.diagnose(checks.filter { $0 != .ending })
            if valid, diagnostics.contains(where: { $0.severity == .failure }) { continue }
            let parameters = Dictionary(uniqueKeysWithValues: schedule.kind.parameterNames.map { ($0, swept.value($0)) })
            let isCentre = schedule.kind.parameterNames.allSatisfy { abs(swept.value($0) - centre.value($0)) < 1e-9 }
            candidates.append(Candidate(parameters: parameters, analysis: analysis, diagnostics: diagnostics, isCentre: isCentre, profit: try menu.demandProfit()))
        }
        // Rounding can land several grid points on the same prices: keep one
        // row per set of prices, the menu's own when it is among them.
        let centres = Set(candidates.filter(\.isCentre).map(\.prices))
        var seen: Set<[Double]> = []
        return candidates.filter { candidate in
            if centres.contains(candidate.prices), !candidate.isCentre { return false }
            return seen.insert(candidate.prices).inserted
        }
    }
}
