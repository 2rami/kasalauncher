import AppKit
import Observation

struct AppItem: Decodable, Identifiable, Equatable {
    enum Status: String, Decodable {
        case checking, not_installed, update_available, up_to_date, unreleased, unsupported, unknown, failed
    }
    enum Phase: String, Decodable {
        case idle, queued, waiting_quit, downloading, verifying, installing
    }

    let id: String
    let name: String
    let tagline: String
    let installed: String?
    let latest: String?
    let status: Status
    let phase: Phase
    let progress: Double?
    let size: UInt64
    let path: String?
    let message: String

    var busy: Bool { phase != .idle && phase != .waiting_quit }
}

struct LauncherState: Decodable, Equatable {
    let os: String
    let checking: Bool
    let checked_at_ms: Int64
    let error: String
    let apps: [AppItem]

    static let empty = LauncherState(os: "macos", checking: true, checked_at_ms: 0, error: "", apps: [])

    var updates: [AppItem] { apps.filter { $0.status == .update_available } }
    var busy: Bool { checking || apps.contains { $0.busy } }
}

/// Zig 엔진을 쥐고 상태를 읽어 온다. 바쁠 때는 짧게, 쉴 때는 길게 다시 읽는다.
@MainActor
@Observable
final class Launcher {
    private(set) var state = LauncherState.empty
    private let engine: OpaquePointer?
    private var timer: Timer?
    private var lastAutoCheck = Date()
    private static let autoCheckEvery: TimeInterval = 30 * 60

    init() {
        let env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var options: [String: String] = [
            "home": home,
            "cache_dir": env["KASALAUNCHER_CACHE_DIR"] ?? "\(home)/Library/Caches/KasaLauncher",
        ]
        if let dir = env["KASALAUNCHER_APPS_DIR"], !dir.isEmpty { options["apps_dir"] = dir }
        let json = (try? JSONSerialization.data(withJSONObject: options)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        engine = kl_create(json)
        poll()
    }

    deinit { kl_destroy(engine) }

    func refresh() {
        guard let engine else { return }
        kl_refresh(engine)
        lastAutoCheck = Date()
        schedule(fast: true)
    }

    /// 판을 열 때 — 마지막 확인이 10분보다 오래됐으면 다시 본다.
    func refreshIfStale() {
        let checked = Date(timeIntervalSince1970: TimeInterval(state.checked_at_ms) / 1000)
        if !state.busy, Date().timeIntervalSince(checked) > 10 * 60 { refresh() }
    }

    func install(_ item: AppItem) {
        guard let engine else { return }
        _ = kl_install(engine, item.id)
        schedule(fast: true)
    }

    func installAll() {
        guard let engine else { return }
        _ = kl_install_all(engine)
        schedule(fast: true)
    }

    func open(_ item: AppItem) {
        guard let path = item.path else { return }
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
    }

    private func poll() {
        guard let engine, let raw = kl_state_json(engine) else { return schedule(fast: false) }
        defer { kl_free(raw) }
        if let data = String(cString: raw).data(using: .utf8),
           let next = try? JSONDecoder().decode(LauncherState.self, from: data), next != state {
            if next.apps.map(\.installed) != state.apps.map(\.installed) { IconCache.forget() }
            state = next
        }
        if !state.busy, Date().timeIntervalSince(lastAutoCheck) > Self.autoCheckEvery {
            refresh()
            return
        }
        schedule(fast: state.busy || state.apps.contains { $0.phase == .waiting_quit })
    }

    private func schedule(fast: Bool) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: fast ? 0.25 : 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }
}
