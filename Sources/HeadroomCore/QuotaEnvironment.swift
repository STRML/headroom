import Foundation

public protocol QuotaEnvironment: Sendable {
    func collect(forceLive: Bool) async -> [SeatReading]
    func loadConfig() -> HeadroomConfig
    func now() -> TimeInterval
    func configFileURL() -> URL
}

// MARK: - Demo Environment (zero personal data, deterministic for screenshots & testing)

public struct DemoQuotaEnvironment: QuotaEnvironment {
    public let referenceNow: TimeInterval

    public init(referenceNow: TimeInterval = 1_796_410_800) {
        self.referenceNow = referenceNow
    }

    public func now() -> TimeInterval { referenceNow }

    public func configFileURL() -> URL {
        HeadroomConfig.defaultConfigURL()
    }

    public func loadConfig() -> HeadroomConfig {
        HeadroomConfig(
            dailyPacePct: 14,
            floorPct: 5,
            staleAfterSeconds: 600,
            seats: [
                "claude": SeatPolicy(subtitle: "Personal", deferWhileUsable: "claude-pro"),
                "claude-pro": SeatPolicy(subtitle: "Pro · Drain 1st"),
                "claude-team": SeatPolicy(subtitle: "Team · 80% res", weight: 0.5, weeklyReservePct: 80),
            ],
            vendorBonus: ["antigravity": 15]
        )
    }

    public func collect(forceLive: Bool) async -> [SeatReading] {
        let now = referenceNow
        return [
            SeatReading(
                id: "agy",
                vendor: .antigravity,
                name: "agy",
                subtitle: "Gemini",
                windows: [
                    QuotaWindow(used: 45, lengthHours: 168, resetsAt: now + 83 * 3600),
                    QuotaWindow(used: 5, lengthHours: 5, resetsAt: now + 3.37 * 3600),
                ],
                ageSeconds: 180,
                command: "agy"
            ),
            SeatReading(
                id: "agy-claude",
                vendor: .antigravity,
                name: "agy-claude",
                subtitle: "Claude + GPT",
                windows: [
                    QuotaWindow(used: 52, lengthHours: 168, resetsAt: now + 79 * 3600),
                    QuotaWindow(used: 0, lengthHours: 5, resetsAt: nil),
                ],
                ageSeconds: 180,
                command: "agy",
                isAuxiliaryPool: true
            ),
            SeatReading(
                id: "claude",
                vendor: .claude,
                name: "claude",
                subtitle: "Personal",
                windows: [
                    QuotaWindow(used: 81, lengthHours: 168, resetsAt: now + 10.92 * 3600),
                ],
                extraLabel: "Sonnet 18%",
                ageSeconds: 180,
                command: "claude"
            ),
            SeatReading(
                id: "claude-pro",
                vendor: .claude,
                name: "claude-pro",
                subtitle: "Pro · Drain 1st",
                windows: [
                    QuotaWindow(used: 91, lengthHours: 168, resetsAt: now + 32.9 * 3600),
                ],
                extraLabel: "Sonnet 23%",
                ageSeconds: 220,
                command: "CLAUDE_CONFIG_DIR=~/.claude-pro claude"
            ),
            SeatReading(
                id: "claude-team",
                vendor: .claude,
                name: "claude-team",
                subtitle: "Team · 80% res",
                windows: [
                    QuotaWindow(used: 1, lengthHours: 5, resetsAt: now + 4.25 * 3600),
                    QuotaWindow(used: 81, lengthHours: 168, resetsAt: now + 12.92 * 3600),
                ],
                extraLabel: "Sonnet 29%",
                ageSeconds: 420,
                command: "CLAUDE_CONFIG_DIR=~/.claude-team claude"
            ),
            SeatReading(
                id: "codex",
                vendor: .codex,
                name: "codex",
                subtitle: "Business Pro",
                windows: [
                    QuotaWindow(used: 1, lengthHours: 168, resetsAt: now + 145.7 * 3600),
                ],
                ageSeconds: 220,
                command: "codex"
            ),
        ]
    }
}

// MARK: - Native macOS Environment (passive caches first, zero-token CLI refresh when stale)

public struct NativeQuotaEnvironment: QuotaEnvironment {
    public let homeURL: URL
    public let statusCacheDir: URL
    public let liveTimeoutSeconds: TimeInterval

