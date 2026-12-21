import Foundation

/// How the options of a menu share their buyers: a price change on one moves
/// buyers to the others (cannibalisation) or to buying nothing.
public struct Market: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// A multinomial logit choice: each of `size` buyers takes the option
        /// with the highest `appeal − sensitivity·price` (plus taste noise), or
        /// nothing (appeal 0). Shares: e^(u_i) / (1 + Σ e^(u_j)).
        case choice
        /// Each option's own `demand`, multiplied by (p_j / reference_j)^ε_ij
        /// for every other option j: ε_ij > 0 for substitutes.
        case crossElasticity
    }

    /// Prices of every option in the market and the volumes seen or expected at them.
    public struct Scenario: Codable, Sendable, Equatable {
        public var prices: [String: Double]
        public var volumes: [String: Double]

        public init(
            prices: [String: Double],
            volumes: [String: Double]
        ) {
            self.prices = prices
            self.volumes = volumes
        }
    }

    public var kind: Kind
    /// Choice: the buyers a year who consider the menu.
    public var size: Double?
    /// Choice: utility lost per unit of price. Given with scenarios, it is held
    /// and only the appeal is fitted; left out, the scenarios fit it too.
    public var sensitivity: Double?
    /// Choice: each option's appeal, by id; the options in the market.
    public var appeal: [String: Double]
    /// Choice: estimates to fit `appeal` to, and `sensitivity` and `size` when they are left out.
    public var scenarios: [Scenario]
    /// Cross-elasticity: by option, the elasticity of its volume to each other option's price.
    public var cross: [String: [String: Double]]
    /// Cross-elasticity: the prices the cross terms are 1 at; default the menu's prices.
    public var reference: [String: Double]

    public init(
        kind: Kind,
        size: Double? = nil,
        sensitivity: Double? = nil,
        appeal: [String: Double] = [:],
        scenarios: [Scenario] = [],
        cross: [String: [String: Double]] = [:],
        reference: [String: Double] = [:]
    ) {
        self.kind = kind
        self.size = size
        self.sensitivity = sensitivity
        self.appeal = appeal
        self.scenarios = scenarios
        self.cross = cross
        self.reference = reference
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            kind: try container.decode(Kind.self, forKey: .kind),
            size: try container.decodeIfPresent(Double.self, forKey: .size),
            sensitivity: try container.decodeIfPresent(Double.self, forKey: .sensitivity),
            appeal: try container.decodeIfPresent([String: Double].self, forKey: .appeal) ?? [:],
            scenarios: try container.decodeIfPresent([Scenario].self, forKey: .scenarios) ?? [],
            cross: try container.decodeIfPresent([String: [String: Double]].self, forKey: .cross) ?? [:],
            reference: try container.decodeIfPresent([String: Double].self, forKey: .reference) ?? [:]
        )
    }
}

/// Volumes across a market at one set of prices.
public struct MarketState: Sendable, Equatable {
    public let prices: [String: Double]
    public let volumes: [String: Double]
    /// Choice: the buyers who take nothing.
    public let none: Double?

    public var total: Double { volumes.values.reduce(0, +) }
}

/// The market fitted, read and optimised.
public struct MarketReport: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public let id: String
        public let name: String
        public let point: ProfitPoint
        /// Of the volume a 1% price rise loses, the shares that go to each other option, and to nothing.
        public let diversion: [String: Double]
        public let divertedToNone: Double?
        /// −(dq_i/q_i)/(dp_i/p_i).
        public let ownElasticity: Double?
    }

    public let market: Market
    /// Root mean square error of the fit, in volume; nil when nothing was fitted.
    public let fitError: Double?
    public let ids: [String]
    public let now: [Row]
    public let none: Double?
    /// Each price set on its own, as if the others didn't react: profit-maximising
    /// that option's profit alone, the others held at their current prices.
    public let alone: [String: Double]
    /// The profit of all options at the `alone` prices together.
    public let aloneProfit: Double
    /// The prices that maximise the total profit together.
    public let together: [String: Double]
    public let togetherProfit: Double
    /// `together` rounded by the menu's rounding, the best combination.
    public let rounded: [String: Double]?
    public let roundedProfit: Double?
    public let nowProfit: Double
    public let costed: Bool
    /// Options whose best price (together) sits at an end of its search range:
    /// profit keeps rising past it, so widen the spread or doubt the inputs.
    public let atEdge: [String]
}

