import Arguments
import Tariffs

/// The flags every command shares: which menu, and what to change about it.
struct MenuFlags: ArgumentGroup, Sendable {
    @Opt("variant", help: "a variant of the menu file, by id")
    var variant: String?

    @Opt("kind", help: "schedule kind: arithmetic, twoPart, power, geometric")
    var kind: String?

    @Opts("set", help: "a schedule parameter, name=value (repeatable): start=990, step=500")
    var set: [String]

    @Opts("pin", help: "a price an option must have: option=1490 or option=290/unit (repeatable; replaces the menu's pins)")
    var pins: [String]

    @Opts("keep", help: "a parameter the pins may not move (repeatable)")
    var keep: [String]

    @Opts("round", help: "round a solved parameter, name=unit (repeatable): step=50")
    var round: [String]

    @Opt("units", help: "quantities of the unit measure, in order: 3,5,7 (without a file: one option each)")
    var units: String?

    @Opt("names", help: "option names, in order")
    var names: String?

    @Opt("measure", help: "the unit measure's name (default: the menu's, or units)")
    var measure: String?

    @Opt("vat", help: "VAT rate in percent; prices include it")
    var vat: Double?

    @Opt("instalments", help: "instalments a total is paid in")
    var instalments: Int?

    init() {}

    /// The menu from the file (or from the flags alone), its variant, then the flags.
    func menu(
        file: String?
    ) throws -> (menu: Menu, notes: [String]) {
        var notes: [String] = []
        var menu: Menu
        if let file {
            menu = try MenuFile.load(file)
        } else {
            guard let units else { throw CLIError.noMenu }
            let quantities = try Self.numbers(units, flag: "--units")
            let measure = measure ?? "units"
            menu = Menu(
                name: "menu",
                unit: measure,
                options: quantities.enumerated().map { index, quantity in
                    Option(id: "\(index + 1)", name: "Option \(index + 1)", measures: [measure: quantity])
                },
                schedule: Schedule(kind: .arithmetic)
            )
        }
        if let measure, file != nil { menu.unit = measure }
        var variant = Variant(id: "flags")
        if let name = self.variant {
            let chosen = try menu.variant(name)
            notes.append("variant \(chosen.id): \(chosen.summary)" + (chosen.note.isEmpty ? "" : "   (\(chosen.note))"))
            variant = chosen.merging(variant)
        }
        if let kind {
            guard let parsed = Schedule.Kind(rawValue: kind) else { throw CLIError.badKind(kind) }
            variant.kind = parsed
        }
        for setting in set {
            let (name, value) = try Self.assignment(setting)
            variant.parameters[name] = value
        }
        if !pins.isEmpty { variant.pins = try pins.map(Pin.init(parsing:)) }
        if !keep.isEmpty { variant.keep = keep }
        if !round.isEmpty {
            var rounding = variant.round ?? [:]
            for setting in round {
                let (name, value) = try Self.assignment(setting)
                rounding[name] = value
            }
            variant.round = rounding
        }
        if let units, file != nil {
            for (index, quantity) in try Self.numbers(units, flag: "--units").enumerated() {
                variant.quantities["\(index + 1)"] = quantity
            }
        }
        if let names {
            for (index, name) in names.split(separator: ",").enumerated() {
                variant.names["\(index + 1)"] = String(name)
            }
        }
        menu = try menu.applying(variant)
        if let vat { menu.tax = Tax(rate: vat) }
        if let instalments { menu.terms = Terms(instalments: instalments) }
        return (menu, notes)
    }

    static func assignment(
        _ text: String
    ) throws -> (String, Double) {
        let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
        guard parts.count == 2, let value = Double(parts[1]) else { throw TariffError.badSetting(text) }
        return (parts[0], value)
    }

    static func numbers(
        _ text: String,
        flag: String
    ) throws -> [Double] {
        try text.split(separator: ",").map { part in
            guard let value = Double(part) else { throw CLIError.badNumber(flag, String(part)) }
            return value
        }
    }
}

enum CLIError: Error, CustomStringConvertible {
    case noMenu
    case badKind(String)
    case badNumber(String, String)
    case unreadable(String, String)
    case failed(Int)
    case noSuchMenu(String, [String])

    var description: String {
        switch self {
        case .noMenu:
            "give a menu file (frame or JSON), or --units 3,5,7 with --set start=…,step=…"
        case .badKind(let kind):
            "unknown kind \(kind); have \(Schedule.Kind.allCases.map(\.rawValue).joined(separator: ", "))"
        case .badNumber(let flag, let text):
            "bad number in \(flag): \(text)"
        case .unreadable(let file, let reason):
            "can't read \(file): \(reason)"
        case .noSuchMenu(let name, let folders):
            "no menu \(name) as a path or in \(folders.joined(separator: ", "))"
        case .failed(let count):
            "\(count) check\(count == 1 ? "" : "s") failed"
        }
    }
}
