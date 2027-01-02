import Foundation

enum LimitsError: LocalizedError {
    case offline
    case timedOut
    case badPayload
    case tooLarge
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .offline: return "TokenTracker is not running"
        case .timedOut: return "TokenTracker timed out"
        case .badPayload: return "TokenTracker returned unreadable limits"
        case .tooLarge: return "TokenTracker response was too large"
        case .http(let code): return "TokenTracker HTTP \(code)"
        }
    }

    /// Fallback failures share this error. Name the host that actually answered.
    static func describe(_ error: Error, host: String) -> String {
        guard let limits = error as? LimitsError else { return error.localizedDescription }
        switch limits {
        case .offline: return "\(host) is not running"
        case .timedOut: return "\(host) timed out"
        case .badPayload: return "\(host) returned unreadable data"
        case .tooLarge: return "\(host) response was too large"
        case .http(let code): return "\(host) HTTP \(code)"
        }
    }
}

enum LimitsClient {
    static let defaultPort = 7680
    static let path = "/functions/tokentracker-usage-limits"
    /// Usage JSON is tiny. Cap so a runaway local server cannot fill RAM.
    static let maxBodyBytes = 512_000
    /// Missing windows are rechecked on this cadence, not on every TokenTracker poll.
    private static let fallbackTTL: TimeInterval = 5 * 60
    private static var fallbackCache: [String: (at: Date, chips: [Chip])] = [:]

    static func fetch(bypassFallbackCache: Bool = false) async throws -> [Chip] {
        var chips: [Chip] = []
        var trackerError: Error?
        do {
            chips = try ChipParser.parse(try await get(URL(string: "http://127.0.0.1:\(discoverPort())\(path)")!))
        } catch let error as LimitsError {
            trackerError = error
        } catch let url as URLError where url.code == .timedOut {
            trackerError = LimitsError.timedOut
        } catch {
            trackerError = LimitsError.offline
        }
        // A miss is not a new feed. Fallbacks fill gaps only after TokenTracker has answered.
        if let trackerError {
            throw trackerError
        }
        // TokenTracker never sends the month, so this fill stays on when the switch is off.
        chips = await fill(
            chips,
            ids: ["commandCode.primary_window", "commandCode.secondary_window", "commandCode.tertiary_window"],
            loader: CommandCodeFallback.chips,
            log: "command code",
            bypassCache: bypassFallbackCache,
            evenWhenSwitchOff: true
        )
        chips = await fill(
            chips,
            ids: ["opencodeGo.primary_window", "opencodeGo.secondary_window", "opencodeGo.tertiary_window"],
            loader: OpenCodeFallback.chips,
            log: "opencode",
            bypassCache: bypassFallbackCache
        )
        chips = await fill(
            chips,
            ids: ["grok.primary_window", "grok.secondary_window"],
            loader: GrokFallback.chips,
            log: "grok",
            bypassCache: bypassFallbackCache
        )
        chips = await fill(
            chips,
            ids: ["cursor.primary_window"],
            loader: CursorFallback.chips,
            log: "cursor",
            bypassCache: bypassFallbackCache
        )
        chips = await fill(
            chips,
            ids: ["kimi.primary_window", "kimi.secondary_window"],
            loader: KimiFallback.chips,
            log: "kimi",
            bypassCache: bypassFallbackCache
        )
        chips = await fill(
            chips,
            ids: ["claude.five_hour", "claude.seven_day"],
            loader: ClaudeFallback.chips,
            log: "claude",
            bypassCache: bypassFallbackCache
        )
        chips = await fill(
            chips,
            ids: ["codex.primary_window", "codex.secondary_window"],
            loader: CodexFallback.chips,
            log: "codex",
            bypassCache: bypassFallbackCache
        )
        chips = await fill(
            chips,
            ids: [
                "antigravity.primary_window",
                "antigravity.secondary_window",
                "antigravity.tertiary_window",
                "antigravity.quaternary_window",
            ],
            loader: AntigravityFallback.chips,
            log: "antigravity",
            bypassCache: bypassFallbackCache,
            // TokenTracker reports this provider unavailable while the CLI holds the login.
            evenWhenSwitchOff: true
        )
        if chips.isEmpty, let trackerError {
            throw trackerError
        }
        return chips
    }

