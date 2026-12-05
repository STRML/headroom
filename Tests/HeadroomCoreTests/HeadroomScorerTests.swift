import Foundation
import Testing
@testable import HeadroomCore

@Suite("HeadroomScorer")
struct HeadroomScorerTests {
    @Test("Scores expiring seat higher than freshly reset seat")
    func prefersExpiringSeat() {
        let now: TimeInterval = 1_800_000_000
        let expiringSoon = SeatReading(
            id: "claude-a",
            vendor: .claude,
            name: "claude-a",
            subtitle: "A",
            windows: [QuotaWindow(used: 50, lengthHours: 168, resetsAt: now + 24 * 3600)],
            command: "claude"
        )
        let justReset = SeatReading(
            id: "claude-b",
            vendor: .claude,
            name: "claude-b",
            subtitle: "B",
            windows: [QuotaWindow(used: 5, lengthHours: 168, resetsAt: now + 160 * 3600)],
            command: "claude"
        )

        let snap = HeadroomScorer.score(readings: [expiringSoon, justReset], config: .default, now: now)
        #expect(snap.bestSeat?.id == "claude-a")
        // expiringSoon: 50% free - 14%/day * 1 day = +36%
        // justReset: 95% free - 14%/day * 6.67d = +1.7%
        if case let .available(effA, _) = snap.seats.first(where: { $0.id == "claude-a" })?.score,
           case let .available(effB, _) = snap.seats.first(where: { $0.id == "claude-b" })?.score {
            #expect(effA > effB + 30)
        } else {
            Issue.record("Expected both seats to be available")
        }
    }

    @Test("Enforces weekly reserve floor and drain-before deferral policies")
    func enforcesReserveAndDeferral() {
        let now: TimeInterval = 1_800_000_000
        let config = HeadroomConfig(
            dailyPacePct: 14,
            floorPct: 5,
            seats: [
                "claude": SeatPolicy(deferWhileUsable: "claude-drain"),
                "claude-team": SeatPolicy(weight: 0.5, weeklyReservePct: 80),
            ],
            vendorBonus: ["antigravity": 15]
        )

        let readings = [
            SeatReading(
                id: "claude", vendor: .claude, name: "claude", subtitle: "Personal",
                windows: [QuotaWindow(used: 20, lengthHours: 168, resetsAt: now + 24 * 3600)],
                command: "claude"
            ),
            SeatReading(
                id: "claude-drain", vendor: .claude, name: "claude-drain", subtitle: "Drain",
                windows: [QuotaWindow(used: 90, lengthHours: 168, resetsAt: now + 48 * 3600)],
                command: "claude-drain"
            ),
            SeatReading(
                id: "claude-team", vendor: .claude, name: "claude-team", subtitle: "Team",
                windows: [QuotaWindow(used: 25, lengthHours: 168, resetsAt: now + 24 * 3600)], // 75% free <= 80% reserve
                command: "claude-team"
            ),
            SeatReading(
                id: "agy", vendor: .antigravity, name: "agy", subtitle: "Gemini",
                windows: [
                    QuotaWindow(used: 45, lengthHours: 168, resetsAt: now + 83 * 3600),
                    QuotaWindow(used: 5, lengthHours: 5, resetsAt: now + 3 * 3600),
                ],
                command: "agy"
            ),
        ]

        let snap = HeadroomScorer.score(readings: readings, config: config, now: now)
        #expect(snap.bestSeat?.id == "agy")
        #expect(snap.seats.first(where: { $0.id == "claude" })?.score.badgeText == "deferred")
        #expect(snap.seats.first(where: { $0.id == "claude-team" })?.score.isReserved == true)
        #expect(snap.seats.first(where: { $0.id == "claude-team" })?.score.badgeText == "reserve")
    }

    @Test("Short 5h window under floor throttles seat even when 7d has room")
    func fiveHourWindowGatesSeat() {
        let now: TimeInterval = 1_800_000_000
        let gated = SeatReading(
            id: "agy",
            vendor: .antigravity,
            name: "agy",
            subtitle: "Gemini",
            windows: [
                QuotaWindow(used: 10, lengthHours: 168, resetsAt: now + 48 * 3600),
                QuotaWindow(used: 97, lengthHours: 5, resetsAt: now + 2 * 3600),
            ],
            command: "agy"
        )
        let snap = HeadroomScorer.score(readings: [gated], config: .default, now: now)
        #expect(snap.bestSeat == nil)
        #expect(snap.seats.first?.score.isReady == false)
    }
}
