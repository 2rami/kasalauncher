import SwiftUI
import ServiceManagement

struct PanelView: View {
    let launcher: Launcher
    let neighbors: Neighbors
    var onQuit: () -> Void = { NSApp.terminate(nil) }

    var body: some View {
        let state = launcher.state
        VStack(spacing: 0) {
            Header(state: state, refresh: launcher.refresh)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)

            if !state.updates.isEmpty || state.remoteUpdates > 0 {
                let everywhere = state.remoteUpdates > 0
                UpdateAllButton(
                    title: everywhere ? T("update_everywhere") : T("update_all"),
                    count: state.updates.count + state.remoteUpdates,
                    busy: !everywhere && state.apps.contains { $0.busy },
                    action: everywhere ? launcher.installEverywhere : launcher.installAll
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if !state.error.isEmpty {
                Notice(text: state.error)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            VStack(spacing: 6) {
                ForEach(state.apps) { item in
                    AppRow(item: item, install: { launcher.install(item) }, open: { launcher.open(item) },
                           setChannel: { launcher.setChannel($0, for: item) }) {
                        if item.id == "kasaterm", item.path != nil, neighbors.kasatermRunning || (state.kasaterm_shells ?? 0) > 0 {
                            BackgroundStrip(kasaterm: item, shells: state.kasaterm_shells ?? 0, running: neighbors.kasatermRunning,
                                            open: { launcher.open(item) }, settings: { launcher.openSettings(of: item) },
                                            quit: neighbors.quitKasaterm)
                        }
                    }
                }
                if state.apps.isEmpty {
                    ForEach(0..<3, id: \.self) { _ in PlaceholderRow() }
                }
            }
            .padding(.horizontal, 10)

            DevicesSection(launcher: launcher, fleet: state.fleet)
                .padding(.horizontal, 10)
                .padding(.top, 14)

            Footer(state: state, neighbors: neighbors, refresh: launcher.refresh, logout: launcher.logout, quit: onQuit)
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 12)
        }
        .frame(width: Theme.width)
        .background(Theme.wash)
        .background(BackdropView())
        .clipShape(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        .animation(.smooth(duration: 0.25), value: state)
    }
}

private struct Header: View {
    let state: LauncherState
    let refresh: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            MarkTile(size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(Brand.shared.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(summary)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.subtext)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 8)
            IconButton(symbol: "arrow.clockwise", help: T("check_again"), spinning: state.checking, action: refresh)
        }
    }

    private var summary: String {
        if state.checking && state.apps.allSatisfy({ $0.status == .checking }) { return T("checking_apps") }
        let n = state.updates.count
        let remote = state.remoteUpdates
        if n > 0 && remote > 0 { return T("summary_both", "\(n)", "\(remote)") }
        if remote > 0 { return T("summary_remote", "\(remote)") }
        if n > 0 { return T("summary_local", "\(n)") }
        if state.apps.contains(where: { $0.status == .unknown }) { return T("summary_unknown") }
        let installed = state.apps.filter { $0.installed != nil }.count
        return installed == 0 ? T("summary_pick") : T("all_up_to_date")
    }
}

private struct UpdateAllButton: View {
    let title: String
    let count: Int
    let busy: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text(busy ? T("updating") : title)
                    .font(.system(size: 13, weight: .semibold))
                if !busy {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(.white.opacity(0.22)))
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(
                RoundedRectangle(cornerRadius: Theme.controlRadius + 2, style: .continuous)
                    .fill(Theme.accent.opacity(hover && !busy ? 0.88 : 1))
            )
            .shadow(color: Theme.accent.opacity(0.28), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .onHover { hover = $0 }
    }
}

private struct AppRow<Below: View>: View {
    let item: AppItem
    let install: () -> Void
    let open: () -> Void
    let setChannel: (AppItem.Channel) -> Void
    @ViewBuilder let below: Below
    @State private var hover = false

