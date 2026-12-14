import AuthenticationServices
import SwiftUI

@main
struct KasaLauncherApp: App {
    @State private var client = Client()

    var body: some Scene {
        WindowGroup {
            HomeView(client: client)
        }
    }
}

/// 색은 브랜드(`brand/brand.json`)에서. 맥 런처와 같은 판.
enum Theme {
    static let accent = Brand.shared.color("accent")
    static let text = Brand.shared.color("text")
    static let subtext = Brand.shared.color("subtext")
    static let background = Brand.shared.color("background")
    static let card = Brand.shared.color("card")
    static let button = Brand.shared.color("button")
    static let good = Brand.shared.color("good")
    static let warn = Brand.shared.color("warn")
    static let markTop = Brand.shared.color("mark_top")
    static let markBottom = Brand.shared.color("mark_bottom")
    static let hairline = Brand.shared.color("text").opacity(0.08)
}

enum Images {
    static func bundled(_ name: String, in folder: String? = nil) -> UIImage? {
        guard let path = Bundle.main.path(forResource: name, ofType: "png", inDirectory: folder) else { return nil }
        return UIImage(contentsOfFile: path)
    }

    /// 아이폰 앱 번들 → 런처에 실어 온 캐릭터 아이콘.
    static func phoneApp(_ bundle: String) -> UIImage? {
        switch bundle {
        case Bundle.main.bundleIdentifier: return bundled("launcher-icon-128")
        case "com.debimarlene.kasaterm": return bundled("kasaterm", in: "apps")
        case "com.debimarlene.kasabrowser": return bundled("kasa-browser", in: "apps")
        default: return nil
        }
    }
}

struct HomeView: View {
    let client: Client
    @Environment(\.scenePhase) private var phase
    @Environment(\.webAuthenticationSession) private var webAuth

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if client.state == .signedIn && client.remoteUpdates > 0 {
                    WideButton(title: "\(T("update_everywhere"))  ·  \(client.remoteUpdates)", action: client.installEverywhere)
                }
                if !client.message.isEmpty {
                    Notice(text: client.message)
                }
                section(T("my_devices"), trailing: client.state == .signedIn ? AnyView(AccountChip(name: client.accountName)) : AnyView(
                    Text(Brand.shared.account).font(.footnote).foregroundStyle(Theme.subtext))) {
                    devices
                }
                if client.state == .signedIn {
                    section(T("this_phone")) { phoneApps }
                    Button(T("sign_out")) { client.signOut() }
                        .font(.footnote)
                        .foregroundStyle(Theme.subtext)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                }
                LegalLinks()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .background(Theme.background.ignoresSafeArea())
        .refreshable { await client.loadPhoneApps() }
        .onChange(of: phase, initial: true) { _, now in
            if now == .active { client.appeared() } else { client.disappeared() }
        }
        .animation(.smooth(duration: 0.25), value: client.devices)
        .animation(.smooth(duration: 0.25), value: client.state)
    }

    private var header: some View {
        HStack(spacing: 12) {
            if let icon = Images.bundled("launcher-icon-128") {
                Image(uiImage: icon).resizable().frame(width: 48, height: 48)
                    .shadow(color: Theme.markBottom.opacity(0.25), radius: 4, y: 2)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(Brand.shared.name).font(.title2.weight(.bold)).foregroundStyle(Theme.text)
                if client.state == .signedIn {
                    Text(summary).font(.subheadline).foregroundStyle(Theme.subtext).contentTransition(.numericText())
                }
            }
            Spacer()
        }
        .padding(.top, 8)
    }

    private var summary: String {
        let n = client.remoteUpdates
        if n > 0 { return T("summary_remote", "\(n)") }
        return client.devices.isEmpty ? T("my_devices") : T("all_up_to_date")
    }

    private func section<Content: View>(_ title: String, trailing: AnyView? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.subtext)
                Spacer()
                trailing
            }
            .padding(.horizontal, 4)
            content()
        }
    }

    @ViewBuilder private var devices: some View {
        switch client.state {
        case .signedOut:
            SignInCard { provider in
                Task {
                    await client.login(provider: provider) { url in
                        try await webAuth.authenticate(using: url, callbackURLScheme: "kasalauncher", preferredBrowserSession: .shared)
                    }
                }
            }
        case .signingIn:
            Card {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(T("signing_in")).font(.subheadline).foregroundStyle(Theme.text)
                    Spacer()
                }
            }
        case .signedIn:
            if client.devices.isEmpty {
                Card { Text(T("remote_devices_none")).font(.subheadline).foregroundStyle(Theme.subtext) }
            }
            ForEach(client.devices) { device in
                DeviceRow(device: device, names: client.appNames) { client.install(on: device) }
            }
        }
    }

    @ViewBuilder private var phoneApps: some View {
        if client.phoneApps.isEmpty {
            Card {
                HStack {
                    Text(T("phone_apps_none")).font(.subheadline).foregroundStyle(Theme.subtext)
                    Spacer()
                    if client.loading { ProgressView() }
                }
            }
        }
        ForEach(client.phoneApps) { app in
            PhoneAppRow(app: app, title: client.title(app), installed: client.isInstalled(app), current: client.isCurrentBuild(app)) { client.open(app) }
        }
    }
}

// MARK: 줄

struct DeviceRow: View {
    let device: Device
    let names: [String: String]
    let install: () -> Void

    private func name(_ app: RemoteApp) -> String { names[app.id] ?? app.name }

