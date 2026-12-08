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

        model.preferences.iconMode = .microGrid2x2
        model.preferences.useSemanticColors = false
        #expect(store.load().iconMode == .microGrid2x2)
        #expect(store.load().useSemanticColors == false)
    }
}
