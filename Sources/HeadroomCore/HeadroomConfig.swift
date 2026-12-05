import Foundation

public struct SeatPolicy: Codable, Equatable, Sendable {
    public var label: String?
    public var subtitle: String?
    public var weight: Double?
    public var weeklyReservePct: Double?
    public var bonus: Double?
    public var deferWhileUsable: String?
    public var command: String?
    public var hidden: Bool?

    public init(
        label: String? = nil,
        subtitle: String? = nil,
        weight: Double? = nil,
        weeklyReservePct: Double? = nil,
        bonus: Double? = nil,
        deferWhileUsable: String? = nil,
        command: String? = nil,
        hidden: Bool? = nil
    ) {
        self.label = label
        self.subtitle = subtitle
        self.weight = weight
        self.weeklyReservePct = weeklyReservePct
        self.bonus = bonus
        self.deferWhileUsable = deferWhileUsable
        self.command = command
        self.hidden = hidden
    }
}

public struct HeadroomConfig: Codable, Equatable, Sendable {
    /// Expected daily burn of a 7-day window in percentage points (default 14%/day).
    public var dailyPacePct: Double
    /// Minimum free % in any window before a seat is considered throttled (default 5%).
    public var floorPct: Double
    /// Cache age in seconds before live CLI refresh is triggered on refresh (default 600s).
    public var staleAfterSeconds: TimeInterval
    /// Per-seat policy overrides keyed by seat id (e.g. "claude-work", "agy").
    public var seats: [String: SeatPolicy]
    /// Vendor-level preference bonuses (e.g. {"antigravity": 15}).
    public var vendorBonus: [String: Double]

    public init(
        dailyPacePct: Double = 14.0,
        floorPct: Double = 5.0,
        staleAfterSeconds: TimeInterval = 600.0,
        seats: [String: SeatPolicy] = [:],
        vendorBonus: [String: Double] = [:]
    ) {
        self.dailyPacePct = dailyPacePct
        self.floorPct = floorPct
        self.staleAfterSeconds = staleAfterSeconds
        self.seats = seats
        self.vendorBonus = vendorBonus
    }

    public static let `default` = HeadroomConfig()

    public static func defaultConfigURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".config/headroom/config.json")
    }

    public static func load(from url: URL = defaultConfigURL()) -> HeadroomConfig {
        guard let data = try? Data(contentsOf: url) else { return .default }
        let decoder = JSONDecoder()
        guard let partial = try? decoder.decode(PartialHeadroomConfig.self, from: data) else {
            return .default
        }
        return HeadroomConfig(
            dailyPacePct: partial.dailyPacePct ?? 14.0,
            floorPct: partial.floorPct ?? 5.0,
            staleAfterSeconds: partial.staleAfterSeconds ?? 600.0,
            seats: partial.seats ?? [:],
            vendorBonus: partial.vendorBonus ?? [:]
        )
    }
}

private struct PartialHeadroomConfig: Codable {
    var dailyPacePct: Double?
    var floorPct: Double?
    var staleAfterSeconds: TimeInterval?
    var seats: [String: SeatPolicy]?
    var vendorBonus: [String: Double]?
}
