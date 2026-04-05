import Foundation

struct ModelUsage: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let percent: Double
}

struct UsageSnapshot: Equatable {
    var sessionPercent: Double?
    var sessionResetAt: Date?
    var weeklyPercent: Double?
    var weeklyResetAt: Date?
    var weeklyOpusPercent: Double?
    var weeklyOpusResetAt: Date?
    var models: [ModelUsage] = []

    // "extra_usage" credit pool (pay-as-you-go top-up)
    var extraUsageEnabled: Bool = false
    var extraUsageUsedCredits: Double?
    var extraUsageMonthlyLimit: Double?
    var extraUsagePercent: Double?
}

enum UsageAPIError: LocalizedError {
    case noSessionKey
    case noOrgId
    case httpStatus(Int)
    case badResponse
    case underlying(Error)

    var errorDescription: String? {
        switch self {
        case .noSessionKey:        return "Not signed in. Open Claude desktop and sign in."
        case .noOrgId:             return "No Claude organization found in cookies."
        case .httpStatus(401):     return "Session expired. Reopen Claude desktop."
        case .httpStatus(let c):   return "Claude API returned HTTP \(c)."
        case .badResponse:         return "Unexpected response from Claude API."
        case .underlying(let e):   return e.localizedDescription
        }
    }
}

enum UsageAPI {
    /// For debugging: the last raw JSON body we received. Saved to
    /// ~/Library/Logs/ClaudeUsageBar/last-response.json after every successful fetch.
    static func lastResponseLogPath() -> String {
        let dir = (NSHomeDirectory() as NSString)
            .appendingPathComponent("Library/Logs/ClaudeUsageBar")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return (dir as NSString).appendingPathComponent("last-response.json")
    }

    static func fetch() async throws -> UsageSnapshot {
        let cookies: ClaudeCookies
        do {
            cookies = try CookieStore.readClaudeCookies()
        } catch {
            throw UsageAPIError.underlying(error)
        }
        guard let sessionKey = cookies.sessionKey, !sessionKey.isEmpty else {
            throw UsageAPIError.noSessionKey
        }
        guard let orgId = cookies.orgId, !orgId.isEmpty else {
            throw UsageAPIError.noOrgId
        }

        guard let url = URL(string: "https://claude.ai/api/organizations/\(orgId)/usage") else {
            throw UsageAPIError.badResponse
        }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("sessionKey=\(sessionKey)", forHTTPHeaderField: "Cookie")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Claude/1.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent"
        )
        req.timeoutInterval = 15

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw UsageAPIError.underlying(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw UsageAPIError.badResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw UsageAPIError.httpStatus(http.statusCode)
        }

        // Dump raw response for debugging / schema tweaks.
        try? data.write(to: URL(fileURLWithPath: lastResponseLogPath()))

