import AppKit
import SwiftUI

/// 빌드에 박힌 브랜드(`brand/brand.json`) — 색과 화면 글. 색은 [밝은 판, 어두운 판], 글은 한국어·영어 중 시스템 언어로 고른 것.
/// `KASALAUNCHER_LANG=ko|en` 이 있으면 그것을 따른다. 엔진도 같은 언어를 받는다(`Launcher` 가 넘긴다).
struct Brand: Decodable {
    let colors: [String: [String]]
    let text: [String: [String: String]]

    static let lang: String = {
        let hint = ProcessInfo.processInfo.environment["KASALAUNCHER_LANG"] ?? Locale.preferredLanguages.first ?? "ko"
        return hint.lowercased().hasPrefix("ko") ? "ko" : "en"
    }()

    static let shared: Brand = {
        let data = Data(String(cString: kl_brand_json()).utf8)
        guard let brand = try? JSONDecoder().decode(Brand.self, from: data) else {
            fatalError("brand.json 을 읽지 못했어요")
        }
        return brand
    }()

    var name: String { t("name") }
    var account: String { t("account") }

    /// 그 말의 글 — 고른 언어에 없으면 한국어, 그것도 없으면 열쇠.
    func t(_ key: String, _ args: [String] = []) -> String {
        var s = text[Brand.lang]?[key] ?? text["ko"]?[key] ?? key
        for (i, a) in args.enumerated() { s = s.replacingOccurrences(of: "{\(i)}", with: a) }
        return s
    }

    func nsColor(_ key: String) -> NSColor {
        let pair = colors[key] ?? ["#000000", "#FFFFFF"]
        let light = NSColor(hexString: pair[0])
        let dark = NSColor(hexString: pair.count > 1 ? pair[1] : pair[0])
        return NSColor(name: nil) { $0.isDark ? dark : light }
    }

    func color(_ key: String) -> Color { Color(nsColor: nsColor(key)) }
}

/// 화면 글 한 줄 — `T("summary_local", "\(n)")`.
func T(_ key: String, _ args: String...) -> String { Brand.shared.t(key, args) }

extension NSColor {
    convenience init(hexString: String) {
        let hex = UInt32(hexString.dropFirst(), radix: 16) ?? 0
        self.init(hex: hex)
    }
}
