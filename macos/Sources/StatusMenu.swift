import AppKit
import ServiceManagement

/// 메뉴 막대 우산을 누르면 뜨는 메뉴. 맨 위가 카사텀의 백그라운드 상태이고, 펼치면 도는 세션이 이름으로 선다. 앱을 깔고
/// 채널을 고르고 로그인하는 일은 「앱과 기기…」가 여는 판(`PanelView`)이 한다.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    private let launcher: Launcher
    private let neighbors: Neighbors
    private let showPanel: () -> Void

    init(launcher: Launcher, neighbors: Neighbors, showPanel: @escaping () -> Void) {
        self.launcher = launcher
        self.neighbors = neighbors
        self.showPanel = showPanel
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        neighbors.refresh()
        launcher.refreshIfStale()
        menu.items = build()
    }

    private func build() -> [NSMenuItem] {
        let state = launcher.state
        var items: [NSMenuItem] = []
        if let kasaterm = state.apps.first(where: { $0.id == "kasaterm" && $0.path != nil }) {
            items += [kasatermItem(kasaterm, held: state.kasaterm_shells ?? []), .separator(), versions(kasaterm), .separator()]
        }
        let count = state.updates.count
        if count > 0 {
            let update = Action(T("install_updates", "\(count)")) { [launcher, showPanel] in
                launcher.installAll()
                showPanel()
            }
            update.isEnabled = !state.updates.contains { $0.busy }
            items.append(update)
        }
        let check = Action(T(state.checking ? "checking" : "check_updates")) { [launcher] in launcher.refresh() }
        check.isEnabled = !state.checking
        items += [check, Action(T("apps_and_devices"), run: showPanel)]
        if neighbors.petInstalled { items.append(petItem()) }
        items += [settingsItem(state), .separator(),
                  Action(T("quit_app", Brand.shared.name), key: "q") { NSApp.terminate(nil) }]
        return items
    }

    // MARK: 카사텀

    private func kasatermItem(_ kasaterm: AppItem, held: [String]) -> NSMenuItem {
        let running = neighbors.kasatermRunning
        let alive = running || !held.isEmpty
        let status = switch (running, held.count) {
        case (true, 0): T("app_running")
        case (true, let n): T("running_shells", "\(n)")
        case (false, 0): T("app_closed")
        case (false, let n): T("shells_outlive", "\(n)")
        }
        let item = NSMenuItem()
        let title = NSMutableAttributedString(string: kasaterm.name + "\n", attributes: [.font: NSFont.menuFont(ofSize: 14).bold])
        title.append(NSAttributedString(string: "● ", attributes: [
            .font: NSFont.menuFont(ofSize: 9), .baselineOffset: 1,
            .foregroundColor: alive ? Brand.shared.platformColor("good") : NSColor.tertiaryLabelColor]))
        title.append(NSAttributedString(string: status, attributes: [
            .font: NSFont.menuFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]))
        item.attributedTitle = title
        item.image = Self.sized(IconCache.bundled(kasaterm.id), 34)
        item.setAccessibilityLabel("\(kasaterm.name), \(status)")
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.items = sessionItems(kasaterm, running: running, held: held) + [
            Action(T("open_app", kasaterm.name)) { [launcher] in launcher.open(kasaterm) },
            Action(T("settings")) { [launcher] in launcher.openSettings(of: kasaterm) },
        ]
        if running {
            sub.items += [.separator(), Action(T("quit_app", kasaterm.name)) { [neighbors] in neighbors.quitKasaterm() }]
        }
        item.submenu = sub
        return item
    }

    private func sessionItems(_ kasaterm: AppItem, running: Bool, held: [String]) -> [NSMenuItem] {
        guard running || !held.isEmpty else { return [] }
        let book = SessionBook.read(running: running, held: held)
        var items: [NSMenuItem] = [.sectionHeader(title: T("sessions_here"))]
        items += book.here.map { sessionItem($0, kasaterm) }
        if book.here.isEmpty { items.append(quiet(T("no_sessions"))) }
        if book.plainShells > 0 { items.append(quiet(T("plain_shells", "\(book.plainShells)"))) }
        if !book.away.isEmpty {
            items.append(.sectionHeader(title: T("other_devices")))
            for (machine, sessions) in book.away {
                let device = NSMenuItem(title: machine, action: nil, keyEquivalent: "")
                device.badge = NSMenuItemBadge(count: sessions.count)
                let sub = NSMenu()
                sub.autoenablesItems = false
                sub.items = sessions.map { sessionItem($0, kasaterm) }
                device.submenu = sub
                items.append(device)
            }
        }
        return items + [.separator()]
    }

    private func sessionItem(_ session: Session, _ kasaterm: AppItem) -> NSMenuItem {
        let name = session.title.isEmpty ? session.folder : session.title
        let item = Action(name) { [launcher] in
            launcher.open(kasaterm)
            SessionBook.focus(session)
        }
        let line = NSMutableAttributedString()
        if !session.character.isEmpty {
            line.append(NSAttributedString(string: session.character + "  ", attributes: [.font: NSFont.menuFont(ofSize: 0).bold]))
        }
        line.append(NSAttributedString(string: Self.short(name), attributes: [.font: NSFont.menuFont(ofSize: 0)]))
        item.attributedTitle = line
        item.toolTip = session.folder.isEmpty ? name : "\(name)\n\(session.folder)"
        switch session.mood {
        case .working:
            item.image = Self.dot(Brand.shared.platformColor("good"))
            item.badge = NSMenuItemBadge(string: T("mood_working"))
        case .asking:
            item.image = Self.dot(Brand.shared.platformColor("warn"))
            item.badge = NSMenuItemBadge(string: T("mood_asking"))
        case .resting:
            item.image = Self.dot(.tertiaryLabelColor)
        }
        return item
    }

    // MARK: 나머지

    /// 카사텀과 런처의 버전. 누르면 문의할 때 붙일 수 있게 복사한다.
    private func versions(_ kasaterm: AppItem) -> NSMenuItem {
        let own = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let rows = [(kasaterm.name, kasaterm.installed ?? ""), (Brand.shared.name, own)]
        let item = Action("") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(rows.map { "\($0.0) \($0.1)" }.joined(separator: ", "), forType: .string)
        }
        let columns = NSMutableParagraphStyle()
        columns.tabStops = [NSTextTab(textAlignment: .left, location: 84)]
        columns.lineSpacing = 1
        let text = NSMutableAttributedString()
        for (i, row) in rows.enumerated() {
            text.append(NSAttributedString(string: row.0, attributes: [.foregroundColor: NSColor.secondaryLabelColor]))
            text.append(NSAttributedString(string: "\t" + row.1 + (i == 0 ? "\n" : ""), attributes: [.foregroundColor: NSColor.labelColor]))
        }
        text.addAttributes([.font: NSFont.menuFont(ofSize: 12), .paragraphStyle: columns], range: NSRange(location: 0, length: text.length))
        item.attributedTitle = text
        item.badge = NSMenuItemBadge(string: T("copy"))
        return item
    }

    private func petItem() -> NSMenuItem {
        let on = neighbors.petRunning
        let show = Action(T("pet_show")) { [neighbors] in neighbors.togglePetShown() }
        show.state = on && !neighbors.petHidden ? .on : .off
        let size = choices(T("pet_size"), Neighbors.sizes.map(\.key), chosen: neighbors.petSize) { [neighbors] in neighbors.setPetSize($0) }
        let voice = choices(T("pet_voice"), Neighbors.voices.map(\.key), chosen: neighbors.petVoice) { [neighbors] in neighbors.setPetVoice($0) }
        for item in [show, size, voice] { item.isEnabled = on }
        return folder(T("pet"), [Action(T(on ? "pet_quit" : "pet_start")) { [neighbors] in neighbors.togglePet() }, .separator(), show, size, voice])
    }

    private func settingsItem(_ state: LauncherState) -> NSMenuItem {
        let service = SMAppService.mainApp
        let login = Action(T("open_at_login")) {
            if service.status == .enabled { try? service.unregister() } else { try? service.register() }
        }
        login.state = service.status == .enabled ? .on : .off
        var items: [NSMenuItem] = [login]
        if let fleet = state.fleet, fleet.signedIn {
            items.append(Action(T("sign_out_of_named", Brand.shared.account, fleet.name)) { [launcher] in launcher.logout() })
        }
        items.append(.separator())
        items += LegalDocument.allCases.map { document in Action(document.title) { NSWorkspace.shared.open(document.url) } }
        return folder(T("launcher_settings"), items)
    }

    private func choices(_ title: String, _ keys: [String], chosen: Int, pick: @escaping (Int) -> Void) -> NSMenuItem {
        folder(title, keys.enumerated().map { i, key in
            let item = Action(T(key)) { pick(i) }
            item.state = i == chosen ? .on : .off
            return item
        })
    }

    private func folder(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.items = items
        item.submenu = sub
        return item
    }

    private func quiet(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private static func short(_ text: String, _ limit: Int = 32) -> String {
        text.count > limit ? text.prefix(limit).trimmingCharacters(in: .whitespaces) + "…" : text
    }

    private static func sized(_ image: NSImage?, _ side: CGFloat) -> NSImage? {
        let copy = image?.copy() as? NSImage
        copy?.size = NSSize(width: side, height: side)
        return copy
    }

    private static func dot(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 8, height: 8), flipped: false) { bounds in
            color.setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
    }
}

/// 누르면 그 일을 하는 메뉴 줄.
private final class Action: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, key: String = "", run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { run() }
}

private extension NSFont {
    var bold: NSFont { NSFontManager.shared.convert(self, toHaveTrait: .boldFontMask) }
}
