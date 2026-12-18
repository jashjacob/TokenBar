import AppKit

/// A dark card of the chip on screen, for the share sheet.
enum InsightsShare {
    private static let width: CGFloat = 1080
    private static let height: CGFloat = 700
    private static let scale: CGFloat = 2

    static func image(title: String, live: String, verdict: String, plot: UsagePlot) -> NSImage? {
        let card = ShareCard(title: title, live: live, verdict: verdict, plot: plot)
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(
            contentRect: frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = card
        card.frame = frame
        card.layoutSubtreeIfNeeded()
        card.displayIfNeeded()

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(width * scale),
            pixelsHigh: Int(height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            window.contentView = nil
            return nil
        }
        rep.size = NSSize(width: width, height: height)
        card.cacheDisplay(in: card.bounds, to: rep)
        window.contentView = nil

        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(rep)
        return image
    }

    static func present(_ image: NSImage, from view: NSView) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        let picker = NSSharingServicePicker(items: [image])
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }
}

private final class ShareCard: NSView {
    private let graph = UsageGraphView()
    private let legend = InsightsLegend()

    init(title: String, live: String, verdict: String, plot: UsagePlot) {
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true

        let logo = NSImageView()
        logo.image = StripBotView.logoImage(size: 64)
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            logo.widthAnchor.constraint(equalToConstant: 28),
            logo.heightAnchor.constraint(equalToConstant: 28),
        ])

        let brand = NSTextField(labelWithString: "TokenBar")
        brand.font = .systemFont(ofSize: 15, weight: .semibold)
        brand.textColor = .labelColor

        let liveLabel = NSTextField(labelWithString: live)
        liveLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        liveLabel.textColor = .secondaryLabelColor
        liveLabel.alignment = .right

        let header = NSStackView(views: [logo, brand, NSView(), liveLabel])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 10

        let line = NSTextField(wrappingLabelWithString: verdict)
        line.font = .systemFont(ofSize: 22, weight: .medium)
        line.textColor = .labelColor
        line.preferredMaxLayoutWidth = 1000

        let chip = NSTextField(labelWithString: title)
        chip.font = .systemFont(ofSize: 13, weight: .semibold)
        chip.textColor = .labelColor

        graph.plot = plot
        graph.translatesAutoresizingMaskIntoConstraints = false
        graph.setContentHuggingPriority(.defaultLow, for: .vertical)

        legend.items = plot.legend
        legend.translatesAutoresizingMaskIntoConstraints = false

        let footer = NSTextField(labelWithString: "TokenBar")
        footer.font = .systemFont(ofSize: 11, weight: .medium)
        footer.textColor = .tertiaryLabelColor

        let stack = NSStackView(views: [header, line, chip, graph, legend, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 28),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -32),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24),
            header.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
            graph.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
            graph.heightAnchor.constraint(greaterThanOrEqualToConstant: 420),
            legend.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func updateLayer() {
        layer?.backgroundColor = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.118, alpha: 1).cgColor
        layer?.cornerRadius = 18
    }

    override var wantsUpdateLayer: Bool { true }
}
