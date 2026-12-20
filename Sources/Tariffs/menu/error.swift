/// What can go wrong building, solving or pricing a menu.
public enum TariffError: Error, Sendable, Equatable, CustomStringConvertible {
    case unknownParameter(String, kind: Schedule.Kind)
    case unknownOption(String)
    case unknownVariant(String)
    case unknownSurcharge(String)
    case noQuantity(String, measure: String?)
    case notPositive(String, Double)
    case pinNeedsOneTarget(String)
    case badPin(String)
    case badSetting(String)
    case badRange(String)
    case nothingToSolve
    case underdetermined
    case unpriced(String)
    case invalidAdjustment(String)

    public var description: String {
        switch self {
        case .unknownParameter(let name, let kind):
            "unknown parameter \(name) for \(kind.rawValue); it has \(kind.parameterNames.joined(separator: ", "))"
        case .unknownOption(let reference):
            "no option \(reference) (by id or 1-based position)"
        case .unknownVariant(let name):
            "no variant \(name)"
        case .unknownSurcharge(let name):
            "no surcharge \(name)"
        case .noQuantity(let option, let measure):
            "option \(option) has no \(measure ?? "unit") quantity, needed for a unit price or this schedule"
        case .notPositive(let name, let value):
            "\(name) must be positive here, is \(value)"
        case .pinNeedsOneTarget(let option):
            "pin \(option) needs exactly one of price and unitPrice"
        case .badPin(let text):
            "bad pin \(text) (want option=1490 or option=290/unit)"
        case .badSetting(let text):
            "bad setting \(text) (want name=value)"
        case .badRange(let text):
            "bad range \(text) (want name=low..high/increment)"
        case .nothingToSolve:
            "every parameter is kept; nothing left for the pins to solve"
        case .underdetermined:
            "the pins don't fix the free parameters (a pin on the first option can't set a step; pin another option, or keep fewer parameters)"
        case .unpriced(let option):
            "option \(option) has no price: no price of its own and no schedule above it"
        case .invalidAdjustment(let text):
            "invalid adjustment: \(text)"
        }
    }
}
