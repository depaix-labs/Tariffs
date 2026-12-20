import Foundation

/// A value inside a formula: a number, or text (a key such as a zone or a level).
public enum Value: Codable, Sendable, Equatable, CustomStringConvertible {
    case number(Double)
    case text(String)

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else {
            self = .text(try container.decode(String.self))
        }
    }

    public func encode(
        to encoder: any Encoder
    ) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .number(let number): try container.encode(number)
        case .text(let text): try container.encode(text)
        }
    }

    /// `2`, `0.5` as numbers; anything else as text.
    public init(
        parsing text: String
    ) {
        self = Double(text).map(Value.number) ?? .text(text)
    }

    public var number: Double? {
        if case .number(let number) = self { return number }
        return nil
    }

    public var description: String {
        switch self {
        case .number(let number): number.plain
        case .text(let text): "'\(text)'"
        }
    }

    /// The text a table looks it up by.
    var key: String {
        switch self {
        case .number(let number): number.plain
        case .text(let text): text
        }
    }
}

/// One step of working out a price: what was computed, its value, and the
/// steps inside it. `Quote.steps` is how a price explains itself.
public struct Step: Sendable, Equatable {
    public let label: String
    public let value: Value
    /// Where a name's value came from, or how an aggregate weighed an option.
    public let note: String?
    public let steps: [Step]

    public init(
        label: String,
        value: Value,
        note: String? = nil,
        steps: [Step] = []
    ) {
        self.label = label
        self.value = value
        self.note = note
        self.steps = steps
    }
}

/// A table a formula looks values up in: by key (`values`) or by the first
/// step a number falls under (`steps`, ascending; the last `upTo` may be left out).
public struct Table: Codable, Sendable, Equatable {
    public struct Step: Codable, Sendable, Equatable {
        public var upTo: Double?
        public var value: Double

        public init(
            upTo: Double?,
            value: Double
        ) {
            self.upTo = upTo
            self.value = value
        }
    }

    public var id: String
    public var values: [String: Double]
    public var steps: [Step]

    public init(
        id: String,
        values: [String: Double] = [:],
        steps: [Step] = []
    ) {
        self.id = id
        self.values = values
        self.steps = steps
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            values: try container.decodeIfPresent([String: Double].self, forKey: .values) ?? [:],
            steps: try container.decodeIfPresent([Step].self, forKey: .steps) ?? []
        )
    }

    public func lookup(
        _ key: Value
    ) throws -> Double {
        if case .number(let number) = key, !steps.isEmpty {
            guard let step = steps.first(where: { $0.upTo.map { number <= $0 } ?? true }) else {
                throw TariffError.lookup(id, key.key)
            }
            return step.value
        }
        guard let value = values[key.key] ?? values.first(where: { $0.key.lowercased() == key.key.lowercased() })?.value else {
            throw TariffError.lookup(id, key.key)
        }
        return value
    }
}

/// The functions a formula can call.
enum Function: String, CaseIterable {
    case min, max, clamp, abs, sqrt, log, exp, pow
    case round, floor, ceil, ending
    case `if`
    case lookup
    /// `blocks(q, size₁, rate₁, size₂, rate₂, …, rate)`: q units priced per
    /// block, the last rate for everything beyond the blocks.
    case blocks
    /// Over the picked options: `sum(expr)`, `bundle(expr, d)` (sorted high
    /// to low, the j-th weighed d^(j−1)), `count()`, `highest(expr)`, `lowest(expr)`.
    case sum, bundle, count, highest, lowest
    /// `picked(id)`: 1 when that option is picked, else 0.
    case picked

    var arity: ClosedRange<Int> {
        switch self {
        case .min, .max: 1...Int.max
        case .clamp, .if: 3...3
        case .abs, .sqrt, .log, .exp, .sum, .highest, .lowest, .picked: 1...1
        case .pow, .ending, .lookup, .bundle: 2...2
        case .round, .floor, .ceil: 1...2
        case .blocks: 2...Int.max
        case .count: 0...0
        }
    }

