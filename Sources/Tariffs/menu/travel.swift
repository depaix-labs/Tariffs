/// How far a buyer is, with what one visit there adds to a price.
public struct TravelZone: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    /// Added per visit, with or without VAT as the menu's prices are; nil: agreed case by case.
    public var perVisit: Double?

    public init(
        id: String,
        name: String? = nil,
        perVisit: Double? = nil
    ) {
        self.id = id
        self.name = name ?? id
        self.perVisit = perVisit
    }

    public init(
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            name: try container.decodeIfPresent(String.self, forKey: .name),
            perVisit: try container.decodeIfPresent(Double.self, forKey: .perVisit)
        )
    }
}

/// The visits a selection includes.
public struct Travel: Codable, Sendable, Equatable {
    /// A zone of the menu, by id.
    public var zone: String
    /// nil: as many as the option has units (every session at the buyer).
    public var visits: Int?

    public init(
        zone: String,
        visits: Int? = nil
    ) {
        self.zone = zone
        self.visits = visits
    }
}

extension Menu {
    public func travelZone(
        _ id: String
    ) throws -> TravelZone {
        guard let zone = travel.first(where: { $0.id.lowercased() == id.lowercased() }) else {
            throw TariffError.unknownZone(id)
        }
        return zone
    }

    /// `units`: the priced option's quantity, for travel that counts no visits.
    func charge(
        _ travel: Travel,
        units: Double?
    ) throws -> Quote.TravelCharge {
        let zone = try travelZone(travel.zone)
        guard let perVisit = zone.perVisit else {
            throw TariffError.travel(zone.id, "has no fixed amount; agree it with the buyer")
        }
        guard let visits = travel.visits.map(Double.init) ?? units else {
            throw TariffError.travel(zone.id, "needs a number of visits: the option has no quantity")
        }
        guard visits >= 0 else {
            throw TariffError.travel(zone.id, "can't have \(visits.plain) visits")
        }
        return Quote.TravelCharge(zone: zone, visits: visits, amount: perVisit * visits)
    }
}
