import AppKit

/// Per-chip widths from the text they actually draw. Short names stay
/// narrow; leftover strip space is a small tag→time gap, and goes away
/// once several chips are on so a longer name (OpenCode) can keep its letters.
enum ChipLayout {
    static let spacing: CGFloat = 6

    static func isSession(_ chip: Chip) -> Bool {
        chip.windowTag == "5h"
    }

    /// Left to right among the chips already checked on:
    /// used in the last few hours, then a full card that comes back within a day,
    /// then used since yesterday, then quiet cards that still have some usage,
    /// then a chip that has not moved in a day.
    /// An idle 5-hour chip does not sit ahead of a tool you are actually in.
    /// When a tool's 5-hour chip is on, that chip stays left of the tool's
    /// longer windows. A weekly chip already further right stays where it is.
    static func ordered(
        _ chips: [Chip],
        now: Date = Date(),
        activeAt: [String: Date] = [:],
        returnedAt: [String: Date] = [:]
    ) -> [Chip] {
        let sessions = sessionNames(in: chips)
        let ranked = chips.enumerated().sorted { lhs, rhs in
            rank(lhs.element, index: lhs.offset, now: now, activeAt: activeAt, returnedAt: returnedAt, sessionNames: sessions)
                < rank(rhs.element, index: rhs.offset, now: now, activeAt: activeAt, returnedAt: returnedAt, sessionNames: sessions)
        }.map(\.element)
        return sessionFirst(ranked)
    }

    /// A longer window that sorted left of its own 5-hour chip moves to just
    /// after that chip. One that is already further right is left alone.
    private static func sessionFirst(_ chips: [Chip]) -> [Chip] {
        var result = chips
        for session in chips where isSession(session) {
            let ahead = result.filter { chip in
                guard chip.shortName == session.shortName, chip.id != session.id, chip.windowTag != nil else { return false }
                guard let longerAt = result.firstIndex(where: { $0.id == chip.id }),
                      let sessionAt = result.firstIndex(where: { $0.id == session.id }) else { return false }
                return longerAt < sessionAt
            }
            guard !ahead.isEmpty else { continue }
            let aheadIDs = Set(ahead.map(\.id))
            result.removeAll { aheadIDs.contains($0.id) }
            guard let sessionAt = result.firstIndex(where: { $0.id == session.id }) else { continue }
            result.insert(contentsOf: ahead, at: sessionAt + 1)
        }
        return result
    }

    static func describe(
        _ chips: [Chip],
        now: Date = Date(),
        activeAt: [String: Date] = [:],
        returnedAt: [String: Date] = [:]
    ) -> String {
        let sessions = sessionNames(in: chips)
        return ordered(chips, now: now, activeAt: activeAt, returnedAt: returnedAt).map { chip in
            let name = placement(of: chip, now: now, activeAt: activeAt, returnedAt: returnedAt, sessionNames: sessions).label
            return "\(chip.label) (\(name))"
        }.joined(separator: " | ")
    }

    /// Tools whose 5-hour chip is already on this strip.
    private static func sessionNames(in chips: [Chip]) -> Set<String> {
        Set(chips.filter(isSession).map(\.shortName))
    }

    private struct Rank: Comparable {
        var band: Int
        var a: Double
        var b: Double
        var c: Double
        var index: Int

        static func < (lhs: Rank, rhs: Rank) -> Bool {
            if lhs.band != rhs.band { return lhs.band < rhs.band }
            if lhs.a != rhs.a { return lhs.a < rhs.a }
            if lhs.b != rhs.b { return lhs.b < rhs.b }
            if lhs.c != rhs.c { return lhs.c < rhs.c }
            return lhs.index < rhs.index
        }
    }

    private enum Placement {
        case active
        case reminder
        case recent
        case working
        case full
        case empty

        var label: String {
            switch self {
            case .active: return "in use"
            case .reminder: return "reminder"
            case .recent: return "today"
            case .working: return "usage"
            case .full: return "full"
            case .empty: return "empty"
            }
        }

        var band: Int {
            switch self {
            case .active: return 0
            case .reminder: return 1
            case .recent: return 2
            case .working: return 3
            case .full: return 4
            case .empty: return 5
            }
        }
    }