    func check(
        _ count: Int,
        in source: String
    ) throws {
        guard arity.contains(count) else {
            throw TariffError.badFormula(source, "\(rawValue) takes \(arity.upperBound == Int.max ? "at least \(arity.lowerBound)" : arity.lowerBound == arity.upperBound ? "\(arity.lowerBound)" : "\(arity.lowerBound) to \(arity.upperBound)") argument\(arity.upperBound == 1 ? "" : "s"), got \(count)")
        }
        if self == .blocks, count % 2 != 0 {
            throw TariffError.badFormula(source, "blocks takes q, then size and rate pairs, then the rate beyond them")
        }
    }
}

/// What a name means while a formula is evaluated: the buyer's inputs, an
/// option's measures, and the picked options an aggregate walks.
final class Scope: @unchecked Sendable {
    struct Child {
        let option: Option
        /// The option's measures and inputs, and `price`.
        let scope: Scope
    }

    let values: [String: (value: Value, source: String)]
    let children: [Child]
    let parent: Scope?

    init(
        values: [String: (value: Value, source: String)],
        children: [Child] = [],
        parent: Scope? = nil
    ) {
        self.values = values
        self.children = children
        self.parent = parent
    }

    func resolve(
        _ name: String
    ) -> (value: Value, source: String)? {
        values[name] ?? parent?.resolve(name)
    }
}

/// Evaluates formulas against a menu's parameters and tables.
struct Evaluator {
    let menu: Menu
    /// Rounding functions return their argument: for fitting, where a step
    /// function would hide every gradient.
    let exact: Bool

    func evaluate(
        _ formula: Formula,
        in scope: Scope
    ) throws -> (Double, [Step]) {
        var steps: [Step] = []
        let value = try evaluate(formula.expression, in: scope, steps: &steps)
        guard let number = value.number else { throw TariffError.notANumber(formula.source, value.description) }
        return (number, steps)
    }

    func evaluate(
        _ expression: Expression,
        in scope: Scope,
        steps: inout [Step]
    ) throws -> Value {
        switch expression {
        case .number(let value):
            return .number(value)
        case .text(let text):
            return .text(text)
        case .name(let name):
            let (value, source) = try resolve(name, in: scope)
            if !steps.contains(where: { $0.label == name }) {
                steps.append(Step(label: name, value: value, note: source))
            }
            return value
        case .unary(let op, let operand):
            let value = try evaluate(operand, in: scope, steps: &steps)
            switch op {
            case "-": return .number(-(try number(value, expression)))
            default: return .number(try number(value, expression) == 0 ? 1 : 0)
            }
        case .binary(let op, let left, let right):
            let a = try evaluate(left, in: scope, steps: &steps)
            if op == "&&" || op == "||" {
                let truth = try number(a, expression) != 0
                if op == "&&" && !truth { return .number(0) }
                if op == "||" && truth { return .number(1) }
                return .number(try number(try evaluate(right, in: scope, steps: &steps), expression) != 0 ? 1 : 0)
            }
            let b = try evaluate(right, in: scope, steps: &steps)
            if op == "==" { return .number(a == b ? 1 : 0) }
            if op == "!=" { return .number(a != b ? 1 : 0) }
            let x = try number(a, expression)
            let y = try number(b, expression)
            switch op {
            case "+": return .number(x + y)
            case "-": return .number(x - y)
            case "*": return .number(x * y)
            case "/":
                guard y != 0 else { throw TariffError.divisionByZero(expression.description) }
                return .number(x / y)
            case "^": return .number(Foundation.pow(x, y))
            case "<": return .number(x < y ? 1 : 0)
            case "<=": return .number(x <= y ? 1 : 0)
            case ">": return .number(x > y ? 1 : 0)
            default: return .number(x >= y ? 1 : 0)
            }
        case .call(let name, let arguments):
            guard let function = Function(rawValue: name) else { throw TariffError.badFormula(expression.description, "unknown function \(name)") }
            var inner: [Step] = []
            let value = try call(function, arguments, expression, in: scope, steps: &inner)
            steps.append(Step(label: expression.description, value: value, steps: inner))
            return value
        }
    }

    func resolve(
        _ name: String,
        in scope: Scope
    ) throws -> (Value, String) {
        if let found = scope.resolve(name) { return (found.value, found.source) }
        if let parameter = menu.parameters[name] { return (.number(parameter), "parameter") }
        throw TariffError.unknownName(name)
    }

