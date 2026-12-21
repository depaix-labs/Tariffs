import Foundation

/// A price-response function: how many of an option sell in a year at a
/// price (VAT included, as the buyer sees it). Simon-Kucher estimate it by
/// asking experts for the volume at a few prices; survey answers
/// (Gabor–Granger, Van Westendorp) give the same kind of points.
public struct Demand: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// `a − b·p`.
        case linear
        /// `scale · p^(−elasticity)`: the same relative response at every price.
        case elasticity
        /// `market / (1 + e^(steepness·(p − midpoint)))`: buyers whose
        /// willingness to pay lies above p, an S-curve.
        case logit
        /// Gutenberg's double-kinked curve, `a − b·p − c·sinh(k·(p − reference))`:
        /// flat inside a band around the reference price, steep outside it.
        case gutenberg
    }

    /// One estimate: at this price, this volume a year.
    public struct Point: Codable, Sendable, Equatable {
        public var price: Double
        public var volume: Double

        public init(
            price: Double,
            volume: Double
        ) {
            self.price = price
            self.volume = volume
        }
    }

    public var kind: Kind
    /// The parameters by name; fitted to `points` when there are any.
    public var parameters: [String: Double]
    public var points: [Point]

    public init(
        kind: Kind,
        parameters: [String: Double] = [:],
        points: [Point] = []
    ) {
        self.kind = kind
        self.parameters = parameters
        self.points = points
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            kind: try container.decode(Kind.self, forKey: .kind),
            parameters: try container.decodeIfPresent([String: Double].self, forKey: .parameters) ?? [:],
            points: try container.decodeIfPresent([Point].self, forKey: .points) ?? []
        )
        for name in parameters.keys where !kind.parameterNames.contains(name) && name != "reference" {
            throw TariffError.demand("unknown parameter \(name) for \(kind.rawValue); it has \(kind.parameterNames.joined(separator: ", "))")
        }
    }

    public func value(
        _ name: String
    ) -> Double {
        parameters[name] ?? 0
    }

    /// Volume a year at `price`; never below zero.
    public func volume(
        at price: Double
    ) -> Double {
        let raw: Double
        switch kind {
        case .linear:
            raw = value("a") - value("b") * price
        case .elasticity:
            raw = price > 0 ? value("scale") * Foundation.pow(price, -value("elasticity")) : .infinity
        case .logit:
            raw = value("market") / (1 + Foundation.exp(value("steepness") * (price - value("midpoint"))))
        case .gutenberg:
            raw = value("a") - value("b") * price - value("c") * Foundation.sinh(value("k") * (price - value("reference")))
        }
        return Swift.max(0, raw)
    }

    /// Price elasticity at `price`: the relative fall in volume per relative
    /// rise in price, as a positive number (2: +1% price, −2% volume).
    public func elasticity(
        at price: Double
    ) -> Double? {
        let q = volume(at: price)
        guard q > 0, price > 0 else { return nil }
        let h = Swift.max(1e-6, price * 1e-6)
        let slope = (volume(at: price + h) - volume(at: price - h)) / (2 * h)
        return -slope * price / q
    }

    /// The demand with its parameters fitted to its points, and the fit's
    /// root mean square error in volume; as it is when there are no points.
    public func fitted() throws -> (demand: Demand, error: Double?) {
        guard !points.isEmpty else {
            for name in kind.parameterNames where parameters[name] == nil {
                throw TariffError.demand("\(kind.rawValue) needs \(name), or points to fit it to")
            }
            return (self, nil)
        }
        var base = self
        let prices = points.map(\.price)
        let volumes = points.map(\.volume)
        let low = prices.min() ?? 0
        let high = prices.max() ?? 1
        let range = Swift.max(high - low, 1)
        if kind == .gutenberg, parameters["reference"] == nil {
            base.parameters["reference"] = (low + high) / 2
        }
        let names = kind.parameterNames
        guard points.count >= names.count else {
            throw TariffError.demand("\(kind.rawValue) fits \(names.count) parameters and needs at least as many points; got \(points.count)")
        }

        // Starting values from the points, unless given.
        let slope = Self.slope(prices, volumes)
        let meanPrice = prices.reduce(0, +) / Double(prices.count)
        let meanVolume = volumes.reduce(0, +) / Double(volumes.count)
        let guesses: [String: Double] = switch kind {
        case .linear: ["a": meanVolume - slope * meanPrice, "b": -slope]
        case .elasticity: ["scale": meanVolume * Foundation.pow(meanPrice, 1.5), "elasticity": 1.5]
        case .logit: ["market": (volumes.max() ?? 1) * 1.2, "midpoint": meanPrice, "steepness": 4 / range]
        case .gutenberg: ["a": meanVolume - slope * meanPrice, "b": -slope / 2, "c": Swift.max(meanVolume * 0.05, 1e-3), "k": 2 / range]
        }
        let start = names.map { base.parameters[$0] ?? guesses[$0] ?? 1 }
        let solution = try LevenbergMarquardt.minimize(start: start, names: names, iterations: 500) { values in
            var candidate = base
            for (name, value) in zip(names, values) { candidate.parameters[name] = value }
            // Unclamped, so a fit can see past zero volume.
            return points.map { candidate.raw(at: $0.price) - $0.volume }
        }
        var result = base
        for (name, value) in zip(names, solution.values) { result.parameters[name] = value }
        return (result, (solution.cost / Double(points.count)).squareRoot())
    }

    /// The volume before clamping at zero.
    func raw(
        at price: Double
    ) -> Double {
        switch kind {
        case .linear: value("a") - value("b") * price
        case .elasticity: value("scale") * Foundation.pow(Swift.max(price, 1e-9), -value("elasticity"))
        case .logit: value("market") / (1 + Foundation.exp(value("steepness") * (price - value("midpoint"))))
        case .gutenberg: value("a") - value("b") * price - value("c") * Foundation.sinh(value("k") * (price - value("reference")))
        }
    }

    static func slope(
        _ x: [Double],
        _ y: [Double]
    ) -> Double {
        let mx = x.reduce(0, +) / Double(x.count)
        let my = y.reduce(0, +) / Double(y.count)
        let sxx = zip(x, x).map { ($0 - mx) * ($1 - mx) }.reduce(0, +)
        let sxy = zip(x, y).map { ($0 - mx) * ($1 - my) }.reduce(0, +)
        return sxx > 0 ? sxy / sxx : 0
    }
}

extension Demand.Kind {
    /// The parameters a fit moves (Gutenberg's `reference` is set, not fitted).
    public var parameterNames: [String] {
        switch self {
        case .linear: ["a", "b"]
        case .elasticity: ["scale", "elasticity"]
        case .logit: ["market", "midpoint", "steepness"]
        case .gutenberg: ["a", "b", "c", "k"]
        }
    }
}
