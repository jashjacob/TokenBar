import AppKit

/// Raise the app while a TokenBar window is up, then go back to the menu extra.
@MainActor
enum AppWindows {
    private static var elevated = false

    static func present(_ window: NSWindow) {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            elevated = true
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    static func dismissIfIdle() {
        if SettingsWindow.shared.isOpen || InsightsWindow.shared.isOpen { return }
        guard elevated else { return }
        NSApp.setActivationPolicy(.accessory)
        elevated = false
    }
}

/// One chip at a time. The menu still owns the strip.
@MainActor
final class InsightsWindow: NSObject, NSWindowDelegate {
    static let shared = InsightsWindow()

    private var window: NSWindow?
    private let root = InsightsRootController()
    private var visible = false
    private var lastChips: [Chip] = []

    var isOpen: Bool { visible }

    func update(chips: [Chip]) {
        lastChips = chips
        root.apply(chips: chips)
    }

    func showLast() {
        show(chips: lastChips)
    }

    func show(chips: [Chip]) {
        lastChips = chips
        if window == nil {
            window = makeWindow()
            window?.center()
        }
        visible = true
        root.apply(chips: chips)
        AppWindows.present(window!)
    }

    func windowWillClose(_ notification: Notification) {
        visible = false
        AppWindows.dismissIfIdle()
    }

    private func makeWindow() -> NSWindow {
        root.preferredContentSize = NSSize(width: 880, height: 640)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Insights"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 720, height: 480)
        window.contentViewController = root
        window.setContentSize(NSSize(width: 880, height: 640))
        window.isReleasedWhenClosed = false
        window.delegate = self
        return window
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
