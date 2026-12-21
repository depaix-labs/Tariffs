import Foundation
import Frame
import Readers
import Tariffs
import TestFlows

/// A value menu in code: a programme over three problems, as Examples/value.frame.
func valueMenu() throws -> Menu {
    let problem = try Formula("weight * lookup(severity, level) * (1 + perOutcome * outcomes)")
    return Menu(
        name: "value",
        options: [
            Option(
                id: "programme",
                children: [
                    Option(id: "separation", name: "Separation", measures: ["weight": 1000], formula: problem),
                    Option(id: "pulling", name: "Pulling", measures: ["weight": 550], formula: problem),
                    Option(id: "reactivity", name: "Reactivity", measures: ["weight": 900], formula: problem),
                ],
                choice: .any,
                formula: try Formula("round(clamp(base + bundle(price, overlap), floor, ceiling), 50) + lookup(travel, km)"),
                limit: 2
            ),
        ],
        parameters: ["base": 500, "overlap": 0.5, "perOutcome": 0.06, "floor": 900, "ceiling": 3500],
        tables: [
            Table(id: "severity", values: ["mild": 0.8, "noticeable": 1.0, "severe": 1.35, "extreme": 1.75]),
            Table(id: "travel", steps: [.init(upTo: 20, value: 0), .init(upTo: 40, value: 100), .init(upTo: nil, value: 350)]),
        ]
    )
}

func evaluate(
    _ source: String,
    _ menu: Menu = Menu(name: "m", options: [])
) throws -> Double {
    var menu = menu
    menu.options = [Option(id: "x", formula: try Formula(source))]
    return try menu.quote(Selection(option: "x")).total
}

let workedExample = Selection(
    option: "programme",
    picks: [
        Pick(id: "separation", inputs: ["level": .text("severe"), "outcomes": .number(2)]),
        Pick(id: "pulling", inputs: ["level": .text("noticeable"), "outcomes": .number(2)]),
    ],
    inputs: ["km": .number(10)]
)

let formulaFlow = TestFlow(
    "tariffs.formula",
    title: "formulas parse with precedence, print back, and evaluate every function",
    tags: ["tariffs", "formula"]
) {
    try Expect.equal(try Formula("1 + 2 * 3 ^ 2").expression.description, "1 + 2 * 3 ^ 2", "prints back")
    try Expect.equal(try Formula("(1 + 2) * 3").expression.description, "(1 + 2) * 3", "keeps needed parentheses")
    try Expect.equal(try evaluate("1 + 2 * 3 ^ 2"), 19, "precedence")
    try Expect.equal(try evaluate("2 ^ 3 ^ 2"), 512, "^ binds right")
    try Expect.equal(try evaluate("-2 ^ 2"), -4, "unary minus below ^")
    try Expect.equal(try evaluate("10 - 4 - 3"), 3, "- binds left")
    try Expect.equal(try evaluate("1_000 / 4"), 250, "underscores in numbers")
    try Expect.equal(try evaluate("min(3, 1, 2) + max(3, 1, 2)"), 4, "min, max")
    try Expect.equal(try evaluate("clamp(5000, 900, 3500)"), 3500, "clamp")
    try Expect.equal(try evaluate("round(2320, 50)"), 2300, "round to 50")
    try Expect.equal(try evaluate("round(2325, 50)"), 2350, "half rounds away from zero")
    try Expect.equal(try evaluate("ceil(2301, 50) + floor(2349, 50)"), 4650, "ceil, floor")
    try Expect.equal(try evaluate("ending(1508, 90)"), 1490, "ending")
    try Expect.equal(try evaluate("if(2 > 1 && !(1 == 2), 10, 20)"), 10, "if, comparisons, logic")
    try Expect.equal(try evaluate("if('a' == 'b' || 0, 10, 20)"), 20, "text comparison")
    try Expect.equal(try evaluate("blocks(8, 3, 300, 4, 250, 200)"), 2100, "blocks: 3×300 + 4×250 + 1×200")
    try Expect.equal(try evaluate("blocks(2, 3, 300, 4, 250, 200)"), 600, "blocks: inside the first")
    try Expect.equal(try evaluate("sqrt(16) + abs(-1) + pow(2, 3) + log(exp(2))"), 15, "math")
    try Expect.equal(try evaluate("count() + sum(1)"), 0, "aggregates over no picks")

    try Expect.throwsError("unknown function") { _ = try Formula("frobnicate(1)") }
    try Expect.throwsError("wrong arity") { _ = try Formula("clamp(1, 2)") }
    try Expect.throwsError("blocks needs pairs") { _ = try Formula("blocks(8, 3, 300)") }
    try Expect.throwsError("unbalanced") { _ = try Formula("(1 + 2") }
    try Expect.throwsError("trailing input") { _ = try Formula("1 2") }
    try Expect.throwsError("unknown name") { _ = try evaluate("nope + 1") }
    try Expect.throwsError("division by zero") { _ = try evaluate("1 / 0") }
    try Expect.throwsError("text where a number is needed") { _ = try evaluate("'a' + 1") }
    return []
}

