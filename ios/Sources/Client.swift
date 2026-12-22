import CryptoKit
import Foundation
import Security
import UIKit

/// 다른 기기의 앱 하나 — 그 기기 런처가 관문에 올린 그대로다(`/relay/launcher/sync`).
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

/// 관문이 주는 아이폰 앱 버전 하나(`/relay/launcher/ios-apps`).
struct PhoneApp: Decodable, Identifiable, Equatable {
    let bundle_id: String
    let title: String
    let version: String
    let build: String
    let page: String

    var id: String { bundle_id }
}

/// 로그인한 런처의 자격 — 키체인에만 둔다.
private struct Session: Codable {
    var gateway: String
    var account: String
    var display_name: String?
    var token: String
}

/// 아이폰 런처 — 데스크톱 런처들의 버전을 보고 업데이트를 맡기는 리모컨, 그리고 카사 아이폰 앱의 설치 창구.
/// 관문 규약은 카사텀 레포 `crates/kasa-gateway/src/gateway_launcher.rs`. 아이폰 자신은 버전을 올리지 않는다 — 기기 목록엔 데스크톱만 뜬다.
@MainActor
@Observable
final class Client {
    enum State: Equatable { case signedOut, signingIn, signedIn }

    private(set) var state: State = .signedOut
    private(set) var accountName = ""
    private(set) var devices: [Device] = []
    private(set) var phoneApps: [PhoneApp] = []
    private(set) var message = ""
    private(set) var loading = false

    let gateway: String
    private var session: Session?
    private var rev: UInt64?
    private var syncTask: Task<Void, Never>?
    /// 앱 id → 이 화면 언어의 이름(카탈로그). 다른 기기는 제 언어로 올린다.
    let appNames: [String: String]

    init() {
        let env = ProcessInfo.processInfo.environment
        gateway = (env["KASALAUNCHER_GATEWAY"] ?? "https://kasaterm.kasa.page").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        appNames = Self.loadAppNames()
        #if DEBUG
        // 시험 관문에 붙어 화면을 찍을 때만 — 출시 버전에는 없다.
        if let token = env["KASALAUNCHER_TOKEN"] {
            session = Session(gateway: gateway, account: env["KASALAUNCHER_ACCOUNT"] ?? "test", display_name: nil, token: token)
        }
        #endif
        if session == nil, let saved = Keychain.read(Self.sessionKey).flatMap({ try? JSONDecoder().decode(Session.self, from: $0) }),
           saved.gateway == gateway {
            session = saved
        }
        if let s = session {
            state = .signedIn
            accountName = s.display_name ?? s.account
        }
    }

    // MARK: 화면이 부르는 것

    func appeared() {
        guard state == .signedIn, syncTask == nil else { return }
        syncTask = Task { [weak self] in await self?.syncLoop() }
        Task { await loadPhoneApps() }
    }

    func disappeared() {
        syncTask?.cancel()
        syncTask = nil
    }

    var remoteUpdates: Int { devices.filter { !$0.current && $0.online }.reduce(0) { $0 + $1.updates.count } }

    func installEverywhere() {
        for d in devices where !d.current && d.online && !d.updates.isEmpty { install(on: d) }
    }

    func install(on device: Device) {
        guard let token = session?.token else { return }
        Task {
            var req = URLRequest(url: URL(string: "\(gateway)/relay/launcher/devices/\(device.device_id)/install")!)
            req.httpMethod = "POST"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data("{}".utf8)
            let status = (try? await URLSession.shared.data(for: req)).map { ($0.1 as? HTTPURLResponse)?.statusCode ?? 0 } ?? 0
            switch status {
            case 200: message = ""
            case 401: signOut(T("sign_in_again"))
            case 409: message = T("device_offline")
            default: message = T("remote_failed")
            }
        }
    }

    func open(_ app: PhoneApp) {
        guard let url = URL(string: app.page) else { return }
        UIApplication.shared.open(url)
    }

