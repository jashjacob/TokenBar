import AppKit

/// One chip, one chart. 5h chips overlay sittings. Week chips show the billing window.
@MainActor
final class InsightsPane: NSViewController {
    private let rail = InsightsRail()
    private let verdict = NSTextField(wrappingLabelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let liveLabel = NSTextField(labelWithString: "")
    private let graph = UsageGraphView()
    private let legend = InsightsLegend()
    private let shareButton = CapsuleButton(title: "Share")
    private var chips: [Chip] = []
    private var selectedID: String?
    private var quietOpen = false

    override func loadView() {
        verdict.font = .systemFont(ofSize: 16, weight: .medium)
        verdict.textColor = .labelColor
        verdict.preferredMaxLayoutWidth = 820
        verdict.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        liveLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        liveLabel.textColor = .secondaryLabelColor
        liveLabel.alignment = .right

        shareButton.target = self
        shareButton.action = #selector(shareClicked)
        shareButton.setContentHuggingPriority(.required, for: .horizontal)

        let head = NSStackView(views: [titleLabel, NSView(), liveLabel, shareButton])
        head.orientation = .horizontal
        head.alignment = .centerY
        head.spacing = 8

        legend.translatesAutoresizingMaskIntoConstraints = false

        graph.translatesAutoresizingMaskIntoConstraints = false
        graph.setContentHuggingPriority(.defaultLow, for: .vertical)
        graph.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let cardStack = NSStackView(views: [head, graph, legend])
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 8
        cardStack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 12, right: 14)
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        head.trailingAnchor.constraint(equalTo: cardStack.trailingAnchor, constant: -14).isActive = true
        graph.trailingAnchor.constraint(equalTo: cardStack.trailingAnchor, constant: -14).isActive = true
        graph.heightAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        legend.trailingAnchor.constraint(equalTo: cardStack.trailingAnchor, constant: -14).isActive = true

        let card = RoundCard()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(cardStack)
        NSLayoutConstraint.activate([
            cardStack.topAnchor.constraint(equalTo: card.topAnchor),
            cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        rail.onPick = { [weak self] id in
            self?.selectedID = id
            self?.reload(keepSelection: true)
        }
        rail.onQuiet = { [weak self] in
            self?.quietOpen.toggle()
            self?.reload(keepSelection: true)
        }

        let stack = NSStackView(views: [rail, verdict, card])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        rail.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
        verdict.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
        card.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
        card.setContentHuggingPriority(.defaultLow, for: .vertical)

        let root = NSView()
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -22),
        ])
        view = root
        if !chips.isEmpty {
            reload(keepSelection: selectedID != nil)
        }
    }

    func apply(chips: [Chip]) {
        self.chips = chips
        guard isViewLoaded else { return }
        reload(keepSelection: selectedID != nil)
    }

    private func reload(keepSelection: Bool) {
        UsageLog.prepare()
        let stored = UsageLog.stored()
        let listed = listedChips()
        let quiet = listed.filter { isQuiet($0, stored: stored) }
        let main = listed.filter { item in !quiet.contains(where: { $0.id == item.id }) }

        if !keepSelection || selectedID == nil || !listed.contains(where: { $0.id == selectedID }) {
            selectedID = main.first?.id ?? listed.first?.id
        }

        rail.set(
            main: main.map { ($0.id, railTitle($0, stored: stored)) },
            quiet: quiet.map { ($0.id, railTitle($0, stored: stored)) },
            selectedID: selectedID,
            quietOpen: quietOpen
        )

        guard let selectedID, let item = listed.first(where: { $0.id == selectedID }) else {
            verdict.stringValue = "The log starts with the next poll. This page draws the last 7 days."
            titleLabel.stringValue = ""
            liveLabel.stringValue = ""
            legend.items = []
            graph.plot = UsagePlot(runs: [], xMarks: [])
            shareButton.isHidden = true
            return
        }

        let chip = chip(for: item, stored: stored)
        let points = stored[item.id]?.points ?? []
        verdict.stringValue = UsageInsight.line(chip: chip, samples: points)
        titleLabel.stringValue = item.label
        liveLabel.stringValue = liveText(chip)
        if ChipLayout.isSession(chip) {
            let nowT = Date().timeIntervalSince1970
            let week = points.filter { nowT - $0.t <= UsageLog.horizon }
            graph.plot = UsagePlot.sessionWindows(week)
        } else {
            graph.plot = UsagePlot.billingWindow(points, chip: chip)
        }
        legend.items = graph.plot.legend
        shareButton.isHidden = false
    }

    @objc private func shareClicked() {
        guard let image = InsightsShare.image(
            title: titleLabel.stringValue,
            live: liveLabel.stringValue,
            verdict: verdict.stringValue,
            plot: graph.plot
        ) else { return }
        InsightsShare.present(image, from: shareButton)
    }

    private func liveText(_ chip: Chip) -> String {
        let used = Chip.shownPercent(chip.percent)
        if let remaining = chip.remaining, remaining > 0 {
            return "\(used)% · \(LeftoverBanner.time(remaining)) left"
        }
        return "\(used)%"
    }

    private func listedChips() -> [(id: String, label: String)] {
        let visible = chips.filter {
            ChipPreferences.isVisible($0.id) && !Chip.heldOffStrip($0.id, among: chips)
        }
        let ordered = ChipLayout.ordered(visible)
        var items: [(id: String, label: String)] = []
        var seen = Set<String>()
        for chip in ordered where seen.insert(chip.id).inserted {
            items.append((chip.id, chip.label))
        }
        for chip in chips where seen.insert(chip.id).inserted {
            items.append((chip.id, chip.label))
        }
        return items
    }

    private func railTitle(_ item: (id: String, label: String), stored: [String: UsageLog.Series]) -> String {
        let percent = chips.first { $0.id == item.id }?.percent
            ?? stored[item.id]?.points.last?.p
            ?? 0
        return "\(item.label)  \(Chip.shownPercent(percent))%"
    }

    private func isQuiet(_ item: (id: String, label: String), stored: [String: UsageLog.Series]) -> Bool {
        let chip = chips.first { $0.id == item.id }
        let nowT = Date().timeIntervalSince1970
        let recent = stored[item.id]?.points.filter { nowT - $0.t <= UsageLog.horizon } ?? []
        let peak = recent.map(\.p).max() ?? chip?.percent ?? 0
        let now = chip?.percent ?? stored[item.id]?.points.last?.p ?? 0
        return Chip.shownPercent(now) == 0 && peak < 2
    }

    private func chip(for item: (id: String, label: String), stored: [String: UsageLog.Series]) -> Chip {
        if let live = chips.first(where: { $0.id == item.id }) { return live }
        let last = stored[item.id]?.points.last
        let reset = last?.r.map { Date(timeIntervalSince1970: $0) }
        return Chip(
            id: item.id,
            label: item.label,
            percent: last?.p ?? 0,
            resetAt: reset,
            windowSeconds: nil
        )
    }
}

