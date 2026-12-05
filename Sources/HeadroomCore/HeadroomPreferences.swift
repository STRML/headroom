import Foundation

public enum MenuBarIconMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case vendorRings
    case microGrid2x2
    case singleConcentric
    case ringPlusPercent

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .vendorRings: "Vendor Rings"
        case .microGrid2x2: "2×2 Micro Rings"
        case .singleConcentric: "Single Concentric"
        case .ringPlusPercent: "Ring + Best %"
        }
    }

    public var subtitle: String {
        switch self {
        case .vendorRings: "1 ring per vendor (Antigravity · Claude · Codex)"
        case .microGrid2x2: "Top 4 seats packed into one 16 pt icon"
        case .singleConcentric: "Best seat 7d outer + 5h inner (Wi-Fi width)"
        case .ringPlusPercent: "Compact ring + % used of best seat"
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

    public init(
        iconMode: MenuBarIconMode = .vendorRings,
        useSemanticColors: Bool = true,
        refreshCadence: RefreshCadence = .fiveMinutes
    ) {
        self.iconMode = iconMode
        self.useSemanticColors = useSemanticColors
        self.refreshCadence = refreshCadence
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
        return HeadroomPreferences(iconMode: mode, useSemanticColors: semantic, refreshCadence: cadence)
    }

    public func save(_ prefs: HeadroomPreferences) {
        let d = defaults
        d.set(prefs.iconMode.rawValue, forKey: "headroom.iconMode")
        d.set(prefs.useSemanticColors, forKey: "headroom.semanticColors")
        d.set(prefs.refreshCadence.rawValue, forKey: "headroom.refreshCadence")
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
