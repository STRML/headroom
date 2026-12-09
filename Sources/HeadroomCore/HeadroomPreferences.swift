import Foundation

public enum UsageDisplayMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case used
    case remaining

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .used: "Used %"
        case .remaining: "Left %"
        }
    }

    public var shortLabel: String {
        switch self {
        case .used: "used"
        case .remaining: "left"
        }
    }

    /// Percentage (0...100) to render for a window's `used` percentage.
    public func displayPercent(fromUsed used: Double) -> Double {
        let clamped = min(max(used, 0), 100)
        return self == .used ? clamped : max(0, 100.0 - clamped)
    }
}

public enum MenuBarIconMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case vendorRings
    case microGrid2x2
    case singleConcentric
    case ringPlusPercent
    case dualRingsPlusPercent

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .vendorRings: "Vendor Rings"
        case .microGrid2x2: "2×2 Micro Rings"
        case .singleConcentric: "Single Concentric"
        case .ringPlusPercent: "Ring + Best %"
        case .dualRingsPlusPercent: "2 Rings + %"
        }
    }

    public var subtitle: String {
        switch self {
        case .vendorRings: "1 ring per vendor (Antigravity · Claude · Codex)"
        case .microGrid2x2: "Top 4 seats packed into one 16 pt icon"
        case .singleConcentric: "Best seat 7d outer + 5h inner (Wi-Fi width)"
        case .ringPlusPercent: "Compact ring + % of best seat"
        case .dualRingsPlusPercent: "Any 2 selected seats side-by-side (○55% ○39%)"
        }
    }
}

public enum RefreshCadence: Int, CaseIterable, Codable, Sendable, Identifiable {
    case manual = 0
    case twoMinutes = 120
    case fiveMinutes = 300
    case fifteenMinutes = 900

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .manual: "On open only"
        case .twoMinutes: "2 min"
        case .fiveMinutes: "5 min"
        case .fifteenMinutes: "15 min"
        }
    }
}

public struct HeadroomPreferences: Equatable, Sendable {
    public var iconMode: MenuBarIconMode
    public var useSemanticColors: Bool
    public var refreshCadence: RefreshCadence
    public var displayMode: UsageDisplayMode
    /// Up to 2 seat IDs pinned for `.dualRingsPlusPercent` (empty string / omitted slot = Auto).
    public var dualSeatIDs: [String]

    public init(
        iconMode: MenuBarIconMode = .vendorRings,
        useSemanticColors: Bool = true,
        refreshCadence: RefreshCadence = .fiveMinutes,
        displayMode: UsageDisplayMode = .used,
        dualSeatIDs: [String] = []
    ) {
        self.iconMode = iconMode
        self.useSemanticColors = useSemanticColors
        self.refreshCadence = refreshCadence
        self.displayMode = displayMode
        self.dualSeatIDs = Self.normalizedDualSeatIDs(dualSeatIDs)
    }

    public func dualSeatID(at slot: Int) -> String? {
        guard slot >= 0, slot < dualSeatIDs.count else { return nil }
        let value = dualSeatIDs[slot].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    public mutating func setDualSeatID(_ id: String?, at slot: Int) {
        guard slot == 0 || slot == 1 else { return }
        var slots = [dualSeatID(at: 0) ?? "", dualSeatID(at: 1) ?? ""]
        let cleaned = id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        slots[slot] = cleaned
        // Avoid pinning the exact same seat in both slots: swap if user picks the other slot's seat.
        let other = 1 - slot
        if !cleaned.isEmpty && slots[other] == cleaned {
            slots[other] = dualSeatID(at: slot) ?? ""
        }
        dualSeatIDs = Self.normalizedDualSeatIDs(slots)
    }

    private static func normalizedDualSeatIDs(_ raw: [String]) -> [String] {
        let trimmed = raw.prefix(2).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if trimmed.allSatisfy(\.isEmpty) { return [] }
        if trimmed.count == 2 && trimmed[1].isEmpty {
            return [trimmed[0]]
        }
        return Array(trimmed)
    }
}

public protocol PreferencesStore: Sendable {
    func load() -> HeadroomPreferences
    func save(_ prefs: HeadroomPreferences)
}

public struct UserDefaultsPreferencesStore: PreferencesStore {
    private let suiteName: String?

    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    public func load() -> HeadroomPreferences {
        let d = defaults
        let mode = d.string(forKey: "headroom.iconMode").flatMap(MenuBarIconMode.init(rawValue:)) ?? .vendorRings
        let semantic: Bool = d.object(forKey: "headroom.semanticColors") == nil ? true : d.bool(forKey: "headroom.semanticColors")
        let cadence: RefreshCadence = d.object(forKey: "headroom.refreshCadence") == nil
            ? .fiveMinutes
            : (RefreshCadence(rawValue: d.integer(forKey: "headroom.refreshCadence")) ?? .fiveMinutes)
        let display = d.string(forKey: "headroom.displayMode").flatMap(UsageDisplayMode.init(rawValue:)) ?? .used
        let dualSeats = d.stringArray(forKey: "headroom.dualSeatIDs") ?? []
        return HeadroomPreferences(
            iconMode: mode,
            useSemanticColors: semantic,
            refreshCadence: cadence,
            displayMode: display,
            dualSeatIDs: dualSeats
        )
    }

    public func save(_ prefs: HeadroomPreferences) {
        let d = defaults
        d.set(prefs.iconMode.rawValue, forKey: "headroom.iconMode")
        d.set(prefs.useSemanticColors, forKey: "headroom.semanticColors")
        d.set(prefs.refreshCadence.rawValue, forKey: "headroom.refreshCadence")
        d.set(prefs.displayMode.rawValue, forKey: "headroom.displayMode")
        d.set(prefs.dualSeatIDs, forKey: "headroom.dualSeatIDs")
    }
}

public final class InMemoryPreferencesStore: PreferencesStore, @unchecked Sendable {
    private let lock = NSLock()
    private var prefs: HeadroomPreferences

    public init(_ prefs: HeadroomPreferences = HeadroomPreferences()) {
        self.prefs = prefs
    }

    public func load() -> HeadroomPreferences {
        lock.lock()
        defer { lock.unlock() }
        return prefs
    }

    public func save(_ prefs: HeadroomPreferences) {
        lock.lock()
        self.prefs = prefs
        lock.unlock()
    }
}