    public init(
        homeURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        statusCacheDir: URL? = nil,
        liveTimeoutSeconds: TimeInterval = 12.0
    ) {
        self.homeURL = homeURL
        if let statusCacheDir {
            self.statusCacheDir = statusCacheDir
        } else if let env = ProcessInfo.processInfo.environment["CLAUDE_STATUSLINE_CACHE"], !env.isEmpty {
            self.statusCacheDir = URL(fileURLWithPath: env)
        } else {
            self.statusCacheDir = homeURL.appendingPathComponent(".cache/claude/statusline")
        }
        self.liveTimeoutSeconds = liveTimeoutSeconds
    }

    public func now() -> TimeInterval { Date().timeIntervalSince1970 }

    public func configFileURL() -> URL {
        HeadroomConfig.defaultConfigURL(home: homeURL)
    }

    public func loadConfig() -> HeadroomConfig {
        HeadroomConfig.load(from: configFileURL())
    }

    public func collect(forceLive: Bool) async -> [SeatReading] {
        let config = loadConfig()
        let currentNow = now()
        let claudeDirs = discoverClaudeAccounts()
        let agyProfiles = discoverAgyProfiles()

        return await withTaskGroup(of: [SeatReading].self) { group in
            for acct in claudeDirs {
                group.addTask {
                    [self.collectClaudeAccount(acct, staleAfter: config.staleAfterSeconds, forceLive: forceLive, now: currentNow)]
                }
            }
            group.addTask {
                if let codex = self.collectCodex(staleAfter: config.staleAfterSeconds, forceLive: forceLive, now: currentNow) {
                    return [codex]
                }
                return []
            }
            for profile in agyProfiles {
                group.addTask {
                    self.collectAgyProfile(profile, forceLive: forceLive, now: currentNow)
                }
            }

            var all: [SeatReading] = []
            for await batch in group {
                all.append(contentsOf: batch)
            }
            return all
        }
    }

    // MARK: - Account discovery

