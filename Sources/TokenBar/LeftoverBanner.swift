import Foundation

/// One soft sentence when a week or a month is about to reset and a real slice is still unused.
/// Five-hour chips stay quiet. They come back the same afternoon.
enum LeftoverBanner {
    /// Grok's only quota window. A smaller leftover is still worth saying this close to the reset.
    static let grokID = "grok.primary_window"
    static let grokHorizon: TimeInterval = 2 * 3600
    static let grokMinimumUnused: Double = 10
    /// The label is just "GrokBot", but the window behind it is always 7 days.
    static let grokBotID = "cursor.quaternary_window"
    /// The usage log keeps a point about every 20 minutes. A shorter gap is not a pace.
    static let grokBotMinSpan: TimeInterval = 20 * 60
    /// A long week does not need a whole day of pace. Six hours is enough to see the sitting.
    static let grokBotLookbackCap: TimeInterval = 6 * 3600
    /// Landing within a couple of percent is close enough to finished.
    static let grokBotFinishSlop = 2
    /// A week or a month. The last day is the warning.
    static let weekHorizon: TimeInterval = 24 * 3600
    static let weekMinimumUnused: Double = 20
    /// A week that still reads as 3 days. More than half left is worth saying then.
    static let weekEarlyHorizon: TimeInterval = 4 * 24 * 3600
    static let weekEarlyMinimumUnused: Double = 50
    /// More than half left, and only a few hours to use it. Say so again.
    static let closeHorizon: TimeInterval = 6 * 3600
    /// Already rolling into the next window. The reset celebration covers that moment.
    static let floor: TimeInterval = 2 * 60
    /// Codex slides its reset by a minute or two. That is the same window.
    static let sameWindow: TimeInterval = 120

    struct Choice {
        var id: String
        var resetAt: Date
        var remaining: TimeInterval
        var unused: Double
    }

    /// More than half is still unused and only a few hours remain.
    /// GrokBot does not use this. Its repeat is when the time left has halved.
    static func isClose(_ choice: Choice, now _: Date = Date()) -> Bool {
        choice.id != grokBotID
            && choice.remaining <= closeHorizon
            && choice.unused > weekEarlyMinimumUnused
    }

    struct History {
        var lastAt: Date?
        var spoken: [String: Date] = [:]
        /// GrokBot's pace line for this reset, and when that line was said.
        var paceSpoken: [String: Date] = [:]
        var paceAt: [String: Date] = [:]
        /// The close line for a reset, so the earlier warning does not use up the last few hours.
        var closeSpoken: [String: Date] = [:]

        /// The soonest chip that has not already been said for this reset.
        /// A chip already said does not hide the next one. A close call can speak again.
        /// Nil during the quiet stretch.
        func next(_ choices: [Choice], now: Date, otherQuiet: Date?) -> Choice? {
            let ranked = choices.sorted { lhs, rhs in
                if lhs.remaining != rhs.remaining { return lhs.remaining < rhs.remaining }
                return lhs.id < rhs.id
            }
            let best = ranked.first { choice in
                guard let said = stamp(for: choice, now: now) else { return true }
                return abs(said.timeIntervalSince(choice.resetAt)) >= sameWindow
            }
            guard let best else { return nil }
            if let otherQuiet, now.timeIntervalSince(otherQuiet) < PaceBanner.gap { return nil }
            if let lastAt, now.timeIntervalSince(lastAt) < PaceBanner.gap { return nil }
            return best
        }

        mutating func remember(_ choice: Choice, now: Date) {
            switch slot(for: choice, now: now) {
            case .close:
                closeSpoken[choice.id] = choice.resetAt
                spoken[choice.id] = choice.resetAt
            case .pace:
                paceSpoken[choice.id] = choice.resetAt
                paceAt[choice.id] = now
            case .spoken:
                spoken[choice.id] = choice.resetAt
            }
            lastAt = now
            spoken = spoken.filter { $0.value.timeIntervalSince(now) > -86_400 }
            paceSpoken = paceSpoken.filter { $0.value.timeIntervalSince(now) > -86_400 }
            paceAt = paceAt.filter { paceSpoken[$0.key] != nil }
            closeSpoken = closeSpoken.filter { $0.value.timeIntervalSince(now) > -86_400 }
        }

        /// GrokBot follows the pace. Everyone else keeps the week line, then the close line.
        private func slot(for choice: Choice, now: Date) -> Slot {
            if LeftoverBanner.isClose(choice, now: now) { return .close }
            if choice.id == LeftoverBanner.grokBotID { return .pace }
            return .spoken
        }

        /// Nil means this choice may speak. A pace line may speak again once the time left has halved.
        private func stamp(for choice: Choice, now: Date) -> Date? {
            switch slot(for: choice, now: now) {
            case .close: return closeSpoken[choice.id]
            case .spoken: return spoken[choice.id]
            case .pace:
                guard let said = paceSpoken[choice.id], same(said, choice.resetAt) else { return nil }
                guard let at = paceAt[choice.id] else { return nil }
                let thenLeft = choice.resetAt.timeIntervalSince(at)
                guard thenLeft > 0 else { return said }
                if choice.remaining <= thenLeft / 2 { return nil }
                return said
            }
        }

