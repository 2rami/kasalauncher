import AppKit

/// 카사텀에서 도는 세션 하나.
struct Session {
    /// 급한 순서 — 목록도 이 순서로 선다.
    enum Mood: Int { case asking, working, done, resting }

    let surface: String
    let character: String
    /// 캐릭터 그림의 이름. 모르면 비었다.
    let slug: String
    let title: String
    let folder: String
    var mood = Mood.resting
    /// 일을 시작한 지 몇 초.
    var busySeconds = 0
    /// 답을 마친 뒤에도 뒤에서 도는 명령과 하위 에이전트.
    var background: [String] = []
}

/// 다른 기기와 거기서 도는 세션.
struct SessionDevice {
    let name: String
    let online: Bool
    let sessions: [Session]
}

/// 카사텀이 백그라운드에서 무엇을 돌리는지 — 앱이 켜져 있으면 앱에게 묻고(`/board` 는 이 맥, `/machines` 는 다른 기기), 꺼져
/// 있으면 마지막으로 저장한 `session.json` 에서 아직 살아 있는 셸의 칸을 읽는다. 메뉴를 열 때마다 새로 읽는다.
@MainActor
struct SessionBook {
    /// 이 맥의 세션.
    var here: [Session] = []
    /// 다른 기기 — 이름순.
    var away: [SessionDevice] = []
    /// 이름 있는 세션이 아닌, 그냥 도는 셸.
    var plainShells = 0

    /// 캐릭터 이름 → 그림 이름. `/board` 와 `session.json` 에는 이름만 있다. 카사텀이 꺼진 뒤에도 쓰게 마지막 답을 쥔다.
    private static var slugs: [String: String] = [:]

    var working: Int { here.filter { $0.mood == .working }.count }

    static func read(running: Bool, held: [String]) -> SessionBook {
        let answers = running ? Kasaterm.ask(["board", "machines", "settings/characters"]) : [nil, nil, nil]
        if let roster = answers[2]?["roster"] as? [[String: Any]] {
            slugs = Dictionary(roster.map { (text($0, "name"), text($0, "slug")) }, uniquingKeysWith: { first, _ in first })
        }
        let saved = savedPanes().filter { held.contains($0.held) }
        var book = SessionBook()
        if let rows = answers[0]?["board"] as? [[String: Any]] {
            book.here = urgentFirst(rows.filter { text($0, "machine").isEmpty }.map { row in
                session(row, surface: text(row, "surface_id"), character: text(row, "character"), slug: slugs[text(row, "character")] ?? "")
            })
            let shown = Set(book.here.map(\.surface))
            book.plainShells = held.count - saved.filter { shown.contains($0.session.surface) }.count
        } else {
            let agents = saved.filter(\.agent)
            book.here = agents.map(\.session)
            book.plainShells = held.count - agents.count
        }
        book.away = (answers[1]?["machines"] as? [[String: Any]] ?? []).map(device)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return book
    }

    /// 카사텀을 앞으로 올린 뒤 그 칸을 고른다.
    static func focus(_ session: Session) { Kasaterm.post("focus", ["surface": session.surface]) }

    /// 그 기기에 떠 있는 거울은 원래 기기 밑에 이미 선다.
    private static func device(_ machine: [String: Any]) -> SessionDevice {
        let name = text(machine, "label")
        let panes = (machine["panes"] as? [[String: Any]] ?? []).filter {
            !text($0, "harness").isEmpty && text($0, "mirror_of").isEmpty && $0["closed"] as? Bool != true
        }
        return SessionDevice(name: name, online: machine["online"] as? Bool ?? false, sessions: urgentFirst(panes.map { pane in
            session(pane, surface: "\(name):\(text(pane, "id"))", character: text(pane, "name"), slug: text(pane, "slug"))
        }))
    }

    private static func session(_ row: [String: Any], surface: String, character: String, slug: String) -> Session {
        let tasks = (row["background"] as? [Any] ?? []) + (row["subagents"] as? [Any] ?? [])
        return Session(surface: surface, character: character, slug: slug, title: plain(text(row, "title")), folder: folder(text(row, "cwd")),
                       mood: mood(row), busySeconds: row["busy_secs"] as? Int ?? 0, background: tasks.map { $0 as? String ?? "" })
    }

