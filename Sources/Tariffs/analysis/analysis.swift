/// The figures of a row of options (a ladder): what each costs per unit, what
/// an upgrade costs and buys, and how the row slants.
public struct Analysis: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public let id: String
        public let name: String
        public let price: Double
        /// Quantity of the measure; nil when the option has none.
        public let units: Double?
        public let unitPrice: Double?
        /// Unit price against the first option's, as a fraction (−0.24 = 24% less).
        public let versusEntry: Double?
        /// Price over the previous option.
        public let upgrade: Double?
        /// Upgrade as a share of the previous price (0.5 = +50%).
        public let relativeStep: Double?
        /// What one more unit costs inside the upgrade.
        public let marginalRate: Double?
        public let excludingTax: Double?
        public let instalments: Int?
        public let instalment: Double?
    }

    public let measure: String?
    public let rows: [Row]

    public init(
        _ priced: Priced,
        measure: String?,
        tax: Tax? = nil,
        terms: Terms? = nil
    ) {
        self.measure = measure
        let options = priced.children.filter { $0.price != nil }
        var rows: [Row] = []
        let entryUnits = measure.flatMap { options.first?.option.measure($0) }
        let entryRate = entryUnits.flatMap { units in options.first?.price.map { $0 / units } }
        for (index, option) in options.enumerated() {
            let price = option.price ?? 0
            let units = measure.flatMap { option.option.measure($0) }
            let unitPrice = units.flatMap { $0 > 0 ? price / $0 : nil }
            let previous = index > 0 ? options[index - 1] : nil
            let previousPrice = previous?.price
            let previousUnits = measure.flatMap { previous?.option.measure($0) }
            let upgrade = previousPrice.map { price - $0 }
            let added = units.flatMap { units in previousUnits.map { units - $0 } }
            let count = terms?.count(for: price)
            rows.append(Row(
                id: option.id,
                name: option.name,
                price: price,
                units: units,
                unitPrice: unitPrice,
                versusEntry: index == 0 ? nil : unitPrice.flatMap { rate in entryRate.map { rate / $0 - 1 } },
                upgrade: upgrade,
                relativeStep: upgrade.flatMap { step in previousPrice.flatMap { $0 != 0 ? step / $0 : nil } },
                marginalRate: upgrade.flatMap { step in added.flatMap { $0 != 0 ? step / $0 : nil } },
                excludingTax: tax?.excluding(price),
                instalments: count,
                instalment: count.map { price / Double($0) }
            ))
        }
        self.rows = rows
    }

    /// The first option's unit price.
    public var entryRate: Double? { rows.first?.unitPrice }

    /// Each upgrade's marginal rate against the entry rate: 1 means no reward
    /// for going up, below 1 rewards it.
    public var marginalRatios: [Double] {
        guard let entryRate, entryRate > 0 else { return [] }
        return rows.dropFirst().compactMap { $0.marginalRate.map { $0 / entryRate } }
    }

    /// How far under the entry rate the top option's unit price is (0.14 = 14% less).
    public var topDiscount: Double? {
        guard let entryRate, entryRate > 0, let top = rows.last?.unitPrice, rows.count > 1 else { return nil }
        return 1 - top / entryRate
    }

    /// Top price over entry price.
    public var spread: Double? {
        guard let first = rows.first?.price, first > 0, let last = rows.last?.price, rows.count > 1 else { return nil }
        return last / first
    }

    /// Units each upgrade adds.
    public var addedUnits: [Double] {
        zip(rows.dropFirst(), rows).compactMap { next, previous in
            next.units.flatMap { units in previous.units.map { units - $0 } }
        }
    }
}

extension Menu {
    /// The analysis of the top row of options.
    public func analysis() throws -> Analysis {
        Analysis(try priced(), measure: schedule?.on ?? unit, tax: tax, terms: terms)
    }
}
