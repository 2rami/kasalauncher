import AppKit
import ServiceManagement

/// 메뉴 막대 우산을 누르면 뜨는 메뉴. 맨 위가 카사텀의 백그라운드 상태이고, 펼치면 도는 세션이 캐릭터의 몸짓과 함께 선다. 그
/// 아래로 깔린 카사 앱이 한 줄씩 선다. 앱을 깔고 채널을 고르고 로그인하는 일은 「앱과 기기…」가 여는 판(`PanelView`)이 한다.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    private let launcher: Launcher
    private let neighbors: Neighbors
    private let showPanel: () -> Void
    private let stage = Stage()

    init(launcher: Launcher, neighbors: Neighbors, showPanel: @escaping () -> Void) {
        self.launcher = launcher
        self.neighbors = neighbors
        self.showPanel = showPanel
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        neighbors.refresh()
        launcher.refreshIfStale()
        stage.clear()
        menu.items = build()
    }

    func menuWillOpen(_ menu: NSMenu) { if menu === self.menu { stage.start() } }
    func menuDidClose(_ menu: NSMenu) { if menu === self.menu { stage.stop() } }

    /// 고른 줄은 바탕이 강조색으로 차서 색 글씨가 묻힌다. 시스템이 뒤집어 주는 보통 글씨로 바꾼다.
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        for case let row as SessionRow in menu.items { row.attributedTitle = row === item ? row.plain : row.tinted }
    }

    private func build() -> [NSMenuItem] {
        let state = launcher.state
        var items: [NSMenuItem] = []
        let installed = state.apps.filter { $0.path != nil }
        let kasaterm = installed.first { $0.id == "kasaterm" }
        if let kasaterm { items += [kasatermItem(kasaterm, held: state.kasaterm_shells ?? []), .separator()] }
        let others = installed.filter { $0.id != "kasaterm" }.map(appItem)
        if !others.isEmpty { items += others + [.separator()] }
        if let kasaterm { items += [versions(kasaterm), .separator()] }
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
        items += [settingsItem(state), .separator(),
                  Action(T("quit_app", Brand.shared.name), key: "q") { NSApp.terminate(nil) }]
        return items
    }

    // MARK: 카사텀

    private func kasatermItem(_ kasaterm: AppItem, held: [String]) -> NSMenuItem {
        let running = neighbors.kasatermRunning
        let alive = running || !held.isEmpty
        let book = alive ? SessionBook.read(running: running, held: held) : SessionBook()
        var status = switch (running, held.count) {
        case (true, 0): T("app_running")
        case (true, let n): T("running_shells", "\(n)")
        case (false, 0): T("app_closed")
        case (false, let n): T("shells_outlive", "\(n)")
        }
        if book.working > 0 { status += " · " + T("count_working", "\(book.working)") }
        let item = NSMenuItem()
        item.attributedTitle = Self.twoLines(
            NSAttributedString(string: kasaterm.name, attributes: [.font: NSFont.menuFont(ofSize: 14).bold]),
            status, dot: alive ? Brand.shared.platformColor("good") : .tertiaryLabelColor)
        item.image = Self.sized(IconCache.bundled(kasaterm.id), 34)
        item.setAccessibilityLabel("\(kasaterm.name), \(status)")
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.delegate = self
        sub.items = (alive ? sessionItems(kasaterm, book) : []) + [
            Action(T("open_app", kasaterm.name)) { [launcher] in launcher.open(kasaterm) },
            Action(T("settings")) { [launcher] in launcher.openSettings(of: kasaterm) },
        ]
        if running {
            sub.items += [.separator(), Action(T("quit_app", kasaterm.name)) { [neighbors] in neighbors.quitKasaterm() }]
        }
        item.submenu = sub
        return item
    }

    private func sessionItems(_ kasaterm: AppItem, _ book: SessionBook) -> [NSMenuItem] {
        let icons = DeviceIcons()
        let characters = Kasaterm.settings()["character_appearance"] as? Bool ?? true
        func rows(_ sessions: [Session]) -> [NSMenuItem] { sessions.map { sessionItem($0, kasaterm, characters: characters) } }
        let here = NSMenuItem.sectionHeader(title: T("sessions_here"))
        here.image = icons.icon(Host.current().localizedName ?? "")
        var items = [here] + rows(book.here)
        if book.here.isEmpty { items.append(quiet(T("no_sessions"))) }
        if book.plainShells > 0 { items.append(quiet(T("plain_shells", "\(book.plainShells)"))) }
        if !book.away.isEmpty {
            items += [.separator(), .sectionHeader(title: T("other_devices"))]
            items += book.away.map { device in
                let working = device.sessions.filter { $0.mood == .working }.count
                var status = T(device.online ? "no_sessions" : "offline")
                if device.online, !device.sessions.isEmpty { status = T("count_sessions", "\(device.sessions.count)") }
                if device.online, working > 0 { status += " · " + T("count_working", "\(working)") }
                let item = device.online && !device.sessions.isEmpty ? folder(device.name, rows(device.sessions)) : quiet(device.name)
                item.image = icons.icon(device.name)
                item.attributedTitle = Self.twoLines(NSAttributedString(string: device.name, attributes: [.font: NSFont.menuFont(ofSize: 0)]), status)
                return item
            }
        }
        return items + [.separator()]
    }

    private func sessionItem(_ session: Session, _ kasaterm: AppItem, characters: Bool) -> NSMenuItem {
        let name = session.title.isEmpty ? session.folder : session.title
        let (pose, color, word): (Pose, NSColor?, String) = switch session.mood {
        case .working: (.walk, Brand.shared.platformColor("good"), T("mood_working"))
        case .asking: (.wave, Brand.shared.platformColor("warn"), T("mood_asking"))
        case .done: (.cheer, nil, T("mood_done"))
        case .resting: (.idle, nil, T("mood_resting"))
        }
        var status = word
        if session.mood == .working, session.busySeconds >= 60 { status += " · " + T("minutes", "\(session.busySeconds / 60)") }
        if !session.background.isEmpty { status += " · " + T("background_tasks", "\(session.background.count)") }
        let line = NSMutableAttributedString()
        if characters, !session.character.isEmpty {
            line.append(NSAttributedString(string: session.character + "  ", attributes: [.font: NSFont.menuFont(ofSize: 0).bold]))
        }
        line.append(NSAttributedString(string: Self.short(name), attributes: [.font: NSFont.menuFont(ofSize: 0)]))
        let item = SessionRow(tinted: Self.twoLines(line, status, color: color), plain: Self.twoLines(line, status)) { [launcher] in
            launcher.open(kasaterm)
            SessionBook.focus(session)
        }
        item.toolTip = ([name, session.folder] + session.background).filter { !$0.isEmpty }.joined(separator: "\n")
        item.image = Self.dot(color ?? .tertiaryLabelColor, in: characters ? SpriteBook.size : NSSize(width: 8, height: 8))
        if characters, !session.slug.isEmpty { stage.add(item, slug: session.slug, pose: pose) }
        return item
    }

    // MARK: 다른 앱

    /// 누르면 그 앱을 연다. 도는 앱은 아이콘 귀퉁이에 점이 선다. 카사펫은 켜고 끄고 크기를 고르는 칸이 붙는다.
    private func appItem(_ app: AppItem) -> NSMenuItem {
        let running = app.path.map(neighbors.running) ?? false
        let item = app.id == "kasapet" ? petItem(app.name) : Action(app.name) { [launcher] in launcher.open(app) }
        if let icon = IconCache.bundled(app.id) ?? app.path.flatMap({ IconCache.icon(for: $0) }) { item.image = Self.badged(icon, 22, running: running) }
        if app.status == .update_available { item.badge = NSMenuItemBadge(string: T("update")) }
        item.toolTip = running ? T("app_running") : nil
        item.setAccessibilityLabel(running ? "\(app.name), \(T("app_running"))" : app.name)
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

    private func petItem(_ name: String) -> NSMenuItem {
        let on = neighbors.petRunning
        let show = Action(T("pet_show")) { [neighbors] in neighbors.togglePetShown() }
        show.state = on && !neighbors.petHidden ? .on : .off
        let size = choices(T("pet_size"), Neighbors.sizes.map(\.key), chosen: neighbors.petSize) { [neighbors] in neighbors.setPetSize($0) }
        let voice = choices(T("pet_voice"), Neighbors.voices.map(\.key), chosen: neighbors.petVoice) { [neighbors] in neighbors.setPetVoice($0) }
        for item in [show, size, voice] { item.isEnabled = on }
        return folder(name, [Action(T(on ? "pet_quit" : "pet_start")) { [neighbors] in neighbors.togglePet() }, .separator(), show, size, voice])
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
        sub.delegate = self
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

    /// 아이콘 귀퉁이의 도는 표시 — 둘레를 비워 그림과 붙지 않게 한다.
    private static func badged(_ icon: NSImage, _ side: CGFloat, running: Bool) -> NSImage {
        NSImage(size: NSSize(width: side, height: side), flipped: false) { bounds in
            icon.draw(in: bounds)
            guard running, let ctx = NSGraphicsContext.current?.cgContext else { return true }
            let dot = CGRect(x: bounds.maxX - 7, y: 0, width: 7, height: 7)
            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: dot.insetBy(dx: -1.5, dy: -1.5))
            ctx.setBlendMode(.normal)
            ctx.setFillColor(Brand.shared.platformColor("good").cgColor)
            ctx.fillEllipse(in: dot)
            return true
        }
    }

    /// 이름 아래에 작은 글씨로 상태를 단 줄.
    private static func twoLines(_ title: NSAttributedString, _ status: String, color: NSColor? = nil, dot: NSColor? = nil) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: title)
        text.append(NSAttributedString(string: "\n"))
        if let dot {
            text.append(NSAttributedString(string: "● ", attributes: [
                .font: NSFont.menuFont(ofSize: 9), .baselineOffset: 1, .foregroundColor: dot]))
        }
        text.append(NSAttributedString(string: status, attributes: [
            .font: NSFont.menuFont(ofSize: 11), .foregroundColor: color ?? .secondaryLabelColor]))
        return text
    }

    /// 캐릭터 그림이 없는 줄의 상태 점. 그림이 있는 줄과 이름이 나란하게 같은 크기의 자리에 놓는다.
    private static func dot(_ color: NSColor, in size: NSSize) -> NSImage {
        NSImage(size: size, flipped: false) { bounds in
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: bounds.midX - 3.5, y: bounds.midY - 3.5, width: 7, height: 7)).fill()
            return true
        }
    }
}

/// 누르면 그 일을 하는 메뉴 줄.
private class Action: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, key: String = "", run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { run() }
}

/// 상태를 색으로 말하는 세션 줄.
private final class SessionRow: Action {
    let tinted: NSAttributedString
    let plain: NSAttributedString

    init(tinted: NSAttributedString, plain: NSAttributedString, run: @escaping () -> Void) {
        self.tinted = tinted
        self.plain = plain
        super.init("", run: run)
        attributedTitle = tinted
    }
}

private extension NSFont {
    var bold: NSFont { NSFontManager.shared.convert(self, toHaveTrait: .boldFontMask) }
}