    private func number(
        _ value: Value,
        _ expression: Expression
    ) throws -> Double {
        guard let number = value.number else { throw TariffError.notANumber(expression.description, value.description) }
        return number
    }

    private func call(
        _ function: Function,
        _ arguments: [Expression],
        _ expression: Expression,
        in scope: Scope,
        steps: inout [Step]
    ) throws -> Value {
        func value(_ index: Int) throws -> Value { try evaluate(arguments[index], in: scope, steps: &steps) }
        func numeric(_ index: Int) throws -> Double { try number(try value(index), expression) }
        func rounding(_ mode: FloatingPointRoundingRule) throws -> Value {
            let x = try numeric(0)
            let unit = arguments.count > 1 ? try numeric(1) : 1
            guard !exact, unit > 0 else { return .number(x) }
            return .number((x / unit).rounded(mode) * unit)
        }

        switch function {
        case .min: return .number(try arguments.indices.map(numeric).min()!)
        case .max: return .number(try arguments.indices.map(numeric).max()!)
        case .clamp: return .number(Swift.min(Swift.max(try numeric(0), try numeric(1)), try numeric(2)))
        case .abs: return .number(Swift.abs(try numeric(0)))
        case .sqrt: return .number((try numeric(0)).squareRoot())
        case .log: return .number(Foundation.log(try numeric(0)))
        case .exp: return .number(Foundation.exp(try numeric(0)))
        case .pow: return .number(Foundation.pow(try numeric(0), try numeric(1)))
        case .round: return try rounding(.toNearestOrAwayFromZero)
        case .floor: return try rounding(.down)
        case .ceil: return try rounding(.up)
        case .ending:
            let x = try numeric(0)
            guard !exact else { return .number(x) }
            return .number(Rounding(ending: Int(try numeric(1))).apply(to: x))
        case .if:
            return try numeric(0) != 0 ? try value(1) : try value(2)
        case .lookup:
            guard case .name(let id) = arguments[0] else { throw TariffError.badFormula(expression.description, "lookup's first argument names a table") }
            guard let table = menu.tables.first(where: { $0.id == id }) else { throw TariffError.unknownTable(id) }
            return .number(try table.lookup(try value(1)))
        case .blocks:
            var left = try numeric(0)
            var total = 0.0
            var index = 1
            while index + 1 < arguments.count {
                let size = try numeric(index)
                let rate = try numeric(index + 1)
                let used = Swift.min(Swift.max(left, 0), size)
                total += used * rate
                left -= used
                index += 2
            }
            total += Swift.max(left, 0) * (try numeric(arguments.count - 1))
            return .number(total)
        case .picked:
            let id: String = switch arguments[0] {
            case .name(let name): name
            case .text(let text): text
            default: throw TariffError.badFormula(expression.description, "picked takes an option id")
            }
            return .number(scope.children.contains { $0.option.id == id } ? 1 : 0)
        case .count:
            return .number(Double(scope.children.count))
        case .sum, .highest, .lowest, .bundle:
            var weighed: [(child: Scope.Child, value: Double, steps: [Step])] = []
            for child in scope.children {
                var inner: [Step] = []
                let value = try number(try evaluate(arguments[0], in: child.scope, steps: &inner), expression)
                weighed.append((child, value, inner))
            }
            switch function {
            case .sum:
                for entry in weighed { steps.append(Step(label: entry.child.option.name, value: .number(entry.value), steps: entry.steps)) }
                return .number(weighed.map(\.value).reduce(0, +))
            case .highest, .lowest:
                for entry in weighed { steps.append(Step(label: entry.child.option.name, value: .number(entry.value), steps: entry.steps)) }
                let values = weighed.map(\.value)
                return .number((function == .highest ? values.max() : values.min()) ?? 0)
            default:
                let discount = try numeric(1)
                var total = 0.0
                for (rank, entry) in weighed.sorted(by: { $0.value > $1.value }).enumerated() {
                    let weight = Foundation.pow(discount, Double(rank))
                    total += entry.value * weight
                    steps.append(Step(label: entry.child.option.name, value: .number(entry.value * weight), note: rank == 0 ? "highest, in full" : "× \(discount.plain)^\(rank) = × \(weight.plain)", steps: entry.steps))
                }
                return .number(total)
            }
        }
    }
}
