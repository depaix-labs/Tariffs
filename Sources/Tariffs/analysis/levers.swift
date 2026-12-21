import Foundation

/// What one kind of buyer brings in and costs in a year under one plan.
public struct BuyerMargin: Sendable, Equatable {
    public let profile: Profile
    /// Nil: no plan.
    public let plan: Plan?
    /// Fee, purchases after the discount and metered overage, excluding tax.
    public let revenue: Double
    /// Delivering the purchases (the menu's cost formula).
    public let purchaseCost: Double
    /// Serving the metered use the plan allows (`costs.meters`).
    public let usageCost: Double
    /// Whether the plan allows all of the buyer's use.
    public let fits: Bool

    public var cost: Double { purchaseCost + usageCost }
    public var margin: Double { revenue - cost }
}

/// Simon's profit levers for a menu: a year of revenue and costs from its
/// profiles (each on the plan meant for it), and what a 1% move in price,
/// volume, variable cost or fixed cost does to profit.
public struct Levers: Sendable, Equatable {
    public enum Lever: String, Sendable, CaseIterable {
        case price, volume, variableCost, fixedCost
    }

    public let lines: [BuyerMargin]
    /// Per year, excluding tax, buyers counted.
    public let revenue: Double
    public let variable: Double
    public let fixed: Double

    public init(
        lines: [BuyerMargin],
        revenue: Double,
        variable: Double,
        fixed: Double
    ) {
        self.lines = lines
        self.revenue = revenue
        self.variable = variable
        self.fixed = fixed
    }

    public var profit: Double { revenue - variable - fixed }
    /// Contribution as a share of revenue.
    public var marginShare: Double { revenue > 0 ? (revenue - variable) / revenue : 0 }

    /// Profit change, in money, from improving one lever by `percent`
    /// (price and volume up, costs down), the others held.
    public func change(
        _ lever: Lever,
        by percent: Double = 1
    ) -> Double {
        let x = percent / 100
        switch lever {
        case .price: return x * revenue
        case .volume: return x * (revenue - variable)
        case .variableCost: return x * variable
        case .fixedCost: return x * fixed
        }
    }

    /// The same, as a share of profit; nil when there is no profit to compare with.
    public func relativeChange(
        _ lever: Lever,
        by percent: Double = 1
    ) -> Double? {
        profit != 0 ? change(lever, by: percent) / abs(profit) : nil
    }

    /// The volume change that keeps contribution unchanged after a price
    /// change, both as fractions: −Δp / (m + Δp). With a 20% margin a 10%
    /// cut needs +100% volume; nil when the price change wipes out the margin.
    public static func volumeToOffset(
        priceChange: Double,
        margin: Double
    ) -> Double? {
        margin + priceChange > 0 ? -priceChange / (margin + priceChange) : nil
    }
}

extension Menu {
    /// One kind of buyer's year under a plan (nil: none); nil without costs.
    public func buyerMargin(
        _ profile: Profile,
        plan: Plan?
    ) throws -> BuyerMargin? {
        guard let costs else { return nil }
        let year = try yearCost(profile, plan: plan)
        var purchaseCost = 0.0
        for purchase in profile.purchases {
            var selection = purchase.selection
            selection.plan = plan?.id
            purchaseCost += (try quote(selection).margin?.cost ?? 0) * purchase.perYear
        }
        let usageCost = year.meters.map { meter in (meter.used - meter.blocked) * (costs.meters[meter.id] ?? 0) }.reduce(0, +)
        return BuyerMargin(
            profile: profile,
            plan: plan,
            revenue: tax?.excluding(year.total) ?? year.total,
            purchaseCost: purchaseCost,
            usageCost: usageCost,
            fits: year.fits
        )
    }

    /// The plan a profile is meant for (`expects`), else none.
    func expectedPlan(
        _ profile: Profile
    ) throws -> Plan? {
        guard let id = profile.expects, id != "none" else { return nil }
        return try plan(id)
    }

    /// The levers over every profile, each weighed by its `count`, on the
    /// plan meant for it. Needs costs and profiles.
    public func levers() throws -> Levers {
        guard let costs else { throw TariffError.levers("the menu has no costs") }
        guard !profiles.isEmpty else { throw TariffError.levers("the menu has no profiles to give volumes") }
        var lines: [BuyerMargin] = []
        var revenue = 0.0
        var variable = 0.0
        for profile in profiles {
            guard let line = try buyerMargin(profile, plan: try expectedPlan(profile)) else { continue }
            lines.append(line)
            revenue += line.revenue * profile.count
            variable += line.cost * profile.count
        }
        return Levers(lines: lines, revenue: revenue, variable: variable, fixed: costs.fixed)
    }
}

/// Psychological price thresholds: a price just over one reads as much
/// higher than one just under it (1010 against 990; the left digit counts most).
public struct Thresholds: Codable, Sendable, Equatable {
    /// Thresholds to hold prices under, besides the round ones.
    public var values: [Double]
    /// How far over a threshold counts as just over it, as a share (0.03).
    public var tolerance: Double
    /// Also hold prices under every change of the left digit (1000, 2000, 500).
    public var leftDigit: Bool

    public init(
        values: [Double] = [],
        tolerance: Double = 0.03,
        leftDigit: Bool = true
    ) {
        self.values = values
        self.tolerance = tolerance
        self.leftDigit = leftDigit
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            values: try container.decodeIfPresent([Double].self, forKey: .values) ?? [],
            tolerance: try container.decodeIfPresent(Double.self, forKey: .tolerance) ?? 0.03,
            leftDigit: try container.decodeIfPresent(Bool.self, forKey: .leftDigit) ?? true
        )
    }

    /// The threshold a price is just over, if any.
    public func crossed(
        by price: Double
    ) -> Double? {
        var candidates = values
        if leftDigit, price >= 10 {
            let unit = Foundation.pow(10, Foundation.floor(Foundation.log10(price)))
            candidates.append(Foundation.floor(price / unit) * unit)
        }
        return candidates.filter { $0 > 0 && price > $0 && price <= $0 * (1 + tolerance) }.max()
    }
}