    func isInstalled(_ app: PhoneApp) -> Bool {
        if app.bundle_id == Bundle.main.bundleIdentifier { return true }
        guard let scheme = Self.schemes[app.bundle_id], let url = URL(string: "\(scheme)://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    /// 판이 실어 온 이름은 앱마다 표기가 달라(「KASATERM」) 아는 앱은 카탈로그·브랜드 이름으로 맞춘다.
    func title(_ app: PhoneApp) -> String {
        if app.bundle_id == Bundle.main.bundleIdentifier { return Brand.shared.name }
        if let id = Self.catalogIds[app.bundle_id], let name = appNames[id] { return name }
        return app.title
    }

    private static let catalogIds = ["com.debimarlene.kasaterm": "kasaterm", "com.debimarlene.kasabrowser": "kasa-browser"]

    func isCurrentBuild(_ app: PhoneApp) -> Bool {
        app.bundle_id == Bundle.main.bundleIdentifier && app.build == (Bundle.main.infoDictionary?["CFBundleVersion"] as? String)
    }

    // MARK: 로그인

    /// 관문의 PKCE 되돌아오기 로그인. 받은 일회용 코드는 이 앱만 아는 verifier 가 있어야 토큰이 된다.
    func login(provider: String, authenticate: (URL) async throws -> URL) async {
        guard state == .signedOut else { return }
        state = .signingIn
        message = ""
        do {
            let verifier = Self.random(32)
            let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
            let stateToken = Self.random(16)
            let redirect = "kasalauncher://oauth"
            let start: [String: Any] = [
                "provider": provider, "kind": "launcher", "machine_id": Self.installId,
                "label": T("device_label", Brand.shared.name, UIDevice.current.name),
                "code_challenge": challenge, "code_challenge_method": "S256", "redirect_uri": redirect, "state": stateToken,
            ]
            let started = try await post("/relay/oauth/start", start)
            guard let authURL = started["authorization_url"] as? String, authURL.hasPrefix("\(gateway)/relay/oauth/authorize/"),
                  let url = URL(string: authURL) else { throw Failure.unavailable }
            let back = try await authenticate(url)
            let items = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard items.first(where: { $0.name == "state" })?.value == stateToken else { throw Failure.denied }
            if items.contains(where: { $0.name == "error" }) { throw Failure.denied }
            guard let code = items.first(where: { $0.name == "code" })?.value else { throw Failure.denied }
            let done = try await post("/relay/oauth/token", ["code": code, "code_verifier": verifier, "redirect_uri": redirect])
            if let error = done["error"] as? String, error == "account_not_linked" || error == "signup_disabled" { throw Failure.notLinked }
            guard done["status"] as? String == "complete", let token = done["token"] as? String, let account = done["account"] as? String else {
                throw Failure.failed
            }
            let s = Session(gateway: gateway, account: account, display_name: done["display_name"] as? String, token: token)
            if let data = try? JSONEncoder().encode(s) { Keychain.write(Self.sessionKey, data) }
            session = s
            accountName = s.display_name ?? s.account
            state = .signedIn
            appeared()
        } catch {
            state = .signedOut
            switch error {
            case Failure.denied: message = T("login_canceled")
            case Failure.notLinked: message = T("not_linked")
            case Failure.unavailable: message = T("login_unavailable")
            default: message = (error as NSError).code == 1 ? "" : T("login_failed")
            }
        }
    }

    func signOut(_ why: String = "") {
        if let token = session?.token {
            var req = URLRequest(url: URL(string: "\(gateway)/relay/logout")!)
            req.httpMethod = "POST"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            Task { _ = try? await URLSession.shared.data(for: req) }
        }
        disappeared()
        Keychain.delete(Self.sessionKey)
        session = nil
        devices = []
        phoneApps = []
        rev = nil
        accountName = ""
        state = .signedOut
        message = why
    }

    // MARK: 관문

    /// 관문에 25초씩 걸어 두고 다른 기기의 버전이 바뀌거나 시간이 다 되면 돌아온다 — 진행 막대가 이 화면에서도 따라 움직인다.
    private func syncLoop() async {
        var backoff: UInt64 = 0
        while !Task.isCancelled, let token = session?.token {
            let query = rev.map { "wait=25&rev=\($0)" } ?? "wait=0"
            var req = URLRequest(url: URL(string: "\(gateway)/relay/launcher/sync?\(query)")!)
            req.timeoutInterval = 40
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 401 || status == 403 { signOut(T("sign_in_again")); return }
                guard status == 200 else { throw Failure.failed }
                struct Body: Decodable { let rev: UInt64?; let devices: [Device] }
                let body = try JSONDecoder().decode(Body.self, from: data)
                rev = body.rev
                devices = body.devices.filter { !$0.current }
                backoff = 0
            } catch {
                if Task.isCancelled { return }
                backoff = min(60, max(2, backoff * 2))
                try? await Task.sleep(nanoseconds: backoff * 1_000_000_000)
            }
        }
    }

    func loadPhoneApps() async {
        guard let token = session?.token else { return }
        loading = true
        defer { loading = false }
        var req = URLRequest(url: URL(string: "\(gateway)/relay/launcher/ios-apps")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        struct Body: Decodable { let apps: [PhoneApp] }
        // 카사 앱만 — 같은 설치 창구를 쓰는 다른 사람의 앱(번들 접두가 다른 것)은 빼고 보인다.
        let apps = ((try? JSONDecoder().decode(Body.self, from: data).apps) ?? [])
            .filter { $0.bundle_id.hasPrefix("com.debimarlene.") || $0.bundle_id == "com.nachoneko.chat" }
        // 카사텀이 먼저, 지금 쓰는 이 앱은 맨 뒤.
        let order = ["com.debimarlene.kasaterm", "com.debimarlene.kasabrowser", "com.nachoneko.chat"]
        let rank: (PhoneApp) -> Int = { app in
            if app.bundle_id == Bundle.main.bundleIdentifier { return order.count + 1 }
            return order.firstIndex(of: app.bundle_id) ?? order.count
        }
        phoneApps = apps.sorted { (rank($0), title($0)) < (rank($1), title($1)) }
    }

    private func post(_ path: String, _ body: [String: Any]) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: "\(gateway)\(path)")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private enum Failure: Error { case denied, notLinked, unavailable, failed }

    // MARK: 저장

    private static let sessionKey = "session"
    /// 로그아웃해도 남는 이 설치의 id — 관문이 같은 기계의 옛 런처 토큰을 이것으로 갈아 끼운다.
    private static let installId: String = {
        if let data = Keychain.read("install-id"), let id = String(data: data, encoding: .utf8), id.count == 32 { return id }
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let id = bytes.map { String(format: "%02x", $0) }.joined()
        Keychain.write("install-id", Data(id.utf8))
        return id
    }()

    private static func random(_ count: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes).base64URL
    }

    /// 설치됐는지 볼 수 있는 앱의 URL 스킴(`LSApplicationQueriesSchemes` 와 같은 목록).
    private static let schemes = ["com.debimarlene.kasaterm": "kasaterm", "com.nachoneko.chat": "nachochat"]

    private static func loadAppNames() -> [String: String] {
        struct App: Decodable { let id: String; let name: String; let name_en: String? }
        struct Catalog: Decodable { let apps: [App] }
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json"), let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(Catalog.self, from: data) else { return [:] }
        return Dictionary(uniqueKeysWithValues: catalog.apps.map { ($0.id, Brand.lang == "en" ? ($0.name_en ?? $0.name) : $0.name) })
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// 키체인 한 칸 — 이 기기에서만, 잠금 해제 뒤에만 읽힌다.
enum Keychain {
    private static let service = "com.debimarlene.kasalauncher"

    static func read(_ key: String) -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: key, kSecReturnData as String: true]
        var out: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    static func write(_ key: String, _ data: Data) {
        delete(key)
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: key, kSecValueData as String: data,
                                   kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        SecItemAdd(item as CFDictionary, nil)
    }

    static func delete(_ key: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: key]
        SecItemDelete(query as CFDictionary)
    }
}
