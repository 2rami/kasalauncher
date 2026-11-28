import SwiftUI
import ServiceManagement

struct PanelView: View {
    let launcher: Launcher
    var onQuit: () -> Void = { NSApp.terminate(nil) }

    var body: some View {
        let state = launcher.state
        VStack(spacing: 0) {
            Header(state: state, refresh: launcher.refresh)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)

            if !state.updates.isEmpty {
                UpdateAllButton(count: state.updates.count, busy: state.apps.contains { $0.busy }, action: launcher.installAll)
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
                    AppRow(item: item, install: { launcher.install(item) }, open: { launcher.open(item) })
                }
                if state.apps.isEmpty {
                    ForEach(0..<3, id: \.self) { _ in PlaceholderRow() }
                }
            }
            .padding(.horizontal, 10)

            Footer(state: state, refresh: launcher.refresh, quit: onQuit)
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
                Text("카사런처")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(summary)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.subtext)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 8)
            IconButton(symbol: "arrow.clockwise", help: "다시 확인", spinning: state.checking, action: refresh)
        }
    }

    private var summary: String {
        if state.checking && state.apps.allSatisfy({ $0.status == .checking }) { return "앱을 확인하는 중" }
        let n = state.updates.count
        if n > 0 { return "업데이트 \(n)개가 있어요" }
        if state.apps.contains(where: { $0.status == .unknown }) { return "최신 판을 확인하지 못했어요" }
        let installed = state.apps.filter { $0.installed != nil }.count
        return installed == 0 ? "설치할 앱을 골라요" : "모두 최신이에요"
    }
}

private struct UpdateAllButton: View {
    let count: Int
    let busy: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text(busy ? "업데이트하는 중" : "모두 업데이트")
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

private struct AppRow: View {
    let item: AppItem
    let install: () -> Void
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            AppGlyph(item: item, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    if item.status == .up_to_date, let v = item.installed {
                        Text(v)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.subtext)
                    }
                }
                detail
            }
            Spacer(minLength: 8)
            RowAction(item: item, install: install)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(hover ? Theme.cardHover : Theme.card)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius))
        .onHover { hover = $0 }
        .onTapGesture(count: 2) { if item.installed != nil { open() } }
        .help(item.installed != nil ? "두 번 누르면 \(item.name)을(를) 열어요" : "")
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
            Label("앱을 끄면 바로 바꿔 넣어요", systemImage: "clock")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.subtext)
        case .idle:
            if item.status == .failed, !item.message.isEmpty {
                Text(item.message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.warn)
                    .lineLimit(2)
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
        case .queued: return "차례를 기다리는 중"
        case .downloading:
            guard let p = item.progress else { return "받는 중" }
            let done = ByteCountFormatter.string(fromByteCount: Int64(Double(item.size) * p), countStyle: .file)
            return "받는 중 \(Int(p * 100))% · \(done) / \(sizeText)"
        case .verifying: return "확인하는 중"
        case .installing: return "바꿔 넣는 중"
        default: return ""
        }
    }
}

private struct RowAction: View {
    let item: AppItem
    let install: () -> Void

    var body: some View {
        switch (item.status, item.phase) {
        case (_, .downloading), (_, .queued), (_, .verifying), (_, .installing):
            ProgressView().controlSize(.small).frame(width: 64)
        case (.update_available, _):
            Pill(title: "업데이트", filled: true, action: install)
        case (.not_installed, _):
            Pill(title: "설치", filled: false, action: install)
        case (.failed, _) where item.latest != nil:
            Pill(title: "다시", filled: false, action: install)
        case (.up_to_date, _):
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(Theme.good)
                .frame(width: 64, alignment: .trailing)
                .help("최신이에요")
        case (.unknown, _):
            Text("확인 못 함")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.subtext)
                .frame(width: 64, alignment: .trailing)
        case (.unreleased, _):
            Text("준비 중")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.subtext)
                .frame(width: 64, alignment: .trailing)
        default:
            Color.clear.frame(width: 64, height: 1)
        }
    }
}

private struct Pill: View {
    let title: String
    let filled: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(filled ? .white : Theme.accent)
                .padding(.horizontal, 12)
                .frame(minWidth: 64, minHeight: 26)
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
    let refresh: () -> Void
    let quit: () -> Void
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        HStack(spacing: 8) {
            Text(checkedText)
                .font(.system(size: 11))
                .foregroundStyle(Theme.subtext)
            Spacer()
            Menu {
                Button("다시 확인", action: refresh)
                Toggle("로그인할 때 열기", isOn: Binding(get: { atLogin }, set: setLogin))
                Divider()
                Button("카사런처 끝내기", action: quit)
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
        if state.checking { return "확인하는 중" }
        guard state.checked_at_ms > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(state.checked_at_ms) / 1000)
        if Date().timeIntervalSince(date) < 60 { return "방금 확인했어요" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.unitsStyle = .short
        return "\(f.localizedString(for: date, relativeTo: Date())) 확인"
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
