import AppKit
import SwiftUI

/// 카사런처의 표식 — 우산(카사). 메뉴 막대 아이콘이 이 모양이고, 카사텀이 쓰던 그 Lucide 우산이라 카사텀이 런처에
/// 아이콘을 맡긴 뒤에도 메뉴 막대의 카사 우산은 하나다. 판 머리와 앱 아이콘은 캐릭터 넷이 모인 그림(`brand/launcher-icon.png`)이다.
/// Windows 알림 영역(`src/winui.zig` `umbrellaLines`)과 같은 선이다.
enum Mark {
    /// 24 단위(위가 0) Lucide 우산을 rect 에 맞춘 선들 — 덮개(닫힌 선), 자루와 고리, 꼭지.
    static func umbrella(in rect: CGRect) -> [[CGPoint]] {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.midX - 12 * s, oy = rect.midY - 12 * s
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        func arc(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, from a: CGFloat, to b: CGFloat, steps: Int) -> [CGPoint] {
            (0...steps).map { i in
                let t = (a + (b - a) * CGFloat(i) / CGFloat(steps)) * .pi / 180
                return p(cx + r * cos(t), cy + r * sin(t))
            }
        }
        let canopy = arc(12, 14.287, 10.284, from: 194.42, to: 345.58, steps: 24) + [p(21, 13), p(3, 13), p(2.039, 11.726)]
        let handle = [p(12, 13)] + arc(14, 20, 2, from: 180, to: 0, steps: 8)
        return [canopy, handle, [p(12, 2), p(12, 4)]]
    }

    /// 메뉴 막대용 견본 그림. 업데이트가 있으면 오른쪽 위에 점을 찍는다(둘레를 비워 덮개와 붙지 않게).
    static func menuBarImage(badge: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { bounds in
            let ctx = NSGraphicsContext.current!.cgContext
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for line in umbrella(in: bounds.insetBy(dx: 1, dy: 1)) { ctx.addLines(between: line) }
            ctx.strokePath()
            if badge {
                let dot = CGRect(x: bounds.maxX - 5.5, y: bounds.minY + 0.5, width: 5, height: 5)
                ctx.setBlendMode(.clear)
                ctx.fillEllipse(in: dot.insetBy(dx: -1, dy: -1))
                ctx.setBlendMode(.normal)
                ctx.setFillColor(NSColor.black.cgColor)
                ctx.fillEllipse(in: dot)
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// 판 머리의 런처 그림 — 캐릭터 넷이 모인 앱 아이콘(`brand/launcher-icon-128.png`).
struct MarkTile: View {
    var size: CGFloat = 26
    var body: some View {
        Group {
            if let image = IconCache.launcher() {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.markTop, Theme.markBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .frame(width: size, height: size)
        .shadow(color: Theme.markBottom.opacity(0.25), radius: 2, y: 1)
    }
}

/// 앱 아이콘 — 런처에 실어 온 그 앱의 아이콘(`brand/apps`)이 먼저다. 안 깔린 앱도 같은 얼굴로 보이게.
/// 실어 오지 않은 앱은 깔린 앱의 아이콘, 그것도 없으면 앱 색의 머리글자 판.
struct AppGlyph: View {
    let item: AppItem
    var size: CGFloat = 38

    var body: some View {
        if let icon = IconCache.bundled(item.id) ?? item.path.flatMap({ IconCache.icon(for: $0) }) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .opacity(item.status == .unreleased ? 0.55 : 1)
        } else {
            let (top, bottom) = Theme.tint(for: item.id)
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                Text(String(item.name.prefix(1)))
                    .font(.system(size: size * 0.44, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: size * 0.84, height: size * 0.84)
            .frame(width: size, height: size)
            .opacity(item.status == .unreleased ? 0.55 : 1)
        }
    }
}

/// 앱 아이콘은 판을 다시 그릴 때마다 읽지 않는다 — 판은 바쁠 때 초당 네 번 다시 그려진다.
@MainActor
enum IconCache {
    private static var icons: [String: NSImage] = [:]

    static func icon(for path: String) -> NSImage? {
        if let hit = icons[path] { return hit }
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 64, height: 64)
        icons[path] = icon
        return icon
    }

    static func bundled(_ id: String) -> NSImage? {
        let key = "bundled:" + id
        if let hit = icons[key] { return hit }
        guard let url = Bundle.main.url(forResource: id, withExtension: "png", subdirectory: "apps"),
              let icon = NSImage(contentsOf: url) else { return nil }
        icons[key] = icon
        return icon
    }

    static func launcher() -> NSImage? {
        if let hit = icons["bundled:launcher"] { return hit }
        guard let url = Bundle.main.url(forResource: "launcher-icon-128", withExtension: "png"),
              let icon = NSImage(contentsOf: url) else { return nil }
        icons["bundled:launcher"] = icon
        return icon
    }

    static func forget() { icons = icons.filter { $0.key.hasPrefix("bundled:") } }
}
