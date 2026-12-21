/// One thing a buyer can choose. An option can hold any number of children
/// (packages of a ladder, add-ons, sub-options), to any depth.
///
/// An option's price is its own `price` when given. Otherwise its parent's
/// schedule prices it from its place among the children and its quantity of
/// the schedule's measure. An option with neither is a group: priced by
/// what is chosen inside it.
public struct Option: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    /// A fixed price; wins over the parent's schedule.
    public var price: Double?
    /// What the option contains, by measure: `sessions: 5`, `weeks: 10`.
    public var measures: [String: Double]
    /// Anything a presenter wants to carry along (copy, badges); never read here.
    public var data: [String: String]
    public var children: [Option]
    /// How many children a buyer picks.
    public var choice: Choice
    /// Prices the children that have no price of their own, in order.
    public var schedule: Schedule?
    /// The option's price as an equation over its measures, the buyer's
    /// inputs, the menu's parameters and tables, and the picked children.
    public var formula: Formula?
    /// At most this many children picked (`choice: any`).
    public var limit: Int?
    /// Labels a plan's discount can name (`sessions`, `content`).
    public var tags: [String]
    /// How many sell a year at a price: for the profit-maximising price.
    public var demand: Demand?
    /// What the option is worth to the buyer, in money; reads `price` too.
    public var value: Formula?

    public init(
        id: String,
        name: String? = nil,
        price: Double? = nil,
        measures: [String: Double] = [:],
        data: [String: String] = [:],
        children: [Option] = [],
        choice: Choice = .one,
        schedule: Schedule? = nil,
        formula: Formula? = nil,
        limit: Int? = nil,
        tags: [String] = [],
        demand: Demand? = nil,
        value: Formula? = nil
    ) {
        self.id = id
        self.name = name ?? id
        self.price = price
        self.measures = measures
        self.data = data
        self.children = children
        self.choice = choice
        self.schedule = schedule
        self.formula = formula
        self.limit = limit
        self.tags = tags
        self.demand = demand
        self.value = value
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, price, measures, data, children, choice, schedule, formula, limit, tags, demand, value
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        self.init(
            id: id,
            name: try container.decodeIfPresent(String.self, forKey: .name),
            price: try container.decodeIfPresent(Double.self, forKey: .price),
            measures: try container.decodeIfPresent([String: Double].self, forKey: .measures) ?? [:],
            data: try container.decodeIfPresent([String: String].self, forKey: .data) ?? [:],
            children: try container.decodeIfPresent([Option].self, forKey: .children) ?? [],
            choice: try container.decodeIfPresent(Choice.self, forKey: .choice) ?? .one,
            schedule: try container.decodeIfPresent(Schedule.self, forKey: .schedule),
            formula: try container.decodeIfPresent(Formula.self, forKey: .formula),
            limit: try container.decodeIfPresent(Int.self, forKey: .limit),
            tags: try container.decodeIfPresent([String].self, forKey: .tags) ?? [],
            demand: try container.decodeIfPresent(Demand.self, forKey: .demand),
            value: try container.decodeIfPresent(Formula.self, forKey: .value)
        )
    }

    public func measure(
        _ name: String
    ) -> Double? {
        measures[name]
    }

    /// The child with this id, or at this 1-based position.
    public func child(
        _ reference: String
    ) -> (index: Int, option: Option)? {
        if let position = Int(reference), children.indices.contains(position - 1) {
            return (position - 1, children[position - 1])
        }
        guard let index = children.firstIndex(where: { $0.id.lowercased() == reference.lowercased() }) else {
            return nil
        }
        return (index, children[index])
    }

    /// The option at a path of ids or positions below this one.
    public func descendant(
        _ path: [String]
    ) -> Option? {
        guard let first = path.first else { return self }
        return child(first)?.option.descendant(Array(path.dropFirst()))
    }

    /// The first option with this id, this one included, depth first.
    public func find(
        _ id: String
    ) -> Option? {
        if self.id == id { return self }
        for child in children {
            if let found = child.find(id) { return found }
        }
        return nil
    }

    /// Whether this option or one below it matches.
    public func find(
        where matches: (Option) -> Bool
    ) -> Bool {
        matches(self) || children.contains { $0.find(where: matches) }
    }

    /// Changes the first option with this id; false when there is none.
    mutating func update(
        _ id: String,
        _ change: (inout Option) -> Void
    ) -> Bool {
        if self.id == id {
            change(&self)
            return true
        }
        for index in children.indices where children[index].update(id, change) {
            return true
        }
        return false
    }
}

/// How many children of an option a buyer picks.
public enum Choice: String, Codable, Sendable, CaseIterable {
    /// Exactly one: a ladder.
    case one
    /// Any number, none included: add-ons.
    case any
    /// All of them, sold together: a bundle.
    case all
}
