/// A price menu: the options at the top (with their sub-options), the
/// schedule that prices them, and how prices are rounded, taxed, paid and
/// raised. Loads from a frame or JSON file; `Variant`s are named changes to it.
public struct Menu: Codable, Sendable, Equatable {
    public var name: String
    /// The measure unit prices divide by (`sessions`); a schedule may name its own.
    public var unit: String?
    /// Shown before amounts.
    public var currency: String
    public var options: [Option]
    /// How many top options a buyer picks.
    public var choice: Choice
    /// Prices the top options that have no price of their own.
    public var schedule: Schedule?
    /// Applied to every price a schedule computes; fixed prices stay as given.
    public var rounding: Rounding?
    public var tax: Tax?
    public var terms: Terms?
    public var surcharges: [Surcharge]
    /// What a visit adds, by zone, nearest first.
    public var travel: [TravelZone]
    public var variants: [Variant]
    /// Named constants formulas read (`base`, `overlap`); variants and fits change them.
    public var parameters: [String: Double]
    /// Tables formulas look values up in.
    public var tables: [Table]
    /// Past prices, for fitting parameters to them.
    public var observations: [Observation]
    /// What options cost to deliver: margins, contribution per hour, a margin floor.
    public var costs: Costs?
    /// Memberships: a fee for a discount, access and allowances.
    public var plans: [Plan]
    /// Kinds of buyer, to compare the plans against.
    public var profiles: [Profile]
    /// Metered use without a plan, price per unit by meter; a meter left out
    /// is for members only.
    public var meters: [String: Double]
    /// Psychological price thresholds the `thresholds` check holds prices to.
    public var thresholds: Thresholds?
    /// The value formula of every option without its own.
    public var value: Formula?
    /// The share of value prices should capture (`valueCapture` check).
    public var capture: ValueBand?
    /// How the top options share their buyers (cannibalisation).
    public var market: Market?

    public init(
        name: String,
        unit: String? = nil,
        currency: String = "€",
        options: [Option],
        choice: Choice = .one,
        schedule: Schedule? = nil,
        rounding: Rounding? = nil,
        tax: Tax? = nil,
        terms: Terms? = nil,
        surcharges: [Surcharge] = [],
        travel: [TravelZone] = [],
        variants: [Variant] = [],
        parameters: [String: Double] = [:],
        tables: [Table] = [],
        observations: [Observation] = [],
        costs: Costs? = nil,
        plans: [Plan] = [],
        profiles: [Profile] = [],
        meters: [String: Double] = [:],
        thresholds: Thresholds? = nil,
        value: Formula? = nil,
        capture: ValueBand? = nil,
        market: Market? = nil
    ) {
        self.name = name
        self.unit = unit
        self.currency = currency
        self.options = options
        self.choice = choice
        self.schedule = schedule
        self.rounding = rounding
        self.tax = tax
        self.terms = terms
        self.surcharges = surcharges
        self.travel = travel
        self.variants = variants
        self.parameters = parameters
        self.tables = tables
        self.observations = observations
        self.costs = costs
        self.plans = plans
        self.profiles = profiles
        self.meters = meters
        self.thresholds = thresholds
        self.value = value
        self.capture = capture
        self.market = market
    }

    private enum CodingKeys: String, CodingKey {
        case name, unit, currency, options, choice, schedule, rounding, tax, terms, surcharges, travel, variants
        case parameters, tables, observations, costs, plans, profiles, meters, thresholds, value, capture, market
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try container.decodeIfPresent(String.self, forKey: .name) ?? "menu",
            unit: try container.decodeIfPresent(String.self, forKey: .unit),
            currency: try container.decodeIfPresent(String.self, forKey: .currency) ?? "€",
            options: try container.decode([Option].self, forKey: .options),
            choice: try container.decodeIfPresent(Choice.self, forKey: .choice) ?? .one,
            schedule: try container.decodeIfPresent(Schedule.self, forKey: .schedule),
            rounding: try container.decodeIfPresent(Rounding.self, forKey: .rounding),
            tax: try container.decodeIfPresent(Tax.self, forKey: .tax),
            terms: try container.decodeIfPresent(Terms.self, forKey: .terms),
            surcharges: try container.decodeIfPresent([Surcharge].self, forKey: .surcharges) ?? [],
            travel: try container.decodeIfPresent([TravelZone].self, forKey: .travel) ?? [],
            variants: try container.decodeIfPresent([Variant].self, forKey: .variants) ?? [],
            parameters: try container.decodeIfPresent([String: Double].self, forKey: .parameters) ?? [:],
            tables: try container.decodeIfPresent([Table].self, forKey: .tables) ?? [],
            observations: try container.decodeIfPresent([Observation].self, forKey: .observations) ?? [],
            costs: try container.decodeIfPresent(Costs.self, forKey: .costs),
            plans: try container.decodeIfPresent([Plan].self, forKey: .plans) ?? [],
            profiles: try container.decodeIfPresent([Profile].self, forKey: .profiles) ?? [],
            meters: try container.decodeIfPresent([String: Double].self, forKey: .meters) ?? [:],
            thresholds: try container.decodeIfPresent(Thresholds.self, forKey: .thresholds),
            value: try container.decodeIfPresent(Formula.self, forKey: .value),
            capture: try container.decodeIfPresent(ValueBand.self, forKey: .capture),
            market: try container.decodeIfPresent(Market.self, forKey: .market)
        )
    }

    /// The menu as one option: the top of the tree.
    public var root: Option {
        Option(id: name, name: name, children: options, choice: choice, schedule: schedule)
    }

    public func variant(
        _ id: String
    ) throws -> Variant {
        guard let variant = variants.first(where: { $0.id.lowercased() == id.lowercased() }) else {
            throw TariffError.unknownVariant(id)
        }
        return variant
    }

    public func plan(
        _ id: String
    ) throws -> Plan {
        guard let plan = plans.first(where: { $0.id.lowercased() == id.lowercased() }) else {
            throw TariffError.unknownPlan(id)
        }
        return plan
    }

    public func surcharge(
        _ id: String
    ) throws -> Surcharge {
        guard let surcharge = surcharges.first(where: { $0.id.lowercased() == id.lowercased() }) else {
            throw TariffError.unknownSurcharge(id)
        }
        return surcharge
    }
}

