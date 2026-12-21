/// What makes a menu inconsistent: a buyer would pick against the menu's
/// intent, or could beat it by combining smaller options.
public enum Check: String, Sendable, Codable, CaseIterable {
    /// A bigger option must cost more.
    case monotone
    /// A bigger option must not cost more per unit.
    case noVolumePenalty
    /// No combination of other options gives as many units for less.
    case subadditive
    /// Equal price steps that buy unequal amounts (a note, not a failure).
    case unevenSteps
    /// Every scheduled price ends in the asked digits.
    case ending
    /// Every price leaves the menu's target margin after costs.
    case marginFloor
    /// Every profile finds the plan it expects the cheapest.
    case selfSelection
    /// No kind of buyer is served at a loss on the plan they would choose.
    case buyerMargin
    /// No price sits just over a psychological threshold (1010, 2050).
    case thresholds
    /// No price above its value, and every share captured within the menu's band.
    case valueCapture
}

public struct Diagnostic: Sendable, Equatable, CustomStringConvertible {
    public enum Severity: String, Sendable, Equatable {
        case failure, note
    }

    public let severity: Severity
    public let check: Check
    /// The path of the option it concerns.
    public let path: [String]
    public let message: String

    public var description: String {
        "\(severity.rawValue) \(check.rawValue) \(path.joined(separator: "/")): \(message)"
    }
}

extension Menu {
    /// Runs the checks on every row of options (every option that picks one
    /// of two or more priced children), top first.
    public func diagnose(
        _ checks: [Check] = Check.allCases,
        ending: Int? = nil
    ) throws -> [Diagnostic] {
        var diagnostics: [Diagnostic] = []
        try walk(try priced(), measure: schedule?.on ?? unit, checks: checks, ending: ending, into: &diagnostics)
        if checks.contains(.thresholds) {
            let thresholds = self.thresholds ?? Thresholds()
            func visit(_ node: Priced) {
                for child in node.children {
                    if let price = child.price, let threshold = thresholds.crossed(by: price) {
                        let share = Int(((price / threshold - 1) * 100).rounded())
                        diagnostics.append(Diagnostic(
                            severity: .failure,
                            check: .thresholds,
                            path: child.path,
                            message: "\(child.name) at \(price.rounded().plain) is just over \(threshold.plain) (+\(share)%); a price under it reads a step lower"
                        ))
                    }
                    visit(child)
                }
            }
            visit(try priced())
        }
        if checks.contains(.valueCapture), value != nil || root.find(where: { $0.value != nil }) {
            func visit(_ node: Priced) throws {
                for child in node.children {
                    if let price = child.price, let worth = try captured(child.option, price: price, values: Self.measureValues(child.option)) {
                        let shareText = worth.share.map { "\(Int(($0 * 100).rounded()))%" } ?? "all"
                        if worth.surplus < 0 {
                            diagnostics.append(Diagnostic(severity: .failure, check: .valueCapture, path: child.path,
                                message: "\(child.name) costs \(price.rounded().plain), more than its value of \(worth.value.rounded().plain): the buyer gains nothing"))
                        } else if let share = worth.share, let low = capture?.low, share < low {
                            diagnostics.append(Diagnostic(severity: .failure, check: .valueCapture, path: child.path,
                                message: "\(child.name) captures \(shareText) of its value of \(worth.value.rounded().plain), under \(Int((low * 100).rounded()))%: money left with the buyer"))
                        } else if let share = worth.share, let high = capture?.high, share > high {
                            diagnostics.append(Diagnostic(severity: .failure, check: .valueCapture, path: child.path,
                                message: "\(child.name) captures \(shareText) of its value of \(worth.value.rounded().plain), over \(Int((high * 100).rounded()))%: too little left for the buyer"))
                        }
                    }
                    try visit(child)
                }
            }
            try visit(try priced())
        }
        if checks.contains(.buyerMargin), costs != nil, !profiles.isEmpty {
            for row in try compare().rows {
                guard let chosen = row.cheapest,
                      let margin = try buyerMargin(row.profile, plan: chosen.plan),
                      margin.margin < 0 else { continue }
                diagnostics.append(Diagnostic(
                    severity: .failure,
                    check: .buyerMargin,
                    path: [row.profile.id],
                    message: "\(row.profile.name) on \(chosen.plan?.name ?? "no plan") brings \(margin.revenue.rounded().plain) a year and costs \(margin.cost.rounded().plain): a loss of \((-margin.margin).rounded().plain)"
                ))
            }
        }
        if checks.contains(.selfSelection), !plans.isEmpty, profiles.contains(where: { $0.expects != nil }) {
            for row in try compare().rows where row.selfSelects == false {
                let cheapest = row.cheapest.map { "\($0.plan?.name ?? "no plan") at \($0.total.rounded().plain) a year" } ?? "nothing that allows their use"
                diagnostics.append(Diagnostic(
                    severity: .failure,
                    check: .selfSelection,
                    path: [row.profile.id],
                    message: "\(row.profile.name) expects \(row.profile.expects ?? "") but the cheapest is \(cheapest)"
                ))
            }
        }
        return diagnostics
    }