extension Menu {
    /// The options a market covers, in menu order.
    func marketOptions(
        _ market: Market
    ) throws -> [Priced] {
        let tree = try priced()
        let ids: [String] = switch market.kind {
        case .choice: Array(market.appeal.keys)
        case .crossElasticity: tree.children.filter { $0.option.demand != nil }.map(\.id)
        }
        let rows = tree.children.filter { ids.contains($0.id) }
        guard rows.count == ids.count else {
            let missing = Set(ids).subtracting(rows.map(\.id)).sorted()
            throw TariffError.demand("the market names options the menu's top row doesn't have: \(missing.joined(separator: ", "))")
        }
        guard rows.count >= 2 else { throw TariffError.demand("a market needs at least two options") }
        return rows
    }

    /// Volumes at these prices (missing prices: the menu's).
    public func marketState(
        _ market: Market,
        prices given: [String: Double]
    ) throws -> MarketState {
        let rows = try marketOptions(market)
        var prices: [String: Double] = [:]
        for row in rows { prices[row.id] = given[row.id] ?? row.price ?? 0 }
        switch market.kind {
        case .choice:
            guard let size = market.size, let beta = market.sensitivity else {
                throw TariffError.demand("a choice market needs size and sensitivity, or scenarios to fit them")
            }
            let exponents = rows.map { Foundation.exp((market.appeal[$0.id] ?? 0) - beta * (prices[$0.id] ?? 0)) }
            let denominator = 1 + exponents.reduce(0, +)
            var volumes: [String: Double] = [:]
            for (row, e) in zip(rows, exponents) { volumes[row.id] = size * e / denominator }
            return MarketState(prices: prices, volumes: volumes, none: size / denominator)
        case .crossElasticity:
            var volumes: [String: Double] = [:]
            for row in rows {
                guard let declared = row.option.demand else { continue }
                let own = try declared.fitted().demand.volume(at: prices[row.id] ?? 0)
                var factor = 1.0
                for (other, elasticity) in market.cross[row.id] ?? [:] {
                    let reference = market.reference[other] ?? rows.first { $0.id == other }?.price ?? 0
                    guard reference > 0, let price = prices[other] else { continue }
                    factor *= Foundation.pow(price / reference, elasticity)
                }
                volumes[row.id] = own * factor
            }
            return MarketState(prices: prices, volumes: volumes, none: nil)
        }
    }

