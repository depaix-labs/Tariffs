import Foundation
import Tariffs
import TestFlows

@main
enum TariffsTestFlowMain {
    static func main() async {
        await TestFlowCLI.run(
            suite: TariffsFlowSuite.self,
            arguments: CommandLine.arguments
        )
    }
}

enum TariffsFlowSuite: TestFlowRegistry {
    static let title = "Tariffs Test Flows"

    static let flows: [TestFlow] = [
        equalStepsFlow,
        pinsFlow,
        slantsFlow,
        fitFlow,
        roundingFlow,
        modifiersFlow,
        travelFlow,
        checksFlow,
        treeFlow,
        sweepFlow,
        fileFlow,
        formulaFlow,
        quoteFlow,
        fitParametersFlow,
        valueFileFlow,
        costsFlow,
        plansFlow,
        leversFlow,
        demandFlow,
        valueFlow,
        marketFlow,
    ]
}

/// Three options of 3, 5 and 7 units, priced 990 + i·500.
func ladder(
    _ schedule: Schedule = Schedule(kind: .arithmetic, parameters: ["start": 990, "step": 500])
) -> Menu {
    Menu(
        name: "ladder",
        unit: "sessions",
        options: [
            Option(id: "small", name: "Small", measures: ["sessions": 3]),
            Option(id: "medium", name: "Medium", measures: ["sessions": 5]),
            Option(id: "large", name: "Large", measures: ["sessions": 7]),
        ],
        schedule: schedule
    )
}

func near(
    _ actual: Double?,
    _ expected: Double,
    _ label: String,
    within tolerance: Double = 0.001
) throws {
    let value = try Expect.notNil(actual, label)
    try Expect.true(abs(value - expected) <= tolerance, "\(label): \(value) ≠ \(expected)")
}

func prices(
    _ menu: Menu
) throws -> [Double] {
    try menu.analysis().rows.map(\.price)
}

let equalStepsFlow = TestFlow(
    "tariffs.equal-steps",
    title: "equal steps: prices, unit prices, marginal ratio, top discount, spread; the same ladder as a two-part tariff",
    tags: ["tariffs", "schedule"]
) {
    let analysis = try ladder().analysis()
    try Expect.equal(analysis.rows.map(\.price), [990, 1490, 1990], "prices")
    try near(analysis.entryRate, 330, "entry rate")
    try near(analysis.rows[1].marginalRate, 250, "marginal rate")
    try near(analysis.marginalRatios.first, 250.0 / 330, "marginal ratio")
    try near(analysis.topDiscount, 1 - 1990.0 / 2310, "top discount")
    try near(analysis.spread, 1990.0 / 990, "spread")
    try near(analysis.rows[1].relativeStep, 500.0 / 990, "first relative step")
    try near(analysis.rows[2].versusEntry, (1990.0 / 7) / 330 - 1, "top versus entry")

    let twoPart = ladder(Schedule(kind: .twoPart, parameters: ["fixed": 240, "rate": 250]))
    try Expect.equal(try prices(twoPart), [990, 1490, 1990], "fixed 240 + 250 a session is the same ladder")
    return [.field("ratio", "\(analysis.marginalRatios.first ?? 0)")]
}

let pinsFlow = TestFlow(
    "tariffs.pins",
    title: "pins solve the ladder as the script did: two pins fix both, one keeps the step, kept parameters stay, rounding re-solves",
    tags: ["tariffs", "solve"]
) {
    // Two unit-price pins, the step rounded to 50: the first pin stays exact.
    var steep = ladder()
    steep.schedule?.pins = [Pin(option: "small", unitPrice: 290), Pin(option: "large", unitPrice: 250)]
    steep.schedule?.round = ["step": 50]
    let solved = try Expect.notNil(try steep.priced().solution, "solution")
    try Expect.equal(solved.solved, ["start", "step"], "both solved")
    try near(solved.schedule.value("start"), 870, "start")
    try near(solved.schedule.value("step"), 450, "step rounded")
    try near(solved.unrounded["step"], 440, "step before rounding")
    try near(solved.landings[1].landed, 1770, "large lands after rounding")
    try Expect.equal(solved.fit, .exact, "exact fit")

    // Rounding to 10: 275 → 280.
    var low = ladder()
    low.schedule?.pins = [Pin(option: "1", unitPrice: 260), Pin(option: "3", unitPrice: 190)]
    low.schedule?.round = ["step": 10]
    try Expect.equal(try prices(low), [780, 1060, 1340], "positions as references, step 280")

    // One pin keeps the step and solves the start.
    var one = ladder()
    one.schedule?.pins = [Pin(option: "medium", unitPrice: 290)]
    try Expect.equal(try prices(one), [950, 1450, 1950], "one pin, step kept")

    // Keeping the start makes the pin solve the step.
    var kept = ladder()
    kept.schedule?.parameters["start"] = 1090
    kept.schedule?.keep = ["start"]
    kept.schedule?.pins = [Pin(option: "large", price: 2190)]
    try Expect.equal(try prices(kept), [1090, 1640, 2190], "start kept, step solved")

    try Expect.throwsError("a single pin on the first option can't set a step") {
        var first = ladder()
        first.schedule?.keep = ["start"]
        first.schedule?.pins = [Pin(option: "small", price: 900)]
        _ = try first.priced()
    }
    try Expect.throwsError("an unknown option") {
        var unknown = ladder()
        unknown.schedule?.pins = [Pin(option: "huge", price: 900)]
        _ = try unknown.priced()
    }
    try Expect.equal(try Pin(parsing: "medium=290/unit"), Pin(option: "medium", unitPrice: 290), "parse unit price")
    try Expect.equal(try Pin(parsing: "3=1990"), Pin(option: "3", price: 1990), "parse price")
    return []
}

