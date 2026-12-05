import Foundation
import Observation

public enum PanelKey: Equatable, Sendable {
    case escape
    case confirm
    case up
    case down
}

public enum PanelLifecycleEvent: Equatable, Sendable {
    case opened
    case sizeChanged
    case closed
}

public struct ManagedSubscription: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let vendor: VendorKind
    public let subtitle: String
    public let isCustom: Bool
    public let isEnabled: Bool
}

@MainActor
@Observable
public final class HeadroomModel {
    public private(set) var snapshot: HeadroomSnapshot = .empty
    public private(set) var config: HeadroomConfig = .default
    public private(set) var allReadings: [SeatReading] = []
    public private(set) var isOpen = false
    public private(set) var isRefreshing = false
    public private(set) var focusedSeatID: String?
    public private(set) var copiedBanner: String?
    public var showingSettings = false
    public var preferences: HeadroomPreferences {
        didSet {
            guard preferences != oldValue else { return }
            store.save(preferences)
            rescheduleBackgroundTimer()
        }
    }

    @ObservationIgnored public var onPanelEvent: (@MainActor (PanelLifecycleEvent) -> Void)?
    @ObservationIgnored public var onCopyCommand: (@MainActor (String) -> Void)?

    @ObservationIgnored private let environment: any QuotaEnvironment
    @ObservationIgnored private let store: any PreferencesStore
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundTask: Task<Void, Never>?
    @ObservationIgnored private var bannerTask: Task<Void, Never>?

    public init(
        environment: any QuotaEnvironment,
        store: any PreferencesStore = UserDefaultsPreferencesStore()
    ) {
        self.environment = environment
        self.store = store
        self.preferences = store.load()
        self.config = environment.loadConfig()
    }

    public var configFileURL: URL {
        environment.configFileURL()
    }

    public var now: TimeInterval {
        environment.now()
    }

    /// Seat groups ordered by vendor for the Compact Matrix view.
    public var vendorGroups: [(vendor: VendorKind, seats: [ScoredSeat])] {
        VendorKind.allCases.compactMap { vendor in
            let list = snapshot.seats.filter { $0.reading.vendor == vendor }
            return list.isEmpty ? nil : (vendor, list)
        }
    }

    /// Unified list of discovered + custom + disabled subscriptions for the Settings manager.
    public var managedSubscriptions: [ManagedSubscription] {
        let customIDs = Set(config.subscriptions.map(\.id))
        var byID: [String: ManagedSubscription] = [:]

        for reading in allReadings {
            byID[reading.id] = ManagedSubscription(
                id: reading.id,
                name: config.seats[reading.id]?.label ?? reading.name,
                vendor: reading.vendor,
                subtitle: config.seats[reading.id]?.subtitle ?? reading.subtitle,
                isCustom: customIDs.contains(reading.id),
                isEnabled: !config.isDisabled(reading.id)
            )
        }

        for sub in config.subscriptions where byID[sub.id] == nil {
            byID[sub.id] = ManagedSubscription(
                id: sub.id,
                name: sub.label ?? sub.id,
                vendor: sub.vendor,
                subtitle: sub.subtitle ?? sub.vendor.displayName,
                isCustom: true,
                isEnabled: !config.isDisabled(sub.id)
            )
        }

        return byID.values.sorted { a, b in
            if a.vendor.sortOrder != b.vendor.sortOrder {
                return a.vendor.sortOrder < b.vendor.sortOrder
            }
            return a.id.localizedStandardCompare(b.id) == .orderedAscending
        }
    }

    public var subtitleLine: String {
        if let best = snapshot.bestSeat {
            switch best.score {
            case let .available(effective, _) where effective > 5:
                return "Spend \(best.reading.name) next · ~\(Int(effective.rounded()))% would go unused at reset"
            case .available:
                return "Spend \(best.reading.name) next · most room available"
            default:
                return "Spend \(best.reading.name) next"
            }
        }
        if snapshot.seats.isEmpty {
            return isRefreshing ? "Reading local subscription caches…" : "No active subscriptions"
        }
        return "All seats throttled or reserved"
    }

    public func start() {
        refresh(forceLive: false)
        rescheduleBackgroundTimer()
    }

    public func open() {
        guard !isOpen else { return }
        isOpen = true
        showingSettings = false
        focusedSeatID = nil
        onPanelEvent?(.opened)
        refresh(forceLive: false)
    }