    private func discoverClaudeAccounts() -> [String] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: homeURL.path) else { return [] }
        let candidates = entries.filter { name in
            guard name == ".claude" || name.hasPrefix(".claude-") else { return false }
            var isDir: ObjCBool = false
            let path = homeURL.appendingPathComponent(name).path
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return false }
            // Ignore scratch/cache-like directories that don't hold Claude credentials or settings.
            if name == ".claude" { return true }
            let hasSettings = fm.fileExists(atPath: path + "/settings.json")
            let hasStatusCache = fm.fileExists(atPath: statusCacheDir.appendingPathComponent("\(name).json").path)
                || fm.fileExists(atPath: statusCacheDir.appendingPathComponent("\(name).live.json").path)
            let hasProjects = fm.fileExists(atPath: path + "/projects")
            return hasSettings || hasStatusCache || hasProjects
        }
        return candidates.sorted { a, b in
            if a == ".claude" { return true }
            if b == ".claude" { return false }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    private struct AgyProfile: Sendable {
        let prefix: String
        let binaryPath: String
        let cacheURL: URL
        let isolated: Bool
    }

    private func discoverAgyProfiles() -> [AgyProfile] {
        let fm = FileManager.default
        var profiles: [AgyProfile] = []
        let cacheRoot = homeURL.appendingPathComponent(".cache/claude")

        if let primaryBin = findExecutable(named: "agy") {
            profiles.append(AgyProfile(
                prefix: "agy",
                binaryPath: primaryBin,
                cacheURL: cacheRoot.appendingPathComponent("agy-quota.tsv"),
                isolated: false
            ))
        }

        if let entries = try? fm.contentsOfDirectory(atPath: homeURL.path) {
            for name in entries.sorted() where name.hasPrefix(".agy-") {
                var isDir: ObjCBool = false
                let dirPath = homeURL.appendingPathComponent(name).path
                guard fm.fileExists(atPath: dirPath, isDirectory: &isDir), isDir.boolValue else { continue }
                let prefix = String(name.dropFirst()) // ".agy-foo" -> "agy-foo"
                if let bin = findExecutable(named: prefix) {
                    profiles.append(AgyProfile(
                        prefix: prefix,
                        binaryPath: bin,
                        cacheURL: cacheRoot.appendingPathComponent("\(prefix)-quota.tsv"),
                        isolated: true
                    ))
                }
            }
        }
        return profiles
    }

    // MARK: - Claude collector

    private func collectClaudeAccount(
        _ acctDirName: String,
        staleAfter: TimeInterval,
        forceLive: Bool,
        now: TimeInterval
    ) -> SeatReading {
        let seatID = acctDirName.hasPrefix(".") ? String(acctDirName.dropFirst()) : acctDirName
        let statusURL = statusCacheDir.appendingPathComponent("\(acctDirName).json")
        let liveURL = statusCacheDir.appendingPathComponent("\(acctDirName).live.json")
        let failedURL = statusCacheDir.appendingPathComponent("\(acctDirName).live.failed")

        var best = readClaudeFile(statusURL, now: now)
        if let saved = readClaudeFile(liveURL, now: now) {
            if best == nil || saved.age <= (best?.age ?? .infinity) {
                best = saved
            }
        }

        let needsLive = forceLive || (best == nil) || ((best?.age ?? .infinity) > staleAfter)
        let failedRecently = !forceLive && fileAge(failedURL, now: now) < 60
        if needsLive && !failedRecently {
            if let liveLimits = runClaudeLiveUsage(acctDirName: acctDirName, now: now) {
                saveClaudeLiveJSON(liveLimits, to: liveURL)
                best = (liveLimits, 0)
            } else {
                touchFile(failedURL)
            }
        }

        let cmd = acctDirName == ".claude"
            ? "claude"
            : (findExecutable(named: seatID) != nil ? seatID : "CLAUDE_CONFIG_DIR=~/\(acctDirName) claude")
        let subtitle = seatID == "claude" ? "Personal" : String(seatID.dropFirst("claude-".count)).capitalized

        guard let best else {
            return SeatReading(
                id: seatID,
                vendor: .claude,
                name: seatID,
                subtitle: subtitle,
                windows: [],
                ageSeconds: nil,
                note: "no rate_limits cache",
                command: cmd
            )
        }
        return SeatReading(
            id: seatID,
            vendor: .claude,
            name: seatID,
            subtitle: subtitle,
            windows: best.limits.windows,
            extraLabel: best.limits.extraLabel,
            ageSeconds: best.age,
            command: cmd
        )
    }

    private func readClaudeFile(_ url: URL, now: TimeInterval) -> (limits: QuotaParsers.ClaudeLimits, age: TimeInterval)? {
        guard let data = try? Data(contentsOf: url),
              let limits = QuotaParsers.parseClaudeStatusJSON(data, now: now) else {
            return nil
        }
        return (limits, fileAge(url, now: now))
    }

    private func runClaudeLiveUsage(acctDirName: String, now: TimeInterval) -> QuotaParsers.ClaudeLimits? {
        let seatID = acctDirName.hasPrefix(".") ? String(acctDirName.dropFirst()) : acctDirName
        let executable: String
        var env = standardEnvironment()
        if acctDirName == ".claude" {
            guard let bin = findExecutable(named: "claude") else { return nil }
            executable = bin
            env.removeValue(forKey: "CLAUDE_CONFIG_DIR")
        } else if let wrapper = findExecutable(named: seatID) {
            executable = wrapper
        } else if let bin = findExecutable(named: "claude") {
            executable = bin
            env["CLAUDE_CONFIG_DIR"] = homeURL.appendingPathComponent(acctDirName).path
        } else {
            return nil
        }

        let out = runProcess(
            executable: executable,
            arguments: ["-p", "/usage", "--setting-sources", "", "--strict-mcp-config"],
            environment: env,
            workingDirectory: FileManager.default.temporaryDirectory,
            timeout: min(liveTimeoutSeconds, 10.0)
        )
        guard let stdout = out else { return nil }
        return QuotaParsers.parseClaudeUsageOutput(stdout, now: now)
    }

    private func saveClaudeLiveJSON(_ limits: QuotaParsers.ClaudeLimits, to url: URL) {
        var rl: [String: Any] = [:]
        if let w5 = limits.fiveHour {
            var d: [String: Any] = ["used_percentage": w5.used]
            if let r = w5.resetsAt { d["resets_at"] = r }
            rl["five_hour"] = d
        }
        if let w7 = limits.sevenDay {
            var d: [String: Any] = ["used_percentage": w7.used]
            if let r = w7.resetsAt { d["resets_at"] = r }
            rl["seven_day"] = d
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["rate_limits": rl]) else { return }
        atomicWrite(data, to: url)
    }

    // MARK: - Codex collector

    private func collectCodex(staleAfter: TimeInterval, forceLive: Bool, now: TimeInterval) -> SeatReading? {
        let codexDir = homeURL.appendingPathComponent(".codex")
        let codexBin = findExecutable(named: "codex")
        guard FileManager.default.fileExists(atPath: codexDir.path) || codexBin != nil else {
            return nil
        }

        let cacheURL = homeURL.appendingPathComponent(".cache/claude/codex-limits.json")
        let failedURL = URL(fileURLWithPath: cacheURL.path + ".failed")

        var readings: [QuotaParsers.CodexReading] = []
        for file in recentCodexRollouts(codexDir: codexDir, limit: 5) {
            if let data = try? Data(contentsOf: file) {
                readings.append(contentsOf: QuotaParsers.parseCodexRolloutData(data, now: now))
            }
        }
        if let cacheData = try? Data(contentsOf: cacheURL),
           let cached = QuotaParsers.parseCodexCacheJSON(cacheData, now: now) {
            readings.append(cached)
        }
        readings.sort { $0.timestamp < $1.timestamp }

        let latestAge = readings.last.map { max(0, now - $0.timestamp) } ?? .infinity
        let needsLive = forceLive || readings.isEmpty || latestAge > staleAfter
        let failedRecently = !forceLive && fileAge(failedURL, now: now) < 60
        if needsLive && !failedRecently, let bin = codexBin {
            if let live = runCodexAppServer(binary: bin, now: now) {
                readings.append(live)
                saveCodexCache(live, to: cacheURL, now: now)
            } else {
                touchFile(failedURL)
            }
        }

        guard let latest = readings.last else {
            return SeatReading(
                id: "codex",
                vendor: .codex,
                name: "codex",
                subtitle: "Codex",
                windows: [],
                ageSeconds: nil,
                note: "no Codex sessions",
                command: "codex"
            )
        }

        let windows = readings.reversed().first(where: { !$0.windows.isEmpty })?.windows ?? []
        let outOfCredits = (latest.limitReached ?? "").contains("credits_depleted")
        let subtitle = formatCodexPlan(latest.planType)
        return SeatReading(
            id: "codex",
            vendor: .codex,
            name: "codex",
            subtitle: subtitle,
            windows: windows,
            ageSeconds: max(0, now - latest.timestamp),
            note: outOfCredits ? HeadroomScorer.outOfCreditsNote : "",
            limitReached: latest.limitReached,
            command: "codex"
        )
    }

    private func recentCodexRollouts(codexDir: URL, limit: Int) -> [URL] {
        let sessionsDir = codexDir.appendingPathComponent("sessions")
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: sessionsDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var found: [(URL, Date)] = []
        while let url = enumerator.nextObject() as? URL {
            guard url.pathExtension == "jsonl" else { continue }
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            found.append((url, mtime))
        }
        return found.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    private func runCodexAppServer(binary: String, now: TimeInterval) -> QuotaParsers.CodexReading? {
        let requests = [
            "{\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"headroom\",\"version\":\"1\"}}}",
            "{\"method\":\"initialized\"}",
            "{\"id\":2,\"method\":\"account/rateLimits/read\"}",
        ].joined(separator: "\n") + "\n"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binary)
        proc.arguments = ["app-server"]
        proc.environment = standardEnvironment()
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return nil
        }

        let killTimer = DispatchSource.makeTimerSource()
        killTimer.schedule(deadline: .now() + min(liveTimeoutSeconds, 8.0))
        killTimer.setEventHandler {
            if proc.isRunning { proc.terminate() }
        }
        killTimer.resume()
        defer {
            killTimer.cancel()
            if proc.isRunning { proc.terminate() }
            proc.waitUntilExit()
        }

        if let reqData = requests.data(using: .utf8) {
            try? stdinPipe.fileHandleForWriting.write(contentsOf: reqData)
        }
        try? stdinPipe.fileHandleForWriting.close()

        let handle = stdoutPipe.fileHandleForReading
        var buffer = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            if let text = String(data: buffer, encoding: .utf8) {
                for line in text.split(separator: "\n") {
                    if line.contains("\"id\":2") || line.contains("\"id\": 2") {
                        return QuotaParsers.parseCodexAppServerReply(String(line), now: now)
                    }
                }
            }
        }
        return nil
    }

    private func saveCodexCache(_ reading: QuotaParsers.CodexReading, to url: URL, now: TimeInterval) {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        let stamp = fmt.string(from: Date(timeIntervalSince1970: now))

        var dict: [String: Any] = [:]
        if let w7 = reading.windows.first(where: { $0.lengthHours >= 24 }) {
            var p: [String: Any] = ["used_percent": w7.used, "window_minutes": Int((w7.lengthHours * 60).rounded())]
            if let r = w7.resetsAt { p["resets_at"] = r }
            dict["primary"] = p
        }
        if let w5 = reading.windows.first(where: { $0.lengthHours < 24 }) {
            var s: [String: Any] = ["used_percent": w5.used, "window_minutes": Int((w5.lengthHours * 60).rounded())]
            if let r = w5.resetsAt { s["resets_at"] = r }
            dict["secondary"] = s
        }
        if let plan = reading.planType { dict["plan_type"] = plan }
        if let lr = reading.limitReached { dict["rate_limit_reached_type"] = lr }
        guard let data = try? JSONSerialization.data(withJSONObject: [stamp, dict]) else { return }
        atomicWrite(data, to: url)
    }

    private func formatCodexPlan(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "Codex" }
        if raw.contains("prolite") { return "Business Pro" }
        if raw.contains("pro") { return "Pro" }
        if raw.contains("plus") { return "Plus" }
        if raw.contains("team") { return "Team" }
        return raw.replacingOccurrences(of: "_", with: " ").capitalized
    }

    // MARK: - Antigravity (`agy`) collector

    private func collectAgyProfile(_ profile: AgyProfile, forceLive: Bool, now: TimeInterval) -> [SeatReading] {
        let cacheTTL: TimeInterval = 300.0
        var tsv: String?
        var age = fileAge(profile.cacheURL, now: now)

        if !forceLive, age < cacheTTL, let cached = try? String(contentsOf: profile.cacheURL, encoding: .utf8), cached.contains("Remaining") {
            tsv = cached
        } else {
            var env = standardEnvironment()
            env["HOME"] = homeURL.path
            if !profile.isolated {
                env.removeValue(forKey: "AGY_CLI_FORCE_FILE_TOKEN_STORAGE")
                env.removeValue(forKey: "AGY_PROFILE")
            }
            if let live = runProcess(
                executable: profile.binaryPath,
                arguments: ["-p", "/quota"],
                environment: env,
                workingDirectory: FileManager.default.temporaryDirectory,
                timeout: max(liveTimeoutSeconds, 18.0)
            ), live.contains("Remaining") {
                tsv = live
                age = 0
                if let data = live.data(using: .utf8) {
                    atomicWrite(data, to: profile.cacheURL)
                }
            } else if let stale = try? String(contentsOf: profile.cacheURL, encoding: .utf8), stale.contains("Remaining") {
                tsv = stale
            }
        }

        guard let tsv else {
            return [SeatReading(
                id: profile.prefix,
                vendor: .antigravity,
                name: profile.prefix,
                subtitle: "Gemini",
                windows: [],
                ageSeconds: nil,
                note: "\(profile.prefix) -p /quota gave no data",
                command: profile.prefix
            )]
        }

        let pools = QuotaParsers.parseAgyQuotaTSV(tsv, now: now)
        return pools.map { pool in
            let seatID = profile.prefix + pool.suffix
            return SeatReading(
                id: seatID,
                vendor: .antigravity,
                name: seatID,
                subtitle: pool.subtitle,
                windows: pool.windows,
                ageSeconds: age.isFinite ? age : 0,
                command: profile.prefix,
                isAuxiliaryPool: pool.isAuxiliary
            )
        }
    }

    // MARK: - Utilities

    private func findExecutable(named name: String) -> String? {
        let searchDirs = [
            homeURL.appendingPathComponent(".local/bin").path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
        ]
        let fm = FileManager.default
        for dir in searchDirs {
            let path = "\(dir)/\(name)"
            if fm.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    private func standardEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = [
            homeURL.appendingPathComponent(".local/bin").path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
        ]
        let existing = env["PATH"] ?? ""
        env["PATH"] = (extra + [existing]).filter { !$0.isEmpty }.joined(separator: ":")
        env["HOME"] = homeURL.path
        return env
    }

    private func runProcess(
        executable: String,
        arguments: [String],
        environment: [String: String],
        workingDirectory: URL,
        timeout: TimeInterval
    ) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        proc.environment = environment
        proc.currentDirectoryURL = workingDirectory
        proc.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return nil
        }

        let killTimer = DispatchSource.makeTimerSource()
        killTimer.schedule(deadline: .now() + timeout)
        killTimer.setEventHandler {
            if proc.isRunning { proc.terminate() }
        }
        killTimer.resume()

        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        killTimer.cancel()

        guard proc.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func fileAge(_ url: URL, now: TimeInterval) -> TimeInterval {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let mtime = attrs[.modificationDate] as? Date else {
            return .infinity
        }
        return max(0, now - mtime.timeIntervalSince1970)
    }

    private func atomicWrite(_ data: Data, to url: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = url.appendingPathExtension("tmp.\(ProcessInfo.processInfo.processIdentifier)")
        do {
            try data.write(to: tmp, options: .atomic)
            _ = try? fm.replaceItemAt(url, withItemAt: tmp)
            if fm.fileExists(atPath: tmp.path) {
                try? fm.removeItem(at: tmp)
            }
        } catch {
            try? fm.removeItem(at: tmp)
        }
    }

    private func touchFile(_ url: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data().write(to: url, options: .atomic)
    }
}
