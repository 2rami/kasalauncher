import AppKit

/// 카사텀에서 도는 세션 하나.
struct Session {
    enum Mood { case working, asking, resting }

    let surface: String
    let character: String
    let title: String
    let folder: String
    /// 다른 기기의 세션이면 그 기기 이름.
    let machine: String?
    let mood: Mood
}

/// 카사텀이 백그라운드에서 무엇을 돌리는지 — 앱이 켜져 있으면 앱의 보드(`GET /board`)를, 꺼져 있으면 마지막으로 저장한
/// `session.json` 에서 아직 살아 있는 셸의 칸을 읽는다. 메뉴를 열 때마다 새로 읽는다.
struct SessionBook {
    /// 이 맥의 세션.
    var here: [Session] = []
    /// 다른 기기의 세션 — 기기 이름순.
    var away: [(machine: String, sessions: [Session])] = []
    /// 이름 있는 세션이 아닌, 그냥 도는 셸.
    var plainShells = 0

    private static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/kasaterm")

    static func read(running: Bool, held: [String]) -> SessionBook {
        let saved = savedPanes().filter { held.contains($0.held) }
        var book = SessionBook()
        if running, let rows = board() {
            book.here = rows.filter { $0.machine == nil }
            let shown = Set(book.here.map(\.surface))
            book.away = Dictionary(grouping: rows.filter { $0.machine != nil }, by: { $0.machine! })
                .map { ($0.key, $0.value) }
                .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
            let named = Set(saved.filter { shown.contains($0.session.surface) }.map(\.held))
            book.plainShells = held.count - named.count
        } else {
            let agents = saved.filter(\.agent)
            book.here = agents.map(\.session)
            book.plainShells = held.count - agents.count
        }
        return book
    }

    /// 카사텀을 앞으로 올린 뒤 그 칸을 고른다.
    static func focus(_ session: Session) {
        guard var url = api("focus") else { return }
        url.append(queryItems: [URLQueryItem(name: "surface", value: session.surface)])
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "POST"
        URLSession.shared.dataTask(with: request).resume()
    }

    private static func api(_ path: String) -> URL? {
        guard let text = try? String(contentsOf: home.appendingPathComponent("mcp_port"), encoding: .utf8),
              let port = UInt16(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/\(path)")
    }

    private struct Row: Decodable {
        let surface_id: String
        let title: String?
        let character: String?
        let cwd: String?
        let status: String?
        let attention_kind: String?
        let machine: String?

        /// 할 말이 끝나 다음 지시를 기다리는 것(`idle`)은 답을 기다리는 것이 아니다.
        var mood: Session.Mood {
            if status == "working" { return .working }
            if let kind = attention_kind, kind != "idle" { return .asking }
            return ["attention", "blocked"].contains(status) ? .asking : .resting
        }
    }

    /// 메뉴가 열리는 자리에서 기다린다 — 같은 맥 안이라 몇 ms 이고, 앱이 멈춰 있으면 0.4초에 포기하고 저장된 이름을 쓴다.
    private static func board() -> [Session]? {
        struct Board: Decodable { let board: [Row] }
        guard let url = api("board") else { return nil }
        final class Box: @unchecked Sendable { var data: Data? }
        let box = Box(), done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 0.4)) { data, _, _ in
            box.data = data
            done.signal()
        }.resume()
        guard done.wait(timeout: .now() + 0.4) == .success, let data = box.data,
              let rows = try? JSONDecoder().decode(Board.self, from: data).board else { return nil }
        return rows.map { row in
            Session(surface: row.surface_id, character: row.machine == nil ? row.character ?? "" : "", title: plain(row.title),
                    folder: folder(row.cwd), machine: row.machine, mood: row.mood)
        }
    }

    private struct SavedPane {
        let held: String
        let agent: Bool
        let session: Session
    }

    /// 칸은 방의 나눔 나무 속 어디에나 있다 — `held` 를 가진 묶음만 고른다.
    private static func savedPanes() -> [SavedPane] {
        guard let data = try? Data(contentsOf: home.appendingPathComponent("sessions/session.json")),
              let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var panes: [SavedPane] = []
        func walk(_ node: Any) {
            if let list = node as? [Any] { return list.forEach(walk) }
            guard let map = node as? [String: Any] else { return }
            if let held = map["held"] as? String {
                func text(_ key: String) -> String { map[key] as? String ?? "" }
                panes.append(SavedPane(held: held, agent: !text("was_agent").isEmpty, session: Session(
                    surface: text("pane_id"), character: text("character"), title: plain(text("title")),
                    folder: folder(text("cwd")), machine: nil, mood: .resting)))
            }
            map.values.forEach(walk)
        }
        walk(root)
        return panes
    }

    /// 다른 화면에서 보낸 말로 지어진 제목 끝에는 `⟦미러@기기⟧` 같은 꼬리표가 붙는다.
    private static func plain(_ title: String?) -> String {
        (title ?? "").replacingOccurrences(of: "⟦[^⟧]*⟧", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func folder(_ path: String?) -> String {
        path.flatMap { $0.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) } ?? ""
    }
}
