import Foundation

enum ChipSource: Equatable {
    case tokenTracker
    case fallback
}

enum ChipSources {
    static func names(_ chips: [Chip]) -> [String] {
        var seen: [String] = []
        for chip in chips {
            let name = providerName(chip.id)
            if !seen.contains(name) { seen.append(name) }
        }
        return seen
    }

    static func providerName(_ id: String) -> String {
        switch id.split(separator: ".").first.map(String.init) {
        case "claude": return "Claude"
        case "codex": return "Codex"
        case "cursor": return "Cursor"
        case "grok": return "Grok"
        case "opencodeGo": return "OpenCode"
        case "commandCode": return "Command Code"
        case "kimi": return "Kimi"
        case "antigravity": return "Antigravity"
        case "gemini": return "Gemini"
        default: return id
        }
    }
}

struct Chip: Equatable, Identifiable {
    let id: String
    let label: String
    let percent: Double
    let resetAt: Date?
    let windowSeconds: Double?
    var source: ChipSource = .tokenTracker
    /// When the fallback answer was fetched. TokenTracker chips leave this empty.
    var fetchedAt: Date? = nil

    var remaining: TimeInterval? {
        resetAt.map { $0.timeIntervalSinceNow }
    }

    /// Keeps a countdown across a reset. A feed sometimes drops `resetAt` the
    /// moment a window ends; the next boundary is one window length later.
    func withClock(previousReset: Date? = nil, now: Date = Date()) -> Chip {
        let anchor = resetAt ?? previousReset
        guard let anchor, let windowSeconds, windowSeconds >= 60 else { return self }
        if anchor.timeIntervalSince(now) > 0 {
            guard resetAt == nil else { return self }
            return copy(percent: percent, resetAt: anchor)
        }
        let overdue = now.timeIntervalSince(anchor)
        let steps = max(1, min(24, Int((overdue / windowSeconds).rounded(.up))))
        let next = anchor.addingTimeInterval(Double(steps) * windowSeconds)
        guard next.timeIntervalSince(now) > 0 else { return self }
        let nextPercent = showsStackedFull ? 0 : percent
        return copy(percent: nextPercent, resetAt: next)
    }

    private func copy(percent: Double, resetAt: Date?) -> Chip {
        var chip = Chip(
            id: id,
            label: label,
            percent: percent,
            resetAt: resetAt,
            windowSeconds: windowSeconds,
            source: source
        )
        chip.fetchedAt = fetchedAt
        return chip
    }

    /// Even-burn position (0...1): how much of the window may be used by now.
    var paceFraction: Double? {
        guard let windowSeconds, windowSeconds > 0, let remaining else { return nil }
        let elapsed = (windowSeconds - remaining) / windowSeconds
        guard elapsed.isFinite else { return nil }
        return min(max(elapsed, 0), 1)
    }

    /// Seconds until this window would hit 100% at the recent rate.
    /// Set only when usage is at least 20% and more than 3 points ahead of an even burn.
    var paceRunout: TimeInterval? {
        guard let windowSeconds, windowSeconds > 0, let remaining, remaining > 0 else { return nil }
        let used = min(max(percent, 0), 100) / 100
        guard used >= 0.20 else { return nil }
        // 99.5% prints as 100% and stacks the full card. There is nothing left to pace.
        guard Chip.shownPercent(percent) < 100 else { return nil }
        let elapsed = (windowSeconds - remaining) / windowSeconds
        guard elapsed > 0.02, elapsed.isFinite, used > elapsed + 0.03 else { return nil }
        let rate = used / (windowSeconds * elapsed)
        guard rate > 0 else { return nil }
        let eta = (1 - used) / rate
        guard eta.isFinite, eta > 0 else { return nil }
        return eta
    }

    /// A shorter window of a tool whose longer window is already full.
    /// Monthly holds weekly, 7-day, and 5-hour. Weekly and 7-day hold 5-hour.
    /// Those two are the same span, so neither holds the other.
    static func heldOffStrip(_ id: String, among chips: [Chip]) -> Bool {
        holdingWindow(id, among: chips) != nil
    }

    /// "monthly", "weekly", or "7-day" for the menu note. The longest full window wins.
    static func heldOffReason(_ id: String, among chips: [Chip]) -> String? {
        switch holdingWindow(id, among: chips)?.windowTag {
        case "mo": return "monthly"
        case "wk", "7d": return "7-day"
        default: return nil
        }
    }

    private static func holdingWindow(_ id: String, among chips: [Chip]) -> Chip? {
        guard let chip = chips.first(where: { $0.id == id }),
              let rank = windowSpan(chip.windowTag)
        else { return nil }
        return chips
            .filter { other in
                guard other.shortName == chip.shortName, other.showsStackedFull,
                      let otherRank = windowSpan(other.windowTag)
                else { return false }
                return otherRank > rank
            }
            .max { a, b in
                let ar = windowSpan(a.windowTag) ?? 0
                let br = windowSpan(b.windowTag) ?? 0
                if ar != br { return ar < br }
                return noteRank(a.windowTag) < noteRank(b.windowTag)
            }
    }

