import AppKit
import SwiftUI

/// 카사런처의 표식 — 네 칸 격자 중 오른쪽 아래 칸이 내려받는 화살표다.
/// 메뉴 막대 아이콘·머리 표식·앱 아이콘(`make-icon.swift`)이 같은 모양을 쓴다.
enum Mark {
    /// 단위 정사각형(0…1) 안의 네 칸 자리.
    static let tiles: [CGRect] = [
        CGRect(x: 0.0, y: 0.0, width: 0.44, height: 0.44),
        CGRect(x: 0.56, y: 0.0, width: 0.44, height: 0.44),
        CGRect(x: 0.0, y: 0.56, width: 0.44, height: 0.44),
    ]
    static let arrowTile = CGRect(x: 0.56, y: 0.56, width: 0.44, height: 0.44)

    static func path(in rect: CGRect, tileRadius: CGFloat) -> Path {
        var p = Path()
        for t in tiles {
            p.addRoundedRect(in: scaled(t, rect), cornerSize: CGSize(width: tileRadius, height: tileRadius))
        }
        return p
    }

    /// 오른쪽 아래 칸의 화살표.
    static func arrow(in rect: CGRect, lineWidth: CGFloat) -> Path {
        let r = scaled(arrowTile, rect)
        var p = Path()
        let cx = r.midX
        p.move(to: CGPoint(x: cx, y: r.minY + r.height * 0.12))
        p.addLine(to: CGPoint(x: cx, y: r.maxY - r.height * 0.18))
        p.move(to: CGPoint(x: cx - r.width * 0.30, y: r.maxY - r.height * 0.44))
        p.addLine(to: CGPoint(x: cx, y: r.maxY - r.height * 0.14))
        p.addLine(to: CGPoint(x: cx + r.width * 0.30, y: r.maxY - r.height * 0.44))
        return p.strokedPath(StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
    }

    private static func scaled(_ t: CGRect, _ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX + t.minX * rect.width, y: rect.minY + t.minY * rect.height,
               width: t.width * rect.width, height: t.height * rect.height)
    }

    /// 메뉴 막대용 견본 그림. 업데이트가 있으면 화살표 칸 대신 꽉 찬 점을 찍는다.
    static func menuBarImage(badge: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { bounds in
            let rect = bounds.insetBy(dx: 2, dy: 2)
            let ctx = NSGraphicsContext.current!.cgContext
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.addPath(path(in: rect, tileRadius: 1.6).cgPath)
            ctx.fillPath()
            if badge {
                let r = scaled(arrowTile, rect).insetBy(dx: 0.4, dy: 0.4)
                ctx.fillEllipse(in: r)
            } else {
                ctx.addPath(arrow(in: rect, lineWidth: 1.5).cgPath)
                ctx.fillPath()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// 머리의 표식 — 강조색 판 위의 흰 격자.
struct MarkTile: View {
    var size: CGFloat = 26
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x4A8AF0), Color(hex: 0x2356B8)], startPoint: .topLeading, endPoint: .bottomTrailing))
            MarkShape(inset: 0.24, lineWidth: 0.075)
                .fill(.white)
        }
        .frame(width: size, height: size)
        .background(
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(Color(hex: 0x2356B8).opacity(0.30))
                .offset(y: 1.5)
                .blur(radius: 2)
        )
    }
}

/// 표식의 칸과 화살표를 한 모양으로 — Canvas 로 그리면 처음 뜰 때 수백 MB 를 잡았다.
private struct MarkShape: Shape {
    let inset: CGFloat
    let lineWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: rect.width * inset, dy: rect.height * inset)
        var p = Mark.path(in: r, tileRadius: rect.width * 0.05)
        p.addPath(Mark.arrow(in: r, lineWidth: rect.width * lineWidth))
        return p
    }
}

/// 깔린 앱은 그 앱 아이콘, 아니면 앱 색의 머리글자 판.
struct AppGlyph: View {
    let item: AppItem
    var size: CGFloat = 38

    var body: some View {
        if let path = item.path, let icon = IconCache.icon(for: path) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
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

    static func forget() { icons.removeAll() }
}
