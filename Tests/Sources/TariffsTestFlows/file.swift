import Foundation
import Frame
import Readers
import Tariffs
import TestFlows

/// The package's root, from this file's place in Tests/Sources/TariffsTestFlows.
let packageRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

let fileFlow = TestFlow(
    "tariffs.file",
    title: "the example menu decodes from frame and from JSON; its variants give the prices they describe",
    tags: ["tariffs", "file"]
) {
    let url = packageRoot.appendingPathComponent("Examples/ladder.frame")
    let source = try TextFileReader(url).read().text
    let menu = try Frame.decode(Menu.self, from: source, filePath: url.path)
    try Expect.equal(menu.name, "Example ladder", "name")
    try Expect.equal(menu.options.map(\.id), ["small", "medium", "large"], "options")
    try Expect.equal(menu.options[0].measure("weeks"), 6, "a second measure")
    try Expect.equal(try menu.analysis().rows.map(\.price), [990, 1490, 1990], "prices")
    try Expect.equal(try menu.price(of: ["small"], surcharges: ["complex"]), 1240, "surcharge")
    try Expect.equal(menu.terms?.count(for: 1490), 3, "terms")

    try Expect.equal(menu.travel, [TravelZone(id: "near", name: "Nearby", perVisit: 40), TravelZone(id: "far", name: "Further away")], "travel zones")

    let steep = try menu.applying(menu.variant("steep"))
    try Expect.equal(try steep.analysis().rows.map(\.price), [870, 1320, 1770], "steep")
    let medium = try menu.applying(menu.variant("medium-290"))
    try Expect.equal(try medium.analysis().rows.map(\.price), [950, 1450, 1950], "medium-290")
    let discount = try menu.applying(menu.variant("discount"))
    try Expect.equal(try discount.analysis().rows.map(\.price), [990, 1510, 1990], "power, rounded to 10")
    let ratios = try menu.applying(menu.variant("ratios"))
    try Expect.equal(try ratios.analysis().rows.map(\.price), [990, 1400, 1990], "geometric, rounded to 10")

    try Expect.throwsError("a typo in a field is rejected") {
        _ = try Frame.decode(Menu.self, from: "let options = [.{ .id = \"a\", .prise = 10 }];")
    }
    try Expect.throwsError("an unknown parameter is rejected") {
        _ = try Frame.decode(Menu.self, from: "let options = []; let schedule = .{ .kind = .arithmetic, .parameters = .{ .ratio = 2 } };")
    }

    let json = """
        {"name": "json", "unit": "sessions", "options": [
            {"id": "a", "measures": {"sessions": 2}},
            {"id": "b", "measures": {"sessions": 4}}
        ], "schedule": {"kind": "twoPart", "parameters": {"fixed": 100, "rate": 200}}}
        """
    let decoded = try JSONDecoder().decode(Menu.self, from: Data(json.utf8))
    try Expect.equal(try decoded.analysis().rows.map(\.price), [500, 900], "JSON")
    let encoded = try JSONEncoder().encode(decoded)
    try Expect.equal(try JSONDecoder().decode(Menu.self, from: encoded), decoded, "JSON round trip")
    return []
}
