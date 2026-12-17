import Foundation

/// One sentence for the chip on screen.
enum UsageInsight {
    static func line(chip: Chip, samples: [UsageLog.Sample], now: Date = Date()) -> String {
        let used = Chip.shownPercent(chip.percent)
        let unused = 100 - used
        let clock = chip.remaining.flatMap { remaining -> String? in
            remaining > 0 ? LeftoverBanner.time(remaining) : nil
        }

        if ChipLayout.isSession(chip) {
            if used <= 2 {
                return "\(chip.label) has not moved this window."
            }
            if let ahead = aheadOfEven(chip, now: now), ahead >= 15, let clock {
                return "\(chip.label) is ahead of an even sitting. \(used)% with \(clock) left."
            }
            if let clock {
                return "\(chip.label) is at \(used)% with \(clock) left."
            }
            return "\(chip.label) is at \(used)%."
        }

        if isWeek(chip) {
            if chip.id == LeftoverBanner.grokBotID, let land = landing(chip: chip, samples: samples, now: now), land < 99 {
                return "\(chip.label) has \(unused)% left. At this pace it lands around \(land)% used."
            }
            if unused >= 20, let remaining = chip.remaining, remaining > 0, remaining < 36 * 3600, let clock {
                return "\(chip.label) has \(unused)% left. It resets in \(clock)."
            }
            if let clock {
                return "\(chip.label) is at \(used)% with \(clock) left."
            }
        }

        if let clock {
            return "\(chip.label) is at \(used)% with \(clock) left."
        }
        return "\(chip.label) is at \(used)%."
    }

    static func landing(chip: Chip, samples: [UsageLog.Sample], now: Date = Date()) -> Int? {
        guard let remaining = chip.remaining, remaining > 0, let reset = chip.resetAt else { return nil }
        let nowT = now.timeIntervalSince1970
        let resetT = reset.timeIntervalSince1970
        guard let run = UsageLog.runs(samples).last, let end = run.last,
              UsageLog.sameReset(end.r, resetT)
        else { return nil }
        let lookback = LeftoverBanner.grokBotLookback(remaining: remaining)
        let recent = run.filter { sample in
            let age = nowT - sample.t
            return age >= 0 && age <= lookback
        }
        guard let oldest = recent.first else { return nil }
        let span = nowT - oldest.t
        guard span >= LeftoverBanner.grokBotMinSpan else { return nil }
        let used = min(max(chip.percent, 0), 100)
        let projected = used + ((used - oldest.p) / span) * remaining
        return Chip.shownPercent(min(max(projected, 0), 100))
    }

    private static func isWeek(_ chip: Chip) -> Bool {
        switch chip.windowTag {
        case "7d", "wk", "mo": return true
        default:
            return chip.id == LeftoverBanner.grokBotID || chip.id == LeftoverBanner.grokID
        }
    }

    /// Percentage points above a steady burn. Nil when the window length is unknown.
    private static func aheadOfEven(_ chip: Chip, now: Date) -> Double? {
        guard let window = chip.windowSeconds, window > 0, let reset = chip.resetAt else { return nil }
        let remaining = reset.timeIntervalSince(now)
        let elapsed = window - remaining
        guard elapsed > 0, elapsed < window * 1.05 else { return nil }
        let expected = elapsed / window * 100
        return chip.percent - expected
    }
}