let slantsFlow = TestFlow(
    "tariffs.slants",
    title: "the same ends as a quantity discount (power) and at equal ratios (geometric)",
    tags: ["tariffs", "schedule"]
) {
    let ends = [Pin(option: "small", price: 990), Pin(option: "large", price: 1990)]
    let power = ladder(Schedule(kind: .power, pins: ends))
    let solved = try Expect.notNil(try power.priced().solution, "power solution")
    let exponent = log(1990.0 / 990) / log(7.0 / 3)
    try near(solved.schedule.value("exponent"), exponent, "exponent", within: 1e-9)
    try near(solved.schedule.value("base"), 990, "base", within: 1e-6)
    try near(try prices(power)[1], 990 * pow(5.0 / 3, exponent), "medium on the curve", within: 1e-6)
    try near(try prices(power)[2], 1990, "large meets its pin", within: 1e-6)

    let geometric = ladder(Schedule(kind: .geometric, pins: ends))
    let ratio = (1990.0 / 990).squareRoot()
    try near(try geometric.priced().solution?.schedule.value("ratio"), ratio, "ratio", within: 1e-9)
    try near(try prices(geometric)[1], 990 * ratio, "medium at the geometric mean", within: 1e-6)
    let steps = try geometric.analysis().rows.compactMap(\.relativeStep)
    try near(steps[0], steps[1], "equal relative steps", within: 1e-9)

    try Expect.throwsError("power needs quantities") {
        var menu = ladder(Schedule(kind: .power, parameters: ["base": 990, "exponent": 0.8]))
        menu.options[1].measures = [:]
        _ = try menu.priced()
    }
    return [.field("exponent", "\(exponent)")]
}

let fitFlow = TestFlow(
    "tariffs.fit",
    title: "more pins than parameters: least squares through all of them",
    tags: ["tariffs", "solve"]
) {
    var menu = ladder()
    menu.schedule?.pins = [
        Pin(option: "small", price: 1000),
        Pin(option: "medium", price: 1480),
        Pin(option: "large", price: 2000),
    ]
    let solution = try Expect.notNil(try menu.priced().solution, "solution")
    try Expect.equal(solution.fit, .fitted, "fitted")
    // Least squares through (0, 1000), (1, 1480), (2, 2000): step 500, start 1000 − 20/3.
    try near(solution.schedule.value("step"), 500, "step")
    try near(solution.schedule.value("start"), 1000 - 20.0 / 3, "start")
    try near(solution.landings.map(\.drift).reduce(0, +), 0, "residuals sum to zero")
    return []
}

let roundingFlow = TestFlow(
    "tariffs.rounding",
    title: "rounding to a unit, up and down, to an ending; the menu rounds scheduled prices only",
    tags: ["tariffs", "modifiers"]
) {
    try Expect.equal(Rounding(unit: 10).apply(to: 1508.3), 1510, "nearest 10")
    try Expect.equal(Rounding(unit: 50, mode: .up).apply(to: 1501), 1550, "up to 50")
    try Expect.equal(Rounding(unit: 50, mode: .down).apply(to: 1549), 1500, "down to 50")
    try Expect.equal(Rounding(ending: 90).apply(to: 1508), 1490, "nearest …90")
    try Expect.equal(Rounding(ending: 90).apply(to: 1545), 1590, "nearest …90, upwards")
    try Expect.equal(Rounding(ending: 5).apply(to: 1239), 1235, "nearest …5")
    try Expect.true(Rounding.ends(1490, in: 90), "1490 ends in 90")
    try Expect.false(Rounding.ends(1500, in: 90), "1500 doesn't")

    var menu = ladder(Schedule(kind: .power, parameters: ["base": 990, "exponent": 0.8]))
    menu.rounding = Rounding(ending: 90)
    menu.options[2].price = 2000
    let priced = try menu.priced()
    try Expect.equal(priced.children.map(\.price), [990, 1490, 2000], "scheduled rounded to …90, own price kept")
    try Expect.equal(priced.children[2].source, .own, "own price source")
    return []
}

