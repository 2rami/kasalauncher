#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformColor = UIColor
#endif
import SwiftUI

/// 빌드에 박힌 브랜드(`brand/brand.json`) — 색과 화면 글. 맥 런처와 아이폰 런처가 같이 쓴다.
/// 색은 [밝은 판, 어두운 판], 글은 한국어·영어 중 시스템 언어로 고른 것(`KASALAUNCHER_LANG=ko|en` 이 있으면 그것).
struct Brand: Decodable {
    let colors: [String: [String]]
    let text: [String: [String: String]]

    static let lang: String = {
        let hint = ProcessInfo.processInfo.environment["KASALAUNCHER_LANG"] ?? Locale.preferredLanguages.first ?? "ko"
        return hint.lowercased().hasPrefix("ko") ? "ko" : "en"
    }()

    static let shared: Brand = {
        guard let brand = try? JSONDecoder().decode(Brand.self, from: source()) else {
            fatalError("brand.json 을 읽지 못했어요")
        }
        return brand
    }()

    /// 맥은 Zig 코어에 박힌 원문, 아이폰은 앱 묶음의 파일.
    private static func source() -> Data {
        #if os(macOS)
        return Data(String(cString: kl_brand_json()).utf8)
        #else
        guard let url = Bundle.main.url(forResource: "brand", withExtension: "json"), let data = try? Data(contentsOf: url) else { return Data() }
        return data
        #endif
    }

    var name: String { t("name") }
    var account: String { t("account") }

    /// 그 말의 글 — 고른 언어에 없으면 한국어, 그것도 없으면 열쇠.
    func t(_ key: String, _ args: [String] = []) -> String {
        var s = text[Brand.lang]?[key] ?? text["ko"]?[key] ?? key
        for (i, a) in args.enumerated() { s = s.replacingOccurrences(of: "{\(i)}", with: a) }
        return s
    }

    func platformColor(_ key: String) -> PlatformColor {
        let pair = colors[key] ?? ["#000000", "#FFFFFF"]
        let light = PlatformColor(hexString: pair[0])
        let dark = PlatformColor(hexString: pair.count > 1 ? pair[1] : pair[0])
        #if os(macOS)
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
        #else
        return UIColor { $0.userInterfaceStyle == .dark ? dark : light }
        #endif
    }

    func color(_ key: String) -> Color { Color(platformColor(key)) }
}

/// 화면 글 한 줄 — `T("summary_local", "\(n)")`.
func T(_ key: String, _ args: String...) -> String { Brand.shared.t(key, args) }

enum LegalDocument: String, CaseIterable {
    case terms
    case privacy

    var title: String { T(self == .terms ? "terms_of_service" : "privacy_policy") }

    var url: URL {
        let languagePath = Brand.lang == "en" ? "en/" : ""
        return URL(string: "https://kasa.page/\(languagePath)\(rawValue)/")!
    }
}

struct LegalLinks: View {
    var body: some View {
        HStack(spacing: 16) {
            ForEach(LegalDocument.allCases, id: \.self) { document in
                Link(document.title, destination: document.url)
            }
        }
        .font(.footnote)
    }
}

extension PlatformColor {
    convenience init(hexString: String) {
        let hex = UInt32(hexString.dropFirst(), radix: 16) ?? 0
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
