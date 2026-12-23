import AppKit

/// 카사텀이 런처에 맡긴 메뉴 막대 일. 런처가 돌면 카사텀은 제 우산을 내리고(카사텀 `app/kasaterm/src/tray.rs`), 그 메뉴에
/// 있던 셸 상태·카사텀 끝내기와 카사펫 칸이 런처로 온다. 약속은 카사텀 쪽과 같다 — 끝내기는 분산 알림
/// `com.kasa.kasaterm.quit`, 펫은 `tray/pet.rs` 와 같은 번들·알림·설정 키.
@Observable
@MainActor
final class Neighbors {
    static let kasaterm = "com.kasa.kasaterm"
    static let pet = "com.kasa.kasapet"
    /// 펫의 크기·말소리 — 펫의 기본 배율 2.4 가 「보통」, 원래 소리가 「보통」이다.
    static let sizes: [(key: String, value: Double)] = [("size_small", 1.6), ("size_normal", 2.4), ("size_large", 3.4)]
    static let voices: [(key: String, value: Double)] = [("voice_off", 0), ("voice_quiet", 0.4), ("voice_normal", 1)]

    private(set) var kasatermRunning = false
    private(set) var petRunning = false
    private(set) var petHidden = false
    private(set) var petSize = 1
    private(set) var petVoice = 2

    /// 판을 열 때와 무언가를 누른 뒤 다시 읽는다 — 다른 앱의 상태라 바뀌었다는 알림이 없다.
    func refresh() {
        kasatermRunning = Self.app(Self.kasaterm) != nil
        let app = Self.app(Self.pet)
        petRunning = app != nil
        petHidden = app?.isHidden ?? false
        let saved = UserDefaults(suiteName: Self.pet)
        petSize = Self.nearest(Self.sizes, (saved?.object(forKey: "zoom") as? NSNumber)?.doubleValue ?? Self.sizes[1].value)
        petVoice = Self.nearest(Self.voices, (saved?.object(forKey: "volume") as? NSNumber)?.doubleValue ?? Self.voices[2].value)
    }

    /// 그 자리의 앱이 지금 돌고 있나.
    func running(_ path: String) -> Bool {
        let bundle = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.resolvingSymlinksInPath() == bundle }
    }

    /// 트레이 「종료」와 같은 길 — 도는 일이 있으면 카사텀이 창을 보이고 그 안에서 묻는다.
    func quitKasaterm() {
        DistributedNotificationCenter.default().postNotificationName(
            .init("com.kasa.kasaterm.quit"), object: nil, userInfo: nil, deliverImmediately: true)
        refreshSoon()
    }

    func togglePet() {
        if let app = Self.app(Self.pet) {
            app.terminate()
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.pet) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: config)
        }
        refreshSoon()
    }

    func togglePetShown() {
        guard let app = Self.app(Self.pet) else { return }
        _ = app.isHidden ? app.unhide() : app.hide()
        refreshSoon()
    }

    func setPetSize(_ i: Int) { control("zoom", Self.sizes[i].value) }
    func setPetVoice(_ i: Int) { control("volume", Self.voices[i].value) }

    private func control(_ key: String, _ value: Double) {
        DistributedNotificationCenter.default().postNotificationName(
            .init("com.kasa.kasapet.control"), object: nil, userInfo: [key: value], deliverImmediately: true)
        refreshSoon()
    }

    /// 다른 앱이 켜지고 꺼지고 설정을 쓰는 데 잠깐 걸린다.
    private func refreshSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.refresh() }
    }

    private static func app(_ bundle: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first { !$0.isTerminated }
    }

    /// 휠로 키운 크기처럼 목록에 없는 값은 가장 가까운 것에 체크한다.
    private static func nearest(_ choices: [(key: String, value: Double)], _ value: Double) -> Int {
        choices.indices.min { abs(choices[$0].value - value) < abs(choices[$1].value - value) } ?? 0
    }
}