    /// A full card leads only when the refill is this close. Four days is not that.
    private static let soonReset: TimeInterval = 24 * 60 * 60

    /// A weekly, 7-day, or monthly chip whose own 5-hour chip is on the strip.
    /// The session chip is the one that can lead. The longer chip does not.
    private static func coveredBySession(_ chip: Chip, sessionNames: Set<String>) -> Bool {
        guard chip.windowTag != nil, !isSession(chip) else { return false }
        return sessionNames.contains(chip.shortName)
    }

    private static func placement(
        of chip: Chip,
        now: Date,
        activeAt: [String: Date],
        returnedAt: [String: Date],
        sessionNames: Set<String>
    ) -> Placement {
        let full = chip.showsStackedFull
        let empty = Int(chip.percent.rounded()) == 0
        let stamp = activeAt[chip.id]
        let covered = coveredBySession(chip, sessionNames: sessionNames)
        if !covered, fresh(stamp, now: now, window: ChipActivity.hold) { return .active }
        // A full card leads only when it refills within a day. A month with
        // days left is just another long card. A reset comes forward only when
        // the window was actually spent. A longer window does not take that
        // spot while its 5-hour chip is on.
        if !covered, full, let left = chip.remaining, left <= soonReset { return .reminder }
        if !covered, fresh(returnedAt[chip.id], now: now, window: ChipActivity.hold) { return .reminder }
        if fresh(stamp, now: now, window: ChipActivity.recent) { return .recent }
        if empty { return .empty }
        // No countdown at all. A full month that still has days sorts with the other long cards.
        if full, chip.remaining == nil { return .full }
        return .working
    }

    private static func fresh(_ stamp: Date?, now: Date, window: TimeInterval) -> Bool {
        guard let stamp else { return false }
        let age = now.timeIntervalSince(stamp)
        return age >= 0 && age < window
    }

    private static func rank(
        _ chip: Chip,
        index: Int,
        now: Date,
        activeAt: [String: Date],
        returnedAt: [String: Date],
        sessionNames: Set<String>
    ) -> Rank {
        let remaining = chip.remaining ?? .greatestFiniteMagnitude
        let place = placement(of: chip, now: now, activeAt: activeAt, returnedAt: returnedAt, sessionNames: sessionNames)
        switch place {
        case .active, .recent:
            let when = activeAt[chip.id]?.timeIntervalSince1970 ?? 0
            return Rank(band: place.band, a: -when, b: -chip.percent, c: remaining, index: index)
        case .reminder:
            let when = returnedAt[chip.id]?.timeIntervalSince1970 ?? 0
            return Rank(band: place.band, a: remaining, b: -when, c: -chip.percent, index: index)
        case .working:
            return Rank(band: place.band, a: remaining, b: -chip.percent, c: 0, index: index)
        case .full:
            return Rank(band: place.band, a: remaining, b: 0, c: 0, index: index)
        case .empty:
            return Rank(band: place.band, a: remaining, b: 0, c: 0, index: index)
        }
    }

