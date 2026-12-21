/// What an option costs to deliver, as formulas over the same names a price
/// formula reads, plus `price` and `priceExcludingTax` (for fees on the price).
public struct Costs: Codable, Sendable, Equatable {
    /// The cost of one sale of an option.
    public var formula: Formula
    /// The hours it takes; gives the contribution per hour.
    public var hours: Formula?
    /// The least share of the price excluding tax that must remain after
    /// costs (0.35); the `marginFloor` check holds every price to it.
    public var margin: Double?
    /// Costs that don't move with sales, per year (rent, insurance, salaries).
    public var fixed: Double
    /// What one unit of metered use costs to serve, by meter (`harness: 0.03`).
    public var meters: [String: Double]

    public init(
        formula: Formula,
        hours: Formula? = nil,
        margin: Double? = nil,
        fixed: Double = 0,
        meters: [String: Double] = [:]
    ) {
        self.formula = formula
        self.hours = hours
        self.margin = margin
        self.fixed = fixed
        self.meters = meters
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            formula: try container.decode(Formula.self, forKey: .formula),
            hours: try container.decodeIfPresent(Formula.self, forKey: .hours),
            margin: try container.decodeIfPresent(Double.self, forKey: .margin),
            fixed: try container.decodeIfPresent(Double.self, forKey: .fixed) ?? 0,
            meters: try container.decodeIfPresent([String: Double].self, forKey: .meters) ?? [:]
        )
    }
}

/// An option's costs against its price.
public struct Margin: Sendable, Equatable {
    public let price: Double
    public let priceExcludingTax: Double
    public let cost: Double
    public let hours: Double?
    /// The price excluding tax that leaves the target margin, VAT added back; nil without a target.
    public let floor: Double?
    public let steps: [Step]

    /// What remains of the price excluding tax.
    public var margin: Double { priceExcludingTax - cost }
    /// As a share of the price excluding tax.
    public var share: Double { priceExcludingTax > 0 ? margin / priceExcludingTax : 0 }
    public var perHour: Double? { hours.flatMap { $0 > 0 ? margin / $0 : nil } }
}

extension Menu {
    /// An option's margin at a price, in a scope of names (its measures and inputs).
    func margin(
        price: Double,
        values: [String: (value: Value, source: String)],
        children: [Scope.Child] = [],
        exact: Bool = false
    ) throws -> Margin? {
        guard let costs else { return nil }
        let excluding = tax?.excluding(price) ?? price
        var scoped = values
        scoped["price"] = (.number(price), "the price")
        scoped["priceExcludingTax"] = (.number(excluding), "the price excluding tax")
        let scope = Scope(values: scoped, children: children)
        let evaluator = Evaluator(menu: self, exact: exact)
        let (cost, costSteps) = try evaluator.evaluate(costs.formula, in: scope)
        var steps = [Step(label: "cost: \(costs.formula.source)", value: .number(cost), steps: costSteps)]
        var hours: Double?
        if let formula = costs.hours {
            let (value, hourSteps) = try evaluator.evaluate(formula, in: scope)
            hours = value
            steps.append(Step(label: "hours: \(formula.source)", value: .number(value), steps: hourSteps))
        }
        let floor = costs.margin.map { target -> Double in
            let excludingFloor = target < 1 ? cost / (1 - target) : .infinity
            return tax.map { excludingFloor * (1 + $0.rate / 100) } ?? excludingFloor
        }
        return Margin(price: price, priceExcludingTax: excluding, cost: cost, hours: hours, floor: floor, steps: steps)
    }

    /// The margin of every priced option of the top row, in the order of the analysis.
    public func margins() throws -> [Margin?] {
        let tree = try priced()
        return try tree.children.filter { $0.price != nil }.map { option in
            try margin(price: option.price ?? 0, values: Self.measureValues(option.option))
        }
    }
}
