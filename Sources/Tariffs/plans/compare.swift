/// What a buyer pays in a year under one plan (or none).
public struct YearCost: Sendable, Equatable {
    public struct Meter: Sendable, Equatable {
        public let id: String
        public let used: Double
        public let included: Double
        /// What the use beyond the allowance costs.
        public let cost: Double
        /// Use the plan doesn't allow (a hard cap, or no plan for a members-only meter).
        public let blocked: Double
    }

    /// Nil: no plan.
    public let plan: Plan?
    public let fee: Double
    /// Purchases at list price, before the plan's discount.
    public let list: Double
    public let discount: Double
    public let meters: [Meter]

    public var purchases: Double { list - discount }
    public var total: Double { fee + purchases + meters.map(\.cost).reduce(0, +) }
    /// Whether the plan allows all of the buyer's use.
    public var fits: Bool { meters.allSatisfy { $0.blocked <= 0 } }
    public var id: String { plan?.id ?? "none" }
}

/// Every plan against every profile: who pays what, and whether each kind of
/// buyer would choose the plan meant for them.
public struct Comparison: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public let profile: Profile
        /// No plan first, then the menu's plans in order.
        public let costs: [YearCost]

        /// The cheapest option that allows all of the use.
        public var cheapest: YearCost? {
            costs.filter(\.fits).min { $0.total < $1.total }
        }

        /// Whether the profile's cheapest is the plan it expects.
        public var selfSelects: Bool? {
            guard let expects = profile.expects else { return nil }
            return cheapest?.id == expects
        }
    }

    /// Two plans with the same scope: the yearly covered spend above which the
    /// deeper discount wins.
    public struct Crossing: Sendable, Equatable {
        public let lower: Plan
        public let higher: Plan
        public let spend: Double
    }

    public let rows: [Row]
    public let crossings: [Crossing]
}

extension Menu {
    public func yearCost(
        _ profile: Profile,
        plan: Plan?
    ) throws -> YearCost {
        var list = 0.0
        var discount = 0.0
        for purchase in profile.purchases {
            var selection = purchase.selection
            selection.plan = nil
            let full = try quote(selection).total
            list += full * purchase.perYear
            if let plan {
                selection.plan = plan.id
                discount += (full - (try quote(selection).total)) * purchase.perYear
            }
        }
        let meters = profile.usage.sorted { $0.key < $1.key }.map { id, used -> YearCost.Meter in
            if let plan {
                guard let allowance = plan.allowances[id] else {
                    return meterWithout(id, used)
                }
                let included = allowance.included * plan.period.perYear
                let beyond = max(0, used - included)
                if let overage = allowance.overage {
                    return YearCost.Meter(id: id, used: used, included: included, cost: beyond * overage, blocked: 0)
                }
                return YearCost.Meter(id: id, used: used, included: included, cost: 0, blocked: beyond)
            }
            return meterWithout(id, used)
        }
        return YearCost(plan: plan, fee: plan?.feePerYear ?? 0, list: list, discount: discount, meters: meters)
    }

    private func meterWithout(
        _ id: String,
        _ used: Double
    ) -> YearCost.Meter {
        if let price = meters[id] {
            return YearCost.Meter(id: id, used: used, included: 0, cost: used * price, blocked: 0)
        }
        return YearCost.Meter(id: id, used: used, included: 0, cost: 0, blocked: used)
    }

    /// Every profile against no plan and every plan.
    public func compare(
        _ profiles: [Profile]? = nil
    ) throws -> Comparison {
        let rows = try (profiles ?? self.profiles).map { profile in
            Comparison.Row(profile: profile, costs: try [yearCost(profile, plan: nil)] + plans.map { try yearCost(profile, plan: $0) })
        }
        var crossings: [Comparison.Crossing] = []
        for (index, a) in plans.enumerated() {
            for b in plans.dropFirst(index + 1) where Set(a.on) == Set(b.on) && a.discount != b.discount {
                let (lower, higher) = a.discount < b.discount ? (a, b) : (b, a)
                let spend = (higher.feePerYear - lower.feePerYear) / ((higher.discount - lower.discount) / 100)
                if spend > 0 { crossings.append(Comparison.Crossing(lower: lower, higher: higher, spend: spend)) }
            }
        }
        return Comparison(rows: rows, crossings: crossings)
    }
}