let quoteFlow = TestFlow(
    "tariffs.quote",
    title: "the value equation: the worked example gives 2300 with every step traced; picks are checked",
    tags: ["tariffs", "quote"]
) {
    let menu = try valueMenu()
    let quote = try menu.quote(workedExample)
    try Expect.equal(quote.total, 2300, "round50(500 + 1512 + 0.5·616) + 0")
    try Expect.equal(quote.picks.map(\.price).map { $0.rounded() }, [1512, 616], "each problem's value")
    let programme = try Expect.notNil(quote.steps.last, "the programme step")
    func find(_ label: String, in steps: [Step]) -> Step? {
        for step in steps {
            if step.label == label { return step }
            if let found = find(label, in: step.steps) { return found }
        }
        return nil
    }
    try near(find("bundle(price, overlap)", in: [programme])?.value.number, 1820, "the bundle step", within: 1e-9)
    try Expect.equal(find("Pulling", in: [programme])?.note, "× 0.5^1 = × 0.5", "the discount is explained")
    try Expect.equal(find("km", in: [programme])?.note, "input", "where an input came from")
    try Expect.equal(quote.steps.count, 3, "two picks' own equations, then the programme")

    var far = workedExample
    far.inputs["km"] = .number(30)
    try Expect.equal(try menu.quote(far).total, 2400, "travel by distance step")
    try Expect.equal(try menu.quote(workedExample, exact: true).total, 2320, "exact skips rounding")

    try Expect.throwsError("over the limit") {
        var three = workedExample
        three.picks.append(Pick(id: "reactivity", inputs: ["level": .text("mild"), "outcomes": .number(0)]))
        _ = try menu.quote(three)
    }
    try Expect.throwsError("a missing input") {
        var missing = workedExample
        missing.picks[0].inputs["level"] = nil
        _ = try menu.quote(missing)
    }
    try Expect.throwsError("an unknown level") {
        var unknown = workedExample
        unknown.picks[0].inputs["level"] = .text("catastrophic")
        _ = try menu.quote(unknown)
    }
    try Expect.throwsError("a pick that isn't a child") {
        var wrong = workedExample
        wrong.picks[0].id = "programme"
        _ = try menu.quote(wrong)
    }

    // Without a formula, picks add to the option's price.
    var addOns = ladder()
    addOns.options[1].children = [Option(id: "video", price: 75), Option(id: "report", price: 40)]
    addOns.options[1].choice = .any
    let grouped = try addOns.quote(Selection(option: "medium", picks: [Pick(id: "video")]))
    try Expect.equal(grouped.total, 75, "by default a package with children is a group")
    addOns.schedule?.rows = ["small", "medium", "large"]
    let medium = try addOns.quote(Selection(option: "medium", picks: [Pick(id: "video"), Pick(id: "report")]))
    try Expect.equal(medium.total, 1490 + 115, "add-ons on top of the ladder price")
    let ladderPick = try ladder().quote(Selection(picks: [Pick(id: "large")]))
    try Expect.equal(ladderPick.total, 1990, "picking from the menu itself")
    try Expect.throwsError("two from a pick-one ladder") {
        _ = try ladder().quote(Selection(picks: [Pick(id: "small"), Pick(id: "large")]))
    }
    try Expect.equal(try Pick(parsing: "a:level=severe,outcomes=2"), Pick(id: "a", inputs: ["level": .text("severe"), "outcomes": .number(2)]), "parse a pick")
    return [.field("total", "\(quote.total)")]
}

