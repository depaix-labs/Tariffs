/// What a buyer chooses: an option, the children picked inside it (each
/// with its own inputs), inputs for the whole (a zone, a distance), and
/// surcharges.
public struct Selection: Codable, Sendable, Equatable {
    /// The option's path, ids or positions joined by `/`; empty: the menu itself.
    public var option: String
    public var picks: [Pick]
    public var inputs: [String: Value]
    public var surcharges: [String]
    /// The buyer's plan, by id: its discount applies after surcharges.
    public var plan: String?
    /// Visits to the buyer: added last, so no surcharge or discount applies to them.
    public var travel: Travel?

    public init(
        option: String = "",
        picks: [Pick] = [],
        inputs: [String: Value] = [:],
        surcharges: [String] = [],
        plan: String? = nil,
        travel: Travel? = nil
    ) {
        self.option = option
        self.picks = picks
        self.inputs = inputs
        self.surcharges = surcharges
        self.plan = plan
        self.travel = travel
    }

    enum CodingKeys: String, CodingKey {
        case option, picks, inputs, surcharges, plan, travel
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            option: try container.decodeIfPresent(String.self, forKey: .option) ?? "",
            picks: try container.decodeIfPresent([Pick].self, forKey: .picks) ?? [],
            inputs: try container.decodeIfPresent([String: Value].self, forKey: .inputs) ?? [:],
            surcharges: try container.decodeIfPresent([String].self, forKey: .surcharges) ?? [],
            plan: try container.decodeIfPresent(String.self, forKey: .plan),
            travel: try container.decodeIfPresent(Travel.self, forKey: .travel)
        )
    }

    public var path: [String] {
        option.split(separator: "/").map(String.init)
    }
}

/// A picked child, with the inputs that belong to it (its severity, how many outcomes).
public struct Pick: Codable, Sendable, Equatable {
    public var id: String
    public var inputs: [String: Value]

    public init(
        id: String,
        inputs: [String: Value] = [:]
    ) {
        self.id = id
        self.inputs = inputs
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            inputs: try container.decodeIfPresent([String: Value].self, forKey: .inputs) ?? [:]
        )
    }

    /// `id` or `id:name=value,name=value`.
    public init(
        parsing text: String
    ) throws {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        guard let id = parts.first, !id.isEmpty else { throw TariffError.badPick(text) }
        var inputs: [String: Value] = [:]
        if parts.count == 2 {
            for assignment in parts[1].split(separator: ",") {
                let pair = assignment.split(separator: "=", maxSplits: 1).map(String.init)
                guard pair.count == 2, !pair[0].isEmpty else { throw TariffError.badPick(text) }
                inputs[pair[0]] = Value(parsing: pair[1])
            }
        }
        self.init(id: id, inputs: inputs)
    }
}

/// A price that was asked before, for fitting: a selection and what it cost.
public struct Observation: Codable, Sendable, Equatable {
    public var selection: Selection
    public var price: Double
    public var note: String

    public init(
        selection: Selection,
        price: Double,
        note: String = ""
    ) {
        self.selection = selection
        self.price = price
        self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case price, note
    }

    /// The selection's fields sit beside `price` and `note`.
    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            selection: try Selection(from: decoder),
            price: try container.decode(Double.self, forKey: .price),
            note: try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        )
    }

    public func encode(
        to encoder: any Encoder
    ) throws {
        try selection.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(price, forKey: .price)
        if !note.isEmpty { try container.encode(note, forKey: .note) }
    }
}

/// A selection priced, with every step that led to the price.
public struct Quote: Sendable, Equatable {
    public struct Line: Sendable, Equatable {
        public let id: String
        public let name: String
        public let price: Double
    }

    public struct Applied: Sendable, Equatable {
        public let surcharge: Surcharge
        public let before: Double
        public let after: Double
    }

    /// A plan's discount on the part of the price it covers.
    public struct Discount: Sendable, Equatable {
        public let plan: Plan
        /// The part of the price the plan covers.
        public let covered: Double
        public let amount: Double
    }

    /// Visits to the buyer.
    public struct TravelCharge: Sendable, Equatable {
        public let zone: TravelZone
        public let visits: Double
        public let amount: Double
    }

    public let option: Option
    /// The option's own price (its formula, schedule or fixed price), picks
    /// included when the formula reads them.
    public let base: Double
    /// Picks added on top, when the option has no formula of its own.
    public let added: [Quote.Line]
    /// Every pick's own price.
    public let picks: [Quote.Line]
    public let surcharges: [Applied]
    public let discount: Discount?
    public let travel: TravelCharge?
    /// Travel included.
    public let total: Double
    public let steps: [Step]
    public let excludingTax: Double?
    public let instalments: Int?
    /// Costs against the total without travel, when the menu has costs.
    public let margin: Margin?
    /// Value to the buyer against the total without travel: the option's value formula, or
    /// the sum of the picks' values when only they have one.
    public let captured: Captured?
}

