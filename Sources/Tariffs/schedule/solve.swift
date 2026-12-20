import Foundation

/// A schedule after its pins: the parameters, what moved them, and how
/// close each pinned option landed.
public struct Solution: Sendable, Equatable {
    public struct Landing: Sendable, Equatable {
        public let pin: Pin
        public let index: Int
        /// The price the pin asked for (a unit price times the quantity).
        public let target: Double
        /// The price the solved schedule gives.
        public let landed: Double

        public var drift: Double { landed - target }
    }

    public enum Fit: String, Sendable, Equatable {
        /// No pins: the parameters as given.
        case given
        /// As many pins as free parameters: met exactly (before rounding).
        case exact
        /// More pins than free parameters: least squares.
        case fitted
    }

    public let schedule: Schedule
    public let solved: [String]
    public let kept: [String]
    public let fit: Fit
    public let landings: [Landing]
    /// Solved parameters before rounding, for those that were rounded.
    public let unrounded: [String: Double]
}

extension Schedule {
    /// Solves the free parameters from the pins, over options with these
    /// quantities of the schedule's measure (in order) and these ids.
    public func solve(
        ids: [String],
        quantities: [Double]
    ) throws -> Solution {
        guard !pins.isEmpty else {
            return Solution(schedule: self, solved: [], kept: kind.parameterNames, fit: .given, landings: [], unrounded: [:])
        }
        let first = quantities.first ?? 1
        let targets = try pins.map { pin -> (pin: Pin, index: Int, target: Double) in
            guard let index = Self.index(of: pin.option, ids: ids) else { throw TariffError.unknownOption(pin.option) }
            if let price = pin.price { return (pin, index, price) }
            let quantity = quantities[index]
            guard quantity > 0 else { throw TariffError.noQuantity(pin.option, measure: on) }
            return (pin, index, (pin.unitPrice ?? 0) * quantity)
        }
        for name in keep where !kind.parameterNames.contains(name) {
            throw TariffError.unknownParameter(name, kind: kind)
        }
        let open = kind.parameterNames.filter { !keep.contains($0) }
        guard !open.isEmpty else { throw TariffError.nothingToSolve }
        let solving = Array(open.prefix(targets.count))
        let kept = kind.parameterNames.filter { !solving.contains($0) }

        var schedule = self
        try schedule.fit(solving, to: targets, first: first, quantities: quantities)

        var unrounded: [String: Double] = [:]
        var remaining = solving
        for name in solving.reversed() {
            guard let unit = round[name], unit > 0, remaining.count > 1 || solving.count == 1 else { continue }
            let exact = schedule.value(name)
            let rounded = (exact / unit).rounded() * unit
            if rounded != exact { unrounded[name] = exact }
            schedule.parameters[name] = rounded
            remaining.removeAll { $0 == name }
            if !remaining.isEmpty {
                try schedule.fit(remaining, to: Array(targets.prefix(remaining.count)), first: first, quantities: quantities)
            }
        }

        let landings = targets.map { entry in
            Solution.Landing(
                pin: entry.pin,
                index: entry.index,
                target: entry.target,
                landed: schedule.price(index: entry.index, quantity: quantities[entry.index], first: first)
            )
        }
        return Solution(
            schedule: schedule,
            solved: solving,
            kept: kept,
            fit: targets.count > solving.count ? .fitted : .exact,
            landings: landings,
            unrounded: unrounded
        )
    }

    /// Least squares for `names` (exact when the counts match), the other
    /// parameters held at their values.
    mutating func fit(
        _ names: [String],
        to targets: [(pin: Pin, index: Int, target: Double)],
        first: Double,
        quantities: [Double]
    ) throws {
        let all = kind.parameterNames
        var rows: [[Double]] = []
        var right: [Double] = []
        for entry in targets {
            let features = kind.features(index: entry.index, quantity: quantities[entry.index], first: first)
            guard !kind.logarithmic || entry.target > 0 else { throw TariffError.notPositive("pin \(entry.pin.option)", entry.target) }
            var y = kind.logarithmic ? log(entry.target) : entry.target
            var row: [Double] = []
            for (position, name) in all.enumerated() {
                if names.contains(name) {
                    row.append(features[position])
                } else {
                    y -= features[position] * (try kind.coordinate(name, value(name)))
                }
            }
            rows.append(row)
            right.append(y)
        }
        let coordinates = try LeastSquares.solve(rows, right)
        for (name, coordinate) in zip(names, coordinates) {
            parameters[name] = kind.parameter(name, fromCoordinate: coordinate)
        }
    }

    static func index(
        of reference: String,
        ids: [String]
    ) -> Int? {
        if let position = Int(reference), ids.indices.contains(position - 1) { return position - 1 }
        return ids.firstIndex { $0.lowercased() == reference.lowercased() }
    }
}

/// Normal equations with partial pivoting; the systems here have one or two unknowns.
enum LeastSquares {
    static func solve(
        _ rows: [[Double]],
        _ right: [Double]
    ) throws -> [Double] {
        let n = rows.first?.count ?? 0
        guard n > 0, rows.count >= n else { throw TariffError.underdetermined }
        var matrix = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: n)
        for (row, y) in zip(rows, right) {
            for i in 0..<n {
                for j in 0..<n { matrix[i][j] += row[i] * row[j] }
                matrix[i][n] += row[i] * y
            }
        }
        for column in 0..<n {
            guard let pivot = (column..<n).max(by: { abs(matrix[$0][column]) < abs(matrix[$1][column]) }),
                  abs(matrix[pivot][column]) > 1e-12 else { throw TariffError.underdetermined }
            matrix.swapAt(column, pivot)
            for row in 0..<n where row != column {
                let factor = matrix[row][column] / matrix[column][column]
                for j in column...n { matrix[row][j] -= factor * matrix[column][j] }
            }
        }
        return (0..<n).map { matrix[$0][n] / matrix[$0][$0] }
    }
}