let fitParametersFlow = TestFlow(
    "tariffs.fit-parameters",
    title: "fitting recovers parameters from prices the model made, and moves measures and table entries",
    tags: ["tariffs", "fit"]
) {
    var truth = try valueMenu()
    truth.parameters["base"] = 420
    truth.parameters["overlap"] = 0.6
    let selections: [Selection] = [
        workedExample,
        Selection(option: "programme", picks: [Pick(id: "pulling", inputs: ["level": .text("noticeable"), "outcomes": .number(0)])], inputs: ["km": .number(5)]),
        Selection(option: "programme", picks: [
            Pick(id: "separation", inputs: ["level": .text("mild"), "outcomes": .number(0)]),
            Pick(id: "reactivity", inputs: ["level": .text("severe"), "outcomes": .number(1)]),
        ], inputs: ["km": .number(5)]),
    ]
    var menu = try valueMenu()
    menu.observations = try selections.map { Observation(selection: $0, price: try truth.quote($0, exact: true).total) }
    let result = try menu.fit(["base", "overlap"])
    try near(result.values[0], 420, "base recovered", within: 1e-3)
    try near(result.values[1], 0.6, "overlap recovered", within: 1e-6)
    try Expect.true(result.errorAfter < 1e-3 && result.errorBefore > 10, "error \(result.errorBefore) → \(result.errorAfter)")

    let weight = try menu.fit(["pulling.weight"])
    try Expect.true(weight.errorAfter < weight.errorBefore, "a measure fits")
    try Expect.equal(try weight.menu.value(of: "pulling.weight"), weight.values[0], "the fitted menu carries it")
    let factor = try menu.fit(["severity.severe"])
    try Expect.true(factor.errorAfter <= factor.errorBefore, "a table entry fits")

    try Expect.throwsError("no observations") { _ = try valueMenu().fit(["base"]) }
    try Expect.throwsError("unknown value") { _ = try menu.fit(["nope"]) }
    try Expect.throwsError("a value no price depends on") { _ = try menu.fit(["ceiling"]) }
    return [.field("fit", "\(result.values) in \(result.iterations) iterations")]
}

let valueFileFlow = TestFlow(
    "tariffs.value-file",
    title: "the value example decodes from frame, with observations, and variants set menu parameters",
    tags: ["tariffs", "file"]
) {
    let url = packageRoot.appendingPathComponent("Examples/value.frame")
    let menu = try Frame.decode(Menu.self, from: try TextFileReader(url).read().text, filePath: url.path)
    try Expect.equal(menu.observations.count, 4, "observations")
    try Expect.equal(menu.observations[0].selection.picks.count, 2, "an observation's picks")
    try Expect.equal(try menu.quote(menu.observations[0].selection).total, 2300, "the worked example from the file")
    try Expect.equal(try menu.price(of: ["sessions"]), 2100, "a formula without inputs prices itself")
    let cheaper = try menu.applying(Variant(id: "v", parameters: ["base": 400]))
    try Expect.equal(try cheaper.quote(menu.observations[0].selection).total, 2200, "a variant sets a menu parameter")
    try Expect.throwsError("a bad formula in a file") {
        _ = try Frame.decode(Menu.self, from: "let options = [.{ .id = \"a\", .formula = \"1 +\" }];")
    }
    let json = try JSONEncoder().encode(menu)
    try Expect.equal(try JSONDecoder().decode(Menu.self, from: json), menu, "JSON round trip with formulas and observations")
    return []
}

let costsFlow = TestFlow(
    "tariffs.costs",
    title: "costs per option: margin, share, contribution per hour, the floor price; the margin floor check; quotes carry them",
    tags: ["tariffs", "costs"]
) {
    var menu = ladder()
    menu.tax = Tax(rate: 21)
    menu.parameters = ["hourRate": 60, "prep": 2, "perSession": 1.5]
    menu.costs = Costs(
        formula: try Formula("hourRate * (prep + sessions * perSession) + 0.02 * price"),
        hours: try Formula("prep + sessions * perSession"),
        margin: 0.5
    )
    let margins = try menu.margins().map { try Expect.notNil($0, "a margin") }
    // Small: 60 · (2 + 4.5) = 390, plus 2% of 990 = 19.8.
    try near(margins[0].cost, 409.8, "cost with a fee on the price")
    try near(margins[0].priceExcludingTax, 990 / 1.21, "excluding VAT")
    try near(margins[0].margin, 990 / 1.21 - 409.8, "margin")
    try near(margins[0].perHour, (990 / 1.21 - 409.8) / 6.5, "per hour")
    try near(margins[0].floor, 409.8 / 0.5 * 1.21, "floor: cost / (1 − margin), VAT added")
    let failures = try menu.diagnose([.marginFloor])
    try Expect.equal(failures.map(\.path), [["small"]], "small keeps under half: \(failures.map(\.message))")

    menu.costs?.margin = 0.4
    try Expect.equal(try menu.diagnose([.marginFloor]), [], "every option keeps 40%")
    let quote = try menu.quote(Selection(picks: [Pick(id: "large")]))
    try near(quote.margin?.cost, 60 * (2 + 10.5) + 0.02 * 1990, "a quote carries its cost")
    try Expect.equal(quote.margin?.steps.count, 2, "cost and hours steps")

    let value = try valueMenu()
    var priced = value
    priced.costs = Costs(formula: try Formula("count() * 400 + lookup(travel, km)"))
    let worked = try priced.quote(workedExample)
    try near(worked.margin?.cost, 800, "a cost formula reads the picks and inputs")
    try Expect.equal(value.costs, nil, "no costs, no margin")
    try Expect.equal(try value.quote(workedExample).margin, nil, "no margin without costs")
    return []
}