    public func close() {
        guard isOpen else { return }
        isOpen = false
        showingSettings = false
        focusedSeatID = nil
        onPanelEvent?(.closed)
    }

    @discardableResult
    public func refresh(forceLive: Bool) -> Task<Void, Never> {
        refreshTask?.cancel()
        isRefreshing = true
        let env = environment
        let task = Task { [weak self] in
            let readings = await env.collect(forceLive: forceLive)
            guard !Task.isCancelled else { return }
            let cfg = env.loadConfig()
            let next = HeadroomScorer.score(readings: readings, config: cfg, now: env.now())
            await MainActor.run {
                guard let self else { return }
                let oldCount = self.snapshot.seats.count
                let oldGroups = self.vendorGroups.count
                self.config = cfg
                self.allReadings = readings
                self.snapshot = next
                self.isRefreshing = false
                if self.isOpen && (next.seats.count != oldCount || self.vendorGroups.count != oldGroups) {
                    self.onPanelEvent?(.sizeChanged)
                }
            }
        }
        refreshTask = task
        return task
    }

    // MARK: - Subscription Config Mutations

    public func setAutoDiscover(_ enabled: Bool) {
        config.autoDiscover = enabled
        persistConfigAndRescore(shouldRefresh: true)
    }

    public func setSubscriptionEnabled(_ id: String, enabled: Bool) {
        config.setSeatEnabled(id, enabled: enabled)
        persistConfigAndRescore(shouldRefresh: enabled)
    }

    public func addSubscription(_ entry: SubscriptionEntry) {
        config.addSubscription(entry)
        persistConfigAndRescore(shouldRefresh: true)
    }

    public func removeSubscription(id: String) {
        config.removeSubscription(id: id)
        persistConfigAndRescore(shouldRefresh: true)
    }

    private func persistConfigAndRescore(shouldRefresh: Bool) {
        try? environment.saveConfig(config)
        let oldCount = snapshot.seats.count
        let oldGroups = vendorGroups.count
        snapshot = HeadroomScorer.score(readings: allReadings, config: config, now: environment.now())
        if isOpen && (snapshot.seats.count != oldCount || vendorGroups.count != oldGroups) {
            onPanelEvent?(.sizeChanged)
        }
        if shouldRefresh {
            refresh(forceLive: false)
        }
    }

    // MARK: - Copy & Keyboard

    public func copySeatCommand(_ seat: ScoredSeat) {
        onCopyCommand?(seat.reading.command)
        showCopiedBanner("Copied: \(seat.reading.command)")
    }

    public func copyBestSeatCommand() {
        guard let seat = snapshot.bestSeat ?? snapshot.seats.first else { return }
        copySeatCommand(seat)
    }

    public func handleKey(_ key: PanelKey) -> Bool {
        switch key {
        case .escape:
            if showingSettings {
                showingSettings = false
                return true
            }
            close()
            return true
        case .up:
            guard !showingSettings else { return false }
            moveFocus(delta: -1)
            return true
        case .down:
            guard !showingSettings else { return false }
            moveFocus(delta: 1)
            return true
        case .confirm:
            guard !showingSettings else { return false }
            if let focusedSeatID, let seat = snapshot.seats.first(where: { $0.id == focusedSeatID }) {
                copySeatCommand(seat)
                return true
            }
            copyBestSeatCommand()
            return true
        }
    }

    private func moveFocus(delta: Int) {
        let ordered = vendorGroups.flatMap(\.seats)
        guard !ordered.isEmpty else { return }
        guard let current = focusedSeatID,
              let idx = ordered.firstIndex(where: { $0.id == current }) else {
            focusedSeatID = delta > 0 ? ordered.first?.id : ordered.last?.id
            return
        }
        let nextIdx = (idx + delta + ordered.count) % ordered.count
        focusedSeatID = ordered[nextIdx].id
    }

    private func showCopiedBanner(_ message: String) {
        bannerTask?.cancel()
        copiedBanner = message
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            self?.copiedBanner = nil
        }
    }

    private func rescheduleBackgroundTimer() {
        backgroundTask?.cancel()
        backgroundTask = nil
        let seconds = preferences.refreshCadence.rawValue
        guard seconds > 0 else { return }
        backgroundTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                self?.refresh(forceLive: false)
            }
        }
    }
}
