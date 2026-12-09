import Foundation
import Testing
@testable import HeadroomCore

@Suite("HeadroomModel")
struct HeadroomModelTests {
    @Test("Opens, refreshes demo data, navigates rows, and copies commands")
    @MainActor
    func panelLifecycleAndNavigation() async {
        let store = InMemoryPreferencesStore()
        let model = HeadroomModel(environment: DemoQuotaEnvironment(), store: store)
        var events: [PanelLifecycleEvent] = []
        var copied: [String] = []
        model.onPanelEvent = { events.append($0) }
        model.onCopyCommand = { copied.append($0) }

        model.open()
        #expect(model.isOpen == true)
        #expect(events.first == .opened)

        await model.refresh(forceLive: false).value
        #expect(model.snapshot.seats.count == 6)
        #expect(model.snapshot.bestSeat?.id == "agy")
        // Demo agy: 55% free - 14 * (83/24) = +6.58% raw (+15 pref -> +21.58 effective)
        #expect(model.subtitleLine == "Spend agy next · ~7% unused at reset (+15 pref)")

        #expect(model.handleKey(.down) == true)
        #expect(model.focusedSeatID == model.vendorGroups.first?.seats.first?.id)
        #expect(model.handleKey(.confirm) == true)
        #expect(copied.last == "agy")

        model.showingSettings = true
        #expect(model.handleKey(.escape) == true)
        #expect(model.showingSettings == false)
        #expect(model.isOpen == true)

        #expect(model.handleKey(.escape) == true)
        #expect(model.isOpen == false)
        #expect(events.last == .closed)
    }

    @Test("Persists menu bar preferences to store")
    @MainActor
    func persistsPreferences() {
        let store = InMemoryPreferencesStore()
        let model = HeadroomModel(environment: DemoQuotaEnvironment(), store: store)
        #expect(model.preferences.iconMode == .vendorRings)
        #expect(model.preferences.useSemanticColors == true)

        model.preferences.iconMode = .dualRingsPlusPercent
        model.preferences.useSemanticColors = false
        model.preferences.displayMode = .remaining
        model.preferences.setDualSeatID("agy", at: 0)
        model.preferences.setDualSeatID("codex", at: 1)
        let loaded = store.load()
        #expect(loaded.iconMode == .dualRingsPlusPercent)
        #expect(loaded.useSemanticColors == false)
        #expect(loaded.displayMode == .remaining)
        #expect(loaded.dualSeatIDs == ["agy", "codex"])
    }

    @Test("UsageDisplayMode converts between used and remaining percentages")
    func usageDisplayModeConversion() {
        #expect(UsageDisplayMode.used.displayPercent(fromUsed: 39) == 39)
        #expect(UsageDisplayMode.remaining.displayPercent(fromUsed: 39) == 61)
        #expect(UsageDisplayMode.remaining.displayPercent(fromUsed: 0) == 100)
        #expect(UsageDisplayMode.remaining.displayPercent(fromUsed: 100) == 0)
        #expect(UsageDisplayMode.remaining.displayPercent(fromUsed: 120) == 0)
        #expect(UsageDisplayMode.used.displayPercent(fromUsed: -5) == 0)
    }

    @Test("HeadroomPreferences persists displayMode and dualSeatIDs in UserDefaults and swaps duplicate slots")
    func userDefaultsPersistenceAndSlotSwap() {
        let suite = "com.strml.headroom.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)
        defer { defaults?.removePersistentDomain(forName: suite) }

        let store = UserDefaultsPreferencesStore(suiteName: suite)
        var prefs = store.load()
        #expect(prefs.displayMode == .used)
        #expect(prefs.dualSeatIDs == [])

        prefs.iconMode = .dualRingsPlusPercent
        prefs.displayMode = .remaining
        prefs.setDualSeatID("agy", at: 0)
        prefs.setDualSeatID("agy-beamtorana", at: 1)
        prefs.setDualSeatTitle("AGY-my-extra", at: 0)
        prefs.setDualSeatTitle("AGY-bt", at: 1)
        #expect(prefs.dualSeatIDs == ["agy", "agy-beamtorana"])
        #expect(prefs.dualSeatTitles == ["AGY-my", "AGY-bt"])

        // Picking the right slot's seat for the left slot swaps both seats and custom titles
        prefs.setDualSeatID("agy-beamtorana", at: 0)
        #expect(prefs.dualSeatIDs == ["agy-beamtorana", "agy"])
        #expect(prefs.dualSeatTitles == ["AGY-bt", "AGY-my"])

        // Whitespace-only title clears the slot
        prefs.setDualSeatTitle("   ", at: 1)
        #expect(prefs.dualSeatTitles == ["AGY-bt"])

        store.save(prefs)
        let reloaded = store.load()
        #expect(reloaded == prefs)
    }

    @Test("HeadroomSnapshot resolves dual-ring seats with explicit pins and fallback deduplication")
    func resolvedDualSeatsBehavior() async {
        let env = DemoQuotaEnvironment()
        let readings = await env.collect(forceLive: false)
        let snap = HeadroomScorer.score(readings: readings, config: env.loadConfig(), now: env.now())

        // Default empty pins -> top 2 primary seats (skips auxiliary agy-claude)
        let autoPair = snap.resolvedDualSeats(preferredIDs: [])
        #expect(autoPair.count == 2)
        #expect(autoPair[0].id == "agy")
        #expect(autoPair[1].reading.isAuxiliaryPool == false)
        #expect(autoPair[0].id != autoPair[1].id)

        // Explicit pins preserve exact left-to-right order (including auxiliary pools if chosen)
        let explicit = snap.resolvedDualSeats(preferredIDs: ["codex", "agy-claude"])
        #expect(explicit.map(\.id) == ["codex", "agy-claude"])

        // Partial pin: slot 1 pinned, slot 0 auto-filled without duplicating slot 1
        let partial = snap.resolvedDualSeats(preferredIDs: ["", "agy"])
        #expect(partial.count == 2)
        #expect(partial[1].id == "agy")
        #expect(partial[0].id != "agy")

        // Missing ID falls back gracefully
        let missing = snap.resolvedDualSeats(preferredIDs: ["nonexistent", "codex"])
        #expect(missing.count == 2)
        #expect(missing[1].id == "codex")
        #expect(missing[0].id != "codex")

        // Single-seat snapshot returns 1 seat without duplicating
        let singleSnap = HeadroomSnapshot(seats: Array(snap.seats.prefix(1)), collectedAt: env.now())
        #expect(singleSnap.resolvedDualSeats(preferredIDs: []).count == 1)
    }
}