private final class InsightsRail: NSView {
    var onPick: (String) -> Void = { _ in }
    var onQuiet: () -> Void = {}

    private var main: [(id: String, title: String)] = []
    private var quiet: [(id: String, title: String)] = []
    private var selectedID: String?
    private var quietOpen = false
    private var lastHeight: CGFloat = 0

    override var isFlipped: Bool { true }

    func set(
        main: [(id: String, title: String)],
        quiet: [(id: String, title: String)],
        selectedID: String?,
        quietOpen: Bool
    ) {
        self.main = main
        self.quiet = quiet
        self.selectedID = selectedID
        self.quietOpen = quietOpen
        rebuild()
    }

    private func rebuild() {
        subviews.forEach { $0.removeFromSuperview() }
        func addChip(_ id: String, _ title: String) {
            let button = CapsuleButton(title: title)
            button.identifier = NSUserInterfaceItemIdentifier(id)
            button.isOn = id == selectedID
            button.target = self
            button.action = #selector(picked(_:))
            addSubview(button)
        }
        for item in main {
            addChip(item.id, item.title)
        }
        let quietControl = CapsuleButton(title: quiet.isEmpty ? "Quiet" : "Quiet \(quiet.count)")
        quietControl.isOn = quietOpen
        quietControl.target = self
        quietControl.action = #selector(quietPicked)
        addSubview(quietControl)
        if quietOpen {
            for item in quiet {
                addChip(item.id, item.title)
            }
        }
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    @objc private func picked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        onPick(id)
    }