let plansFlow = TestFlow(
    "tariffs.plans",
    title: "plans: a discount on covered options after surcharges, break-even spends, allowances and caps, self-selection",
    tags: ["tariffs", "plans"]
) {
    var menu = ladder()
    for index in menu.options.indices { menu.options[index].tags = ["sessions"] }
    menu.options.append(Option(id: "book", price: 40))
    menu.surcharges = [Surcharge(id: "complex", adjustment: Adjustment(kind: .percent, amount: 25, rounding: Rounding(unit: 5)))]
    menu.plans = [
        Plan(id: "monthly", fee: 12, period: .month, discount: 5, on: ["sessions"], allowances: ["harness": Allowance(included: 40)]),
        Plan(id: "card25", fee: 190, discount: 25, on: ["sessions"], allowances: ["harness": Allowance(included: 720, overage: 0.05)]),
        Plan(id: "card50", fee: 590, discount: 50, on: ["sessions"], rounding: Rounding(unit: 5), allowances: ["harness": Allowance(included: 1200, overage: 0.04)]),
        Plan(id: "card100", fee: 4000, discount: 100),
    ]

    let medium = try menu.quote(Selection(picks: [Pick(id: "medium")], plan: "card25"))
    try Expect.equal(medium.total, 1117.5, "25% off 1490")
    try Expect.equal(medium.discount?.covered, 1490, "covered part")
    let complex = try menu.quote(Selection(picks: [Pick(id: "medium")], surcharges: ["complex"], plan: "card50"))
    try Expect.equal(complex.total, 935, "50% off the surcharged 1865, to the nearest 5")
    try Expect.equal(try menu.quote(Selection(picks: [Pick(id: "book")], plan: "card25")).total, 40, "an option outside the scope")
    try Expect.equal(try menu.quote(Selection(picks: [Pick(id: "large")], plan: "card100")).total, 0, "100 rides free")
    try Expect.throwsError("an unknown plan") { _ = try menu.quote(Selection(picks: [Pick(id: "small")], plan: "gold")) }

    try near(menu.plans[1].breakEven, 760, "card 25 pays off at 190 / 25%")
    try near(menu.plans[0].feePerYear, 144, "12 a month")

    let reader = Profile(id: "reader", usage: ["harness": 300], expects: "monthly")
    let heavy = Profile(id: "heavy", purchases: [.init(selection: Selection(picks: [Pick(id: "large")]), perYear: 2)], usage: ["harness": 1000], expects: "card50")
    menu.profiles = [reader, heavy]
    let none = try menu.yearCost(heavy, plan: nil)
    try Expect.false(none.fits, "the harness is for members only")
    let card25 = try menu.yearCost(heavy, plan: menu.plans[1])
    try near(card25.total, 190 + 3980 * 0.75 + 280 * 0.05, "fee, discounted purchases, overage")
    let monthly = try menu.yearCost(heavy, plan: menu.plans[0])
    try Expect.equal(monthly.meters.first?.blocked, 520, "a cap blocks use beyond 480 a year")
    menu.meters = ["harness": 0.1]
    try near(try menu.yearCost(reader, plan: nil).total, 30, "a priced meter without a plan")
    menu.meters = [:]

    let comparison = try menu.compare()
    try Expect.equal(comparison.rows.map { $0.cheapest?.id }, ["monthly", "card50"], "who picks what")
    try Expect.equal(comparison.rows.map(\.selfSelects), [true, true], "as meant")
    let crossing = try Expect.notNil(comparison.crossings.first { $0.lower.id == "card25" && $0.higher.id == "card50" }, "card 25 against card 50")
    try near(crossing.spend, 1600, "(590 − 190) / 25%")
    try Expect.equal(try menu.diagnose([.selfSelection]), [], "self-selection holds")
    menu.profiles[0].expects = "card25"
    try Expect.equal(try menu.diagnose([.selfSelection]).map(\.path), [["reader"]], "a profile that wouldn't choose its plan")

    let url = packageRoot.appendingPathComponent("Examples/membership.frame")
    let file = try Frame.decode(Menu.self, from: try TextFileReader(url).read().text, filePath: url.path)
    try Expect.equal(try file.diagnose(), [], "the example passes every check")
    try Expect.equal(file.plans.map(\.id), ["monthly", "card25", "card50"], "plans from frame")
    try Expect.equal(file.plans[0].grants["access"], .text("members"), "grants from frame")
    try Expect.equal(try file.analysis().rows.map(\.price), [150, 350, 990, 1490, 1990], "the schedule prices only its rows")
    return [.field("crossing", "\(crossing.spend)")]
}

