/// What can go wrong building, solving or pricing a menu.
public enum TariffError: Error, Sendable, Equatable, CustomStringConvertible {
    case unknownParameter(String, kind: Schedule.Kind)
    case unknownOption(String)
    case unknownVariant(String)
    case unknownSurcharge(String)
    case unknownZone(String)
    case travel(String, String)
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
    case badFormula(String, String)
    case unknownName(String)
    case unknownTable(String)
    case lookup(String, String)
    case notANumber(String, String)
    case divisionByZero(String)
    case badPick(String)
    case picks(String, String)
    case noObservations
    case fitFailed(String)
    case unknownPlan(String)
    case badPlan(String, String)
    case levers(String)
    case demand(String)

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
        case .unknownZone(let id):
            "no travel zone \(id)"
        case .travel(let id, let message):
            "travel zone \(id) \(message)"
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
        case .badFormula(let source, let message):
            "formula \(source): \(message)"
        case .unknownName(let name):
            "\(name) is not an input, a measure of the option or a parameter of the menu"
        case .unknownTable(let id):
            "no table \(id)"
        case .lookup(let table, let key):
            "table \(table) has no entry for \(key)"
        case .notANumber(let expression, let value):
            "\(expression) needs a number, got \(value)"
        case .divisionByZero(let expression):
            "division by zero in \(expression)"
        case .badPick(let text):
            "bad pick \(text) (want id or id:name=value,name=value)"
        case .picks(let option, let message):
            "\(option): \(message)"
        case .noObservations:
            "the menu has no observations to fit"
        case .fitFailed(let message):
            "fit failed: \(message)"
        case .unknownPlan(let id):
            "no plan \(id)"
        case .badPlan(let id, let message):
            "plan \(id): \(message)"
        case .levers(let message):
            "levers: \(message)"
        case .demand(let message):
            "demand: \(message)"
        }
    }
}