        private func same(_ said: Date?, _ reset: Date) -> Bool {
            guard let said else { return false }
            return abs(said.timeIntervalSince(reset)) < LeftoverBanner.sameWindow
        }

        /// Keep the spoken reset on the sliding stamp, so the same window is not said twice.
        mutating func follow(_ resets: [String: Date]) -> Bool {
            var moved = false
            func walk(_ map: inout [String: Date]) {
                for (id, live) in resets {
                    guard let said = map[id], PaceBanner.slid(said, live) else { continue }
                    map[id] = live
                    moved = true
                }
            }
            walk(&spoken)
            walk(&paceSpoken)
            walk(&closeSpoken)
            return moved
        }
    }

    private enum Slot {
        case spoken
        case pace
        case close
    }

    /// Five-hour chips come back the same afternoon, so they never qualify.
    /// GrokBot also qualifies when the recent pace will not finish what is left.
    static func qualifies(
        id: String,
        windowTag: String?,
        percent: Double,
        remaining: TimeInterval,
        resetAt: Date? = nil,
        now: Date = Date()
    ) -> Bool {
        guard remaining > floor else { return false }
        let unused = 100 - min(max(percent, 0), 100)
        if id == grokID, remaining <= grokHorizon, percent > 0, unused >= grokMinimumUnused {
            return true
        }
        // GrokBot is the pace check below, not the 20% and 50% week lines.
        let week = windowTag == "7d" || windowTag == "wk"
        if week, remaining < weekEarlyHorizon, unused > weekEarlyMinimumUnused {
            return true
        }
        if (week || windowTag == "mo"), remaining <= weekHorizon, unused >= weekMinimumUnused {
            return true
        }
        guard id == grokBotID else { return false }
        return grokBotLeavesSome(percent: percent, remaining: remaining, resetAt: resetAt, now: now)
    }

    /// How far back to read the pace. A third of the time left, never shorter than one
    /// saved sample, and never longer than six hours.
    static func grokBotLookback(remaining: TimeInterval) -> TimeInterval {
        min(max(remaining / 3, grokBotMinSpan), grokBotLookbackCap)
    }

    /// True when the recent pace would still leave a couple of percent at the reset.
    /// The rate it needs is just the leftover divided by the time left.
    static func grokBotLeavesSome(
        percent: Double,
        remaining: TimeInterval,
        resetAt: Date?,
        samples: [UsageLog.Sample]? = nil,
        now: Date = Date()
    ) -> Bool {
        guard remaining > floor, let resetAt else { return false }
        let used = min(max(percent, 0), 100)
        guard 100 - Chip.shownPercent(used) >= grokBotFinishSlop else { return false }
        let points = samples ?? (UsageLog.stored()[grokBotID]?.points ?? [])
        let nowT = now.timeIntervalSince1970
        let resetT = resetAt.timeIntervalSince1970
        guard let run = UsageLog.runs(points).last,
              let end = run.last,
              UsageLog.sameReset(end.r, resetT)
        else {
            return remaining <= grokBotMinSpan
        }
        let lookback = grokBotLookback(remaining: remaining)
        let recent = run.filter { sample in
            let age = nowT - sample.t
            return age >= 0 && age <= lookback
        }
        guard let oldest = recent.first else {
            return remaining <= grokBotMinSpan
        }
        let span = nowT - oldest.t
        guard span >= grokBotMinSpan else {
            return remaining <= grokBotMinSpan
        }
        let projected = used + ((used - oldest.p) / span) * remaining
        let landed = min(max(projected, 0), 100)
        return 100 - Chip.shownPercent(landed) >= grokBotFinishSlop
    }

    static func sentence(id: String, label: String, windowTag: String?, percent: Double, remaining: TimeInterval) -> String {
        let unused = 100 - Chip.shownPercent(min(max(percent, 0), 100))
        let clock = time(remaining)
        let rawUnused = 100 - min(max(percent, 0), 100)
        let week = windowTag == "7d" || windowTag == "wk" || id == grokBotID
        if week, remaining > weekHorizon, remaining < weekEarlyHorizon, rawUnused > weekEarlyMinimumUnused {
            return "\(label) has \(unused)% left, with \(clock) to use it."
        }
        return "\(label) has \(unused)% left. It resets in \(clock)."
    }

    /// `3d 17h`, `1h 40m`, `2h`, `50m`. Hours alone would hide most of the second hour.
    static func time(_ interval: TimeInterval) -> String {
        let t = max(0, Int(interval.rounded(.down)))
        let days = t / 86_400
        let dayHours = (t % 86_400) / 3600
        if days > 0 && dayHours > 0 { return "\(days)d \(dayHours)h" }
        if days > 0 { return "\(days)d" }
        let hours = t / 3600
        let mins = (t % 3600) / 60
        if hours > 0 && mins >= 10 { return "\(hours)h \(mins)m" }
        if hours > 0 { return "\(hours)h" }
        if mins > 0 { return "\(mins)m" }
        return "\(t)s"
    }
}