let leversFlow = TestFlow(
    "tariffs.levers",
    title: "profit levers over the profiles, the volume a price change needs, buyer margins and the flat-rate loss, price thresholds",
    tags: ["tariffs", "levers"]
) {
    // Simon's examples: at a 20% margin a 10% cut needs +100% volume; at 10%, +2% price is +20% profit.
    try near(Levers.volumeToOffset(priceChange: -0.10, margin: 0.20), 1.0, "a 10% cut at 20% margin")
    try near(Levers.volumeToOffset(priceChange: 0.10, margin: 0.20), -1.0 / 3, "a 10% rise at 20% margin")
    try Expect.equal(Levers.volumeToOffset(priceChange: -0.25, margin: 0.20), nil, "a cut past the margin")
    let simple = Levers(lines: [], revenue: 1000, variable: 600, fixed: 300)
    try near(simple.profit, 100, "profit")
    try near(simple.relativeChange(.price, by: 2), 0.2, "+2% price is +20% profit at a 10% margin")
    try near(simple.change(.volume, by: 2), 8, "+2% volume moves contribution only")
    try near(simple.change(.variableCost), 6, "−1% variable cost")
    try near(simple.change(.fixedCost), 3, "−1% fixed cost")

    var menu = ladder()
    menu.tax = Tax(rate: 21)
    menu.costs = Costs(formula: try Formula("200 * sessions"), fixed: 1000, meters: ["harness": 0.5])
    menu.plans = [Plan(id: "flat", fee: 100, discount: 100, allowances: ["harness": Allowance(included: 10_000)])]
    menu.profiles = [
        Profile(id: "light", purchases: [.init(selection: Selection(picks: [Pick(id: "small")]))], count: 10),
        Profile(id: "heavy", purchases: [.init(selection: Selection(picks: [Pick(id: "large")]), perYear: 2)], usage: ["harness": 2000], expects: "flat", count: 2),
    ]
    let levers = try menu.levers()
    try near(levers.revenue, 10 * 990 / 1.21 + 2 * 100 / 1.21, "revenue: light buyers at list, heavy on the flat plan's fee")
    try near(levers.variable, 10 * 600 + 2 * (2 * 1400 + 2000 * 0.5), "variable: sessions and metered use, counted")
    try near(levers.fixed, 1000, "fixed")
    let heavy = try Expect.notNil(try menu.buyerMargin(menu.profiles[1], plan: menu.plans[0]), "heavy on flat")
    try Expect.true(heavy.margin < 0, "the flat rate loses on the heavy buyer: \(heavy.margin)")
    let losses = try menu.diagnose([.buyerMargin])
    // At a 100 flat fee the light buyer switches too, and is served at a loss as well.
    try Expect.equal(losses.map(\.path), [["light"], ["heavy"]], "the losses are flagged")
    menu.plans[0].fee = 5000
    try Expect.equal(try menu.diagnose([.buyerMargin]), [], "a flat fee only the heavy buyer takes, covering them")
    try Expect.throwsError("levers need costs") { _ = try ladder().levers() }

    let thresholds = Thresholds()
    try Expect.equal(thresholds.crossed(by: 1010), 1000, "just over 1000")
    try Expect.equal(thresholds.crossed(by: 2050), 2000, "just over 2000 (2.5%)")
    try Expect.equal(thresholds.crossed(by: 990), nil, "under")
    try Expect.equal(thresholds.crossed(by: 1490), nil, "far from any")
    try Expect.equal(Thresholds(values: [1500]).crossed(by: 1520), 1500, "an explicit threshold")
    try Expect.equal(Thresholds(leftDigit: false).crossed(by: 1010), nil, "left digit off")
    var over = ladder(Schedule(kind: .arithmetic, parameters: ["start": 1010, "step": 500]))
    try Expect.equal(try over.diagnose([.thresholds]).map(\.path), [["small"], ["large"]], "1010 and 2010 are just over; 1510 is not")
    over.thresholds = Thresholds(tolerance: 0.001)
    try Expect.equal(try over.diagnose([.thresholds]).count, 0, "a tighter tolerance")

    let url = packageRoot.appendingPathComponent("Examples/membership.frame")
    let file = try Frame.decode(Menu.self, from: try TextFileReader(url).read().text, filePath: url.path)
    let example = try file.levers()
    try Expect.true(try Expect.notNil(example.relativeChange(.price), "price lever") > (try Expect.notNil(example.relativeChange(.volume), "volume lever")), "price beats volume")
    try Expect.equal(try file.diagnose(), [], "the example passes every check")
    return [.field("example profit", "\(example.profit.rounded())")]
}

