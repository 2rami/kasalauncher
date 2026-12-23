import Foundation

/// 이 맥의 카사텀이 여는 창구(`~/.config/kasaterm/mcp_port` 의 루프백 주소)와 그 설정 파일.
enum Kasaterm {
    static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/kasaterm")

    static func url(_ path: String, _ query: [String: String] = [:]) -> URL? {
        guard let text = try? String(contentsOf: home.appendingPathComponent("mcp_port"), encoding: .utf8),
              let port = UInt16(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              var url = URL(string: "http://127.0.0.1:\(port)/\(path)") else { return nil }
        if !query.isEmpty { url.append(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) }) }
        return url
    }

    static func get(_ path: String, _ query: [String: String] = [:]) async -> Data? {
        guard let url = url(path, query),
              let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 5)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// 여러 곳을 한꺼번에 묻고 그 자리에서 기다린다 — 메뉴가 열리는 순간에 쓴다. 같은 맥 안이라 수십 ms 이고, 앱이 멈춰 있으면
    /// 0.4초에 포기한다.
    static func ask(_ paths: [String]) -> [[String: Any]?] {
        final class Answers: @unchecked Sendable {
            private let lock = NSLock()
            private var data: [Data?]
            init(_ count: Int) { data = Array(repeating: nil, count: count) }
            func put(_ i: Int, _ value: Data?) { lock.withLock { data[i] = value } }
            var all: [Data?] { lock.withLock { data } }
        }
        let answers = Answers(paths.count), group = DispatchGroup()
        for (i, path) in paths.enumerated() {
            guard let url = url(path) else { continue }
            group.enter()
            URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 0.4)) { data, _, _ in
                answers.put(i, data)
                group.leave()
            }.resume()
        }
        _ = group.wait(timeout: .now() + 0.4)
        return answers.all.map { $0.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
    }

    static func post(_ path: String, _ query: [String: String]) {
        guard let url = url(path, query) else { return }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "POST"
        URLSession.shared.dataTask(with: request).resume()
    }

    static func settings() -> [String: Any] {
        (try? Data(contentsOf: home.appendingPathComponent("settings.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }
}
