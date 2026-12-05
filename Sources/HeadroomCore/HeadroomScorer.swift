import Foundation

public enum HeadroomScorer {
    public static let longWindowThresholdHours: Double = 24.0
    public static let outOfCreditsNote = "out of credits"

    public static func score(
        readings: [SeatReading],
        config: HeadroomConfig = .default,
        now: TimeInterval
    ) -> HeadroomSnapshot {
        // Apply visibility and label/subtitle/command overrides from config.
        let visibleReadings: [SeatReading] = readings.compactMap { reading in
            if config.isDisabled(reading.id) { return nil }
            let policy = config.seats[reading.id]
            var copy = reading
            if let label = policy?.label, !label.isEmpty { copy.name = label }
            if let subtitle = policy?.subtitle, !subtitle.isEmpty { copy.subtitle = subtitle }
            if let command = policy?.command, !command.isEmpty { copy.command = command }
            return copy
        }

        // First pass: raw score per seat (so deferWhileUsable rules can check target seat usability).
        var rawScores: [String: HeadroomScore] = [:]
        for reading in visibleReadings {
            rawScores[reading.id] = computeRawScore(reading, config: config, now: now)
        }

        // Second pass: apply deferral, weighting, and bonuses.
        struct Intermediate {
            let reading: SeatReading
            let score: HeadroomScore
            let tier: Int
            let note: String
        }

        var items: [Intermediate] = []
        for reading in visibleReadings {
            let policy = config.seats[reading.id]
            let raw = rawScores[reading.id] ?? .unknown(reason: "no data")
            let tier = rankTier(for: reading)

            if let targetId = policy?.deferWhileUsable,
               let targetScore = rawScores[targetId],
               targetScore.isReady {
                items.append(Intermediate(
                    reading: reading,
                    score: .deferred(reason: "deferred until \(targetId) completes"),
                    tier: tier,
                    note: "deferred until \(targetId) completes"
                ))
                continue
            }

            switch raw {
            case let .available(_, rawVal):
                let weight = policy?.weight ?? 1.0
                let weighted: Double
                if weight == 1.0 {
                    weighted = rawVal
                } else {
                    weighted = rawVal >= 0 ? rawVal * weight : rawVal / weight
                }
                let vendorBonus = reading.isAuxiliaryPool ? 0.0 : (config.vendorBonus[reading.vendor.rawValue] ?? 0.0)
                let seatBonus = policy?.bonus ?? 0.0
                let effective = weighted + vendorBonus + seatBonus
                var notes: [String] = []
                if weight != 1.0 { notes.append("\(Int((weight * 100).rounded()))% weight") }
                if let reserve = policy?.weeklyReservePct, reserve > config.floorPct {
                    notes.append(">=\(Int(reserve.rounded()))% weekly reserve")
                }
                if vendorBonus + seatBonus != 0 {
                    let b = Int((vendorBonus + seatBonus).rounded())
                    notes.append(b > 0 ? "+\(b) preference" : "\(b) preference")
                }
                items.append(Intermediate(
                    reading: reading,
                    score: .available(effective: effective, raw: rawVal),
                    tier: tier,
                    note: notes.joined(separator: ", ")
                ))
            case let .throttled(reason):
                items.append(Intermediate(reading: reading, score: .throttled(reason: reason), tier: tier, note: reason))
            case let .deferred(reason):
                items.append(Intermediate(reading: reading, score: .deferred(reason: reason), tier: tier, note: reason))
            case let .unknown(reason):
                items.append(Intermediate(reading: reading, score: .unknown(reason: reason), tier: tier, note: reason))
            }
        }

        // Choose the single best primary seat (auxiliary pools don't compete for #1 recommendation unless no primary exists).
        let primaryUsable = items.filter { !$0.reading.isAuxiliaryPool && $0.score.isReady }
        let usablePool = primaryUsable.isEmpty ? items.filter { $0.score.isReady } : primaryUsable
        let bestId = usablePool.max { lhs, rhs in
            let ls = lhs.score.numericScore ?? -.infinity
            let rs = rhs.score.numericScore ?? -.infinity
            let lKey = ls - Double(2 * lhs.tier)
            let rKey = rs - Double(2 * rhs.tier)
            if lKey != rKey { return lKey < rKey }
            if lhs.tier != rhs.tier { return lhs.tier > rhs.tier }
            return lhs.reading.id > rhs.reading.id
        }?.reading.id

        // Deterministic ordering: by vendor sortOrder, then by seat id (with primary before auxiliary within vendor).
        let sorted = items.sorted { a, b in
            if a.reading.vendor.sortOrder != b.reading.vendor.sortOrder {
                return a.reading.vendor.sortOrder < b.reading.vendor.sortOrder
            }
            return a.reading.id.localizedStandardCompare(b.reading.id) == .orderedAscending
        }

        let scored = sorted.map { item in
            ScoredSeat(
                reading: item.reading,
                score: item.score,
                rankTier: item.tier,
                isBest: item.reading.id == bestId,
                detailNote: item.note
            )
        }
        return HeadroomSnapshot(seats: scored, collectedAt: now)
    }

    public static func computeRawScore(
        _ reading: SeatReading,
        config: HeadroomConfig,
        now: TimeInterval
    ) -> HeadroomScore {
        if reading.note == outOfCreditsNote {
            return .throttled(reason: "out of credits")
        }
        guard !reading.windows.isEmpty else {
            return .unknown(reason: reading.note.isEmpty ? "no data" : reading.note)
        }

        let policy = config.seats[reading.id]
        let longFloor = max(config.floorPct, policy?.weeklyReservePct ?? config.floorPct)

        let reached = (reading.limitReached?.isEmpty == false) && !reading.windows.contains(where: \.rolled)
        let minFree = reading.windows.map(\.remaining).min() ?? 0
        if reached || minFree < config.floorPct {
            return .throttled(reason: "under \(Int(config.floorPct.rounded()))% floor")
        }

        let longs = reading.windows.filter { $0.lengthHours >= longWindowThresholdHours }
        guard let longWindow = longs.max(by: { $0.lengthHours < $1.lengthHours }) else {
            return .available(effective: 0, raw: 0)
        }

        let free = longWindow.remaining
        if longFloor > config.floorPct && free <= longFloor {
            return .throttled(reason: "keeping >=\(Int(longFloor.rounded()))% weekly reserve")
        }

        let leftHours = longWindow.hoursLeft(at: now)
        let raw: Double
        if longFloor > config.floorPct {
            let spendableCap = 100.0 - longFloor
            raw = (free - longFloor) - (config.dailyPacePct * spendableCap / 100.0) / 24.0 * leftHours
        } else {
            raw = free - config.dailyPacePct / 24.0 * leftHours
        }
        return .available(effective: raw, raw: raw)
    }

    private static func rankTier(for reading: SeatReading) -> Int {
        switch reading.vendor {
        case .antigravity: 0
        case .codex: 1
        case .claude: 2
        }
    }
}
