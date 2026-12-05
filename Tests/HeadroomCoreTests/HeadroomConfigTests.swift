import Foundation
import Testing
@testable import HeadroomCore

@Suite("HeadroomConfig and Subscriptions")
struct HeadroomConfigTests {
    @Test("Round-trips config with subscriptions, disabled seats, and autoDiscover")
    func saveAndLoadRoundTrip() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("headroom-config-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let url = tmp.appendingPathComponent("config.json")

        let cfg = HeadroomConfig(
            dailyPacePct: 12,
            floorPct: 8,
            staleAfterSeconds: 300,
            autoDiscover: false,
            disabled: ["agy-claude"],
            subscriptions: [
                SubscriptionEntry(
                    id: "claude-work",
                    vendor: .claude,
                    label: "Work Claude",
                    subtitle: "Enterprise",
                    configDir: "~/.claude-work",
                    command: "CLAUDE_CONFIG_DIR=~/.claude-work claude"
                ),
                SubscriptionEntry(
                    id: "codex-work",
                    vendor: .codex,
                    configDir: "~/.codex-work"
                ),
            ],
            seats: ["claude-work": SeatPolicy(weeklyReservePct: 75)],
            vendorBonus: ["antigravity": 10]
        )

        try cfg.save(to: url)
        let loaded = HeadroomConfig.load(from: url)
        #expect(loaded == cfg)
    }

    @Test("Toggles, adds, and removes subscriptions via HeadroomModel")
    @MainActor
    func modelSubscriptionLifecycle() async {
        let env = DemoQuotaEnvironment()
        let model = HeadroomModel(environment: env, store: InMemoryPreferencesStore())
        await model.refresh(forceLive: false).value
        #expect(model.snapshot.seats.count == 6)

        // Hide an auto-discovered seat
        model.setSubscriptionEnabled("agy-claude", enabled: false)
        #expect(model.snapshot.seats.contains { $0.id == "agy-claude" } == false)
        #expect(model.managedSubscriptions.first(where: { $0.id == "agy-claude" })?.isEnabled == false)
        #expect(env.loadConfig().disabled.contains("agy-claude"))

        // Re-enable it
        model.setSubscriptionEnabled("agy-claude", enabled: true)
        #expect(model.snapshot.seats.contains { $0.id == "agy-claude" } == true)
        #expect(env.loadConfig().disabled.contains("agy-claude") == false)

        // Add a custom subscription
        model.addSubscription(SubscriptionEntry(
            id: "claude-client",
            vendor: .claude,
            subtitle: "Client",
            configDir: "~/.claude-client"
        ))
        await model.refresh(forceLive: false).value
        #expect(model.snapshot.seats.contains { $0.id == "claude-client" } == true)
        #expect(model.managedSubscriptions.first(where: { $0.id == "claude-client" })?.isCustom == true)

        // Remove the custom subscription
        model.removeSubscription(id: "claude-client")
        await model.refresh(forceLive: false).value
        #expect(model.snapshot.seats.contains { $0.id == "claude-client" } == false)
        #expect(env.loadConfig().subscriptions.contains { $0.id == "claude-client" } == false)
    }

    @Test("NativeQuotaEnvironment collects explicit custom Claude and Codex subscriptions from local caches")
    func nativeCustomSubscriptionsCollection() async throws {
        let fm = FileManager.default
        let fakeHome = fm.temporaryDirectory.appendingPathComponent("headroom-home-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fakeHome) }

        let statusDir = fakeHome.appendingPathComponent(".cache/claude/statusline")
        let codexSessions = fakeHome.appendingPathComponent(".codex-work/sessions/2026/12/04")
        try fm.createDirectory(at: statusDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: codexSessions, withIntermediateDirectories: true)

        let now = Date().timeIntervalSince1970
        let claudeJSON = """
        {"rate_limits":{"seven_day":{"used_percentage":34,"resets_at":\(now + 72 * 3600)}}}
        """
        try Data(claudeJSON.utf8).write(to: statusDir.appendingPathComponent(".claude-work.json"))

        let codexLine = """
        {"timestamp":"2026-12-04T20:00:00Z","rate_limits":{"primary":{"used_percent":12,"window_minutes":10080,"resets_at":\(now + 120 * 3600)},"plan_type":"pro"}}
        """
        try Data((codexLine + "\n").utf8).write(to: codexSessions.appendingPathComponent("rollout-1.jsonl"))

        let cfg = HeadroomConfig(
            autoDiscover: false,
            subscriptions: [
                SubscriptionEntry(
                    id: "claude-work",
                    vendor: .claude,
                    label: "Work Claude",
                    subtitle: "Work",
                    configDir: "~/.claude-work"
                ),
                SubscriptionEntry(
                    id: "codex-work",
                    vendor: .codex,
                    label: "Work Codex",
                    configDir: "~/.codex-work"
                ),
            ]
        )
        try cfg.save(to: HeadroomConfig.defaultConfigURL(home: fakeHome))

        let env = NativeQuotaEnvironment(homeURL: fakeHome, allowLiveCLI: false)
        let readings = await env.collect(forceLive: false)
        #expect(readings.count == 2)

        let claude = try #require(readings.first { $0.id == "claude-work" })
        #expect(claude.name == "Work Claude")
        #expect(claude.window7d?.used == 34)

        let codex = try #require(readings.first { $0.id == "codex-work" })
        #expect(codex.name == "Work Codex")
        #expect(codex.window7d?.used == 12)
        #expect(codex.command == "CODEX_HOME=~/.codex-work codex")
    }
}
