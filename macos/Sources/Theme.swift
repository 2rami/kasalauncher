import AppKit
import SwiftUI

/// 카사 앱 공통의 Cloud OS 토큰(카사텀 `docs/design.md` A안) — 조작부 6, 판 10, 강조 #2F6FD4.
enum Theme {
    static let accent = dynamic(light: 0x2F6FD4, dark: 0x5B8FE8)
    static let text = dynamic(light: 0x24344D, dark: 0xE8EEF5)
    static let subtext = dynamic(light: 0x667790, dark: 0x9BAAB8)
    static let card = Color(nsColor: NSColor(name: nil) { a in
        a.isDark ? NSColor.white.withAlphaComponent(0.06) : NSColor.white.withAlphaComponent(0.72)
    })
    static let cardHover = Color(nsColor: NSColor(name: nil) { a in
        a.isDark ? NSColor.white.withAlphaComponent(0.10) : NSColor.white.withAlphaComponent(0.95)
    })
    static let hairline = Color(nsColor: NSColor(name: nil) { a in
        a.isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor(hex: 0x24344D).withAlphaComponent(0.08)
    })
    /// 흐린 바탕 위에 한 겹 — Cloud OS 바탕색 쪽으로 기울인다.
    static let wash = Color(nsColor: NSColor(name: nil) { a in
        a.isDark ? NSColor(hex: 0x161A20).withAlphaComponent(0.35) : NSColor(hex: 0xEAF0F8).withAlphaComponent(0.55)
    })
    static let good = dynamic(light: 0x2E9E6B, dark: 0x5FCB97)
    static let warn = dynamic(light: 0xC2522D, dark: 0xF08A63)

    static let panelRadius: CGFloat = 12
    static let cardRadius: CGFloat = 10
    static let controlRadius: CGFloat = 6
    static let width: CGFloat = 372

    /// 아직 안 깐 앱의 자리 그림 색.
    static func tint(for id: String) -> (Color, Color) {
        switch id {
        case "kasaterm": return (Color(hex: 0x3D7FE6), Color(hex: 0x2353B0))
        case "kasadesk": return (Color(hex: 0x2FB3A3), Color(hex: 0x1D7F86))
        case "kasalite": return (Color(hex: 0x7C8DA8), Color(hex: 0x4D5D78))
        case "kasa-studio": return (Color(hex: 0xE07AA5), Color(hex: 0xA94B86))
        case "kasa-browser": return (Color(hex: 0xF0A04B), Color(hex: 0xC4672A))
        default: return (Color(hex: 0x8A7CE0), Color(hex: 0x5A4DB0))
        }
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.isDark ? NSColor(hex: dark) : NSColor(hex: light) })
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

/// 창 뒤 바탕을 흐리게 비추는 판.
struct BackdropView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