/// One option with a demand and a fixed unit cost, no tax: the textbook setting.
func demandMenu(
    _ demand: Demand,
    cost: Double,
    price: Double = 1000
) throws -> Menu {
    Menu(
        name: "demand",
        options: [Option(id: "x", price: price, demand: demand)],
        costs: Costs(formula: try Formula("\(cost)"))
    )
}

let demandFlow = TestFlow(
    "tariffs.demand",
    title: "price-response curves fit their estimates; the optimum matches the closed forms; rounding, edges, the profit sweep",
    tags: ["tariffs", "demand"]
) {
    // Fits recover the curves that made the points.
    let linearTruth = Demand(kind: .linear, parameters: ["a": 100, "b": 0.05])
    let linear = try Demand(kind: .linear, points: [600, 900, 1200, 1500].map { Demand.Point(price: $0, volume: linearTruth.volume(at: $0)) }).fitted()
    try near(linear.demand.value("a"), 100, "linear a", within: 1e-6)
    try near(linear.demand.value("b"), 0.05, "linear b", within: 1e-9)
    try near(linear.error, 0, "exact points, no error", within: 1e-6)
    try near(linearTruth.elasticity(at: 1000), 0.05 * 1000 / 50, "linear elasticity b·p/q", within: 1e-6)

    let logitTruth = Demand(kind: .logit, parameters: ["market": 100, "midpoint": 1000, "steepness": 0.01])
    let logit = try Demand(kind: .logit, points: [700, 850, 1000, 1150, 1300].map { Demand.Point(price: $0, volume: logitTruth.volume(at: $0)) }).fitted()
    try near(logit.demand.value("midpoint"), 1000, "logit midpoint", within: 0.01)
    try near(logit.demand.value("steepness"), 0.01, "logit steepness", within: 1e-6)

    let elasticTruth = Demand(kind: .elasticity, parameters: ["scale": 4e7, "elasticity": 2])
    let elastic = try Demand(kind: .elasticity, points: [150, 200, 300, 400].map { Demand.Point(price: $0, volume: elasticTruth.volume(at: $0)) }).fitted()
    try near(elastic.demand.value("elasticity"), 2, "elasticity", within: 1e-4)

    let gutenbergTruth = Demand(kind: .gutenberg, parameters: ["a": 60, "b": 0.02, "c": 0.2, "k": 0.008, "reference": 1500])
    let gutenberg = try Demand(kind: .gutenberg, points: [1000, 1250, 1500, 1750, 2000].map { Demand.Point(price: $0, volume: gutenbergTruth.volume(at: $0)) }).fitted()
    try near(gutenberg.error, 0, "Gutenberg fits its points", within: 0.05)
    try near(gutenberg.demand.value("reference"), 1500, "reference at the middle of the estimates")

    // Closed forms. Linear: p* = (a/b + c) / 2. Constant elasticity: p* = ε / (ε − 1) · c.
    let linearOptimum = try demandMenu(linearTruth, cost: 400).optimize(["x"], range: 400...2000)
    try near(linearOptimum.best.price, 1200, "linear optimum", within: 0.01)
    let elasticOptimum = try demandMenu(elasticTruth, cost: 100, price: 250).optimize(["x"], range: 100...600)
    try near(elasticOptimum.best.price, 200, "Amoroso–Robinson: 2 / (2 − 1) · 100", within: 0.01)
    try near(elasticOptimum.current?.price, 250, "the current price")
    try Expect.true(elasticOptimum.best.profit >= (elasticOptimum.current?.profit ?? 0), "the best beats now")
    try Expect.false(elasticOptimum.atEdge, "inside the range")

    let inelastic = Demand(kind: .elasticity, parameters: ["scale": 1000, "elasticity": 0.5])
    try Expect.true(try demandMenu(inelastic, cost: 100).optimize(["x"], range: 100...600).atEdge, "inelastic demand: profit keeps rising")

    var rounded = try demandMenu(linearTruth, cost: 400)
    rounded.rounding = Rounding(ending: 90)
    let roundedOptimum = try rounded.optimize(["x"], range: 400...2000)
    try Expect.true(Rounding.ends(try Expect.notNil(roundedOptimum.rounded, "rounded").price, in: 90), "a rounded optimum ends in 90")
    try Expect.true(roundedOptimum.rounded!.profit <= roundedOptimum.best.profit + 1e-6, "rounding can only cost profit")

    try Expect.throwsError("no demand") { _ = try ladder().optimize(["small"]) }
    try Expect.throwsError("too few points") { _ = try Demand(kind: .gutenberg, points: [.init(price: 1, volume: 1)]).fitted() }
    try Expect.throwsError("no parameters, no points") { _ = try Demand(kind: .linear).fitted() }

    // The example: three packages, a sweep sorted by profit without duplicate rows.
    let url = packageRoot.appendingPathComponent("Examples/demand.frame")
    let file = try Frame.decode(Menu.self, from: try TextFileReader(url).read().text, filePath: url.path)
    try Expect.equal(file.demandPaths, [["small"], ["medium"], ["large"]], "options with a demand")
    let medium = try file.optimize(["medium"])
    try Expect.true(medium.range.lowerBound >= 990 * 0.9 - 1e-9 && medium.range.upperBound <= 1990 * 1.1 + 1e-9, "stays within the estimates")
    let candidates = try file.sweep([
        try SweepRange(parsing: "start=790..1290/50", increment: 50),
        try SweepRange(parsing: "step=300..700/50", increment: 50),
    ])
    try Expect.true(candidates.allSatisfy { $0.profit != nil }, "every candidate has a profit")
    try Expect.equal(Set(candidates.map(\.prices)).count, candidates.count, "no duplicate price rows")
    let best = try Expect.notNil(candidates.max { ($0.profit ?? 0) < ($1.profit ?? 0) }, "best")
    return [.field("example best ladder", best.prices.map(\.description).joined(separator: " / "))]
}