    static func todayWidth(metric: TodayMetric, usage: TodayUsage) -> CGFloat {
        let caption = metric.caption as NSString
        let value = (metric == .tokens ? usage.tokenText : usage.costText) as NSString
        let capW = caption.size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
        ]).width
        let valW = value.size(withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold),
        ]).width
        return ceil(max(capW, valW) + 12)
    }

    static func contentWidth(for chip: Chip, compact: Bool = false) -> CGFloat {
        contentWidth(for: chip, abbrevNames: compact, compactTime: compact)
    }

    static func contentWidth(for chip: Chip, abbrevNames: Bool, compactTime: Bool, roomyNames: Bool = false) -> CGFloat {
        let name: String
        if abbrevNames, let compact = chip.compactName {
            name = compact
        } else if roomyNames, let roomy = chip.roomyName {
            name = roomy
        } else {
            name = chip.shortName
        }
        let nameW = (name as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
        ]).width
        let time = compactTime ? chip.compactCountdownText : chip.countdownText
        let timeW = (time as NSString).size(withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
        ]).width
        if chip.showsStackedFull {
            var top = nameW
            if let tag = chip.windowTag {
                let tagW = (tag as NSString).size(withAttributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold),
                ]).width + 6
                top += 3 + tagW
            }
            let bottom = chip.remaining == nil ? 0 : timeW
            return ceil(10 + max(top, bottom))
        }
        var inner = nameW
        if let tag = chip.windowTag {
            let tagW = (tag as NSString).size(withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold),
            ]).width + 6
            inner += 3 + tagW
        }
        return ceil(10 + inner + 6 + timeW)
    }

    /// Hug each chip's text. OpenCode and Command Code stay whole unless GrokBot
    /// is on a crowded strip, where they become OC and CC. Countdowns shorten
    /// only after that. `Gm` spells out as Gemini when the row still has room.
    static func sized(_ chips: [Chip], budget: CGFloat, spacing: CGFloat = spacing) -> [String: CGFloat] {
        guard !chips.isEmpty else { return [:] }
        let maxExtra: CGFloat
        switch chips.count {
        case ...2: maxExtra = 20
        case 3, 4: maxExtra = 6
        default: maxExtra = 0
        }
        let grokBotOn = chips.contains { $0.shortName == "GrokBot" }
        let gaps = CGFloat(max(0, chips.count - 1)) * spacing
        let full = pack(chips, budget: budget, spacing: spacing, abbrevNames: false, compactTime: false, maxExtra: maxExtra)
        let shortNames = grokBotOn
            ? pack(chips, budget: budget, spacing: spacing, abbrevNames: true, compactTime: false, maxExtra: 0)
            : nil
        let chosen: [String: CGFloat]
        if let full {
            let spare = budget - full.values.reduce(0, +) - gaps
            if grokBotOn, spare < 40, let shortNames {
                chosen = shortNames
            } else {
                chosen = full
            }
        } else if let shortNames {
            chosen = shortNames
        } else if let fitted = pack(chips, budget: budget, spacing: spacing, abbrevNames: grokBotOn, compactTime: true, maxExtra: 0) {
            chosen = fitted
        } else {
            var out: [String: CGFloat] = [:]
            for chip in chips {
                out[chip.id] = contentWidth(for: chip, abbrevNames: grokBotOn, compactTime: true)
            }
            chosen = out
        }
        return spellOut(chips, widths: chosen, budget: budget, spacing: spacing)
    }

    /// `Gm` becomes Gemini, left to right, while the row still fits.
    private static func spellOut(
        _ chips: [Chip],
        widths: [String: CGFloat],
        budget: CGFloat,
        spacing: CGFloat
    ) -> [String: CGFloat] {
        var widths = widths
        let gaps = CGFloat(max(0, chips.count - 1)) * spacing
        var spare = budget - widths.values.reduce(0, +) - gaps
        guard spare > 1 else { return widths }
        for chip in chips where chip.roomyName != nil {
            let full = contentWidth(for: chip, abbrevNames: false, compactTime: false, roomyNames: true)
            let have = widths[chip.id] ?? 0
            let need = full - have
            guard need > 0.5, spare + 0.5 >= need else { continue }
            widths[chip.id] = full
            spare -= need
        }
        return widths
    }

    private static func pack(
        _ chips: [Chip],
        budget: CGFloat,
        spacing: CGFloat,
        abbrevNames: Bool,
        compactTime: Bool,
        roomyNames: Bool = false,
        maxExtra: CGFloat
    ) -> [String: CGFloat]? {
        let tights = chips.map {
            contentWidth(for: $0, abbrevNames: abbrevNames, compactTime: compactTime, roomyNames: roomyNames)
        }
        let total = tights.reduce(0, +)
        let gaps = CGFloat(max(0, chips.count - 1)) * spacing
        let inner = budget - gaps
        guard total <= inner else { return nil }
        let extra = min(maxExtra, (inner - total) / CGFloat(chips.count))
        var out: [String: CGFloat] = [:]
        for (chip, tight) in zip(chips, tights) {
            out[chip.id] = (tight + extra).rounded()
        }
        return out
    }
}
