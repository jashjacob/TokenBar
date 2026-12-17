import AppKit

/// One TokenBar window. Settings and Insights swap inside it.
@MainActor
enum AppWindows {
    enum Page {
        case settings
        case insights
    }

    private static var elevated = false
    private static var window: NSWindow?
    private static let owner = WindowOwner()
    private static var page: Page?

    static var isOpen: Bool { window?.isVisible == true }

    static func show(
        _ page: Page,
        content: NSViewController,
        title: String,
        size: NSSize,
        minSize: NSSize
    ) {
        let first = window == nil
        let win = window ?? makeWindow()
        window = win
        if self.page != page {
            win.title = title
            win.minSize = minSize
            win.contentViewController = content
            win.setContentSize(size)
            self.page = page
        }
        if first { win.center() }
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            elevated = true
        }
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    static func closed() {
        page = nil
        guard elevated else { return }
        NSApp.setActivationPolicy(.accessory)
        elevated = false
    }

    private static func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = owner
        return window
    }
}

private final class WindowOwner: NSObject, NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        AppWindows.closed()
    }
}

/// One chip at a time. The menu still owns the strip.
@MainActor
final class InsightsWindow: NSObject {
    static let shared = InsightsWindow()

    private let root = InsightsRootController()
    private var lastChips: [Chip] = []

    func update(chips: [Chip]) {
        lastChips = chips
        root.apply(chips: chips)
    }

    func showLast() {
        show(chips: lastChips)
    }

    func show(chips: [Chip]) {
        lastChips = chips
        root.preferredContentSize = NSSize(width: 880, height: 640)
        root.apply(chips: chips)
        AppWindows.show(
            .insights,
            content: root,
            title: "Insights",
            size: NSSize(width: 880, height: 640),
            minSize: NSSize(width: 720, height: 480)
        )
    }
}

@MainActor
private final class InsightsRootController: NSViewController {
    private let pane = InsightsPane()

    override func loadView() {
        let switcher = WindowSwitchBar(selected: .insights)
        switcher.onSettings = { SettingsWindow.shared.showLast() }
        let header = SettingsChrome.header(switcher: switcher)
        header.translatesAutoresizingMaskIntoConstraints = false
        pane.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(pane)

        let root = NSView()
        root.addSubview(header)
        root.addSubview(pane.view)
        let safe = root.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),

            pane.view.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
            pane.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            pane.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            pane.view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
    }

    func apply(chips: [Chip]) {
        pane.apply(chips: chips)
    }
}