let valueFlow = TestFlow(
    "tariffs.value",
    title: "value capture: price over value per option and per quote, the buyer's surplus, the value check and its band",
    tags: ["tariffs", "value"]
) {
    var menu = ladder()
    menu.value = try Formula("1200 + 300 * sessions")
    let captures = try menu.captures().map { try Expect.notNil($0, "a value") }
    try Expect.equal(captures.map(\.value), [2100, 2700, 3300], "the menu's value formula per option")
    try near(captures[0].share, 990.0 / 2100, "share captured")
    try Expect.equal(captures[2].surplus, 1310, "the buyer keeps value minus price")
    try Expect.equal(try menu.diagnose([.valueCapture]), [], "every price under its value")

    menu.capture = ValueBand(low: 0.5, high: 0.58)
    let band = try menu.diagnose([.valueCapture])
    try Expect.equal(band.map(\.path), [["small"], ["large"]], "small under the band, large over it")
    try Expect.true(band[0].message.contains("money left with the buyer"), band[0].message)

    menu.options[1].value = try Formula("price * 0.9")
    try Expect.equal(try menu.diagnose([.valueCapture]).filter { $0.path == ["medium"] }.first?.message.contains("gains nothing"), true, "a price above its value")
    try near(try menu.captures()[1]?.share, 1 / 0.9, "an option's own value formula wins, and may read price")

    let quote = try menu.quote(Selection(picks: [Pick(id: "large")]))
    try Expect.equal(quote.captured?.value, 3300, "a quote's value, with the pick's measures")

    let url = packageRoot.appendingPathComponent("Examples/value.frame")
    let file = try Frame.decode(Menu.self, from: try TextFileReader(url).read().text, filePath: url.path)
    let worked = try file.quote(file.observations[0].selection)
    try near(worked.captured?.value, 3 * (1512 + 616), "the programme's value is the sum of its problems'", within: 1e-6)
    try near(worked.captured?.share, 2300 / (3 * 2128.0), "the worked example captures about 36%", within: 1e-6)

    var picksOnly = try valueMenu()
    for index in picksOnly.options[0].children.indices { picksOnly.options[0].children[index].value = try Formula("2 * price") }
    let summed = try picksOnly.quote(workedExample)
    try near(summed.captured?.value, 2 * (1512 + 616), "without a value of its own, the option sums its picks'", within: 1e-6)
    try Expect.equal(try ladder().quote(Selection(picks: [Pick(id: "small")])).captured, nil, "no value formula, no value")
    return [.field("worked example capture", "\(worked.captured?.share ?? 0)")]
}

