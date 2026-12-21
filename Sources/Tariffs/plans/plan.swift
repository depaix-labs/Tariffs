/// A membership: a fee per period that buys a discount, access and usage
/// allowances. The BahnCard is one: a yearly fee, then 25, 50 or 100 percent
/// off every ticket. Buyers sort themselves by how much they use.
public struct Plan: Codable, Sendable, Equatable {
    public enum Period: String, Codable, Sendable, CaseIterable {
        case month, quarter, year

        /// How many periods a year holds.
        public var perYear: Double {
            switch self {
            case .month: 12
            case .quarter: 4
            case .year: 1
            }
        }
    }

    public var id: String
    public var name: String
    public var fee: Double
    public var period: Period
    /// Percent off for the holder (25, 50, 100).
    public var discount: Double
    /// What the discount applies to: option ids or tags; empty: everything.
    public var on: [String]
    /// How a discounted price is rounded; nil: exact.
    public var rounding: Rounding?
    /// What the plan gives besides money: `access: 'members'`, `seats: 2`.
    public var grants: [String: Value]
    /// Metered use included per period, by meter (`harness`).
    public var allowances: [String: Allowance]
    public var note: String

    public init(
        id: String,
        name: String? = nil,
        fee: Double,
        period: Period = .year,
        discount: Double = 0,
        on: [String] = [],
        rounding: Rounding? = nil,
        grants: [String: Value] = [:],
        allowances: [String: Allowance] = [:],
        note: String = ""
    ) {
        self.id = id
        self.name = name ?? id
        self.fee = fee
        self.period = period
        self.discount = discount
        self.on = on
        self.rounding = rounding
        self.grants = grants
        self.allowances = allowances
        self.note = note
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        self.init(
            id: id,
            name: try container.decodeIfPresent(String.self, forKey: .name),
            fee: try container.decode(Double.self, forKey: .fee),
            period: try container.decodeIfPresent(Period.self, forKey: .period) ?? .year,
            discount: try container.decodeIfPresent(Double.self, forKey: .discount) ?? 0,
            on: try container.decodeIfPresent([String].self, forKey: .on) ?? [],
            rounding: try container.decodeIfPresent(Rounding.self, forKey: .rounding),
            grants: try container.decodeIfPresent([String: Value].self, forKey: .grants) ?? [:],
            allowances: try container.decodeIfPresent([String: Allowance].self, forKey: .allowances) ?? [:],
            note: try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        )
        guard (0...100).contains(discount) else { throw TariffError.badPlan(id, "discount \(discount) is not a percentage") }
    }

    public var feePerYear: Double { fee * period.perYear }

    /// Whether the discount applies to this option.
    public func covers(
        _ option: Option
    ) -> Bool {
        on.isEmpty || on.contains(option.id) || option.tags.contains(where: on.contains)
    }

    /// The yearly spend on covered options at which the plan pays for itself
    /// against buying without it; nil without a discount.
    public var breakEven: Double? {
        discount > 0 ? feePerYear / (discount / 100) : nil
    }
}

/// Metered use a plan includes per period: what is included, and what each
/// unit beyond it costs (nil: a hard cap).
public struct Allowance: Codable, Sendable, Equatable {
    public var included: Double
    public var overage: Double?

    public init(
        included: Double,
        overage: Double? = nil
    ) {
        self.included = included
        self.overage = overage
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            included: try container.decode(Double.self, forKey: .included),
            overage: try container.decodeIfPresent(Double.self, forKey: .overage)
        )
    }
}

/// A kind of buyer: what they buy and use in a year, and the plan the menu
/// means them to choose. `Menu.compare` checks that they would.
public struct Profile: Codable, Sendable, Equatable {
    public struct Purchase: Codable, Sendable, Equatable {
        public var selection: Selection
        public var perYear: Double

        public init(
            selection: Selection,
            perYear: Double = 1
        ) {
            self.selection = selection
            self.perYear = perYear
        }

        private enum CodingKeys: String, CodingKey {
            case perYear
        }

        /// The selection's fields sit beside `perYear`.
        public init(
            from decoder: any Decoder
        ) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                selection: try Selection(from: decoder),
                perYear: try container.decodeIfPresent(Double.self, forKey: .perYear) ?? 1
            )
        }

        public func encode(
            to encoder: any Encoder
        ) throws {
            try selection.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(perYear, forKey: .perYear)
        }
    }

    public var id: String
    public var name: String
    public var purchases: [Purchase]
    /// Metered use per year, by meter.
    public var usage: [String: Double]
    /// The plan this buyer should find cheapest; `none` for no plan.
    public var expects: String?
    /// How many buyers of this kind a year: weighs them in the levers.
    public var count: Double

    public init(
        id: String,
        name: String? = nil,
        purchases: [Purchase] = [],
        usage: [String: Double] = [:],
        expects: String? = nil,
        count: Double = 1
    ) {
        self.id = id
        self.name = name ?? id
        self.purchases = purchases
        self.usage = usage
        self.expects = expects
        self.count = count
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        self.init(
            id: id,
            name: try container.decodeIfPresent(String.self, forKey: .name),
            purchases: try container.decodeIfPresent([Purchase].self, forKey: .purchases) ?? [],
            usage: try container.decodeIfPresent([String: Double].self, forKey: .usage) ?? [:],
            expects: try container.decodeIfPresent(String.self, forKey: .expects),
            count: try container.decodeIfPresent(Double.self, forKey: .count) ?? 1
        )
    }
}