    /// The market with a choice model fitted to its scenarios, and the fit's error.
    public func fittedMarket() throws -> (market: Market, error: Double?) {
        guard let market else { throw TariffError.demand("the menu has no market") }
        guard market.kind == .choice, !market.scenarios.isEmpty else { return (market, nil) }
        let ids = market.appeal.keys.sorted()
        guard !ids.isEmpty else { throw TariffError.demand("a choice market names its options in appeal (a start value each)") }
        let fitsSize = market.size == nil
        let fitsSensitivity = market.sensitivity == nil
        let names = ids.map { "appeal.\($0)" } + (fitsSensitivity ? ["sensitivity"] : []) + (fitsSize ? ["size"] : [])
        let observed = market.scenarios.flatMap { scenario in ids.compactMap { scenario.volumes[$0] } }
        guard observed.count >= names.count else {
            throw TariffError.demand("the scenarios give \(observed.count) volumes for \(names.count) unknowns")
        }

        // Starting values from the first scenario.
        let first = market.scenarios[0]
        let sold = ids.map { first.volumes[$0] ?? 1 }.reduce(0, +)
        let size = market.size ?? sold * 2
        let meanPrice = ids.compactMap { first.prices[$0] }.reduce(0, +) / Double(ids.count)
        let beta = market.sensitivity ?? 2 / Swift.max(meanPrice, 1)
        let rest = Swift.max(size - sold, size * 0.05)
        var start = ids.map { id in
            Foundation.log(Swift.max(first.volumes[id] ?? 1, 1e-3) / rest) + beta * (first.prices[id] ?? meanPrice)
        }
        if fitsSensitivity { start.append(beta) }
        if fitsSize { start.append(size) }

        func model(_ values: [Double]) -> Market {
            var fitted = market
            for (index, id) in ids.enumerated() { fitted.appeal[id] = values[index] }
            var rest = Array(values.dropFirst(ids.count))
            if fitsSensitivity { fitted.sensitivity = rest.removeFirst() }
            if fitsSize { fitted.size = rest.removeFirst() }
            return fitted
        }
        let solution = try LevenbergMarquardt.minimize(start: start, names: names, iterations: 500) { values in
            let candidate = model(values)
            return try market.scenarios.flatMap { scenario -> [Double] in
                let state = try marketState(candidate, prices: scenario.prices)
                return ids.compactMap { id in scenario.volumes[id].map { (state.volumes[id] ?? 0) - $0 } }
            }
        }
        return (model(solution.values), (solution.cost / Double(observed.count)).squareRoot())
    }

    /// Total profit of the market's options at these prices.
    func marketProfit(
        _ market: Market,
        rows: [Priced],
        prices: [String: Double]
    ) throws -> (total: Double, points: [String: ProfitPoint]) {
        let state = try marketState(market, prices: prices)
        var points: [String: ProfitPoint] = [:]
        var total = 0.0
        for row in rows {
            let price = state.prices[row.id] ?? 0
            let excluding = tax?.excluding(price) ?? price
            let cost = try margin(price: price, values: Self.measureValues(row.option))?.cost ?? 0
            let point = ProfitPoint(price: price, volume: state.volumes[row.id] ?? 0, unitMargin: excluding - cost)
            points[row.id] = point
            total += point.profit
        }
        return (total, points)
    }

