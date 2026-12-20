import Foundation

/// How a row of options is priced: the slant of a ladder.
///
/// Every kind has two parameters and is linear in them, directly or after
/// taking logarithms. That is what lets pins solve a schedule exactly (as
/// many pins as free parameters) or fit it (more pins, least squares).
public struct Schedule: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// `start + i·step`: every upgrade costs the same.
        case arithmetic
        /// `fixed + rate·q`: a fixed fee plus a rate per unit (Oi's two-part tariff).
        case twoPart
        /// `base·(q/q₀)^exponent`, q₀ the first option's quantity: a quantity
        /// discount when the exponent is below 1.
        case power
        /// `start·ratio^i`: every upgrade costs the same share more.
        case geometric
    }

    public var kind: Kind
    /// The parameters by name; one left out starts at its default.
    public var parameters: [String: Double]
    /// The measure `twoPart` and `power` read, and that unit prices divide
    /// by; nil: the menu's unit.
    public var on: String?
    /// Prices or unit prices the schedule must meet; they solve the parameters.
    public var pins: [Pin]
    /// Parameters the pins may not move; by default the pins solve from the
    /// first parameter on and the rest keep their value.
    public var keep: [String]
    /// What a solved parameter is rounded to, by name (`step: 10`). The
    /// remaining parameters are solved again around the rounded one.
    public var round: [String: Double]
    /// The children it prices, by id, in order; empty: every child without
    /// children or a formula of its own (groups and bundles beside them are
    /// priced by their insides). Name a package that holds add-ons here.
    public var rows: [String]

    public init(
        kind: Kind,
        parameters: [String: Double] = [:],
        on: String? = nil,
        pins: [Pin] = [],
        keep: [String] = [],
        round: [String: Double] = [:],
        rows: [String] = []
    ) {
        self.kind = kind
        self.parameters = parameters
        self.on = on
        self.pins = pins
        self.keep = keep
        self.round = round
        self.rows = rows
    }

    private enum CodingKeys: String, CodingKey {
        case kind, parameters, on, pins, keep, round, rows
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            kind: try container.decode(Kind.self, forKey: .kind),
            parameters: try container.decodeIfPresent([String: Double].self, forKey: .parameters) ?? [:],
            on: try container.decodeIfPresent(String.self, forKey: .on),
            pins: try container.decodeIfPresent([Pin].self, forKey: .pins) ?? [],
            keep: try container.decodeIfPresent([String].self, forKey: .keep) ?? [],
            round: try container.decodeIfPresent([String: Double].self, forKey: .round) ?? [:],
            rows: try container.decodeIfPresent([String].self, forKey: .rows) ?? []
        )
        for name in parameters.keys where !kind.parameterNames.contains(name) {
            throw TariffError.unknownParameter(name, kind: kind)
        }
    }

    /// The parameter's value, or its kind's default.
    public func value(
        _ name: String
    ) -> Double {
        parameters[name] ?? kind.defaults[name] ?? 0
    }

    /// The price of the option at `index` (0-based) with quantity `quantity`;
    /// `first` is the first option's quantity.
    public func price(
        index: Int,
        quantity: Double,
        first: Double
    ) -> Double {
        let i = Double(index)
        switch kind {
        case .arithmetic:
            return value("start") + i * value("step")
        case .twoPart:
            return value("fixed") + value("rate") * quantity
        case .power:
            return value("base") * Foundation.pow(quantity / first, value("exponent"))
        case .geometric:
            return value("start") * Foundation.pow(value("ratio"), i)
        }
    }
}

extension Schedule.Kind {
    /// In solving order: the level first, the slant second.
    public var parameterNames: [String] {
        switch self {
        case .arithmetic: ["start", "step"]
        case .twoPart: ["fixed", "rate"]
        case .power: ["base", "exponent"]
        case .geometric: ["start", "ratio"]
        }
    }

    var defaults: [String: Double] {
        switch self {
        case .arithmetic: ["start": 0, "step": 0]
        case .twoPart: ["fixed": 0, "rate": 0]
        case .power: ["base": 0, "exponent": 1]
        case .geometric: ["start": 0, "ratio": 1]
        }
    }

    /// Whether the schedule is linear in the logarithm of the price.
    var logarithmic: Bool {
        self == .power || self == .geometric
    }

    /// The parameter in the space where the schedule is linear.
    func coordinate(
        _ name: String,
        _ value: Double
    ) throws -> Double {
        switch (self, name) {
        case (.power, "base"), (.geometric, "start"), (.geometric, "ratio"):
            guard value > 0 else { throw TariffError.notPositive(name, value) }
            return Foundation.log(value)
        default:
            return value
        }
    }

    func parameter(
        _ name: String,
        fromCoordinate coordinate: Double
    ) -> Double {
        switch (self, name) {
        case (.power, "base"), (.geometric, "start"), (.geometric, "ratio"):
            Foundation.exp(coordinate)
        default:
            coordinate
        }
    }

    /// What multiplies each parameter's coordinate at one option.
    func features(
        index: Int,
        quantity: Double,
        first: Double
    ) -> [Double] {
        switch self {
        case .arithmetic, .geometric: [1, Double(index)]
        case .twoPart: [1, quantity]
        case .power: [1, Foundation.log(quantity / first)]
        }
    }
}

/// A price an option must have: a total, or a price per unit of the
/// schedule's measure.
public struct Pin: Codable, Sendable, Equatable {
    /// The option's id, or its 1-based position.
    public var option: String
    public var price: Double?
    public var unitPrice: Double?

    public init(
        option: String,
        price: Double? = nil,
        unitPrice: Double? = nil
    ) {
        self.option = option
        self.price = price
        self.unitPrice = unitPrice
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            option: try container.decode(String.self, forKey: .option),
            price: try container.decodeIfPresent(Double.self, forKey: .price),
            unitPrice: try container.decodeIfPresent(Double.self, forKey: .unitPrice)
        )
        guard (price == nil) != (unitPrice == nil) else { throw TariffError.pinNeedsOneTarget(option) }
    }

    /// `name=1490` (a price) or `name=290/unit` (a unit price).
    public init(
        parsing text: String
    ) throws {
        let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty else { throw TariffError.badPin(text) }
        var amount = parts[1]
        let perUnit = amount.hasSuffix("/unit")
        if perUnit { amount.removeLast("/unit".count) }
        guard let value = Double(amount) else { throw TariffError.badPin(text) }
        self.init(option: parts[0], price: perUnit ? nil : value, unitPrice: perUnit ? value : nil)
    }

    public var text: String {
        if let unitPrice { return "\(option)=\(unitPrice.plain)/unit" }
        return "\(option)=\((price ?? 0).plain)"
    }
}

extension Double {
    /// Without a trailing `.0`.
    var plain: String {
        rounded() == self && abs(self) < 1e15 ? String(Int(self)) : String(self)
    }
}