    @objc private func quietPicked() {
        onQuiet()
    }

    override func layout() {
        let width = bounds.width
        guard width > 1 else { return }
        let gap: CGFloat = 8
        let height: CGFloat = 30
        var x: CGFloat = 0
        var y: CGFloat = 0
        for view in subviews {
            var pillWidth = view.intrinsicContentSize.width
            pillWidth = min(pillWidth, width)
            if x > 0, x + pillWidth > width {
                x = 0
                y += height + gap
            }
            view.frame = NSRect(x: x, y: y, width: pillWidth, height: height)
            x += pillWidth + gap
        }
        let needed = subviews.isEmpty ? 0 : y + height
        if abs(needed - lastHeight) > 0.5 {
            lastHeight = needed
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: max(lastHeight, 30))
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = abs(newSize.width - bounds.width) > 0.5
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }
}

final class InsightsLegend: NSView {
    var items: [UsagePlot.LegendItem] = [] {
        didSet { rebuild() }
    }

    private var lastHeight: CGFloat = 0

    override var isFlipped: Bool { true }

    private func rebuild() {
        subviews.forEach { $0.removeFromSuperview() }
        for item in items {
            addSubview(LegendKey(item: item))
        }
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    override func layout() {
        let width = bounds.width
        guard width > 1 else { return }
        let gapX: CGFloat = 14
        let gapY: CGFloat = 6
        let height: CGFloat = 16
        var x: CGFloat = 0
        var y: CGFloat = 0
        for view in subviews {
            var keyWidth = view.intrinsicContentSize.width
            keyWidth = min(keyWidth, width)
            if x > 0, x + keyWidth > width {
                x = 0
                y += height + gapY
            }
            view.frame = NSRect(x: x, y: y, width: keyWidth, height: height)
            x += keyWidth + gapX
        }
        let needed = subviews.isEmpty ? 0 : y + height
        if abs(needed - lastHeight) > 0.5 {
            lastHeight = needed
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: items.isEmpty ? 0 : max(lastHeight, 16))
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = abs(newSize.width - bounds.width) > 0.5
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }
}

private final class LegendKey: NSView {
    private let item: UsagePlot.LegendItem

    init(item: UsagePlot.LegendItem) {
        self.item = item
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        let text = (item.title as NSString).size(withAttributes: attrs)
        return NSSize(width: 16 + 6 + text.width, height: 16)
    }

    override func draw(_ dirtyRect: NSRect) {
        let swatch = NSRect(x: 0, y: 6.5, width: 16, height: 3)
        let path = NSBezierPath(roundedRect: swatch, xRadius: 1.5, yRadius: 1.5)
        if item.dashed {
            item.color.setStroke()
            path.lineWidth = item.strong ? 2 : 1.5
            path.setLineDash([3, 2], count: 2, phase: 0)
            path.stroke()
        } else {
            item.color.setFill()
            path.fill()
        }
        let textOrigin = NSPoint(x: 22, y: 1)
        (item.title as NSString).draw(at: textOrigin, withAttributes: attrs)
    }

    private var attrs: [NSAttributedString.Key: Any] {
        [
            .font: NSFont.systemFont(ofSize: 11, weight: item.strong ? .semibold : .medium),
            .foregroundColor: item.strong ? NSColor.labelColor : NSColor.secondaryLabelColor,
        ]
    }
}

struct UsagePlot {
    struct LegendItem {
        var color: NSColor
        var title: String
        var dashed: Bool = false
        var strong: Bool = false
    }