/// A named change to a menu's top schedule and options: a preset to compare.
/// Everything left out keeps the menu's value; pins replace the menu's pins.
public struct Variant: Codable, Sendable, Equatable {
    public var id: String
    public var note: String
    public var kind: Schedule.Kind?
    public var parameters: [String: Double]
    public var pins: [Pin]?
    public var keep: [String]?
    public var round: [String: Double]?
    /// New quantities of the unit measure, by option id or position.
    public var quantities: [String: Double]
    /// New names, by option id or position.
    public var names: [String: String]

    public init(
        id: String,
        note: String = "",
        kind: Schedule.Kind? = nil,
        parameters: [String: Double] = [:],
        pins: [Pin]? = nil,
        keep: [String]? = nil,
        round: [String: Double]? = nil,
        quantities: [String: Double] = [:],
        names: [String: String] = [:]
    ) {
        self.id = id
        self.note = note
        self.kind = kind
        self.parameters = parameters
        self.pins = pins
        self.keep = keep
        self.round = round
        self.quantities = quantities
        self.names = names
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            note: try container.decodeIfPresent(String.self, forKey: .note) ?? "",
            kind: try container.decodeIfPresent(Schedule.Kind.self, forKey: .kind),
            parameters: try container.decodeIfPresent([String: Double].self, forKey: .parameters) ?? [:],
            pins: try container.decodeIfPresent([Pin].self, forKey: .pins),
            keep: try container.decodeIfPresent([String].self, forKey: .keep),
            round: try container.decodeIfPresent([String: Double].self, forKey: .round),
            quantities: try container.decodeIfPresent([String: Double].self, forKey: .quantities) ?? [:],
            names: try container.decodeIfPresent([String: String].self, forKey: .names) ?? [:]
        )
    }

    /// What the variant changes, in one line.
    public var summary: String {
        var parts: [String] = []
        if let kind { parts.append(kind.rawValue) }
        parts += parameters.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.plain)" }
        if let pins { parts += pins.map(\.text) }
        if let keep, !keep.isEmpty { parts.append("keep \(keep.joined(separator: ","))") }
        if let round { parts += round.sorted { $0.key < $1.key }.map { "\($0.key) to \($0.value.plain)" } }
        parts += quantities.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value.plain)" }
        parts += names.sorted { $0.key < $1.key }.map { "\($0.key) as \($0.value)" }
        return parts.isEmpty ? "as the menu" : parts.joined(separator: ", ")
    }

    /// Later variants win field by field; pins, keep and round are replaced whole.
    public func merging(
        _ later: Variant
    ) -> Variant {
        Variant(
            id: later.id,
            note: later.note.isEmpty ? note : later.note,
            kind: later.kind ?? kind,
            parameters: parameters.merging(later.parameters) { $1 },
            pins: later.pins ?? pins,
            keep: later.keep ?? keep,
            round: later.round ?? round,
            quantities: quantities.merging(later.quantities) { $1 },
            names: names.merging(later.names) { $1 }
        )
    }
}

extension Menu {
    /// The menu with a variant's changes.
    public func applying(
        _ variant: Variant
    ) throws -> Menu {
        var menu = self
        // A name the menu's parameters have is theirs; the rest belong to the schedule.
        var scheduleParameters: [String: Double] = [:]
        for (name, value) in variant.parameters {
            if menu.parameters[name] != nil {
                menu.parameters[name] = value
            } else {
                scheduleParameters[name] = value
            }
        }
        if variant.kind != nil || !scheduleParameters.isEmpty || variant.pins != nil || variant.keep != nil || variant.round != nil {
            var schedule = menu.schedule ?? Schedule(kind: variant.kind ?? .arithmetic)
            if let kind = variant.kind, kind != schedule.kind {
                schedule = Schedule(kind: kind, on: schedule.on, round: [:])
            }
            for (name, value) in scheduleParameters {
                guard schedule.kind.parameterNames.contains(name) else {
                    throw TariffError.unknownParameter(name, kind: schedule.kind)
                }
                schedule.parameters[name] = value
            }
            if let pins = variant.pins { schedule.pins = pins }
            if let keep = variant.keep { schedule.keep = keep }
            if let round = variant.round { schedule.round = round }
            menu.schedule = schedule
        }
        let measure = menu.schedule?.on ?? menu.unit ?? "units"
        if menu.unit == nil, !variant.quantities.isEmpty { menu.unit = measure }
        for (reference, quantity) in variant.quantities {
            guard let index = Schedule.index(of: reference, ids: menu.options.map(\.id)) else {
                throw TariffError.unknownOption(reference)
            }
            menu.options[index].measures[measure] = quantity
        }
        for (reference, name) in variant.names {
            guard let index = Schedule.index(of: reference, ids: menu.options.map(\.id)) else {
                throw TariffError.unknownOption(reference)
            }
            menu.options[index].name = name
        }
        return menu
    }
}
