import Foundation

/// A parsed price formula.
///
/// The language: numbers, `'text'`, names (an option's measures, the
/// buyer's inputs, the menu's parameters, `price` inside an aggregate),
/// `+ - * / ^`, comparisons `< <= > >= == !=`, `&& || !`, parentheses and
/// calls. The functions are listed in `Function`.
public indirect enum Expression: Sendable, Equatable, CustomStringConvertible {
    case number(Double)
    case text(String)
    case name(String)
    case unary(String, Expression)
    case binary(String, Expression, Expression)
    case call(String, [Expression])

    public var description: String {
        render(parentPrecedence: 0)
    }

    func render(
        parentPrecedence: Int
    ) -> String {
        switch self {
        case .number(let value):
            return value.plain
        case .text(let text):
            return "'\(text)'"
        case .name(let name):
            return name
        case .unary(let op, let operand):
            return op + operand.render(parentPrecedence: 7)
        case .binary(let op, let left, let right):
            let precedence = Parser.precedence(op) ?? 0
            let text = left.render(parentPrecedence: precedence) + " \(op) "
                + right.render(parentPrecedence: precedence + (op == "^" ? 0 : 1))
            return precedence < parentPrecedence ? "(\(text))" : text
        case .call(let name, let arguments):
            return name + "(" + arguments.map { $0.render(parentPrecedence: 0) }.joined(separator: ", ") + ")"
        }
    }

    /// Every name the expression reads, in order of appearance.
    public var names: [String] {
        switch self {
        case .number, .text: []
        case .name(let name): [name]
        case .unary(_, let operand): operand.names
        case .binary(_, let left, let right): left.names + right.names
        case .call(let function, let arguments):
            // A lookup's first argument names a table, not a value.
            function == "lookup" ? Array(arguments.dropFirst()).flatMap(\.names) : arguments.flatMap(\.names)
        }
    }
}

/// A formula as written in a menu file, parsed when it is read.
public struct Formula: Codable, Sendable, Equatable, CustomStringConvertible {
    public let source: String
    public let expression: Expression

    public init(
        _ source: String
    ) throws {
        self.source = source
        var parser = Parser(source)
        self.expression = try parser.parse()
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let source = try decoder.singleValueContainer().decode(String.self)
        do {
            try self.init(source)
        } catch let error as TariffError {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: error.description))
        }
    }

    public func encode(
        to encoder: any Encoder
    ) throws {
        var container = encoder.singleValueContainer()
        try container.encode(source)
    }

    public var description: String { source }
}

/// Precedence climbing over a small token stream.
struct Parser {
    enum Token: Equatable {
        case number(Double)
        case text(String)
        case name(String)
        case symbol(String)
        case end
    }

    private let source: String
    private var tokens: [Token] = []
    private var position = 0

    init(
        _ source: String
    ) {
        self.source = source
    }

    static func precedence(
        _ op: String
    ) -> Int? {
        switch op {
        case "||": 1
        case "&&": 2
        case "==", "!=": 3
        case "<", "<=", ">", ">=": 4
        case "+", "-": 5
        case "*", "/": 6
        case "^": 8
        default: nil
        }
    }

    mutating func parse() throws -> Expression {
        tokens = try Self.tokenize(source)
        position = 0
        let expression = try parseExpression(minimum: 1)
        guard tokens[position] == .end else { throw failure("unexpected \(describe(tokens[position]))") }
        return expression
    }

    private func failure(
        _ message: String
    ) -> TariffError {
        .badFormula(source, message)
    }

    private func describe(
        _ token: Token
    ) -> String {
        switch token {
        case .number(let value): value.plain
        case .text(let text): "'\(text)'"
        case .name(let name): name
        case .symbol(let symbol): symbol
        case .end: "end of formula"
        }
    }

    private mutating func parseExpression(
        minimum: Int
    ) throws -> Expression {
        var left = try parseUnary()
        while case .symbol(let op) = tokens[position], let precedence = Self.precedence(op), precedence >= minimum {
            position += 1
            // `^` binds to the right; the others to the left.
            let right = try parseExpression(minimum: op == "^" ? precedence : precedence + 1)
            left = .binary(op, left, right)
        }
        return left
    }

    private mutating func parseUnary() throws -> Expression {
        if case .symbol(let op) = tokens[position], op == "-" || op == "!" {
            position += 1
            return .unary(op, try parseExpression(minimum: 7))
        }
        return try parsePrimary()
    }

    private mutating func parsePrimary() throws -> Expression {
        let token = tokens[position]
        position += 1
        switch token {
        case .number(let value):
            return .number(value)
        case .text(let text):
            return .text(text)
        case .name(let name):
            guard tokens[position] == .symbol("(") else { return .name(name) }
            position += 1
            var arguments: [Expression] = []
            if tokens[position] != .symbol(")") {
                repeat {
                    arguments.append(try parseExpression(minimum: 1))
                } while try consume(",")
            }
            guard try consume(")") else { throw failure("expected ) after the arguments of \(name)") }
            guard let function = Function(rawValue: name) else { throw failure("unknown function \(name)") }
            try function.check(arguments.count, in: source)
            return .call(name, arguments)
        case .symbol("("):
            let inner = try parseExpression(minimum: 1)
            guard try consume(")") else { throw failure("expected )") }
            return inner
        default:
            throw failure("unexpected \(describe(token))")
        }
    }

    private mutating func consume(
        _ symbol: String
    ) throws -> Bool {
        guard tokens[position] == .symbol(symbol) else { return false }
        position += 1
        return true
    }

    static func tokenize(
        _ source: String
    ) throws -> [Token] {
        var tokens: [Token] = []
        let characters = Array(source)
        var index = 0
        func fail(_ message: String) -> TariffError { .badFormula(source, message) }
        while index < characters.count {
            let character = characters[index]
            if character.isWhitespace {
                index += 1
            } else if character.isNumber || (character == "." && index + 1 < characters.count && characters[index + 1].isNumber) {
                var end = index
                while end < characters.count, characters[end].isNumber || characters[end] == "." || characters[end] == "_" { end += 1 }
                if end < characters.count, characters[end] == "e" || characters[end] == "E" {
                    var exponent = end + 1
                    if exponent < characters.count, characters[exponent] == "-" || characters[exponent] == "+" { exponent += 1 }
                    if exponent < characters.count, characters[exponent].isNumber {
                        end = exponent
                        while end < characters.count, characters[end].isNumber { end += 1 }
                    }
                }
                let text = String(characters[index..<end]).replacingOccurrences(of: "_", with: "")
                guard let value = Double(text) else { throw fail("bad number \(text)") }
                tokens.append(.number(value))
                index = end
            } else if character.isLetter || character == "_" {
                var end = index
                while end < characters.count, characters[end].isLetter || characters[end].isNumber || characters[end] == "_" { end += 1 }
                tokens.append(.name(String(characters[index..<end])))
                index = end
            } else if character == "'" {
                guard let close = characters[(index + 1)...].firstIndex(of: "'") else { throw fail("unclosed text") }
                tokens.append(.text(String(characters[(index + 1)..<close])))
                index = close + 1
            } else {
                let pair = index + 1 < characters.count ? String(characters[index...index + 1]) : ""
                if ["<=", ">=", "==", "!=", "&&", "||"].contains(pair) {
                    tokens.append(.symbol(pair))
                    index += 2
                } else if "+-*/^(),<>!".contains(character) {
                    tokens.append(.symbol(String(character)))
                    index += 1
                } else {
                    throw fail("unexpected character \(character)")
                }
            }
        }
        tokens.append(.end)
        return tokens
    }
}
