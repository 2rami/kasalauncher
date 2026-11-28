// Windows 화면이 쓰는 로그인 단추 로고(PNG)를 SVG 에서 굽는다 — GDI+ 는 SVG 를 못 그린다.
// swift brand/render-providers.swift  (맥에서, providers/ 의 SVG 가 바뀌었을 때만)
import AppKit

let dir = URL(fileURLWithPath: CommandLine.arguments.first.map { ($0 as NSString).deletingLastPathComponent } ?? ".")
    .appendingPathComponent("providers")

func render(_ svg: String, _ out: String, size: Int, tint: NSColor?) {
    guard let image = NSImage(contentsOf: dir.appendingPathComponent(svg)) else { fatalError("\(svg) 를 못 읽었어요") }
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    image.draw(in: rect)
    if let tint {
        tint.set()
        rect.fill(using: .sourceAtop)
    }
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(out))
}

render("google.svg", "google-48.png", size: 48, tint: nil)
render("github.svg", "github-48.png", size: 48, tint: NSColor(srgbRed: 0.14, green: 0.2, blue: 0.3, alpha: 1))
render("github.svg", "github-white-48.png", size: 48, tint: .white)
