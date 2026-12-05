import Foundation

public enum QuotaParsers {
    // MARK: - Claude statusline JSON

    public struct ClaudeLimits: Equatable, Sendable {
        public var fiveHour: QuotaWindow?
        public var sevenDay: QuotaWindow?
        public var extraLabel: String?

        public init(fiveHour: QuotaWindow? = nil, sevenDay: QuotaWindow? = nil, extraLabel: String? = nil) {
            self.fiveHour = fiveHour
            self.sevenDay = sevenDay
            self.extraLabel = extraLabel
        }

        public var windows: [QuotaWindow] {
            [fiveHour, sevenDay].compactMap { $0 }
        }
    }

    public static func parseClaudeStatusJSON(_ data: Data, now: TimeInterval) -> ClaudeLimits? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rl = root["rate_limits"] as? [String: Any] else {
            return nil
        }
        let w5 = parseWindowDict(rl["five_hour"] as? [String: Any], defaultLengthHours: 5.0, now: now)
        let w7 = parseWindowDict(rl["seven_day"] as? [String: Any], defaultLengthHours: 168.0, now: now)
        var extraLabel: String?
        let standardKeys: Set<String> = ["five_hour", "seven_day"]
        if let sonnet = parseWindowDict(rl["seven_day_sonnet"] as? [String: Any], defaultLengthHours: 168.0, now: now) {
            extraLabel = "Sonnet \(Int(sonnet.used.rounded()))%"
        } else {
            for key in rl.keys.sorted() where !standardKeys.contains(key) {
                if let extra = parseWindowDict(rl[key] as? [String: Any], defaultLengthHours: 168.0, now: now) {
                    let cleanName = key
                        .replacingOccurrences(of: "seven_day_", with: "")
                        .replacingOccurrences(of: "_", with: " ")
                        .capitalized
                    extraLabel = "\(cleanName) \(Int(extra.used.rounded()))%"
                    break
                }
            }
        }
        guard w5 != nil || w7 != nil else { return nil }
        return ClaudeLimits(fiveHour: w5, sevenDay: w7, extraLabel: extraLabel)
    }

    // MARK: - Claude `claude -p /usage` text

    /// Parses lines like:
    ///   Current session: 21% used · resets Dec 5 at 2:59am (America/New_York)
    ///   Current week (all models): 81% used · resets Dec 5 at 12:59am (America/New_York)
    ///   Current week (sonnet): 18% used · resets Dec 5 at 12:59am (America/New_York)
    public static func parseClaudeUsageOutput(_ text: String, now: TimeInterval) -> ClaudeLimits? {
        let pattern = #"(?m)^Current (session|week \([^)]*\)): (\d+)% used(?: · resets (.+?) \((.+?)\))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return nil }

        var w5: QuotaWindow?
        var w7: QuotaWindow?
        var extraLabel: String?

        for match in matches {
            let kind = nsText.substring(with: match.range(at: 1)).lowercased()
            let usedStr = nsText.substring(with: match.range(at: 2))
            guard let used = Double(usedStr) else { continue }
            var resetEpoch: TimeInterval?
            if match.range(at: 3).location != NSNotFound, match.range(at: 4).location != NSNotFound {
                let resetText = nsText.substring(with: match.range(at: 3))
                let tzName = nsText.substring(with: match.range(at: 4))
                resetEpoch = parseClaudeResetDate(resetText, timeZoneID: tzName, now: now)
            }
            if kind == "session" {
                w5 = QuotaWindow.normalized(used: used, lengthHours: 5.0, resetsAt: resetEpoch, now: now)
            } else if kind == "week (all models)" {
                w7 = QuotaWindow.normalized(used: used, lengthHours: 168.0, resetsAt: resetEpoch, now: now)
            } else if kind.hasPrefix("week ("), kind.hasSuffix(")") {
                let model = String(kind.dropFirst("week (".count).dropLast()).capitalized
                let w = QuotaWindow.normalized(used: used, lengthHours: 168.0, resetsAt: resetEpoch, now: now)
                extraLabel = "\(model) \(Int(w.used.rounded()))%"
            }
        }
        guard w5 != nil || w7 != nil else { return nil }
        return ClaudeLimits(fiveHour: w5, sevenDay: w7, extraLabel: extraLabel)
    }

    public static func parseClaudeResetDate(_ text: String, timeZoneID: String, now: TimeInterval) -> TimeInterval? {
        guard let tz = TimeZone(identifier: timeZoneID) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let refDate = Date(timeIntervalSince1970: now)
        let year = cal.component(.year, from: refDate)

        var clock = text.trimmingCharacters(in: .whitespaces).uppercased()
        if !clock.contains(":") {
            clock = clock.replacingOccurrences(of: "AM", with: ":00AM")
                         .replacingOccurrences(of: "PM", with: ":00PM")
        }

        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = tz
        fmt.dateFormat = "yyyy MMM d 'AT' h:mma"
        guard var parsed = fmt.date(from: "\(year) \(clock)") else { return nil }
        if parsed.timeIntervalSince1970 < now - 180 * 86_400 {
            if let nextYear = cal.date(byAdding: .year, value: 1, to: parsed) {
                parsed = nextYear
            }
        }
        return parsed.timeIntervalSince1970
    }

    // MARK: - Codex rollout JSONL & live cache

    public struct CodexReading: Equatable, Sendable {
        public var timestamp: TimeInterval
        public var windows: [QuotaWindow]
        public var planType: String?
        public var limitReached: String?
    }

    public static func parseCodexCacheJSON(_ data: Data, now: TimeInterval) -> CodexReading? {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [Any],
              arr.count == 2,
              let stamp = arr[0] as? String,
              let dict = arr[1] as? [String: Any],
              let ts = parseISOTimestamp(stamp) else {
            return nil
        }
        return parseCodexRateLimitsDict(dict, timestamp: ts, now: now)
    }

    public static func parseCodexRolloutData(_ data: Data, now: TimeInterval) -> [CodexReading] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var readings: [CodexReading] = []
        for line in text.split(separator: "\n") {
            guard line.contains("\"rate_limits\""),
                  let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let rl = findNestedDict(in: obj, key: "rate_limits") else {
                continue
            }
            let ts = (obj["timestamp"] as? String).flatMap(parseISOTimestamp) ?? 0
            readings.append(parseCodexRateLimitsDict(rl, timestamp: ts, now: now))
        }
        return readings
    }

    public static func parseCodexAppServerReply(_ line: String, now: TimeInterval) -> CodexReading? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = obj["result"] as? [String: Any],
              let live = result["rateLimits"] as? [String: Any] else {
            return nil
        }
        var normalized: [String: Any] = [:]
        if let p = live["primary"] as? [String: Any] {
            normalized["primary"] = [
                "used_percent": p["usedPercent"] as Any,
                "window_minutes": p["windowDurationMins"] as Any,
                "resets_at": p["resetsAt"] as Any,
            ]
        }
        if let s = live["secondary"] as? [String: Any] {
            normalized["secondary"] = [
                "used_percent": s["usedPercent"] as Any,
                "window_minutes": s["windowDurationMins"] as Any,
                "resets_at": s["resetsAt"] as Any,
            ]
        }
        normalized["plan_type"] = live["planType"]
        normalized["rate_limit_reached_type"] = live["rateLimitReachedType"]
        return parseCodexRateLimitsDict(normalized, timestamp: now, now: now)
    }

    private static func parseCodexRateLimitsDict(_ rl: [String: Any], timestamp: TimeInterval, now: TimeInterval) -> CodexReading {
        var windows: [QuotaWindow] = []
        for (key, defaultMins) in [("primary", 10_080.0), ("secondary", 300.0)] {
            if let period = rl[key] as? [String: Any] {
                let mins = numberValue(period["window_minutes"]) ?? defaultMins
                if let w = parseWindowDict(period, defaultLengthHours: mins / 60.0, now: now) {
                    windows.append(w)
                }
            }
        }
        return CodexReading(
            timestamp: timestamp,
            windows: windows,
            planType: rl["plan_type"] as? String,
            limitReached: rl["rate_limit_reached_type"] as? String
        )
    }

    // MARK: - Antigravity (`agy -p /quota` TSV)

    public struct AgyPoolReading: Equatable, Sendable {
        public var suffix: String      // "" or "-claude"
        public var subtitle: String    // "Gemini" or "Claude + GPT"
        public var windows: [QuotaWindow]
        public var isAuxiliary: Bool
    }

    public static func parseAgyQuotaTSV(_ text: String, now: TimeInterval) -> [AgyPoolReading] {
        let poolMap: [String: (suffix: String, subtitle: String, aux: Bool)] = [
            "Gemini Models": ("", "Gemini", false),
            "Claude and GPT models": ("-claude", "Claude + GPT", true),
        ]
        let windowLengths: [String: Double] = [
            "Weekly Limit Remaining": 168.0,
            "Five Hour Limit Remaining": 5.0,
        ]
        var buckets: [String: [QuotaWindow]] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let parts = rawLine.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4,
                  let pool = poolMap[parts[0]],
                  let lengthH = windowLengths[parts[1]] else {
                continue
            }
            let pctStr = parts[2].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")
            guard let remaining = Double(pctStr) else { continue }
            let reset = parseAgyEpoch(parts[3].trimmingCharacters(in: .whitespaces))
            let w = QuotaWindow.normalized(used: 100.0 - remaining, lengthHours: lengthH, resetsAt: reset, now: now)
            buckets[pool.suffix, default: []].append(w)
        }

        let orderedSpecs: [(String, String, Bool)] = [
            ("", "Gemini", false),
            ("-claude", "Claude + GPT", true),
        ]
        return orderedSpecs.compactMap { suffix, subtitle, aux in
            guard let ws = buckets[suffix], !ws.isEmpty else { return nil }
            return AgyPoolReading(suffix: suffix, subtitle: subtitle, windows: ws, isAuxiliary: aux)
        }
    }

    public static func parseAgyEpoch(_ text: String) -> TimeInterval? {
        guard let ts = parseISOTimestamp(text), ts > 0 else { return nil }
        return ts
    }

    // MARK: - Helpers

    public static func parseISOTimestamp(_ stamp: String) -> TimeInterval? {
        let trimmed = String(stamp.prefix(19))
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return fmt.date(from: trimmed)?.timeIntervalSince1970
    }

    private static func parseWindowDict(_ dict: [String: Any]?, defaultLengthHours: Double, now: TimeInterval) -> QuotaWindow? {
        guard let dict else { return nil }
        let used = ["used_percentage", "used_percent", "utilization"].compactMap { numberValue(dict[$0]) }.first
        guard let used else { return nil }
        let reset = numberValue(dict["resets_at"])
        return QuotaWindow.normalized(used: used, lengthHours: defaultLengthHours, resetsAt: reset, now: now)
    }

    private static func numberValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }

    private static func findNestedDict(in obj: Any, key: String) -> [String: Any]? {
        if let dict = obj as? [String: Any] {
            if let hit = dict[key] as? [String: Any] { return hit }
            for value in dict.values {
                if let hit = findNestedDict(in: value, key: key) { return hit }
            }
        } else if let arr = obj as? [Any] {
            for item in arr {
                if let hit = findNestedDict(in: item, key: key) { return hit }
            }
        }
        return nil
    }
}