    /// Monthly is the long pool. Weekly and 7-day are one week. 5-hour is the short pace window.
    private static func windowSpan(_ tag: String?) -> Int? {
        switch tag {
        case "mo": return 3
        case "wk", "7d": return 2
        case "5h": return 1
        default: return nil
        }
    }

    private static func noteRank(_ tag: String?) -> Int {
        switch tag {
        case "mo": return 3
        case "wk": return 2
        case "7d": return 1
        default: return 0
        }
    }

    /// "5h", "7d", or "mo" when the label ends with a window tag.
    /// `wk` is the same window as `7d`; the strip prints 7d.
    var windowTag: String? {
        for tag in ["5h", "7d", "wk", "mo"] where label.hasSuffix(tag) {
            return tag == "wk" ? "7d" : tag
        }
        return nil
    }

    var shortName: String {
        guard let windowTag, label.hasSuffix(" \(windowTag)") else { return label }
        return String(label.dropLast(windowTag.count + 1))
    }

    /// Any window at 100%. The bar and the percent are redundant, so the card stacks.
    var showsStackedFull: Bool {
        Chip.shownPercent(percent) >= 100
    }

    /// The integer `%.0f` prints. Half goes to even, so 60.5% is "60%" and 84.5% is "84%".
    static func shownPercent(_ percent: Double) -> Int {
        Int(percent.rounded(.toNearestOrEven))
    }

    /// Longer name on the strip when the row has room. The menu keeps `Gm`.
    var roomyName: String? {
        shortName == "Gm" ? "Gemini" : nil
    }

    /// Used when the strip is crowded (`CmdCode` → `CC`, `OpenCode` → `OC`).
    var compactName: String? {
        switch shortName {
        case "CmdCode", "Command Code": return "CC"
        case "OpenCode": return "OC"
        default: return nil
        }
    }

    var countdownText: String {
        if let remaining { return Countdown.format(remaining) }
        return "\(Chip.shownPercent(percent))%"
    }

    /// Single unit (`5h`, `3d`) when the chip is too narrow for `4h59m`.
    var compactCountdownText: String {
        if let remaining { return Countdown.compact(remaining) }
        return "\(Chip.shownPercent(percent))%"
    }

    var touchTitle: String {
        "\(label) \(countdownText)"
    }

    /// Menu row. The percent stays. The countdown lives on the Touch Bar.
    var menuTitle: String {
        String(format: "%@  %.0f%%", label, percent)
    }

    /// Tooltip keeps the countdown, which the menu row no longer shows.
    var tooltipTitle: String {
        guard remaining != nil else { return menuTitle }
        return "\(menuTitle)  \(countdownText)"
    }

    /// Menu-row hover. Fallback chips add how long ago that answer was fetched.
    var rowTip: String {
        guard source == .fallback, let fetchedAt else { return tooltipTitle }
        let age = Countdown.format(max(0, Date().timeIntervalSince(fetchedAt)))
        return "\(tooltipTitle) · Fallback · \(age)"
    }

    /// Sources pill under Fallback. The heading already says where it came from.
    var fallbackPill: String {
        guard let fetchedAt else { return label }
        let age = Countdown.format(max(0, Date().timeIntervalSince(fetchedAt)))
        return "\(label) · \(age)"
    }
}

enum Countdown {
    static func format(_ interval: TimeInterval) -> String {
        if interval.isNaN { return "—" }
        if interval <= 0 { return "now" }
        let t = Int(interval.rounded(.down))
        if t < 60 { return "\(t)s" }
        if t < 120 { return String(format: "1m%02ds", t % 60) }
        if t < 3600 { return "\(t / 60)m" }
        if t < 86_400 {
            let h = t / 3600
            let m = (t % 3600) / 60
            return m > 0 ? "\(h)h\(m)m" : "\(h)h"
        }
        let d = t / 86_400
        let h = (t % 86_400) / 3600
        return h > 0 ? "\(d)d\(h)h" : "\(d)d"
    }

    static func compact(_ interval: TimeInterval) -> String {
        if interval.isNaN { return "—" }
        if interval <= 0 { return "now" }
        let t = Int(interval.rounded(.down))
        if t < 120 { return "\(t)s" }
        if t < 3600 { return "\(t / 60)m" }
        if t < 86_400 { return "\(t / 3600)h" }
        return "\(t / 86_400)d"
    }

    /// One unit, matching a pace banner: `44m`, `2h`, `1d`.
    static func eta(_ interval: TimeInterval) -> String {
        if interval.isNaN || interval <= 0 { return "now" }
        let t = Int(interval.rounded(.down))
        if t < 60 { return "\(t)s" }
        let hours = t / 3600
        if hours > 24 { return "\(hours / 24)d" }
        if hours > 0 { return "\(hours)h" }
        return "\(t / 60)m"
    }
}

enum ChipColor {
    /// The same rounding the percent label uses, so 59.6% is amber "60%".
    static func band(_ percent: Double) -> String {
        let shown = Chip.shownPercent(percent)
        if shown >= 85 { return "red" }
        if shown >= 60 { return "amber" }
        return "green"
    }
}
