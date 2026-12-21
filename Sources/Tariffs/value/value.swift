/// What an option is worth to the buyer against what it costs them: the
/// share of the value the price captures, and the surplus the buyer keeps.
/// Simon: price follows value; a price above the value doesn't sell, and one
/// far below it leaves money with the buyer.
public struct Captured: Sendable, Equatable {
    /// To the buyer, in money (compared with the price as they pay it, VAT included).
    public let value: Double
    public let price: Double
    public let steps: [Step]

    /// Price over value (0.3: the price takes 30% of the value).
    public var share: Double? { value > 0 ? price / value : nil }
    /// What the buyer keeps: value minus price.
    public var surplus: Double { value - price }
}

/// The share of value a menu means its prices to capture.
public struct ValueBand: Codable, Sendable, Equatable {
    public var low: Double?
    public var high: Double?

    public init(
        low: Double? = nil,
        high: Double? = nil
    ) {
        self.low = low
        self.high = high
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            low: try container.decodeIfPresent(Double.self, forKey: .low),
            high: try container.decodeIfPresent(Double.self, forKey: .high)
        )
    }
}

extension Menu {
    /// The value formula for an option: its own, else the menu's default.
    func valueFormula(
        for option: Option
    ) -> Formula? {
        option.value ?? value
    }

    /// An option's value at a price, in a scope of names; nil without a value formula.
    func captured(
        _ option: Option,
        price: Double,
        values: [String: (value: Value, source: String)],
        children: [Scope.Child] = [],
        parent: Scope? = nil
    ) throws -> Captured? {
        guard let formula = valueFormula(for: option) else { return nil }
        var scoped = values
        scoped["price"] = (.number(price), "the price")
        let (worth, steps) = try Evaluator(menu: self, exact: false).evaluate(formula, in: Scope(values: scoped, children: children, parent: parent))
        return Captured(value: worth, price: price, steps: [Step(label: "value: \(formula.source)", value: .number(worth), steps: steps)])
    }

    /// The value of every priced option of the top row, in the order of the analysis.
    public func captures() throws -> [Captured?] {
        try priced().children.filter { $0.price != nil }.map { option in
            try captured(option.option, price: option.price ?? 0, values: Self.measureValues(option.option))
        }
    }
}