    struct Run {
        enum Style {
            case line
            case guide
            case projection
        }

        var points: [(x: CGFloat, y: CGFloat)]
        var emphasis: CGFloat
        var tint: Int?
        var style: Style = .line
    }

    static func color(tint: Int?) -> NSColor {
        guard let tint else { return .systemBlue }
        let colors: [NSColor] = [
            .systemBlue, .systemOrange, .systemGreen, .systemPink,
            .systemTeal, .systemPurple, .systemCyan, .systemRed,
        ]
        let count = colors.count
        let index = ((tint % count) + count) % count
        return colors[index]
    }

    static let day: TimeInterval = 24 * 3600

    var runs: [Run]
    var xMarks: [(x: CGFloat, title: String)]
    var nowX: CGFloat? = nil
    var legend: [LegendItem] = []

    /// Last few 5h sittings, lined up from the start of each window.
    /// Codex slides its reset while idle; those samples are not one sitting.
    static func sessionWindows(_ samples: [UsageLog.Sample], now: Date = Date()) -> UsagePlot {
        let length: TimeInterval = 5 * 3600
        let sittings = overlaySittings(samples)
        let recent = Array(sittings.suffix(8))
        var plot = UsagePlot(
            runs: [
                Run(points: [(0, 0), (1, 1)], emphasis: 1, tint: nil, style: .guide),
            ],
            xMarks: [(0, "0h"), (0.5, "2.5h"), (1, "5h")]
        )
        var keys: [LegendItem] = []
        for (index, run) in recent.enumerated() {
            let newest = index == recent.count - 1
            var points: [(x: CGFloat, y: CGFloat)] = []
            for sample in run {
                guard let reset = sample.r else { continue }
                let into = (length - (reset - sample.t)) / length
                guard into > -0.05, into < 1.15 else { continue }
                points.append((x: CGFloat(into), y: CGFloat(min(max(sample.p, 0), 100) / 100)))
            }
            guard !points.isEmpty else { continue }
            plot.runs.append(Run(points: points, emphasis: newest ? 1 : 0.4, tint: index))
            keys.append(LegendItem(
                color: color(tint: index),
                title: sittingTitle(run, length: length, newest: newest, now: now),
                strong: newest
            ))
        }
        plot.legend = keys.reversed() + [
            LegendItem(color: .secondaryLabelColor, title: "Even burn", dashed: true),
        ]
        return plot
    }

    /// Samples that share a reset (a minute or two of Codex slide). A stamp
    /// that walks forward while idle is the next window, not the same sitting.
    private static func overlaySittings(_ samples: [UsageLog.Sample]) -> [[UsageLog.Sample]] {
        let ordered = samples.sorted { $0.t < $1.t }
        var groups: [[UsageLog.Sample]] = []
        for sample in ordered {
            if var last = groups.last, overlaySame(last.last?.r, sample.r) {
                last.append(sample)
                groups[groups.count - 1] = last
            } else {
                groups.append([sample])
            }
        }
        guard let current = groups.last else { return [] }
        return groups.filter { run in
            run.last?.t == current.last?.t || (run.map(\.p).max() ?? 0) >= 2
        }
    }

    private static func overlaySame(_ older: TimeInterval?, _ newer: TimeInterval?) -> Bool {
        switch (older, newer) {
        case (nil, nil):
            return true
        case let (a?, b?):
            return abs(a - b) <= LeftoverBanner.sameWindow
        default:
            return false
        }
    }

    private static func sittingTitle(
        _ run: [UsageLog.Sample],
        length: TimeInterval,
        newest: Bool,
        now: Date
    ) -> String {
        let reset = run.compactMap(\.r).max() ?? run.last?.t ?? now.timeIntervalSince1970
        let start = Date(timeIntervalSince1970: reset - length)
        let when = sittingWhen(start, now: now)
        if newest { return "This sitting · \(when)" }
        return when
    }