    private func walk(
        _ node: Priced,
        measure inherited: String?,
        checks: [Check],
        ending: Int?,
        into diagnostics: inout [Diagnostic]
    ) throws {
        let measure = node.option.schedule?.on ?? inherited
        let priced = node.children.filter { $0.price != nil }
        if node.option.choice == .one, priced.count >= 2 {
            diagnostics += Self.row(priced, measure: measure, checks: checks, ending: ending, schedule: node.option.schedule)
        }
        if checks.contains(.marginFloor), let target = costs?.margin {
            for option in priced {
                guard let margin = try margin(price: option.price ?? 0, values: Self.measureValues(option.option)) else { continue }
                if margin.share + 1e-9 < target {
                    diagnostics.append(Diagnostic(
                        severity: .failure,
                        check: .marginFloor,
                        path: option.path,
                        message: "\(option.name) keeps \(Int((margin.share * 100).rounded()))% after costs of \(margin.cost.rounded().plain), under \(Int((target * 100).rounded()))%; the floor is \((margin.floor ?? 0).rounded().plain)"
                    ))
                }
            }
        }
        for child in node.children {
            try walk(child, measure: measure, checks: checks, ending: ending, into: &diagnostics)
        }
    }

    static func row(
        _ options: [Priced],
        measure: String?,
        checks: [Check],
        ending: Int?,
        schedule: Schedule?
    ) -> [Diagnostic] {
        var diagnostics: [Diagnostic] = []
        let units = options.map { option in measure.flatMap { option.option.measure($0) } }
        let prices = options.map { $0.price ?? 0 }
        func add(_ severity: Diagnostic.Severity, _ check: Check, _ option: Priced, _ message: String) {
            diagnostics.append(Diagnostic(severity: severity, check: check, path: option.path, message: message))
        }

        // Options in menu order; with quantities, "bigger" means more units.
        let order = units.allSatisfy({ $0 != nil })
            ? options.indices.sorted { units[$0]! < units[$1]! }
            : Array(options.indices)
        for (a, b) in zip(order, order.dropFirst()) {
            if checks.contains(.monotone), prices[b] <= prices[a] {
                add(.failure, .monotone, options[b], "\(options[b].name) costs \(prices[b].plain), not more than \(options[a].name) at \(prices[a].plain)")
            }
            if checks.contains(.noVolumePenalty), let ua = units[a], let ub = units[b], ua > 0, ub > 0, ub > ua {
                let ra = prices[a] / ua
                let rb = prices[b] / ub
                if rb > ra + 1e-9 {
                    add(.failure, .noVolumePenalty, options[b], "\(options[b].name) costs \(rb.rounded().plain) per unit, more than \(options[a].name) at \(ra.rounded().plain)")
                }
            }
        }

        if checks.contains(.subadditive), units.allSatisfy({ $0.map { $0 > 0 && $0 == $0.rounded() } ?? false }) {
            let whole = units.map { Int($0!) }
            for target in options.indices {
                guard let (cost, combination) = cheapestCover(whole[target], excluding: target, units: whole, prices: prices),
                      combination.count >= 2, cost < prices[target] else { continue }
                let counted = Dictionary(grouping: combination, by: { $0 }).sorted { $0.key < $1.key }
                    .map { "\($0.value.count)× \(options[$0.key].name)" }.joined(separator: " + ")
                let total = combination.map { whole[$0] }.reduce(0, +)
                add(.failure, .subadditive, options[target], "\(counted) gives \(total) units for \(cost.plain), less than \(options[target].name) (\(whole[target]) for \(prices[target].plain))")
            }
        }

        if checks.contains(.unevenSteps), schedule?.kind == .arithmetic {
            let added = zip(units.dropFirst(), units).compactMap { next, previous in next.flatMap { n in previous.map { n - $0 } } }
            if added.count == units.count - 1, Set(added).count > 1 {
                add(.note, .unevenSteps, options[0], "equal price steps buy \(added.map(\.plain).joined(separator: "/")) units")
            }
        }

        if checks.contains(.ending), let ending {
            for (option, price) in zip(options, prices) where option.source == .schedule && !Rounding.ends(price, in: ending) {
                add(.failure, .ending, option, "\(option.name) at \(price.plain) doesn't end in \(ending)")
            }
        }
        return diagnostics
    }

    /// The cheapest multiset of other options with at least `target` units.
    static func cheapestCover(
        _ target: Int,
        excluding skipped: Int,
        units: [Int],
        prices: [Double]
    ) -> (Double, [Int])? {
        guard target > 0, target <= 10_000 else { return nil }
        var best = [Double](repeating: .infinity, count: target + 1)
        var pick = [Int](repeating: -1, count: target + 1)
        best[0] = 0
        for needed in 1...target {
            for (index, size) in units.enumerated() where index != skipped && size > 0 {
                let rest = max(0, needed - size)
                let cost = prices[index] + best[rest]
                if cost < best[needed] {
                    best[needed] = cost
                    pick[needed] = index
                }
            }
        }
        guard best[target].isFinite else { return nil }
        var combination: [Int] = []
        var left = target
        while left > 0, pick[left] >= 0 {
            combination.append(pick[left])
            left = max(0, left - units[pick[left]])
        }
        return (best[target], combination)
    }
}
