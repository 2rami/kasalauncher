// 앱 아이콘을 코드로 그려 iconset 을 만든다 — `swift make-icon.swift <out.iconset>` 뒤 `iconutil -c icns`.
// 모양은 Glyphs.swift 의 `Mark` 와 같다(네 칸 격자, 오른쪽 아래 칸이 내려받는 화살표).
import AppKit

func draw(size px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px) / 1024
    ctx.scaleBy(x: s, y: s)

    // macOS 아이콘 격자: 1024 안의 824 판, 아래로 떨어지는 그림자.
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let platePath = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    ctx.addPath(platePath)
    ctx.setFillColor(NSColor(srgbRed: 0.16, green: 0.36, blue: 0.75, alpha: 1).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(platePath)
    ctx.clip()
    let colors = [NSColor(srgbRed: 0.33, green: 0.60, blue: 0.98, alpha: 1).cgColor,
                  NSColor(srgbRed: 0.14, green: 0.33, blue: 0.74, alpha: 1).cgColor] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 200, y: 924), end: CGPoint(x: 824, y: 100), options: [])
    // 위쪽의 옅은 빛.
    let gloss = [NSColor.white.withAlphaComponent(0.20).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray
    let glossGradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: gloss, locations: [0, 1])!
    ctx.drawLinearGradient(glossGradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])
    ctx.restoreGState()

    // 표식 — 위아래가 뒤집힌 좌표라 y 를 아래에서부터 센다.
    let mark = CGRect(x: 300, y: 300, width: 424, height: 424)
    let tile = mark.width * 0.44
    let gap = mark.width * 0.12
    let r: CGFloat = 40
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: NSColor(srgbRed: 0.05, green: 0.15, blue: 0.4, alpha: 0.35).cgColor)
    ctx.setFillColor(NSColor.white.cgColor)
    for (cx, cy) in [(0, 1), (1, 1), (0, 0)] as [(CGFloat, CGFloat)] {
        let rect = CGRect(x: mark.minX + cx * (tile + gap), y: mark.minY + cy * (tile + gap), width: tile, height: tile)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
    }
    ctx.fillPath()

    let arrowTile = CGRect(x: mark.minX + tile + gap, y: mark.minY, width: tile, height: tile)
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineWidth(34)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    let cx = arrowTile.midX
    ctx.move(to: CGPoint(x: cx, y: arrowTile.maxY - tile * 0.10))
    ctx.addLine(to: CGPoint(x: cx, y: arrowTile.minY + tile * 0.20))
    ctx.move(to: CGPoint(x: cx - tile * 0.32, y: arrowTile.minY + tile * 0.48))
    ctx.addLine(to: CGPoint(x: cx, y: arrowTile.minY + tile * 0.14))
    ctx.addLine(to: CGPoint(x: cx + tile * 0.32, y: arrowTile.minY + tile * 0.48))
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    let data = draw(size: points * scale).representation(using: .png, properties: [:])!
    try data.write(to: out.appendingPathComponent(name))
}