    private static func sittingWhen(_ date: Date, now: Date) -> String {
        let clock = DateFormatter()
        clock.setLocalizedDateFormatFromTemplate("j:mm")
        let time = clock.string(from: date)
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if calendar.isDateInYesterday(date) { return "Yesterday \(time)" }
        let day = DateFormatter()
        day.setLocalizedDateFormatFromTemplate("EEE")
        return "\(day.string(from: date)) \(time)"
    }

    /// One billing window, now on the right of elapsed time, projection to the reset.
    static func billingWindow(_ samples: [UsageLog.Sample], chip: Chip, now: Date = Date()) -> UsagePlot {
        let window = chip.windowSeconds
            ?? (chip.id == LeftoverBanner.grokBotID ? 7 * 24 * 3600 : UsageLog.horizon)
        let nowT = now.timeIntervalSince1970
        let resetT = chip.resetAt?.timeIntervalSince1970 ?? (samples.last?.r ?? (nowT + window))
        let start = resetT - window
        let span = max(resetT - start, 1)
        let marks = window <= 8 * day
            ? dayMarks(start: start, end: resetT)
            : dayMarks(start: start, end: resetT)
        var plot = UsagePlot(
            runs: [
                Run(points: [(0, 0), (1, 1)], emphasis: 1, tint: nil, style: .guide),
            ],
            xMarks: marks,
            nowX: CGFloat((nowT - start) / span)
        )
        let visible = samples.filter { $0.t >= start - 60 && $0.t <= resetT + 60 }
        if !visible.isEmpty {
            let points = visible.map { sample in
                (
                    x: CGFloat((sample.t - start) / span),
                    y: CGFloat(min(max(sample.p, 0), 100) / 100)
                )
            }
            plot.runs.append(Run(points: points, emphasis: 1, tint: nil))
            if let projection = projection(chip: chip, samples: samples, start: start, span: span, now: now) {
                plot.runs.append(Run(points: projection, emphasis: 1, tint: nil, style: .projection))
            }
        }
        plot.legend = [
            LegendItem(color: color(tint: nil), title: "This window", strong: true),
            LegendItem(color: .systemPink, title: "Pace to reset", dashed: true),
            LegendItem(color: .secondaryLabelColor, title: "Even window", dashed: true),
        ]
        return plot
    }

    private static func projection(
        chip: Chip,
        samples: [UsageLog.Sample],
        start: TimeInterval,
        span: TimeInterval,
        now: Date
    ) -> [(x: CGFloat, y: CGFloat)]? {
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
        let measured = nowT - oldest.t
        guard measured >= LeftoverBanner.grokBotMinSpan else { return nil }
        let used = min(max(chip.percent, 0), 100)
        let landed = min(max(used + ((used - oldest.p) / measured) * remaining, 0), 100)
        let x0 = CGFloat((nowT - start) / span)
        let y0 = CGFloat(used / 100)
        return [(x0, y0), (1, CGFloat(landed / 100))]
    }

    private static func dayMarks(start: TimeInterval, end: TimeInterval) -> [(x: CGFloat, title: String)] {
        var marks: [(x: CGFloat, title: String)] = []
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: Date(timeIntervalSince1970: start))
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EE")
        let span = end - start
        guard span > 0 else { return marks }
        let step = span > 10 * UsagePlot.day ? 5 : 1
        while day.timeIntervalSince1970 < end {
            let t = day.timeIntervalSince1970
            if t >= start {
                marks.append((x: CGFloat((t - start) / span), title: formatter.string(from: day)))
            }
            guard let next = calendar.date(byAdding: .day, value: step, to: day) else { break }
            day = next
        }
        return marks
    }
}