    var body: some View {
        VStack(spacing: 0) {
            summary
            below
        }
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(hover ? Theme.cardHover : Theme.card)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius))
        .onHover { hover = $0 }
        .onTapGesture(count: 2) { if item.installed != nil { open() } }
    }

    private var summary: some View {
        HStack(spacing: 12) {
            AppGlyph(item: item, size: 40)
                .contentShape(Rectangle())
                .onTapGesture { if item.installed != nil { open() } }
                .onHover { inside in
                    guard item.installed != nil else { return }
                    if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                }
                .help(item.installed != nil ? T("open_hint", item.name) : "")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    if item.status == .up_to_date || item.status == .local, let v = item.installed {
                        Text(v)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.subtext)
                    }
                }
                detail
            }
            Spacer(minLength: 8)
            if let selected = item.channel {
                Menu {
                    ForEach(AppItem.Channel.allCases, id: \.self) { channel in
                        Button {
                            setChannel(channel)
                        } label: {
                            if selected == channel {
                                Label(channel.title, systemImage: "checkmark")
                            } else {
                                Text(channel.title)
                            }
                        }
                    }
                } label: {
                    Text(selected.title)
                        .font(.system(size: 11))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(T("update_channel"))
                .accessibilityLabel(T("update_channel"))
                .accessibilityValue(selected.title)
                .disabled(item.phase == .installing)
            }
            RowAction(item: item, install: install, open: open)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }

    @ViewBuilder private var detail: some View {
        switch item.phase {
        case .downloading, .queued, .verifying, .installing:
            VStack(alignment: .leading, spacing: 5) {
                Text(phaseText)
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(Theme.accent)
                    .contentTransition(.numericText())
                ProgressLine(value: item.phase == .downloading ? item.progress : nil)
            }
        case .waiting_quit:
            Label(T("quit_to_swap"), systemImage: "clock")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.subtext)
        case .idle:
            if item.status == .failed, !item.message.isEmpty {
                Text(item.message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.warn)
                    .lineLimit(2)
            } else if !item.message.isEmpty {
                Text(item.message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.subtext)
                    .lineLimit(1)
            } else if item.status == .update_available, let from = item.installed, let to = item.latest {
                HStack(spacing: 4) {
                    Text(from)
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold))
                    Text(to).foregroundStyle(Theme.accent).fontWeight(.medium)
                }
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(Theme.subtext)
            } else {
                Text(item.status == .not_installed && item.size > 0 ? "\(item.tagline) · \(sizeText)" : item.tagline)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.subtext)
                    .lineLimit(1)
            }
        }
    }

    private var sizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file)
    }

    private var phaseText: String {
        switch item.phase {
        case .queued: return T("queued")
        case .downloading:
            guard let p = item.progress else { return T("downloading") }
            let done = ByteCountFormatter.string(fromByteCount: Int64(Double(item.size) * p), countStyle: .file)
            return T("downloading_progress", "\(Int(p * 100))", done, sizeText)
        case .verifying: return T("verifying")
        case .installing: return T("installing")
        default: return ""
        }
    }
}

/// 카사텀 줄 아래의 백그라운드 상태 — 카사텀을 꺼도 셸은 계속 돈다. 런처가 도는 동안 카사텀이 내린 메뉴 막대 아이콘의
/// 일(상태·열기·설정·끝내기)을 여기서 한다.
private struct BackgroundStrip: View {
    let kasaterm: AppItem
    let shells: Int
    let running: Bool
    let open: () -> Void
    let settings: () -> Void
    let quit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 62).padding(.trailing, 10)
            HStack(spacing: 7) {
                Circle().fill(Theme.good).frame(width: 7, height: 7)
                Text(status)
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.text)
                    .contentTransition(.numericText())
                Spacer(minLength: 8)
                Menu {
                    Button(T("open_app", kasaterm.name), action: open)
                    Button(T("settings"), action: settings)
                    if running {
                        Divider()
                        Button(T("quit_app", kasaterm.name), action: quit)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.subtext)
                        .frame(width: 24, height: 20)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(kasaterm.name)
            }
            .padding(.leading, 62)
            .padding(.trailing, 8)
            .padding(.vertical, 5)
        }
        .contentShape(Rectangle())
    }

    private var status: String {
        guard shells > 0 else { return T("app_running") }
        return T(running ? "shells_running" : "shells_outlive", "\(shells)")
    }
}