let marketFlow = TestFlow(
    "tariffs.market",
    title: "cannibalisation: choice shares, diversion, fitting to scenarios, equal markups at the joint optimum, cross elasticities",
    tags: ["tariffs", "market"]
) {
    let truth = Market(kind: .choice, size: 300, sensitivity: 0.004, appeal: ["small": 3.0, "medium": 4.5, "large": 5.2])
    var menu = ladder()
    menu.costs = Costs(formula: try Formula("100 * sessions"))
    menu.market = truth

    // Shares: e^(a − βp) / (1 + Σ).
    let state = try menu.marketState(truth, prices: [:])
    let e = [3.0 - 0.004 * 990, 4.5 - 0.004 * 1490, 5.2 - 0.004 * 1990].map { exp($0) }
    let denominator = 1 + e.reduce(0, +)
    try near(state.volumes["small"], 300 * e[0] / denominator, "small's volume", within: 1e-9)
    try near(state.total + (state.none ?? 0), 300, "every buyer takes one option or nothing", within: 1e-9)
    try near(try menu.marketState(truth, prices: ["medium": 1690]).volumes["small"].map { $0 > state.volumes["small"]! ? 1 : 0 }, 1, "raising Medium sends buyers to Small")

    let report = try menu.marketReport()
    for row in report.now {
        try near(row.diversion.values.reduce(0, +) + (row.divertedToNone ?? 0), 1, "\(row.id)'s lost buyers all go somewhere", within: 1e-3)
    }
    // MNL with unit costs c: at the joint optimum every markup is 1 / (β · s₀).
    let markups = ["small": 300.0, "medium": 500, "large": 700].map { (report.together[$0.key] ?? 0) - $0.value }
    try near(markups.max()! - markups.min()!, 0, "equal markups", within: 0.5)
    let atOptimum = try menu.marketState(truth, prices: report.together)
    try near(markups[0], 1 / (0.004 * (atOptimum.none ?? 0) / 300), "markup 1 / (β·s₀)", within: 0.5)
    try Expect.true(report.togetherProfit >= report.aloneProfit, "together beats each alone")
    try Expect.true(report.togetherProfit >= report.nowProfit, "together beats now")

    // Fitting appeal and sensitivity back from scenarios.
    let scenarioPrices: [[String: Double]] = [
        ["small": 990, "medium": 1490, "large": 1990],
        ["small": 890, "medium": 1490, "large": 1990],
        ["small": 990, "medium": 1690, "large": 1990],
        ["small": 990, "medium": 1490, "large": 2290],
    ]
    var fitting = menu
    fitting.market = Market(
        kind: .choice,
        size: 300,
        appeal: ["small": 1, "medium": 1, "large": 1],
        scenarios: try scenarioPrices.map { prices in Market.Scenario(prices: prices, volumes: try menu.marketState(truth, prices: prices).volumes) }
    )
    let fitted = try fitting.fittedMarket()
    try near(fitted.market.sensitivity, 0.004, "sensitivity recovered", within: 1e-7)
    try near(fitted.market.appeal["medium"], 4.5, "appeal recovered", within: 1e-4)
    try near(fitted.error, 0, "exact scenarios", within: 1e-4)
    try Expect.true(try fitting.demandProfit() != nil, "the sweep's profit uses the market")

    // A given sensitivity is held: one scenario fits the appeal alone.
    var held = fitting
    held.market?.scenarios = Array(fitting.market!.scenarios.prefix(1))
    held.market?.sensitivity = 0.002
    let heldFit = try held.fittedMarket()
    try Expect.equal(heldFit.market.sensitivity, 0.002, "a given sensitivity is held")
    let observed = held.market!.scenarios[0]
    try near(try held.marketState(heldFit.market, prices: observed.prices).volumes["medium"], observed.volumes["medium"]!, "the scenario's volumes stay", within: 1e-3)
    held.market?.sensitivity = nil
    try Expect.throwsError("one scenario can't fit the sensitivity too") { _ = try held.fittedMarket() }

    // Cross elasticity: Small's own curve, raised when Medium costs more.
    var cross = ladder()
    cross.options[0].demand = Demand(kind: .linear, parameters: ["a": 100, "b": 0.05])
    cross.options[1].demand = Demand(kind: .linear, parameters: ["a": 80, "b": 0.03])
    let crossMarket = Market(kind: .crossElasticity, cross: ["small": ["medium": 0.8]])
    let base = try cross.marketState(crossMarket, prices: [:])
    try near(base.volumes["small"], 100 - 0.05 * 990, "at the reference prices, the own curve", within: 1e-9)
    let shifted = try cross.marketState(crossMarket, prices: ["medium": 1490 * 1.1])
    try near(shifted.volumes["small"], (100 - 0.05 * 990) * pow(1.1, 0.8), "×(1.1)^0.8", within: 1e-9)

    try Expect.throwsError("a market option the menu lacks") {
        var broken = menu
        broken.market = Market(kind: .choice, size: 10, sensitivity: 0.01, appeal: ["small": 1, "huge": 1])
        _ = try broken.marketReport()
    }
    try Expect.throwsError("a choice market without size or sensitivity") {
        var broken = menu
        broken.market = Market(kind: .choice, appeal: ["small": 1, "medium": 1])
        _ = try broken.marketReport()
    }

    let url = packageRoot.appendingPathComponent("Examples/market.frame")
    let file = try Frame.decode(Menu.self, from: try TextFileReader(url).read().text, filePath: url.path)
    let example = try file.fittedMarket()
    try near(example.market.appeal["large"], 5.2, "the example's scenarios fit their model", within: 0.01)
    return [.field("together vs alone", "\(report.togetherProfit.rounded()) vs \(report.aloneProfit.rounded())")]
}