let modifiersFlow = TestFlow(
    "tariffs.modifiers",
    title: "surcharges in order, VAT both ways, instalments by total",
    tags: ["tariffs", "modifiers"]
) {
    var menu = ladder()
    menu.surcharges = [
        Surcharge(id: "complex", adjustment: Adjustment(kind: .percent, amount: 25, rounding: Rounding(unit: 5))),
        Surcharge(id: "second", adjustment: Adjustment(kind: .add, amount: 100)),
    ]
    try Expect.equal(try menu.price(of: ["small"], surcharges: ["complex"]), 1240, "25% to the nearest 5")
    try Expect.equal(try menu.price(of: ["medium"], surcharges: ["complex"]), 1865, "medium")
    try Expect.equal(try menu.price(of: ["large"], surcharges: ["complex"]), 2490, "large")
    try Expect.equal(try menu.price(of: ["small"], surcharges: ["complex", "second"]), 1340, "in order")
    try Expect.throwsError("unknown surcharge") { _ = try menu.price(of: ["small"], surcharges: ["nope"]) }

    let tax = Tax(rate: 21)
    try near(tax.excluding(1210), 1000, "excluding VAT")
    try near(Tax(rate: 21, included: false).including(1000), 1210, "including VAT")

    let terms = Terms(instalments: 2, steps: [.init(above: 1000, instalments: 3)])
    try Expect.equal(terms.count(for: 990), 2, "up to 1000")
    try Expect.equal(terms.count(for: 1000), 2, "1000 itself")
    try Expect.equal(terms.count(for: 1240), 3, "above 1000")
    return []
}

let travelFlow = TestFlow(
    "tariffs.travel",
    title: "travel per visit comes after surcharges, counts in VAT and terms, not in the margin",
    tags: ["tariffs", "travel"]
) {
    var menu = ladder()
    menu.surcharges = [Surcharge(id: "complex", adjustment: Adjustment(kind: .percent, amount: 25, rounding: Rounding(unit: 5)))]
    menu.tax = Tax(rate: 21)
    menu.terms = Terms(instalments: 2, steps: [.init(above: 1000, instalments: 3)])
    menu.parameters["hour"] = 100
    menu.costs = Costs(formula: try Formula("hour * sessions"))
    menu.travel = [TravelZone(id: "near", perVisit: 40), TravelZone(id: "far")]
    func quote(_ travel: Travel?, _ surcharges: [String] = []) throws -> Quote {
        try menu.quote(Selection(option: "small", surcharges: surcharges, travel: travel))
    }

    let every = try quote(Travel(zone: "NEAR"))
    try Expect.equal(every.travel?.visits, 3, "every session")
    try Expect.equal(every.total, 1110, "on top")
    try Expect.equal(every.instalments, 3, "terms of the whole")
    try near(every.excludingTax ?? 0, 1110 / 1.21, "VAT of the whole")
    try Expect.equal(every.margin, try quote(nil).margin, "the margin leaves travel out")
    try Expect.equal(try quote(Travel(zone: "near", visits: 1), ["complex"]).total, 1280, "no surcharge on travel")
    try Expect.equal(try quote(Travel(zone: "near", visits: 0)).total, 990, "no visits")
    try Expect.isNil(try quote(nil).travel, "no travel unless asked")

    try Expect.throwsError("an unknown zone") { _ = try quote(Travel(zone: "nope")) }
    try Expect.throwsError("a zone without an amount") { _ = try quote(Travel(zone: "far")) }
    try Expect.throwsError("negative visits") { _ = try quote(Travel(zone: "near", visits: -1)) }
    return []
}