private struct RowAction: View {
    let item: AppItem
    let install: () -> Void
    let open: () -> Void

    var body: some View {
        switch (item.status, item.phase) {
        case (_, .downloading), (_, .queued), (_, .verifying), (_, .installing):
            ProgressView().controlSize(.small).frame(width: 64)
        case (.update_available, _):
            Pill(title: T("update"), filled: true, action: install)
        case (.not_installed, _):
            Pill(title: T("install"), filled: false, action: install)
        case (.local, _):
            Color.clear.frame(width: 64, height: 1)
        case (.failed, _) where item.latest != nil:
            Pill(title: T("retry"), filled: false, action: install)
        case (.up_to_date, _):
            Text(T("up_to_date_short"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.subtext)
                .frame(width: 64, alignment: .trailing)
        case (.unknown, _):
            Text(T("unknown_short"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.subtext)
                .frame(width: 64, alignment: .trailing)
        case (.unreleased, _):
            Text(T("coming_soon"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.subtext)
                .frame(width: 64, alignment: .trailing)
        default:
            Color.clear.frame(width: 64, height: 1)
        }
    }
}

// ── 내 기기 ────────────────────────────────────────────────────────────────────

private struct DevicesSection: View {
    let launcher: Launcher
    let fleet: FleetState?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(T("my_devices"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.subtext)
                Spacer(minLength: 8)
                if let fleet, fleet.signedIn {
                    AccountChip(name: fleet.name)
                } else {
                    Text(Brand.shared.account)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.subtext.opacity(0.8))
                }
            }
            .padding(.horizontal, 6)

            switch fleet?.state {
            case "signed_in":
                let others = fleet?.others ?? []
                if others.isEmpty {
                    QuietCard(text: T("no_other_devices", Brand.shared.name))
                }
                let names = Dictionary(launcher.state.apps.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
                ForEach(others) { device in
                    DeviceRow(device: device, names: names, install: { launcher.install(on: device) })
                }
            case "signing_in":
                SigningInCard(cancel: launcher.cancelLogin)
            default:
                SignInCard(login: launcher.login)
            }

            if let message = fleet?.message, !message.isEmpty, fleet?.state != "signing_in" {
                Notice(text: message)
            }
        }
    }
}

private struct SignInCard: View {
    let login: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                MarkTile(size: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(T("signin_title"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text(T("signin_body"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.subtext)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(spacing: 6) {
                ProviderButton(provider: .google) { login("google") }
                ProviderButton(provider: .github) { login("github") }
            }
            LegalLinks()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.card))
    }
}

/// 로그인 단추 — 각 회사의 공식 로고(`brand/providers`)를 바꾸지 않고 싣는다. GitHub 표식만 글자색을 따른다.
private struct ProviderButton: View {
    enum Provider: String {
        case google, github
        var label: String { T(self == .google ? "signin_google" : "signin_github") }
    }

