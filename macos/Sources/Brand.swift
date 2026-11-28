import AppKit
import SwiftUI

/// 빌드에 박힌 브랜드(`brand/brand.json`) — 이름·색·문구. 색은 [밝은 판, 어두운 판].
struct Brand: Decodable {
    let name: String
    let account: String
    let colors: [String: [String]]
    let copy: [String: String]

    static let shared: Brand = {
        let data = Data(String(cString: kl_brand_json()).utf8)
        guard let brand = try? JSONDecoder().decode(Brand.self, from: data) else {
            fatalError("brand.json 을 읽지 못했어요")
        }
        return brand
    }()

    func text(_ key: String) -> String { copy[key] ?? key }

    func nsColor(_ key: String) -> NSColor {
        let pair = colors[key] ?? ["#000000", "#FFFFFF"]
        let light = NSColor(hexString: pair[0])
        let dark = NSColor(hexString: pair.count > 1 ? pair[1] : pair[0])
        return NSColor(name: nil) { $0.isDark ? dark : light }
    }

    func color(_ key: String) -> Color { Color(nsColor: nsColor(key)) }
}

extension NSColor {
    convenience init(hexString: String) {
        let hex = UInt32(hexString.dropFirst(), radix: 16) ?? 0
        self.init(hex: hex)
    }
}
