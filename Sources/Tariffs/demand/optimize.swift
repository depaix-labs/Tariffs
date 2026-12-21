/// One price on a profit curve.
public struct ProfitPoint: Sendable, Equatable {
    public let price: Double
    public let volume: Double
    /// Price excluding tax, minus the cost of one sale.
    public let unitMargin: Double

    public var profit: Double { volume * unitMargin }
    public var revenue: Double { volume * price }
}

/// The profit-maximising price of one option under its demand and costs.
public struct Optimum: Sendable, Equatable {
    public let option: Option
    /// The demand as used: fitted to its points when it has any.
    public let demand: Demand
    /// Root mean square error of the fit, in volume.
    public let fitError: Double?
    /// At the option's current price, when it has one.
    public let current: ProfitPoint?
    /// The exact maximum within the range searched.
    public let best: ProfitPoint
    /// The best price that the menu's rounding allows, near the exact one.
    public let rounded: ProfitPoint?
    /// Whether the maximum sits at an end of the range: the curve keeps
    /// rising (an inelastic demand), so widen the range or doubt the curve.
    public let atEdge: Bool
    public let range: ClosedRange<Double>
    /// Prices around the best, for a profit curve.
    public let curve: [ProfitPoint]
    /// Whether costs were known; without them this maximises revenue.
    public let costed: Bool
}

extension Menu {
    /// The profit at one price of one option.
    func profitPoint(
        _ option: Option,
        demand: Demand,
        price: Double
    ) throws -> ProfitPoint {
        let excluding = tax?.excluding(price) ?? price
        let cost = try margin(price: price, values: Self.measureValues(option))?.cost ?? 0
        return ProfitPoint(price: price, volume: demand.volume(at: price), unitMargin: excluding - cost)
    }

    /// The profit-maximising price of the option at `path`, searched over
    /// `range`. By default it stays within the estimates (10% beyond either
    /// end): a fitted curve says little outside them, and Gutenberg's
    /// sinh grows without bound there. Without estimates: half to double
    /// the current price.
    public func optimize(
        _ path: [String],
        range given: ClosedRange<Double>? = nil
    ) throws -> Optimum {
        let tree = try priced()
        guard let node = tree.descendant(path) else { throw TariffError.unknownOption(path.joined(separator: "/")) }
        guard let declared = node.option.demand else { throw TariffError.demand("\(node.option.id) has no demand") }
        let (demand, error) = try declared.fitted()
        let option = node.option

        let prices = demand.points.map(\.price)
        let range: ClosedRange<Double>
        if let given {
            range = given
        } else if let low = prices.min(), let high = prices.max() {
            range = (low * 0.9)...(high * 1.1)
        } else if let price = node.price {
            range = (price * 0.5)...(price * 2)
        } else {
            throw TariffError.demand("\(option.id): give a range, a price or points")
        }
        guard range.lowerBound >= 0, range.upperBound > range.lowerBound else { throw TariffError.demand("an empty price range") }

        func point(_ price: Double) throws -> ProfitPoint { try profitPoint(option, demand: demand, price: price) }

        // A grid for the global shape, then golden sections around the best.
        let steps = 400
        let width = (range.upperBound - range.lowerBound) / Double(steps)
        var best = try point(range.lowerBound)
        var bestIndex = 0
        for index in 1...steps {
            let candidate = try point(range.lowerBound + Double(index) * width)
            if candidate.profit > best.profit {
                best = candidate
                bestIndex = index
            }
        }
        var low = Swift.max(range.lowerBound, best.price - width)
        var high = Swift.min(range.upperBound, best.price + width)
        let ratio = (5.0.squareRoot() - 1) / 2
        for _ in 0..<60 {
            let a = high - ratio * (high - low)
            let b = low + ratio * (high - low)
            if try point(a).profit > (try point(b).profit) { high = b } else { low = a }
        }
        let refined = try point((low + high) / 2)
        if refined.profit > best.profit { best = refined }

        var rounded: ProfitPoint?
        if let rounding {
            let step = rounding.ending.map { Rounding.modulus(of: $0) } ?? Swift.max(rounding.unit, 1)
            let centre = rounding.apply(to: best.price)
            let candidates = try [centre - step, centre, centre + step].filter { range.contains($0) }.map(point)
            rounded = candidates.max { $0.profit < $1.profit }
        }

        let curve = try stride(from: 0.7, through: 1.3001, by: 0.075).map { try point(best.price * $0) }
        return Optimum(
            option: option,
            demand: demand,
            fitError: error,
            current: try node.price.map(point),
            best: best,
            rounded: rounded,
            atEdge: bestIndex == 0 || bestIndex == steps,
            range: range,
            curve: curve,
            costed: costs != nil
        )
    }

    /// Every option that has a demand, top first, as paths.
    public var demandPaths: [[String]] {
        func walk(_ option: Option, _ path: [String]) -> [[String]] {
            option.children.flatMap { child -> [[String]] in
                let childPath = path + [child.id]
                return (child.demand != nil ? [childPath] : []) + walk(child, childPath)
            }
        }
        return walk(root, [])
    }

    /// The year's profit of the options with a demand, at their menu prices;
    /// with a market, of the market's options together (buyers move between them).
    public func demandProfit() throws -> Double? {
        if market != nil {
            let fitted = try fittedMarket().market
            let rows = try marketOptions(fitted)
            var prices: [String: Double] = [:]
            for row in rows { prices[row.id] = row.price ?? 0 }
            return try marketProfit(fitted, rows: rows, prices: prices).total
        }
        let paths = demandPaths
        guard !paths.isEmpty else { return nil }
        let tree = try priced()
        var total = 0.0
        for path in paths {
            guard let node = tree.descendant(path), let price = node.price, let declared = node.option.demand else { continue }
            total += try profitPoint(node.option, demand: try declared.fitted().demand, price: price).profit
        }
        return total
    }
}
