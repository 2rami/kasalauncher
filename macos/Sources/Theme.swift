import AppKit
import SwiftUI

/// 색은 브랜드(`brand/brand.json`)에서, 모서리·폭은 카사 앱 공통 Cloud OS 토큰(카사텀 `docs/design.md` A안 — 조작부 6, 판 10).
/// 판 바탕과 카드는 흐린 창 위의 반투명 겹이라 브랜드의 불투명 색 대신 흰빛 겹으로 둔다.
enum Theme {
    static let accent = Brand.shared.color("accent")
    static let text = Brand.shared.color("text")
    static let subtext = Brand.shared.color("subtext")
    static let button = Brand.shared.color("button")
    static let markTop = Brand.shared.color("mark_top")
    static let markBottom = Brand.shared.color("mark_bottom")
    static let card = Color(nsColor: NSColor(name: nil) { a in
        a.isDark ? NSColor.white.withAlphaComponent(0.06) : NSColor.white.withAlphaComponent(0.72)
    })
    static let cardHover = Color(nsColor: NSColor(name: nil) { a in
        a.isDark ? NSColor.white.withAlphaComponent(0.10) : NSColor.white.withAlphaComponent(0.95)
    })
    static let hairline = Color(nsColor: NSColor(name: nil) { a in
        a.isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor(hex: 0x24344D).withAlphaComponent(0.08)
    })
    /// 흐린 바탕 위에 한 겹 — 브랜드 바탕색 쪽으로 기울인다.
    static let wash = Color(nsColor: NSColor(name: nil) { a in
        Brand.shared.platformColor("background").resolved(for: a).withAlphaComponent(a.isDark ? 0.35 : 0.55)
    })
    static let good = Brand.shared.color("good")
    static let warn = Brand.shared.color("warn")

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
        case "kasarig": return (Color(hex: 0xC85A7E), Color(hex: 0x8E3459))
        default: return (Color(hex: 0x8A7CE0), Color(hex: 0x5A4DB0))
        }
    }

}

extension NSColor {
    /// 동적 색을 주어진 모양(밝은·어두운 판)으로 푼다.
    func resolved(for appearance: NSAppearance) -> NSColor {
        var out = self
        appearance.performAsCurrentDrawingAppearance { out = self.usingColorSpace(.sRGB) ?? self }
        return out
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