        return try parse(data)
    }

    // MARK: - JSON parsing
    //
    // Observed schema (as of 2026-04):
    //
    // {
    //   "five_hour":            {"utilization": 0.0, "resets_at": "2026-04-06T01:59:59.898089+00:00"},
    //   "seven_day":            {"utilization": 1.0, "resets_at": "..."},
    //   "seven_day_oauth_apps": null,
    //   "seven_day_opus":       null | {"utilization": ..., "resets_at": "..."},
    //   "seven_day_sonnet":     {"utilization": 0.0, "resets_at": "..."},
    //   "seven_day_cowork":     null | {...},
    //   "iguana_necktie":       null,
    //   "extra_usage":          {"is_enabled": true, "monthly_limit": 3500, "used_credits": 0.0, "utilization": null}
    // }
    //
    // `utilization` is a Double on a 0-100 scale (e.g. 1.0 == 1% used, 42.5 == 42.5% used).

    private static func parse(_ data: Data) throws -> UsageSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UsageAPIError.badResponse
        }

        var snap = UsageSnapshot()

        // Top-level session & weekly blocks
        if let (pct, reset) = readBlock(root, "five_hour") {
            snap.sessionPercent = pct
            snap.sessionResetAt = reset
        }
        if let (pct, reset) = readBlock(root, "seven_day") {
            snap.weeklyPercent = pct
            snap.weeklyResetAt = reset
        }
        if let (pct, reset) = readBlock(root, "seven_day_opus") {
            snap.weeklyOpusPercent = pct
            snap.weeklyOpusResetAt = reset
        }

        // Per-model / per-category breakdowns shown in the popover "By model" list.
        // Only include non-null blocks that actually have a utilization value.
        let breakdownKeys: [(key: String, label: String)] = [
            ("seven_day_sonnet",     "Sonnet (7d)"),
            ("seven_day_cowork",     "Cowork (7d)"),
            ("seven_day_oauth_apps", "OAuth apps (7d)")
        ]
        for (key, label) in breakdownKeys {
            if let (pct, _) = readBlock(root, key), let p = pct {
                snap.models.append(ModelUsage(name: label, percent: p))
            }
        }

        // Extra usage (pay-as-you-go credit pool)
        if let extra = root["extra_usage"] as? [String: Any] {
            snap.extraUsageEnabled       = (extra["is_enabled"] as? Bool) ?? false
            snap.extraUsageUsedCredits   = extra["used_credits"]  as? Double ?? (extra["used_credits"]  as? Int).map(Double.init)
            snap.extraUsageMonthlyLimit  = extra["monthly_limit"] as? Double ?? (extra["monthly_limit"] as? Int).map(Double.init)
            snap.extraUsagePercent       = extra["utilization"]   as? Double ?? (extra["utilization"]   as? Int).map(Double.init)

            // If the API didn't compute a percent but we have used/limit, derive it.
            if snap.extraUsagePercent == nil,
               let used = snap.extraUsageUsedCredits,
               let limit = snap.extraUsageMonthlyLimit,
               limit > 0 {
                snap.extraUsagePercent = (used / limit) * 100
            }
        }

        return snap
    }

    /// Reads a `{utilization, resets_at}` sub-object at `root[key]`.
    /// Returns nil if the key is missing or explicitly `null`.
    private static func readBlock(_ root: [String: Any], _ key: String) -> (pct: Double?, reset: Date?)? {
        guard let d = root[key] as? [String: Any] else { return nil }
        return (extractUtilization(d), extractResetDate(d))
    }

    /// `utilization` is already on a 0-100 scale in this API.
    private static func extractUtilization(_ d: [String: Any]) -> Double? {
        if let v = d["utilization"] as? Double { return v }
        if let v = d["utilization"] as? Int    { return Double(v) }
        return nil
    }

    private static func extractResetDate(_ d: [String: Any]) -> Date? {
        if let s = d["resets_at"] as? String, let date = parseDate(s) { return date }
        return nil
    }

    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Parses strings like "2026-04-06T01:59:59.898089+00:00".
    /// ISO8601DateFormatter only accepts 3-digit fractional seconds, so we
    /// normalize any fractional part to milliseconds first.
    private static func parseDate(_ s: String) -> Date? {
        let normalized = normalizeFractionalSeconds(s)
        return isoFrac.date(from: normalized) ?? isoPlain.date(from: normalized)
    }

    private static func normalizeFractionalSeconds(_ s: String) -> String {
        // Match the fractional seconds portion ".xxxxxx" and trim/pad to 3 digits.
        guard let dot = s.firstIndex(of: ".") else { return s }
        let afterDot = s.index(after: dot)
        // Find the end of the digit run
        var end = afterDot
        while end < s.endIndex, s[end].isNumber {
            end = s.index(after: end)
        }
        let digits = String(s[afterDot..<end])
        if digits.isEmpty { return s }
        let trimmed = String(digits.prefix(3))
        return s.replacingCharacters(in: afterDot..<end, with: trimmed)
    }
}
