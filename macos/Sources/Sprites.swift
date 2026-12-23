import AppKit

/// 메뉴에 서는 캐릭터의 몸짓. 뜻과 박자는 카사텀 화면과 같다 — 일하면 걷고, 사람을 부르면 손을 흔들고, 끝나면 만세한다.
enum Pose: String {
    case idle, walk, wave, cheer

    /// 한 장을 보이는 시간(초). 서 있는 것은 움직이지 않는다 — 메뉴에서 움직이는 것은 볼 일이 있는 세션뿐이다.
    var beat: TimeInterval? {
        switch self {
        case .idle: nil
        case .walk: 0.14
        case .wave: 0.25
        case .cheer: 0.333
        }
    }
}

/// 카사텀이 내주는 캐릭터 그림(`GET /character-sprite`)을 메뉴 줄 크기로 줄여 쥐고 있다. 처음 보는 캐릭터는 뒤에서 받아 온다.
@MainActor
final class SpriteBook {
    nonisolated static let size = NSSize(width: 24, height: 32)

    private var strips: [String: [NSImage]] = [:]
    private var asked: Set<String> = []

    /// 아직 못 받았으면 nil 이고 받기 시작한다.
    func strip(_ slug: String, _ pose: Pose) -> [NSImage]? {
        let key = "\(slug)/\(pose.rawValue)"
        if let hit = strips[key] { return hit }
        if asked.insert(key).inserted {
            Task {
                let frames = await Self.load(slug, pose)
                if !frames.isEmpty { strips[key] = frames }
            }
        }
        // 카사텀이 꺼져 이 몸짓을 못 받아도 전에 본 캐릭터면 그 그림으로 세워 둔다.
        return strips.first { $0.key.hasPrefix(slug + "/") }.map { [$0.value[0]] }
    }

    /// 카사텀이 꺼져 있어 못 받은 것은 다음에 메뉴를 열 때 다시 받는다.
    func retryMissing() { asked = asked.filter { strips[$0] != nil } }

    private nonisolated static func load(_ slug: String, _ pose: Pose) async -> [NSImage] {
        struct Status: Decodable {
            struct Motion: Decodable { let motion: String; let frames: Int }
            let motions: [Motion]
        }
        guard let data = await Kasaterm.get("character-sprite-status", ["slug": slug]),
              let motions = try? JSONDecoder().decode(Status.self, from: data).motions,
              let motion = motions.first(where: { $0.motion == pose.rawValue }) ?? motions.first(where: { $0.motion == Pose.idle.rawValue })
        else { return [] }
        var pictures: [CGImage] = []
        for frame in 0..<min(motion.frames, 12) {
            guard let png = await Kasaterm.get("character-sprite", ["slug": slug, "motion": motion.motion, "frame": "\(frame)"]),
                  let source = CGImageSourceCreateWithData(png as CFData, nil),
                  let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
            pictures.append(picture)
        }
        return fit(pictures)
    }

    /// 낱장마다 여백이 넓다. 한 몸짓의 모든 장을 합친 테두리로 똑같이 잘라 크기와 발 자리가 장마다 흔들리지 않게 한다.
    /// 원본(512px)을 쥐고 있으면 캐릭터마다 수 MB 라 줄인 그림만 남긴다.
    private nonisolated static func fit(_ pictures: [CGImage]) -> [NSImage] {
        let bounds = pictures.map(inked).reduce(CGRect.null) { $0.union($1) }
        guard !bounds.isEmpty else { return [] }
        let pixels = CGSize(width: size.width * 2, height: size.height * 2)
        let scale = min(pixels.width / bounds.width, pixels.height / bounds.height)
        let width = bounds.width * scale
        return pictures.compactMap { picture in
            guard let part = picture.cropping(to: bounds),
                  let ctx = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(part, in: CGRect(x: (pixels.width - width) / 2, y: 0, width: width, height: bounds.height * scale))
            return ctx.makeImage().map { NSImage(cgImage: $0, size: size) }
        }
    }

    /// 그림이 있는 자리(위가 0). 넷 중 한 점만 보아도 테두리는 충분히 맞는다.
    private nonisolated static func inked(_ picture: CGImage) -> CGRect {
        let step = 4, w = max(picture.width / step, 1), h = max(picture.height / step, 1)
        var alpha = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &alpha, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return .null }
        ctx.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
        var box = CGRect.null
        for y in 0..<h {
            for x in 0..<w where alpha[y * w + x] > 16 { box = box.union(CGRect(x: x, y: y, width: 1, height: 1)) }
        }
        guard !box.isNull else { return .null }
        let sx = CGFloat(picture.width) / CGFloat(w), sy = CGFloat(picture.height) / CGFloat(h)
        return CGRect(x: box.minX * sx, y: box.minY * sy, width: box.width * sx, height: box.height * sy)
            .insetBy(dx: -CGFloat(step), dy: -CGFloat(step))
            .intersection(CGRect(x: 0, y: 0, width: picture.width, height: picture.height)).integral
    }
}

/// 열린 메뉴의 캐릭터를 움직인다. 메뉴가 떠 있는 동안 메인 루프는 메뉴를 좇는 모드라 타이머를 그 모드에도 건다.
@MainActor
final class Stage {
    private struct Actor {
        weak var item: NSMenuItem?
        let slug: String
        let pose: Pose
        var shown: NSImage?
    }

    private let sprites = SpriteBook()
    private var actors: [Actor] = []
    private var timer: Timer?

    func clear() {
        actors = []
        sprites.retryMissing()
    }

    /// 그림이 오기 전까지는 줄에 있던 그림이 그대로 선다.
    func add(_ item: NSMenuItem, slug: String, pose: Pose) {
        actors.append(Actor(item: item, slug: slug, pose: pose))
        draw(actors.count - 1, at: Date().timeIntervalSinceReferenceDate)
    }

    func start() {
        guard timer == nil, !actors.isEmpty else { return }
        let timer = Timer(timeInterval: 0.07, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = Date().timeIntervalSinceReferenceDate
                for i in self.actors.indices { self.draw(i, at: now) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func draw(_ i: Int, at now: TimeInterval) {
        guard let item = actors[i].item, let frames = sprites.strip(actors[i].slug, actors[i].pose) else { return }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let frame = still ? 0 : actors[i].pose.beat.map { Int(now / $0) % frames.count } ?? 0
        // 대신 세운 그림은 장 수가 다르다.
        let picture = frames[frame % frames.count]
        guard picture !== actors[i].shown else { return }
        actors[i].shown = picture
        item.image = picture
    }
}