    var body: some View {
        Card {
            HStack(spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Theme.accent.opacity(0.12))
                        .frame(width: 44, height: 44)
                        .overlay(Image(systemName: device.os == "windows" ? "pc" : "laptopcomputer")
                            .font(.system(size: 19, weight: .medium)).foregroundStyle(Theme.accent))
                    Circle().fill(device.online ? Theme.good : Theme.subtext.opacity(0.5))
                        .frame(width: 10, height: 10)
                        .overlay(Circle().strokeBorder(Theme.card, lineWidth: 2))
                        .offset(x: 3, y: 3)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(device.name).font(.body.weight(.semibold)).foregroundStyle(device.online ? Theme.text : Theme.subtext).lineLimit(1)
                    detail
                }
                Spacer(minLength: 8)
                action
            }
        }
        .opacity(device.online ? 1 : 0.75)
    }

    @ViewBuilder private var detail: some View {
        if let app = device.working {
            VStack(alignment: .leading, spacing: 6) {
                Text(T("remote_phase", name(app), phaseText(app))).font(.footnote.monospacedDigit()).foregroundStyle(Theme.accent)
                ProgressView(value: app.phase == "downloading" && app.progress > 0 ? app.progress : nil)
                    .tint(Theme.accent).frame(maxWidth: 180)
            }
        } else if let app = device.apps.first(where: { $0.phase == "waiting_quit" }) {
            Text(T("quit_app_to_swap", name(app))).font(.footnote).foregroundStyle(Theme.subtext).lineLimit(1)
        } else if let app = device.apps.first(where: { $0.status == "failed" && !$0.message.isEmpty }) {
            Text("\(name(app)): \(app.message)").font(.footnote).foregroundStyle(Theme.warn).lineLimit(2)
        } else {
            Text(summary).font(.footnote).foregroundStyle(Theme.subtext).lineLimit(2)
        }
    }

    private var summary: String {
        let updates = device.updates
        if !updates.isEmpty {
            let names = updates.map { name($0) }.joined(separator: ", ")
            return device.online ? T("device_updates", "\(updates.count)", names) : T("device_updates_offline", names)
        }
        if !device.online { return T("offline") }
        return device.apps.contains { $0.installed != nil } ? T("all_up_to_date") : T("no_kasa_apps")
    }

    private func phaseText(_ app: RemoteApp) -> String {
        switch app.phase {
        case "queued": return T("queued")
        case "downloading": return app.progress > 0 ? T("downloading_pct", "\(Int(app.progress * 100))") : T("downloading")
        case "verifying": return T("verifying")
        case "installing": return T("installing")
        default: return ""
        }
    }

    @ViewBuilder private var action: some View {
        if !device.online {
            EmptyView()
        } else if device.working != nil {
            ProgressView()
        } else if !device.updates.isEmpty {
            Pill(title: T("update"), filled: true, action: install)
        } else if device.apps.contains(where: { $0.installed != nil }) {
            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Theme.good)
        }
    }
}

struct PhoneAppRow: View {
    let app: PhoneApp
    let title: String
    let installed: Bool
    let current: Bool
    let open: () -> Void

    var body: some View {
        Card {
            HStack(spacing: 12) {
                Group {
                    if let icon = Images.phoneApp(app.bundle_id) {
                        Image(uiImage: icon).resizable()
                    } else {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(LinearGradient(colors: [Theme.markTop, Theme.markBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay(Text(String(title.prefix(1))).font(.title3.weight(.semibold)).foregroundStyle(.white))
                    }
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                    Text(T("version_build", app.version, app.build)).font(.footnote.monospacedDigit()).foregroundStyle(Theme.subtext)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 8)
                if current {
                    Text(T("this_app")).font(.footnote.weight(.medium)).foregroundStyle(Theme.subtext)
                } else {
                    Pill(title: installed ? T("get_latest") : T("install"), filled: installed, action: open)
                }
            }
        }
    }
}

// MARK: 조각

struct SignInCard: View {
    let login: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(T("signin_title")).font(.headline).foregroundStyle(Theme.text)
                    Text(T("signin_body")).font(.subheadline).foregroundStyle(Theme.subtext).fixedSize(horizontal: false, vertical: true)
                }
                ProviderButton(title: T("signin_google"), logo: Images.bundled("google-48")) { login("google") }
                ProviderButton(title: T("signin_github"), logo: Images.bundled(scheme == .dark ? "github-white-48" : "github-48")) { login("github") }
            }
        }
    }
}

struct ProviderButton: View {
    let title: String
    let logo: UIImage?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let logo { Image(uiImage: logo).resizable().frame(width: 20, height: 20) }
                Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.button))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }
}

struct Pill: View {
    let title: String
    let filled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(filled ? .white : Theme.accent)
                .padding(.horizontal, 14)
                .frame(minHeight: 32)
                .background(Capsule().fill(filled ? Theme.accent : Theme.accent.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }
}

struct WideButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.body.weight(.semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent))
                .shadow(color: Theme.accent.opacity(0.3), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
    }
}

struct Notice: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(Theme.warn)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.warn.opacity(0.12)))
    }
}

struct AccountChip: View {
    let name: String

    var body: some View {
        HStack(spacing: 6) {
            Text(String(name.first.map { String($0).uppercased() } ?? "K"))
                .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(LinearGradient(colors: [Theme.markTop, Theme.markBottom], startPoint: .topLeading, endPoint: .bottomTrailing)))
            Text(name).font(.footnote).foregroundStyle(Theme.subtext).lineLimit(1).truncationMode(.middle)
        }
    }
}