    /// If TokenTracker is missing any window for this tool, the fallback owns all of them.
    private static func fill(
        _ chips: [Chip],
        ids: [String],
        loader: () async -> [Chip],
        log: String,
        bypassCache: Bool,
        evenWhenSwitchOff: Bool = false
    ) async -> [Chip] {
        guard ChipPreferences.fallbacksEnabled || evenWhenSwitchOff else { return chips }
        // A window with no reset time cannot show the next countdown. Let the
        // fallback supply one; a 5-minute cache keeps this off the 30-second poll.
        let have = Set(chips.compactMap { $0.resetAt == nil ? nil : $0.id })
        guard ids.contains(where: { !have.contains($0) }) else { return chips }
        let now = Date()
        let extra: [Chip]
        let fetchedAt: Date
        let fetched: Bool
        if !bypassCache,
           let cached = fallbackCache[log],
           now.timeIntervalSince(cached.at) < fallbackTTL {
            extra = cached.chips
            fetchedAt = cached.at
            fetched = false
        } else {
            extra = await loader()
            fetchedAt = now
            fallbackCache[log] = (now, extra)
            fetched = true
        }
        guard !extra.isEmpty else { return chips }
        let stamped = extra.map { chip in
            var copy = chip
            copy.fetchedAt = fetchedAt
            return copy
        }
        if fetched {
            Log.line("\(log) fallback: \(stamped.map(\.touchTitle).joined(separator: " | "))")
        }
        let owned = Set(ids)
        return chips.filter { !owned.contains($0.id) } + stamped
    }

    static func discoverPort() -> Int {
        let stored = UserDefaults.standard.integer(forKey: portKey)
        guard (1...65_535).contains(stored) else { return defaultPort }
        return stored
    }

    static func setTrackerPort(_ port: Int) {
        guard (1...65_535).contains(port) else { return }
        UserDefaults.standard.set(port, forKey: portKey)
    }

    private static let portKey = "tokenTrackerPort"

    static func dashboardURL() -> URL {
        URL(string: "http://127.0.0.1:\(discoverPort())/limits")!
    }

    static func homeURL() -> URL {
        URL(string: "http://127.0.0.1:\(discoverPort())/")!
    }

    static func fetchToday() async throws -> TodayUsage {
        async let accountTask = todayAttempt(account: true)
        async let localTask = todayAttempt(account: false)
        let account = await accountTask
        let local = await localTask
        switch (account.usage, local.usage) {
        case let (accountUsage?, localUsage?):
            // account=1 hides the tail that has not been uploaded yet. The local total is ahead on that day.
            return localUsage.tokens > accountUsage.tokens ? localUsage : accountUsage
        case let (accountUsage?, nil):
            return accountUsage
        case let (nil, localUsage?):
            return localUsage
        default:
            throw account.error ?? local.error ?? LimitsError.offline
        }
    }

    private struct TodayAttempt {
        var usage: TodayUsage?
        var error: Error?
    }

    /// One summary request. A failure here is not fatal while the other view answered.
    private static func todayAttempt(account: Bool) async -> TodayAttempt {
        do {
            let usage = try parseToday(try await get(summaryURL(account: account)))
            return TodayAttempt(usage: usage)
        } catch {
            return TodayAttempt(error: error)
        }
    }

    private static func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LimitsError.offline }
        guard http.statusCode == 200 else { throw LimitsError.http(http.statusCode) }
        guard data.count <= maxBodyBytes else { throw LimitsError.tooLarge }
        return data
    }

    /// Local calendar day. `account=1` is the cloud view. Without it, the same URL is this Mac.
    /// The local number is the summary of ~/.tokentracker/tracker/queue.jsonl: hourly rows, last line wins per source + model + hour_start.
    static func summaryURL(account: Bool = true) -> URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = discoverPort()
        components.path = "/functions/tokentracker-usage-summary"
        let day = todayStamp()
        let offsetMinutes = Int((TimeZone.current.secondsFromGMT() / 60))
        var items = [
            URLQueryItem(name: "from", value: day),
            URLQueryItem(name: "to", value: day),
            URLQueryItem(name: "tz", value: TimeZone.current.identifier),
            URLQueryItem(name: "tz_offset_minutes", value: String(offsetMinutes)),
        ]
        if account {
            items.append(URLQueryItem(name: "account", value: "1"))
        }
        components.queryItems = items
        return components.url!
    }

    static func parseToday(_ data: Data) throws -> TodayUsage {
        let obj = try JSONSerialization.jsonObject(with: data)
        guard let root = obj as? [String: Any],
              let totals = root["totals"] as? [String: Any]
        else { throw LimitsError.badPayload }
        let tokens = ChipParser.number(totals["billable_total_tokens"])
            ?? ChipParser.number(totals["total_tokens"])
            ?? 0
        let cost = ChipParser.number(totals["total_cost_usd"]) ?? 0
        return TodayUsage(tokens: tokens, costUSD: cost)
    }

    static func todayStamp() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}
