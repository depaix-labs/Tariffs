import Foundation

/// Parameters fitted to past prices.
public struct FitResult: Sendable, Equatable {
    public struct Residual: Sendable, Equatable {
        public let observation: Observation
        /// The fitted menu's price, rounding included.
        public let fitted: Double
        public var residual: Double { fitted - observation.price }
    }

    public let names: [String]
    public let start: [Double]
    public let values: [Double]
    public let residuals: [Residual]
    /// Root mean square error before and after, without rounding.
    public let errorBefore: Double
    public let errorAfter: Double
    public let iterations: Int
    /// The menu with the fitted values.
    public let menu: Menu
}

extension Menu {
    /// A fittable value: a parameter (`base`), a table entry (`severity.3`)
    /// or an option's measure (`separation.weight`).
    public func value(
        of name: String
    ) throws -> Double {
        if let parameter = parameters[name] { return parameter }
        let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            if let table = tables.first(where: { $0.id == parts[0] }), let value = table.values[parts[1]] { return value }
            if let option = root.find(parts[0]), let value = option.measures[parts[1]] { return value }
        }
        throw TariffError.unknownName(name)
    }

    public mutating func set(
        _ name: String,
        to value: Double
    ) throws {
        if parameters[name] != nil {
            parameters[name] = value
            return
        }
        let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            if let index = tables.firstIndex(where: { $0.id == parts[0] }), tables[index].values[parts[1]] != nil {
                tables[index].values[parts[1]] = value
                return
            }
            for index in options.indices where options[index].find(parts[0])?.measures[parts[1]] != nil {
                _ = options[index].update(parts[0]) { $0.measures[parts[1]] = value }
                return
            }
        }
        throw TariffError.unknownName(name)
    }

    /// Fits the named values to the observations by least squares
    /// (Levenberg–Marquardt, numeric derivatives), with the formulas'
    /// rounding switched off.
    public func fit(
        _ names: [String],
        iterations limit: Int = 200
    ) throws -> FitResult {
        guard !observations.isEmpty else { throw TariffError.noObservations }
        guard !names.isEmpty else { throw TariffError.fitFailed("name at least one value to fit") }
        let start = try names.map { try value(of: $0) }

        func residuals(_ values: [Double]) throws -> [Double] {
            var menu = self
            for (name, value) in zip(names, values) { try menu.set(name, to: value) }
            return try observations.map { try menu.quote($0.selection, exact: true).total - $0.price }
        }
        func cost(_ r: [Double]) -> Double { r.map { $0 * $0 }.reduce(0, +) }

        var current = start
        var r = try residuals(current)
        var currentCost = cost(r)
        let initialCost = currentCost
        var damping = 1e-3
        var iterations = 0
        while iterations < limit {
            iterations += 1
            // Jacobian by forward differences.
            var jacobian = [[Double]](repeating: [Double](repeating: 0, count: names.count), count: r.count)
            for column in names.indices {
                let h = Swift.max(1e-6, Swift.abs(current[column]) * 1e-6)
                var moved = current
                moved[column] += h
                let shifted = try residuals(moved)
                for row in r.indices { jacobian[row][column] = (shifted[row] - r[row]) / h }
            }
            var normal = [[Double]](repeating: [Double](repeating: 0, count: names.count), count: names.count)
            var gradient = [Double](repeating: 0, count: names.count)
            for row in r.indices {
                for i in names.indices {
                    gradient[i] += jacobian[row][i] * r[row]
                    for j in names.indices { normal[i][j] += jacobian[row][i] * jacobian[row][j] }
                }
            }
            for i in names.indices where normal[i][i] == 0 {
                throw TariffError.fitFailed("\(names[i]) changes no observed price")
            }
            var improved = false
            while damping < 1e12 {
                var damped = normal
                for i in names.indices { damped[i][i] += damping * normal[i][i] }
                guard let delta = LeastSquares.square(damped, gradient.map { -$0 }) else { damping *= 10; continue }
                let candidate = zip(current, delta).map { $0 + $1 }
                let candidateResiduals = try residuals(candidate)
                let candidateCost = cost(candidateResiduals)
                if candidateCost < currentCost {
                    let relative = (currentCost - candidateCost) / Swift.max(currentCost, 1e-12)
                    current = candidate
                    r = candidateResiduals
                    currentCost = candidateCost
                    damping = Swift.max(damping / 10, 1e-12)
                    improved = relative > 1e-12
                    break
                }
                damping *= 10
            }
            if !improved { break }
        }

        var fitted = self
        for (name, value) in zip(names, current) { try fitted.set(name, to: value) }
        let rows = try observations.map { observation in
            FitResult.Residual(observation: observation, fitted: try fitted.quote(observation.selection).total)
        }
        let count = Double(observations.count)
        return FitResult(
            names: names,
            start: start,
            values: current,
            residuals: rows,
            errorBefore: (initialCost / count).squareRoot(),
            errorAfter: (currentCost / count).squareRoot(),
            iterations: iterations,
            menu: fitted
        )
    }
}

extension LeastSquares {
    /// Solves a square system; nil when it is singular.
    static func square(
        _ matrix: [[Double]],
        _ right: [Double]
    ) -> [Double]? {
        let n = right.count
        var augmented = zip(matrix, right).map { $0 + [$1] }
        for column in 0..<n {
            guard let pivot = (column..<n).max(by: { Swift.abs(augmented[$0][column]) < Swift.abs(augmented[$1][column]) }),
                  Swift.abs(augmented[pivot][column]) > 1e-300 else { return nil }
            augmented.swapAt(column, pivot)
            for row in 0..<n where row != column {
                let factor = augmented[row][column] / augmented[column][column]
                if factor == 0 { continue }
                for j in column...n { augmented[row][j] -= factor * augmented[column][j] }
            }
        }
        return (0..<n).map { augmented[$0][n] / augmented[$0][$0] }
    }
}
