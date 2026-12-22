import AppKit
import Observation

struct AppItem: Decodable, Identifiable, Equatable {
    enum Status: String, Decodable {
        /// `local` — 받아 올 곳이 없는 앱(손으로 지어 쓰는 것)이 깔려 있다. 열기만 한다.
        case checking, not_installed, update_available, up_to_date, unreleased, unsupported, unknown, failed, local
    }
    enum Phase: String, Decodable {
        case idle, queued, waiting_quit, downloading, verifying, installing
    }
    enum Channel: String, Decodable, CaseIterable {
        case stable, preview

        var title: String { T(self == .stable ? "channel_stable" : "channel_preview") }
    }

    let id: String
    let name: String
    let tagline: String
    let installed: String?
    let latest: String?
    let status: Status
    let phase: Phase
    let channel: Channel?
    let progress: Double?
    let size: UInt64
    let path: String?
    let message: String

    var busy: Bool { phase != .idle && phase != .waiting_quit }
}

/// 다른 기기의 앱 하나 — 그 기기 런처가 관문에 올린 그대로다.
struct RemoteApp: Decodable, Identifiable, Equatable {
    let id: String
    let name: String
    let installed: String?
    let latest: String?
    let status: String
    let phase: String
    let progress: Double
    let message: String

    var waitsForUpdate: Bool { status == "update_available" && phase == "idle" }
    var busy: Bool { phase != "idle" && phase != "waiting_quit" }
}

struct Device: Decodable, Identifiable, Equatable {
    let device_id: String
    let name: String
    let os: String
    let online: Bool
    let current: Bool
    let apps: [RemoteApp]

    var id: String { device_id }
    var updates: [RemoteApp] { apps.filter(\.waitsForUpdate) }
    var working: RemoteApp? { apps.first(where: \.busy) }
}

struct FleetState: Decodable, Equatable {
    let state: String
    let name: String
    let message: String
    let device_name: String
    let devices: [Device]

    var signedIn: Bool { state == "signed_in" }
    var others: [Device] { devices.filter { !$0.current } }
}

struct LauncherState: Decodable, Equatable {
    let os: String
    let checking: Bool
    let checked_at_ms: Int64
    let error: String
    let apps: [AppItem]
    let fleet: FleetState?
    /// 엔진이 런처 번들을 새 버전으로 바꿔 넣었으면 그 `.app`.
    let restart: String?
    /// 카사텀을 꺼도 도는 셸들(`held-…`). 셸을 쥐는 프로세스가 없으면 nil.
    let kasaterm_shells: [String]?

    static let empty = LauncherState(os: "macos", checking: true, checked_at_ms: 0, error: "", apps: [], fleet: nil, restart: nil, kasaterm_shells: nil)

    var updates: [AppItem] { apps.filter { $0.status == .update_available } }
    var busy: Bool { checking || apps.contains { $0.busy } }
    /// 연결된 다른 기기에서 기다리는 업데이트 수.
    var remoteUpdates: Int {
        guard let fleet, fleet.signedIn else { return 0 }
        return fleet.others.filter(\.online).reduce(0) { $0 + $1.updates.count }
    }
    var remoteBusy: Bool { fleet?.others.contains { $0.working != nil } ?? false }
}

/// Zig 엔진을 쥐고 상태를 읽어 온다. 바쁠 때는 짧게, 쉴 때는 길게 다시 읽는다.
@MainActor
@Observable
final class Launcher {
    private(set) var state = LauncherState.empty
    private let engine: OpaquePointer?
    private var timer: Timer?
    private var lastAutoCheck = Date()
    private var relaunching = false
    private static let autoCheckEvery: TimeInterval = 30 * 60

    init() {
        let env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var options: [String: String] = [
            "home": home,
            "cache_dir": env["KASALAUNCHER_CACHE_DIR"] ?? "\(home)/Library/Caches/KasaLauncher",
            "config_dir": env["KASALAUNCHER_CONFIG_DIR"] ?? "\(home)/Library/Application Support/KasaLauncher",
            "lang": Brand.lang,
        ]
        if let dir = env["KASALAUNCHER_APPS_DIR"], !dir.isEmpty { options["apps_dir"] = dir }
        if let gateway = env["KASALAUNCHER_GATEWAY"], !gateway.isEmpty { options["gateway"] = gateway }
        // 설치된 번들로 떴을 때만 스스로 업데이트한다 — 시험용으로 따로 띄운 실행이 사람의 런처를 바꿔 넣지 않게.
        if env["KASALAUNCHER_CONFIG_DIR"] == nil { options["self_bundle"] = Bundle.main.bundlePath }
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

    func setChannel(_ channel: AppItem.Channel, for item: AppItem) {
        guard let engine else { return }
        _ = kl_set_channel(engine, item.id, channel.rawValue)
        poll()
        schedule(fast: true)
    }

    func installAll() {
        guard let engine else { return }
        _ = kl_install_all(engine)
        schedule(fast: true)
    }

    func login(_ provider: String) {
        guard let engine else { return }
        _ = kl_login(engine, provider)
        schedule(fast: true)
    }

    func cancelLogin() {
        guard let engine else { return }
        kl_cancel_login(engine)
    }

    func logout() {
        guard let engine else { return }
        kl_logout(engine)
        schedule(fast: true)
    }

    func install(on device: Device) {
        guard let engine else { return }
        _ = kl_remote_install(engine, device.device_id, nil)
        schedule(fast: true)
    }

    func installEverywhere() {
        guard let engine else { return }
        _ = kl_install_everywhere(engine)
        schedule(fast: true)
    }

    func open(_ item: AppItem) {
        guard let path = item.path else { return }
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
    }

    /// 카사텀을 앞으로 올리고 설정 창을 연다. 꺼져 있었으면 켜질 때까지 엔진이 다시 부탁한다.
    func openSettings(of kasaterm: AppItem) {
        guard let engine else { return }
        open(kasaterm)
        kl_kasaterm_settings(engine)
    }

    private func poll() {
        guard let engine, let raw = kl_state_json(engine) else { return schedule(fast: false) }
        defer { kl_free(raw) }
        if let data = String(cString: raw).data(using: .utf8),
           let next = try? JSONDecoder().decode(LauncherState.self, from: data), next != state {
            if next.apps.map(\.installed) != state.apps.map(\.installed) { IconCache.forget() }
            state = next
        }
        if let path = state.restart, !relaunching {
            relaunching = true
            relaunch(path)
        }
        if !state.busy, Date().timeIntervalSince(lastAutoCheck) > Self.autoCheckEvery {
            refresh()
            return
        }
        let signingIn = state.fleet?.state == "signing_in"
        schedule(fast: state.busy || signingIn || state.remoteBusy || state.apps.contains { $0.phase == .waiting_quit })
    }

    /// 새 버전을 따로 띄우고, 뜨면 이 이전 버전이 끝난다. 못 띄우면 이전 버전이 그대로 남는다.
    private func relaunch(_ path: String) {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: config) { _, error in
            DispatchQueue.main.async {
                if error == nil { NSApp.terminate(nil) }
            }
        }
    }

    private func schedule(fast: Bool) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: fast ? 0.25 : 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }
}