    let provider: Provider
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ProviderLogo(provider: provider)
                    .frame(width: 16, height: 16)
                Text(provider.label)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.text)
            }
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(
                RoundedRectangle(cornerRadius: Theme.controlRadius + 2, style: .continuous)
                    .fill(Theme.button.opacity(hover ? 1 : 0.86))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.controlRadius + 2, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
            .shadow(color: .black.opacity(hover ? 0.10 : 0.05), radius: hover ? 4 : 2, y: 1)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct ProviderLogo: View {
    let provider: ProviderButton.Provider

    var body: some View {
        if let image = Self.image(provider) {
            if provider == .github {
                Image(nsImage: image).renderingMode(.template).resizable().foregroundStyle(Theme.text)
            } else {
                Image(nsImage: image).resizable()
            }
        } else {
            Color.clear
        }
    }

    private static var cache: [String: NSImage] = [:]

    static func image(_ provider: ProviderButton.Provider) -> NSImage? {
        if let hit = cache[provider.rawValue] { return hit }
        guard let url = Bundle.main.url(forResource: provider.rawValue, withExtension: "svg"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = provider == .github
        cache[provider.rawValue] = image
        return image
    }
}

/// 로그인한 계정 — 이름 첫 글자를 브랜드 표식 색 동그라미에.
private struct AccountChip: View {
    let name: String

    var body: some View {
        HStack(spacing: 5) {
            Text(String(name.first.map { String($0).uppercased() } ?? "K"))
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 16, height: 16)
                .background(Circle().fill(LinearGradient(colors: [Theme.markTop, Theme.markBottom], startPoint: .topLeading, endPoint: .bottomTrailing)))
            Text(name)
                .font(.system(size: 11))
                .foregroundStyle(Theme.subtext)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

private struct SigningInCard: View {
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(T("signing_in"))
                .font(.system(size: 12))
                .foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            Pill(title: T("cancel"), filled: false, action: cancel)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.card))
    }
}

private struct QuietCard: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.subtext)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.card))
    }
}

private struct DeviceRow: View {
    let device: Device
    /// 앱 id → 이 화면 언어의 이름. 다른 기기는 제 언어로 올리니 여기서 바꿔 보여 준다.
    let names: [String: String]
    let install: () -> Void

    private func name(_ app: RemoteApp) -> String { names[app.id] ?? app.name }
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            DeviceGlyph(os: device.os, online: device.online)
            VStack(alignment: .leading, spacing: 3) {
                Text(device.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                detail
            }
            Spacer(minLength: 8)
            action
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(hover ? Theme.cardHover : Theme.card)
        )
        .onHover { hover = $0 }
        .opacity(device.online ? 1 : 0.7)
    }

    @ViewBuilder private var detail: some View {
        if let app = device.working {
            VStack(alignment: .leading, spacing: 5) {
                Text(T("remote_phase", name(app), phaseText(app)))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(Theme.accent)
                    .contentTransition(.numericText())
                ProgressLine(value: app.phase == "downloading" && app.progress > 0 ? app.progress : nil)
            }
        } else if let app = device.apps.first(where: { $0.phase == "waiting_quit" }) {
            Label(T("quit_app_to_swap", name(app)), systemImage: "clock")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.subtext)
                .lineLimit(1)
        } else if let app = device.apps.first(where: { $0.status == "failed" && !$0.message.isEmpty }) {
            Text("\(name(app)): \(app.message)")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.warn)
                .lineLimit(2)
        } else {
            Text(summary)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.subtext)
                .lineLimit(1)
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
            Text(T("offline"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.subtext)
                .frame(width: 64, alignment: .trailing)
        } else if device.working != nil {
            ProgressView().controlSize(.small).frame(width: 64)
        } else if !device.updates.isEmpty {
            Pill(title: T("update"), filled: true, action: install)
        } else if device.apps.contains(where: { $0.installed != nil }) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(Theme.good)
                .frame(width: 64, alignment: .trailing)
                .help(T("all_up_to_date"))
        } else {
            Color.clear.frame(width: 64, height: 1)
        }
    }
}

private struct DeviceGlyph: View {
    let os: String
    let online: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.accent.opacity(0.10))
                .frame(width: 34, height: 34)
                .overlay(
                    Image(systemName: os == "windows" ? "pc" : "laptopcomputer")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.accent)
                )
            Circle()
                .fill(online ? Theme.good : Theme.subtext.opacity(0.5))
                .frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(Theme.card, lineWidth: 1.5))
                .offset(x: 2, y: 2)
        }
        .frame(width: 40, height: 40)
    }
}

