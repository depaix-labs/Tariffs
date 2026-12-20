/// An option with its price worked out, and its children likewise.
public struct Priced: Sendable, Equatable {
    public enum Source: String, Sendable, Equatable {
        /// The option's own price.
        case own
        /// Computed by the parent's schedule (then rounded by the menu).
        case schedule
        /// A bundle: the sum of its children.
        case bundle
        /// A group: priced by what is chosen inside it.
        case group
        /// The option's formula, evaluated without picks or inputs.
        case formula
    }

    public let option: Option
    /// Ids from the top, this option's last.
    public let path: [String]
    public let price: Double?
    /// The schedule's price before the menu's rounding.
    public let exact: Double?
    public let source: Source
    public let children: [Priced]
    /// How this option's own schedule was solved, if it has one.
    public let solution: Solution?

    public var id: String { option.id }
    public var name: String { option.name }

    public func child(
        _ reference: String
    ) -> Priced? {
        guard let index = Schedule.index(of: reference, ids: children.map(\.id)) else { return nil }
        return children[index]
    }

    /// The priced option at a path of ids or positions below this one.
    public func descendant(
        _ path: [String]
    ) -> Priced? {
        guard let first = path.first else { return self }
        return child(first)?.descendant(Array(path.dropFirst()))
    }
}

extension Menu {
    /// Every option priced: pins solved, schedules applied, rounding applied.
    public func priced() throws -> Priced {
        try price(root, path: [], scheduled: nil, measure: unit)
    }

    /// One option's price (by a path of ids or positions) with surcharges, in order.
    public func price(
        of path: [String],
        surcharges asked: [String] = []
    ) throws -> Double {
        guard let priced = try priced().descendant(path) else {
            throw TariffError.unknownOption(path.joined(separator: "/"))
        }
        guard let price = priced.price else { throw TariffError.unpriced(priced.id) }
        return try asked.reduce(price) { amount, id in
            try surcharge(id).adjustment.apply(to: amount)
        }
    }

    private func price(
        _ option: Option,
        path: [String],
        scheduled: Double?,
        measure inherited: String?
    ) throws -> Priced {
        var solution: Solution?
        var computed: [Double?] = Array(repeating: nil, count: option.children.count)
        if let schedule = option.schedule {
            // The schedule's row: the children without children of their own,
            // in order. Groups and bundles beside them are priced by their insides.
            let measure = schedule.on ?? inherited
            let row = try Self.row(of: option, schedule)
            let quantities = row.map { index in measure.flatMap { option.children[index].measure($0) } ?? 0 }
            if schedule.kind == .twoPart || schedule.kind == .power {
                if let missing = zip(row, quantities).first(where: { $0.1 <= 0 }) {
                    throw TariffError.noQuantity(option.children[missing.0].id, measure: measure)
                }
            }
            let solved = try schedule.solve(ids: row.map { option.children[$0].id }, quantities: quantities)
            solution = solved
            let first = quantities.first ?? 1
            for (position, index) in row.enumerated() {
                computed[index] = solved.schedule.price(index: position, quantity: quantities[position], first: first)
            }
        }
        let children = try option.children.enumerated().map { index, child in
            try price(
                child,
                path: path + [child.id],
                scheduled: computed[index],
                measure: option.schedule?.on ?? inherited
            )
        }

        if let own = option.price {
            return Priced(option: option, path: path, price: own, exact: nil, source: .own, children: children, solution: solution)
        }
        if let formula = option.formula {
            // Priced here only when it needs no picks or inputs; a quote prices the rest.
            let value = try? Evaluator(menu: self, exact: false).evaluate(formula, in: Scope(values: Self.measureValues(option)))
            return Priced(option: option, path: path, price: value?.0, exact: nil, source: .formula, children: children, solution: solution)
        }
        if let scheduled {
            let price = rounding?.apply(to: scheduled) ?? scheduled
            return Priced(option: option, path: path, price: price, exact: scheduled, source: .schedule, children: children, solution: solution)
        }
        if option.choice == .all, !children.isEmpty {
            let parts = children.map(\.price)
            guard parts.allSatisfy({ $0 != nil }) else {
                throw TariffError.unpriced(children.first { $0.price == nil }?.id ?? option.id)
            }
            let sum = parts.compactMap { $0 }.reduce(0, +)
            return Priced(option: option, path: path, price: sum, exact: nil, source: .bundle, children: children, solution: solution)
        }
        guard !option.children.isEmpty else { throw TariffError.unpriced(option.id) }
        return Priced(option: option, path: path, price: nil, exact: nil, source: .group, children: children, solution: solution)
    }

    /// The positions of the children a schedule prices.
    static func row(
        of option: Option,
        _ schedule: Schedule
    ) throws -> [Int] {
        guard !schedule.rows.isEmpty else {
            return option.children.indices.filter { option.children[$0].children.isEmpty && option.children[$0].formula == nil }
        }
        return try schedule.rows.map { id in
            guard let index = Schedule.index(of: id, ids: option.children.map(\.id)) else { throw TariffError.unknownOption(id) }
            return index
        }
    }

    static func measureValues(
        _ option: Option
    ) -> [String: (value: Value, source: String)] {
        option.measures.mapValues { (Value.number($0), "measure of \(option.name)") }
    }
}