    /// The market read at the menu's prices and at `given`, the joint and the
    /// one-by-one optimum. Prices are searched within `spread` of their current value.
    public func marketReport(
        prices given: [String: Double] = [:],
        spread: Double = 0.5
    ) throws -> MarketReport {
        let (market, error) = try fittedMarket()
        let rows = try marketOptions(market)
        let ids = rows.map(\.id)
        var current: [String: Double] = [:]
        for row in rows { current[row.id] = given[row.id] ?? row.price ?? 0 }
        let bounds = Dictionary(uniqueKeysWithValues: rows.map { row in
            let price = current[row.id] ?? 0
            return (row.id, (price * (1 - spread))...(price * (1 + spread)))
        })

        let (nowProfit, nowPoints) = try marketProfit(market, rows: rows, prices: current)
        let state = try marketState(market, prices: current)
        var nowRows: [MarketReport.Row] = []
        for row in rows {
            // A 1% rise: where the lost volume goes.
            var raised = current
            raised[row.id] = (current[row.id] ?? 0) * 1.01
            let after = try marketState(market, prices: raised)
            let lost = (state.volumes[row.id] ?? 0) - (after.volumes[row.id] ?? 0)
            var diversion: [String: Double] = [:]
            for other in ids where other != row.id {
                diversion[other] = lost > 0 ? ((after.volumes[other] ?? 0) - (state.volumes[other] ?? 0)) / lost : 0
            }
            let toNone = state.none.flatMap { none in after.none.map { lost > 0 ? ($0 - none) / lost : 0 } }
            let q = state.volumes[row.id] ?? 0
            nowRows.append(MarketReport.Row(
                id: row.id,
                name: row.name,
                point: nowPoints[row.id]!,
                diversion: diversion,
                divertedToNone: toNone,
                ownElasticity: q > 0 ? (lost / q) / 0.01 : nil
            ))
        }

        // One by one: each option's own profit, the others held.
        func best(
            of id: String,
            from prices: [String: Double],
            objective: ([String: Double]) throws -> Double
        ) throws -> Double {
            let range = bounds[id]!
            let steps = 60
            let width = (range.upperBound - range.lowerBound) / Double(steps)
            var bestPrice = range.lowerBound
            var bestValue = -Double.infinity
            var trial = prices
            for index in 0...steps {
                trial[id] = range.lowerBound + Double(index) * width
                let value = try objective(trial)
                if value > bestValue { bestValue = value; bestPrice = trial[id]! }
            }
            var low = Swift.max(range.lowerBound, bestPrice - width)
            var high = Swift.min(range.upperBound, bestPrice + width)
            let ratio = (5.0.squareRoot() - 1) / 2
            for _ in 0..<50 {
                let a = high - ratio * (high - low)
                let b = low + ratio * (high - low)
                trial[id] = a
                let fa = try objective(trial)
                trial[id] = b
                let fb = try objective(trial)
                if fa > fb { high = b } else { low = a }
            }
            trial[id] = (low + high) / 2
            return try objective(trial) >= bestValue ? (low + high) / 2 : bestPrice
        }

        var alone: [String: Double] = [:]
        for id in ids {
            alone[id] = try best(of: id, from: current) { prices in
                try marketProfit(market, rows: rows, prices: prices).points[id]?.profit ?? 0
            }
        }
        let aloneProfit = try marketProfit(market, rows: rows, prices: alone).total

        // Together: coordinate ascent on the total, from the current prices.
        var together = current
        var previous = nowProfit
        for _ in 0..<40 {
            for id in ids {
                together[id] = try best(of: id, from: together) { try marketProfit(market, rows: rows, prices: $0).total }
            }
            let total = try marketProfit(market, rows: rows, prices: together).total
            if Swift.abs(total - previous) < 1e-6 * Swift.max(1, Swift.abs(total)) { break }
            previous = total
        }
        let togetherProfit = try marketProfit(market, rows: rows, prices: together).total

        var rounded: [String: Double]?
        var roundedProfit: Double?
        if let rounding, ids.count <= 7 {
            let step = rounding.ending.map { Rounding.modulus(of: $0) } ?? Swift.max(rounding.unit, 1)
            var combinations: [[String: Double]] = [[:]]
            for id in ids {
                let centre = rounding.apply(to: together[id] ?? 0)
                combinations = combinations.flatMap { partial in
                    [centre - step, centre, centre + step].filter { $0 > 0 }.map { partial.merging([id: $0]) { $1 } }
                }
            }
            for combination in combinations {
                let total = try marketProfit(market, rows: rows, prices: combination).total
                if total > (roundedProfit ?? -.infinity) {
                    rounded = combination
                    roundedProfit = total
                }
            }
        }

        let atEdge = ids.filter { id in
            guard let range = bounds[id], let price = together[id] else { return false }
            let tolerance = (range.upperBound - range.lowerBound) * 0.005
            return price <= range.lowerBound + tolerance || price >= range.upperBound - tolerance
        }
        return MarketReport(
            market: market,
            fitError: error,
            ids: ids,
            now: nowRows,
            none: state.none,
            alone: alone,
            aloneProfit: aloneProfit,
            together: together,
            togetherProfit: togetherProfit,
            rounded: rounded,
            roundedProfit: roundedProfit,
            nowProfit: nowProfit,
            costed: costs != nil,
            atEdge: atEdge
        )
    }
}