final class UsageGraphView: NSView {
    var plot = UsagePlot(runs: [], xMarks: []) {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let plotRect = bounds
        let left: CGFloat = 40
        let bottom: CGFloat = 20
        let top: CGFloat = 8
        let right: CGFloat = 10
        let area = NSRect(
            x: plotRect.minX + left,
            y: plotRect.minY + top,
            width: max(1, plotRect.width - left - right),
            height: max(1, plotRect.height - top - bottom)
        )

        func spot(_ point: (x: CGFloat, y: CGFloat)) -> NSPoint {
            NSPoint(
                x: area.minX + area.width * min(max(point.x, 0), 1),
                y: area.maxY - area.height * min(max(point.y, 0), 1)
            )
        }

        NSColor.quaternaryLabelColor.setStroke()
        for fraction in [0.0, 0.5, 1.0] as [CGFloat] {
            let y = area.maxY - area.height * fraction
            let line = NSBezierPath()
            line.move(to: NSPoint(x: area.minX, y: y))
            line.line(to: NSPoint(x: area.maxX, y: y))
            line.lineWidth = fraction == 1 ? 1 : 0.5
            line.stroke()
        }

        if let nowX = plot.nowX, nowX >= 0, nowX <= 1 {
            let x = area.minX + area.width * nowX
            let line = NSBezierPath()
            line.move(to: NSPoint(x: x, y: area.minY))
            line.line(to: NSPoint(x: x, y: area.maxY))
            line.lineWidth = 1
            NSColor.tertiaryLabelColor.setStroke()
            line.stroke()
        }

        let yAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        for (fraction, title) in [(1.0, "100%"), (0.5, "50%"), (0.0, "0%")] as [(CGFloat, String)] {
            let y = area.maxY - area.height * fraction
            (title as NSString).draw(at: NSPoint(x: 0, y: y - 6), withAttributes: yAttrs)
        }

        let xAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        for mark in plot.xMarks {
            let x = area.minX + area.width * min(max(mark.x, 0), 1)
            let title = mark.title as NSString
            let size = title.size(withAttributes: xAttrs)
            title.draw(at: NSPoint(x: x - size.width / 2, y: area.maxY + 4), withAttributes: xAttrs)
        }

        for run in plot.runs where run.style == .guide {
            stroke(run, spot: spot, dashed: [4, 4], width: 1.2, color: NSColor.secondaryLabelColor)
        }

        for run in plot.runs where run.style == .line {
            let color = UsagePlot.color(tint: run.tint)
            if run.emphasis > 0.9, run.points.count >= 2 {
                let fill = NSBezierPath()
                fill.move(to: spot(run.points[0]))
                for point in run.points.dropFirst() {
                    fill.line(to: spot(point))
                }
                var last = run.points[run.points.count - 1]
                last.y = 0
                fill.line(to: spot(last))
                var first = run.points[0]
                first.y = 0
                fill.line(to: spot(first))
                fill.close()
                color.withAlphaComponent(0.12).setFill()
                fill.fill()
            }
            stroke(run, spot: spot, dashed: [], width: run.emphasis > 0.9 ? 2.5 : 1.5, color: color)
            if run.points.count == 1 {
                let p = spot(run.points[0])
                color.withAlphaComponent(run.emphasis).setFill()
                NSBezierPath(ovalIn: NSRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)).fill()
            }
        }

        for run in plot.runs where run.style == .projection {
            stroke(run, spot: spot, dashed: [5, 4], width: 1.8, color: .systemPink)
        }
    }

    private func stroke(
        _ run: UsagePlot.Run,
        spot: ((x: CGFloat, y: CGFloat)) -> NSPoint,
        dashed: [CGFloat],
        width: CGFloat,
        color: NSColor
    ) {
        let path = NSBezierPath()
        var started = false
        for point in run.points {
            let p = spot(point)
            if started {
                path.line(to: p)
            } else {
                path.move(to: p)
                started = true
            }
        }
        color.withAlphaComponent(run.style == .line ? run.emphasis : 1).setStroke()
        path.lineWidth = width
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        if !dashed.isEmpty {
            path.setLineDash(dashed, count: dashed.count, phase: 0)
        }
        path.stroke()
    }
}