extension Menu {
    /// Prices a selection. `exact` skips the rounding functions of formulas
    /// (fitting needs smooth prices).
    public func quote(
        _ selection: Selection,
        exact: Bool = false
    ) throws -> Quote {
        let path = selection.path
        let tree = try priced()
        guard let node = tree.descendant(path) else { throw TariffError.unknownOption(selection.option) }
        let option = node.option
        let evaluator = Evaluator(menu: self, exact: exact)

        var picked: [(option: Option, priced: Priced, inputs: [String: Value])] = []
        for pick in selection.picks {
            guard let child = node.child(pick.id) else {
                throw TariffError.picks(option.id, "has no option \(pick.id)")
            }
            guard !picked.contains(where: { $0.option.id == child.id }) else {
                throw TariffError.picks(option.id, "\(child.id) picked twice")
            }
            picked.append((child.option, child, pick.inputs))
        }
        switch option.choice {
        case .one where picked.count > 1:
            throw TariffError.picks(option.id, "picks one option, got \(picked.count)")
        case .all where !picked.isEmpty:
            throw TariffError.picks(option.id, "is a bundle; its options come with it")
        default:
            break
        }
        if let limit = option.limit, picked.count > limit {
            throw TariffError.picks(option.id, "picks at most \(limit), got \(picked.count)")
        }

        var topValues = Self.measureValues(option)
        for (name, value) in selection.inputs { topValues[name] = (value, "input") }
        let top = Scope(values: topValues)

        var children: [Scope.Child] = []
        var pickValues: [Captured] = []
        var lines: [Quote.Line] = []
        var pickSteps: [Step] = []
        for entry in picked {
            var values = Self.measureValues(entry.option)
            for (name, value) in entry.inputs { values[name] = (value, "input for \(entry.option.name)") }
            let scope = Scope(values: values, parent: top)
            let price: Double
            if let own = entry.option.price {
                price = own
            } else if let formula = entry.option.formula {
                let (value, steps) = try evaluator.evaluate(formula, in: scope)
                price = value
                pickSteps.append(Step(label: "\(entry.option.name): \(formula.source)", value: .number(value), steps: steps))
            } else if let fixed = entry.priced.price {
                price = fixed
            } else {
                throw TariffError.unpriced(entry.option.id)
            }
            lines.append(Quote.Line(id: entry.option.id, name: entry.option.name, price: price))
            values["price"] = (.number(price), "price of \(entry.option.name)")
            if let worth = try captured(entry.option, price: price, values: values, parent: top) {
                values["value"] = (.number(worth.value), "value of \(entry.option.name)")
                pickValues.append(worth)
            }
            children.append(Scope.Child(option: entry.option, scope: Scope(values: values, parent: top)))
        }

        var steps: [Step] = []
        let base: Double
        var added: [Quote.Line] = []
        if let formula = option.formula {
            let (value, inner) = try evaluator.evaluate(formula, in: Scope(values: topValues, children: children))
            base = value
            steps += pickSteps
            steps.append(Step(label: "\(option.name): \(formula.source)", value: .number(value), steps: inner))
        } else {
            base = node.price ?? 0
            if node.price != nil {
                steps.append(Step(label: option.name, value: .number(base), note: node.source.rawValue))
            }
            added = lines
            steps += pickSteps
            for line in lines where !pickSteps.contains(where: { $0.label.hasPrefix(line.name + ":") }) {
                steps.append(Step(label: line.name, value: .number(line.price)))
            }
        }

        // Costs read the selection's names; a single pick (a package from a
        // ladder) adds its measures and inputs.
        var costValues = topValues
        if picked.count == 1, let only = picked.first {
            for (name, value) in Self.measureValues(only.option) { costValues[name] = value }
            for (name, value) in only.inputs { costValues[name] = (value, "input for \(only.option.name)") }
        }

        var total = base + added.map(\.price).reduce(0, +)
        var applied: [Quote.Applied] = []
        for id in selection.surcharges {
            let surcharge = try surcharge(id)
            let after = surcharge.adjustment.apply(to: total)
            applied.append(Quote.Applied(surcharge: surcharge, before: total, after: after))
            total = after
        }

        // The plan last: on the whole when it covers the option, else on the
        // picks it covers (their share of the surcharged total).
        var discount: Quote.Discount?
        if let id = selection.plan {
            let plan = try plan(id)
            let subtotal = base + added.map(\.price).reduce(0, +)
            let coveredPart: Double
            if plan.covers(option) {
                coveredPart = subtotal
            } else {
                coveredPart = zip(picked, lines).filter { plan.covers($0.0.option) }.map(\.1.price).reduce(0, +)
                    * (option.formula == nil ? 1 : 0)
            }
            let covered = subtotal > 0 ? total * coveredPart / subtotal : 0
            if covered > 0, plan.discount > 0 {
                let exactDiscount = covered * plan.discount / 100
                let after = plan.rounding.map { $0.apply(to: total - exactDiscount) } ?? (total - exactDiscount)
                discount = Quote.Discount(plan: plan, covered: covered, amount: total - after)
                total = after
            }
        }

        // Travel pays for the driving: it is no part of the price that
        // margins and value are measured on.
        let price = total
        let units = (schedule?.on ?? unit).flatMap { unit in
            option.measure(unit) ?? (picked.count == 1 ? picked[0].option.measure(unit) : nil)
        }
        let travel = try selection.travel.map { try charge($0, units: units) }
        total += travel?.amount ?? 0
        return Quote(
            option: option,
            base: base,
            added: added,
            picks: lines,
            surcharges: applied,
            discount: discount,
            travel: travel,
            total: total,
            steps: steps,
            excludingTax: tax?.excluding(total),
            instalments: terms?.count(for: total),
            margin: try margin(price: price, values: costValues, children: children, exact: exact),
            captured: try captured(option, price: price, values: costValues, children: children)
                ?? (pickValues.isEmpty ? nil : Captured(
                    value: pickValues.map(\.value).reduce(0, +),
                    price: price,
                    steps: pickValues.flatMap(\.steps)
                ))
        )
    }
}