    /// 사람을 부르거나 일하는 세션이 위로 온다. 나머지는 카사텀의 순서 그대로다.
    private static func urgentFirst(_ sessions: [Session]) -> [Session] {
        func rank(_ s: Session) -> Int { s.mood.rawValue * 2 + (s.background.isEmpty ? 1 : 0) }
        return sessions.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// 할 말이 끝나 다음 지시를 기다리는 것(`idle`)은 답을 기다리는 것이 아니다. 끝냈다는 보고는 반 시간만 만세로 보인다.
    private static func mood(_ row: [String: Any]) -> Session.Mood {
        let status = text(row, "status"), attention = text(row, "attention_kind")
        if status == "working" { return .working }
        if !attention.isEmpty && attention != "idle" || ["attention", "blocked"].contains(status) { return .asking }
        if text(row, "done_outcome") == "succeeded", let ago = row["done_ago_secs"] as? Int, ago < 1800 { return .done }
        return .resting
    }

    private struct SavedPane {
        let held: String
        let agent: Bool
        let session: Session
    }

    /// 칸은 방의 나눔 나무 속 어디에나 있다 — `held` 를 가진 묶음만 고른다.
    private static func savedPanes() -> [SavedPane] {
        guard let data = try? Data(contentsOf: Kasaterm.home.appendingPathComponent("sessions/session.json")),
              let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var panes: [SavedPane] = []
        func walk(_ node: Any) {
            if let list = node as? [Any] { return list.forEach(walk) }
            guard let map = node as? [String: Any] else { return }
            if let held = map["held"] as? String {
                let character = text(map, "character")
                // 사람이 고정하지 않은 제목은 `restore_title` 에만 있다.
                let title = text(map, "title").isEmpty ? text(map, "restore_title") : text(map, "title")
                panes.append(SavedPane(held: held, agent: !text(map, "was_agent").isEmpty, session: Session(
                    surface: text(map, "pane_id"), character: character, slug: slugs[character] ?? "",
                    title: plain(title), folder: folder(text(map, "cwd")))))
            }
            map.values.forEach(walk)
        }
        walk(root)
        return panes
    }

    private static func text(_ row: [String: Any], _ key: String) -> String { row[key] as? String ?? "" }

    /// 다른 화면에서 보낸 말로 지어진 제목 끝에는 `⟦미러@기기⟧` 같은 꼬리표가 붙는다.
    private static func plain(_ title: String) -> String {
        title.replacingOccurrences(of: "⟦[^⟧]*⟧", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    private static func folder(_ path: String) -> String {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
    }
}

/// 기기 아이콘 — 카사텀과 같은 규칙이다. 카사텀 설정에서 고른 것이 먼저고, 없으면 이름으로 가린다.
@MainActor
struct DeviceIcons {
    private let saved = Kasaterm.settings()["device_icons"] as? [String: Any] ?? [:]

    func icon(_ name: String) -> NSImage? {
        let label = name.trimmingCharacters(in: .whitespaces).lowercased()
        let choice = saved.first { $0.key.trimmingCharacters(in: .whitespaces).lowercased() == label }?.value
        let picture: NSImage?
        if let svg = (choice as? [String: Any])?["svg"] as? String {
            picture = NSImage(data: Data(svg.utf8))
            picture?.size = NSSize(width: 18, height: 18)
        } else {
            picture = NSImage(systemSymbolName: Self.symbol(choice as? String ?? Self.automatic(label)), accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        }
        guard let picture else { return nil }
        // 그림마다 폭이 달라도 이름은 캐릭터가 선 줄과 나란해야 한다.
        let image = NSImage(size: NSSize(width: SpriteBook.size.width, height: 20), flipped: false) { bounds in
            let size = picture.size
            picture.draw(in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func automatic(_ label: String) -> String {
        func has(_ parts: String...) -> Bool { parts.contains { label.contains($0) } }
        if has("macbook", "맥북", "laptop") { return "laptop" }
        if has("mini", "미니", "server", "서버") { return "server" }
        if has("phone", "mobile", "폰", "모바일") { return "smartphone" }
        return "monitor"
    }

    private static func symbol(_ kind: String) -> String {
        switch kind {
        case "laptop": "laptopcomputer"
        case "server": "server.rack"
        case "smartphone": "iphone"
        default: "desktopcomputer"
        }
    }
}
