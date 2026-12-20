import Foundation

/// How a computed price is rounded.
public struct Rounding: Codable, Sendable, Equatable {
    public enum Mode: String, Codable, Sendable, CaseIterable {
        case nearest, up, down
    }

    /// Round to a multiple of this (10, 50); 0 leaves the amount as is.
    public var unit: Double
    public var mode: Mode
    /// Make the price end in these digits (90: …90, 5: …5). Overrides `unit`.
    public var ending: Int?

    public init(
        unit: Double = 1,
        mode: Mode = .nearest,
        ending: Int? = nil
    ) {
        self.unit = unit
        self.mode = mode
        self.ending = ending
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            unit: try container.decodeIfPresent(Double.self, forKey: .unit) ?? 1,
            mode: try container.decodeIfPresent(Mode.self, forKey: .mode) ?? .nearest,
            ending: try container.decodeIfPresent(Int.self, forKey: .ending)
        )
    }

    public func apply(
        to amount: Double
    ) -> Double {
        if let ending {
            let modulus = Rounding.modulus(of: ending)
            let shifted = (amount - Double(ending)) / modulus
            return round(shifted) * modulus + Double(ending)
        }
        guard unit > 0 else { return amount }
        return round(amount / unit) * unit
    }

    private func round(
        _ value: Double
    ) -> Double {
        switch mode {
        case .nearest: value.rounded()
        case .up: value.rounded(.up)
        case .down: value.rounded(.down)
        }
    }

    /// 10 for one digit, 100 for two, …
    static func modulus(
        of ending: Int
    ) -> Double {
        var modulus = 10.0
        while Double(ending) >= modulus { modulus *= 10 }
        return modulus
    }

    /// Whether a price ends in these digits.
    public static func ends(
        _ amount: Double,
        in ending: Int
    ) -> Bool {
        let modulus = Int(modulus(of: ending))
        let whole = Int(amount.rounded())
        return ((whole % modulus) + modulus) % modulus == ending
    }
}

/// VAT, for showing a price with and without it.
public struct Tax: Codable, Sendable, Equatable {
    /// In percent: 21.
    public var rate: Double
    /// Whether the menu's prices include it.
    public var included: Bool

    public init(
        rate: Double,
        included: Bool = true
    ) {
        self.rate = rate
        self.included = included
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            rate: try container.decode(Double.self, forKey: .rate),
            included: try container.decodeIfPresent(Bool.self, forKey: .included) ?? true
        )
    }

    public func excluding(
        _ price: Double
    ) -> Double {
        included ? price / (1 + rate / 100) : price
    }

    public func including(
        _ price: Double
    ) -> Double {
        included ? price : price * (1 + rate / 100)
    }
}

/// In how many instalments a total may be paid.
public struct Terms: Codable, Sendable, Equatable {
    public struct Step: Codable, Sendable, Equatable {
        /// Applies to totals above this.
        public var above: Double
        public var instalments: Int

        public init(
            above: Double,
            instalments: Int
        ) {
            self.above = above
            self.instalments = instalments
        }
    }

    public var instalments: Int
    /// More instalments for larger totals, lowest first.
    public var steps: [Step]

    public init(
        instalments: Int,
        steps: [Step] = []
    ) {
        self.instalments = instalments
        self.steps = steps
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            instalments: try container.decode(Int.self, forKey: .instalments),
            steps: try container.decodeIfPresent([Step].self, forKey: .steps) ?? []
        )
    }

    public func count(
        for total: Double
    ) -> Int {
        steps.last { total > $0.above }?.instalments ?? instalments
    }
}

/// What a surcharge does to a price.
public struct Adjustment: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Raised by `amount` percent.
        case percent
        /// Plus `amount`.
        case add
        /// Becomes `amount`.
        case total
    }

    public var kind: Kind
    public var amount: Double
    public var rounding: Rounding?

    public init(
        kind: Kind,
        amount: Double,
        rounding: Rounding? = nil
    ) {
        self.kind = kind
        self.amount = amount
        self.rounding = rounding
    }

    public func apply(
        to price: Double
    ) -> Double {
        let raw: Double = switch kind {
        case .percent: price * (1 + amount / 100)
        case .add: price + amount
        case .total: amount
        }
        return rounding?.apply(to: raw) ?? raw
    }
}

/// A named adjustment a buyer's situation can add (aggression, a second dog).
public struct Surcharge: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var adjustment: Adjustment

    public init(
        id: String,
        name: String? = nil,
        adjustment: Adjustment
    ) {
        self.id = id
        self.name = name ?? id
        self.adjustment = adjustment
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        self.init(
            id: id,
            name: try container.decodeIfPresent(String.self, forKey: .name),
            adjustment: try container.decode(Adjustment.self, forKey: .adjustment)
        )
    }
}