let checksFlow = TestFlow(
    "tariffs.checks",
    title: "monotone, no volume penalty, subadditive, uneven steps, endings",
    tags: ["tariffs", "checks"]
) {
    try Expect.equal(try ladder().diagnose(), [], "the equal-step ladder passes")

    // Small + medium give 8 units for 1700, less than large's 7 for 1800.
    var combined = ladder()
    combined.schedule = nil
    for (index, price) in [600.0, 1100, 1800].enumerated() { combined.options[index].price = price }
    let subadditive = try combined.diagnose([.subadditive])
    try Expect.equal(subadditive.map(\.path), [["large"]], "large is beaten by small + medium")
    try Expect.true(subadditive[0].message.contains("1× Small + 1× Medium"), "names the combination: \(subadditive[0].message)")

    let falling = ladder(Schedule(kind: .arithmetic, parameters: ["start": 990, "step": -10]))
    try Expect.equal(try falling.diagnose([.monotone]).count, 2, "two non-rising steps")

    let penalty = ladder(Schedule(kind: .arithmetic, parameters: ["start": 300, "step": 600]))
    try Expect.equal(try penalty.diagnose([.noVolumePenalty]).map(\.path), [["medium"], ["large"]], "unit price rises")

    var uneven = ladder()
    uneven.options[2].measures["sessions"] = 8
    let notes = try uneven.diagnose([.unevenSteps])
    try Expect.equal(notes.map(\.severity), [.note], "a note, not a failure")

    let endings = try ladder().diagnose([.ending], ending: 90)
    try Expect.equal(endings, [], "990/1490/1990 end in 90")
    try Expect.equal(try ladder().diagnose([.ending], ending: 95).count, 3, "none end in 95")
    return []
}

let treeFlow = TestFlow(
    "tariffs.tree",
    title: "sub-options: a nested schedule, add-ons, a bundle summed, a group without a price",
    tags: ["tariffs", "menu"]
) {
    var menu = ladder()
    menu.options.append(Option(
        id: "extras",
        name: "Extras",
        children: [
            Option(id: "video", price: 75),
            Option(id: "report", price: 40),
        ],
        choice: .any
    ))
    menu.options.append(Option(
        id: "kit",
        children: [Option(id: "lead", price: 30), Option(id: "toy", price: 15)],
        choice: .all
    ))
    menu.options.append(Option(
        id: "visits",
        children: [
            Option(id: "one", measures: ["visits": 1]),
            Option(id: "three", measures: ["visits": 3]),
        ],
        schedule: Schedule(kind: .twoPart, parameters: ["fixed": 20, "rate": 90], on: "visits")
    ))
    let priced = try menu.priced()
    try Expect.equal(priced.descendant(["extras"])?.price, nil, "a group has no price")
    try Expect.equal(priced.descendant(["extras"])?.source, .group, "group")
    try Expect.equal(priced.descendant(["extras", "video"])?.price, 75, "add-on")
    try Expect.equal(priced.descendant(["kit"])?.price, 45, "bundle sums")
    try Expect.equal(priced.descendant(["visits", "three"])?.price, 290, "nested schedule on its own measure")
    try Expect.equal(priced.descendant(["visits", "2"])?.path, ["visits", "three"], "path, by position")
    try Expect.equal(try menu.price(of: ["visits", "one"]), 110, "price of a nested option")
    try Expect.throwsError("a leaf without a price or schedule") {
        var broken = menu
        broken.options[3].children.append(Option(id: "loose"))
        _ = try broken.priced()
    }
    return []
}

let sweepFlow = TestFlow(
    "tariffs.sweep",
    title: "a sweep's grid goes through the menu's own parameters; endings and validity filter it",
    tags: ["tariffs", "search"]
) {
    let ranges = [
        try SweepRange(parsing: "start=890..1190/50", increment: 50),
        try SweepRange(parsing: "step=350..650", increment: 50),
    ]
    let all = try ladder().sweep(ranges)
    try Expect.equal(all.count, 7 * 7, "7 starts × 7 steps")
    try Expect.equal(all.filter(\.isCentre).count, 1, "the centre once")
    try Expect.equal(all.first { $0.isCentre }?.prices, [990, 1490, 1990], "the centre is the menu")
    let ending = try ladder().sweep(ranges, ending: 90)
    try Expect.true(ending.allSatisfy { $0.prices.allSatisfy { Rounding.ends($0, in: 90) } }, "all end in 90")
    try Expect.equal(ending.count, 4 * 3, "starts 890/990/1090/1190 × steps 400/500/600")
    try Expect.throwsError("a bad range") { _ = try SweepRange(parsing: "step=650..350", increment: 50) }
    try Expect.throwsError("an unknown parameter") {
        _ = try ladder().sweep([SweepRange(parameter: "ratio", low: 1, high: 2, increment: 0.1)])
    }
    return [.field("candidates", "\(all.count)")]
}