private struct Pill: View {
    let title: String
    let filled: Bool
    var wide = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(filled ? .white : Theme.accent)
                .padding(.horizontal, 12)
                .frame(minWidth: 64, maxWidth: wide ? .infinity : nil, minHeight: 26)
                .background(
                    RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                        .fill(filled ? Theme.accent.opacity(hover ? 0.86 : 1) : Theme.accent.opacity(hover ? 0.16 : 0.10))
                )
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct ProgressLine: View {
    let value: Double?
    @State private var sweep = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.accent.opacity(0.14))
                if let value {
                    Capsule().fill(Theme.accent).frame(width: max(4, geo.size.width * value))
                        .animation(.linear(duration: 0.25), value: value)
                } else {
                    Capsule().fill(Theme.accent)
                        .frame(width: geo.size.width * 0.3)
                        .offset(x: sweep ? geo.size.width * 0.7 : 0)
                        .onAppear {
                            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { sweep = true }
                        }
                }
            }
        }
        .frame(height: 3)
        .frame(maxWidth: 180)
    }
}

private struct PlaceholderRow: View {
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9).fill(Theme.hairline).frame(width: 34, height: 34).padding(3)
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(Theme.hairline).frame(width: 90, height: 9)
                Capsule().fill(Theme.hairline).frame(width: 150, height: 7)
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius).fill(Theme.card))
    }
}

private struct Notice: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.warn)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: Theme.controlRadius + 2).fill(Theme.warn.opacity(0.10)))
    }
}

private struct Footer: View {
    let state: LauncherState
    let neighbors: Neighbors
    let refresh: () -> Void
    let logout: () -> Void
    let quit: () -> Void
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        HStack(spacing: 8) {
            Text(checkedText)
                .font(.system(size: 11))
                .foregroundStyle(Theme.subtext)
            Spacer()
            Menu {
                if neighbors.petInstalled {
                    Button(T(neighbors.petRunning ? "pet_quit" : "pet_start"), action: neighbors.togglePet)
                    Toggle(T("pet_show"), isOn: Binding(get: { neighbors.petRunning && !neighbors.petHidden },
                                                        set: { _ in neighbors.togglePetShown() }))
                        .disabled(!neighbors.petRunning)
                    Picker(T("pet_size"), selection: Binding(get: { neighbors.petSize }, set: neighbors.setPetSize)) {
                        ForEach(Neighbors.sizes.indices, id: \.self) { Text(T(Neighbors.sizes[$0].key)).tag($0) }
                    }
                    .disabled(!neighbors.petRunning)
                    Picker(T("pet_voice"), selection: Binding(get: { neighbors.petVoice }, set: neighbors.setPetVoice)) {
                        ForEach(Neighbors.voices.indices, id: \.self) { Text(T(Neighbors.voices[$0].key)).tag($0) }
                    }
                    .disabled(!neighbors.petRunning)
                    Divider()
                }
                Button(T("check_again"), action: refresh)
                Toggle(T("open_at_login"), isOn: Binding(get: { atLogin }, set: setLogin))
                Divider()
                ForEach(LegalDocument.allCases, id: \.self) { document in
                    Button(document.title) { NSWorkspace.shared.open(document.url) }
                }
                if let fleet = state.fleet, fleet.signedIn {
                    Divider()
                    Button(T("sign_out_of_named", Brand.shared.account, fleet.name), action: logout)
                }
                Divider()
                Button(T("quit_app", Brand.shared.name), action: quit)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.subtext)
                    .frame(width: 26, height: 22)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var checkedText: String {
        if state.checking { return T("checking") }
        guard state.checked_at_ms > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(state.checked_at_ms) / 1000)
        if Date().timeIntervalSince(date) < 60 { return T("checked_now") }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: Brand.lang == "ko" ? "ko_KR" : "en_US")
        f.unitsStyle = .short
        return T("checked_ago", f.localizedString(for: date, relativeTo: Date()))
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {}
        atLogin = SMAppService.mainApp.status == .enabled
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    var spinning = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.subtext)
                .rotationEffect(.degrees(spinning ? 360 : 0))
                .animation(spinning ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: spinning)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: Theme.controlRadius).fill(hover ? Theme.hairline : .clear))
        }
        .buttonStyle(.plain)
        .help(help)
        .disabled(spinning)
        .onHover { hover = $0 }
    }
}
