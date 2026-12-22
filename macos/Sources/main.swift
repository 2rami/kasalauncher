import AppKit
import SwiftUI

/// 메뉴의 「앱과 기기…」가 여는 판 — 메뉴 막대 아래에 뜬다. 다른 곳을 누르거나 Esc 면 접힌다.
final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init(content: some View) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Theme.width, height: 300),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isMovable = false
        let host = NSHostingController(rootView: content)
        host.sizingOptions = [.preferredContentSize]
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = .clear
        contentViewController = host
    }

    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let launcher = Launcher()
    private let neighbors = Neighbors()
    private var statusItem: NSStatusItem!
    private var statusMenu: StatusMenu!
    private var panel: LauncherPanel!
    private var outsideClick: Any?
    private var badgeTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Mark.menuBarImage(badge: false)
        statusItem.button?.toolTip = Brand.shared.name
        panel = LauncherPanel(content: PanelView(launcher: launcher))
        statusMenu = StatusMenu(launcher: launcher, neighbors: neighbors) { [weak self] in
            // 메뉴가 다 접힌 뒤에 — 접히는 중에는 판이 초점을 못 쥔다.
            DispatchQueue.main.async { self?.show() }
        }
        statusItem.menu = statusMenu.menu

        badgeTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        if ProcessInfo.processInfo.environment["KASALAUNCHER_OPEN"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.show() }
        }
    }

    private func tick() {
        let state = launcher.state
        let badge = !state.updates.isEmpty
        statusItem.button?.image = Mark.menuBarImage(badge: badge)
        var tip = badge ? T("tooltip_updates", Brand.shared.name, "\(state.updates.count)") : Brand.shared.name
        if let shells = state.kasaterm_shells?.count, shells > 0, let kasaterm = state.apps.first(where: { $0.id == "kasaterm" }) {
            tip += "\n" + T("tooltip_shells", kasaterm.name, "\(shells)")
        }
        statusItem.button?.toolTip = tip
    }

    private func show() {
        guard !panel.isVisible, let button = statusItem.button, let window = button.window else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let size = panel.frame.size
        let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let x = min(max(anchor.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        panel.setFrameTopLeftPoint(NSPoint(x: x, y: anchor.minY - 6))
        panel.makeKeyAndOrderFront(nil)
        launcher.refreshIfStale()
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hide()
        }
        if ProcessInfo.processInfo.environment["KASALAUNCHER_OPEN"] == "1" {
            FileHandle.standardError.write("panel-window \(panel.windowNumber)\n".data(using: .utf8)!)
        }
    }

    private func hide() {
        panel.orderOut(nil)
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        outsideClick = nil
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
