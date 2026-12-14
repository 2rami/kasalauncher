# 카사런처 (KasaLauncher)

카사런처는 카사 앱을 한곳에서 설치하고 업데이트하는 앱이다. macOS에서는 메뉴 막대, Windows에서는 작업 표시줄 알림 영역에서 연다.

## 설치

1. **카사런처 받기.** [카사런처 안내](https://kasa.page/#launcher)에서 운영체제를 고른다.
2. **GitHub에서 직접 받기.** [카사런처 다운로드](https://github.com/2rami/kasalauncher/releases/latest)의 Assets에서 macOS(Apple Silicon)는 `.dmg`를 열고 앱을 응용 프로그램 폴더로 옮긴다. Windows(x64)는 `.zip` 압축을 풀어 `KasaLauncher.exe`를 실행한다.

## 앱 설치·업데이트

런처를 열고 앱 행에서 「설치」 또는 「업데이트」를 누른다. 실행 중인 앱은 파일을 먼저 받은 뒤 앱이 종료되면 교체한다.
macOS용 런처도 새 버전이 나오면 자동으로 업데이트된다.

| 앱 | 용도와 배포 |
|---|---|
| [카사텀](https://github.com/2rami/kasaterm) | AI 에이전트와 함께 쓰는 터미널. macOS·Windows |
| [카사데스크](https://github.com/2rami/kasadesk) | 다른 기기 화면을 보는 뷰어. macOS·Windows |
| [카사라이트](https://github.com/2rami/kasalite) | 터미널만 남긴 가벼운 카사텀. 런처에서 macOS·Windows 제공 |
| 카사브라우저 | 에이전트와 같이 쓰는 브라우저. macOS·Windows에는 공개 업데이트 서버에서 제공 |
| [카사스튜디오](https://github.com/2rami/kasa-studio) | Live2D 방송 작업실. macOS·Windows |
| [카사리그](https://github.com/2rami/kasarig) | Live2D 리그를 살펴보고 고치는 작업실. macOS·Windows |
| 카사펫 | 에이전트의 얼굴과 목소리가 되는 바탕화면 펫. 공개 배포판이 없으며 설치된 macOS 기기에서만 열 수 있다. |
| [카사런처](https://github.com/2rami/kasalauncher) | 앱 자체 업데이트 항목. macOS 자동 업데이트에 쓰이며 화면의 앱 목록에는 표시되지 않는다. |

[카탈로그](catalog/catalog.json)에서 운영체제별 패키지 규칙을 확인할 수 있다.

## 업데이트 채널

macOS와 Windows 런처의 앱 행에서 정식 또는 미리보기를 고른다. CLI에서도 `kasalauncher-cli channel kasaterm preview`로 고르고
`kasalauncher-cli channel kasaterm`으로 현재 런처 선택을 읽는다. 런처에서 고르기 전에는 정식으로 확인한다.
전환 전 GitHub 앱은 최근 릴리스 15개에서 정식은 일반 릴리스, 미리보기는 `prerelease: true`인 판만 확인한다.
해당하는 플랫폼용 미리보기가 없으면 앱 행에 표시한다. 카사브라우저, 런처 자체와 로컬 앱은 각자의 업데이트 정책을 따르므로 채널 메뉴를 표시하지 않는다.

## 내 기기

KASA 계정(Google·GitHub)으로 로그인하면 같은 계정의 런처들이 서로의 앱 판을 보고, 「모든 기기 업데이트」로 다른 기기에도 업데이트를 맡긴다. 설치와 이 기기의 업데이트 확인은 로그인 없이 쓸 수 있다.

## 아이폰 런처

데스크톱 런처들의 리모컨이자 카사 아이폰 앱의 설치 창구다. 같은 KASA 계정으로 로그인하면 내 기기 목록과 진행 막대가 실시간으로 뜨고,
「모든 기기 업데이트」·기기별 「업데이트」로 데스크톱에 맡긴다. 아이폰 자신은 판을 올리지 않는다. 「이 아이폰」 칸은 관문이 관리자 계정에만
주는 Ad Hoc 판 목록(`/relay/launcher/ios-apps`)이고, 누르면 설치 페이지가 열린다.

## 소스에서 빌드

Zig 0.17 이 필요하다.

```sh
zig build test                                   # 코어 시험
zig build run -- status                          # 화면 없이 상태 보기
KASALAUNCHER_APPS_DIR=/tmp/apps zig build run -- install kasadesk   # 격리 폴더에 설치
macos/build-app.sh                               # build/KasaLauncher.app
zig build -Dtarget=x86_64-windows -Doptimize=ReleaseSafe          # zig-out/bin/KasaLauncher.exe
```

`KASALAUNCHER_APPS_DIR` 를 주면 그 폴더만 보고 거기에 설치한다. 시험할 때 실제 앱을 건드리지 않는다.
`KASALAUNCHER_CONFIG_DIR`·`KASALAUNCHER_GATEWAY` 로 로그인 자리와 관문을 바꾼다. 시험 관문은 카사텀 레포의 `kasa-relay --port <n>` 이고,
`kasalauncher-cli login google|github`(브라우저)·`login-password <계정>`(비밀번호는 표준 입력)·`agent [초]`·`remote-install <기기 id> [앱 id]` 로
화면 없이 기기 묶음을 돌린다.

## 구조

| 자리 | 내용 |
|---|---|
| `src/engine.zig` | 앱마다 설치된 판·최신 판·진행 상태. 뒤 일꾼이 확인하고, 받기는 앱마다 따로(넷까지) 돌리며 바꿔 넣기만 하나씩 한다(Windows MSI 는 동시에 못 돈다) |
| `src/github.zig` | 전환 전 앱의 GitHub 릴리스를 읽는다. 응답과 ETag를 캐시하고, 한도(무인증 시간당 60회)에 걸리면 캐시를 쓴다 |
| `src/manifest.zig` | 앱별 정식·미리보기 매니페스트의 Ed25519 서명과 자산 정보를 확인한다 |
| `src/download.zig` | 설치 파일의 SHA-256을 확인한다. 서명 매니페스트의 자산은 크기와 자산 서명도 확인한다 |
| `src/fleet.zig` | 내 기기 — 카사 계정 로그인, 이 기기 판 올리기, 다른 기기에 업데이트 맡기기 |
| `src/relay.zig` | 카사 관문에 묻는 HTTP. 요청마다 마감을 둔다 |
| `src/channel.zig` | GitHub 릴리스가 아닌 앱(카사브라우저)의 공개 업데이트 창구. 커밋 시각을 UTC 판 번호(`2026.11.27.0143`)로 바꾼다 |
| `src/macos.zig` | dmg 를 붙여 `.app` 을 꺼내고 서명 팀을 확인한 뒤 바꿔 넣는다. 옛 판은 `.이름.app.previous` 로 남는다 |
| `src/windows.zig` | 설치 목록(Uninstall 키)에서 판을 읽고, MSI 를 관리자 승인으로 설치한다 |
| `src/api.zig`, `include/kasalauncher.h` | 맥 화면이 쓰는 C 창구(정적 라이브러리) |
| `macos/` | Swift 메뉴 막대 화면과 앱 묶기 |
| `ios/` | 아이폰 런처(SwiftUI) — 내 기기 리모컨과 카사 아이폰 앱 설치 창구 |
| `apple/` | 맥·아이폰이 같이 쓰는 Swift(브랜드 읽기) |
| `src/winui.zig` | Windows 화면(Win32 + GDI+) |
| `catalog/catalog.json` | 런처가 아는 앱과 OS 별 설치 파일 규칙 |
| `brand/` | 이름·색·문구 한 벌(`brand.json`)과 로그인 단추 로고. 맥·Windows 화면과 브라우저 로그인 완료 페이지(`src/callback.html`)가 같이 쓴다 |

### 메뉴 막대와 알림 영역

맥은 메뉴 막대, Windows 는 알림 영역에 우산(카사텀이 쓰던 Lucide 우산) 하나로 선다. 카사텀은 런처가 도는 동안 제 우산을 내리고
그 메뉴 일을 런처에 맡긴다 — 런처 메뉴(맥은 판의 …, Windows 는 아이콘 오른쪽 누름과 판의 …) 맨 위에 「카사텀 열기·끝내기」,
맥은 카사펫 켜기·보이기·크기·말소리까지. 끝내기는 카사텀의 트레이 「종료」와 같은 길이다 — 맥은 분산 알림
`com.kasa.kasaterm.quit`, Windows 는 카사텀 숨은 창 `kasaterm-session-end` 에 등록 메시지 `kasaterm.quit`. 카사펫은 카사텀
`tray/pet.rs` 와 같은 약속(번들 `com.kasa.kasapet`, 분산 알림 `com.kasa.kasapet.control` 의 `zoom`·`volume`, 그 설정을 읽어 체크)이다.
kasaos 셸은 런처 아이콘을 막대에 두고 다른 트레이 아이콘을 런처 창 아래에 표시한다(kasaos `windows/shell/tray.c`).

### 업데이트 형식

카사텀은 `https://update.kasa.page/kasaterm/<stable|preview>.json`의 서명 매니페스트를 쓴다. 바깥 JSON의
`key_id`는 `kasaterm-v1`이다. `payload`와 `signature`는 표준 패딩 Base64이며, Ed25519는 디코딩한 원본 UTF-8
payload 바이트를 검증한다. payload의 `schema`는 `kasa-update/1`이다. 앱 ID, 선택 채널, 현재 플랫폼
(`darwin-arm64`·`windows-amd64`), 자산 이름과 최소 OS를 확인한다. 앱 판 번호는 SemVer와
`2026.11.27.0143` 같은 점으로 구분된 숫자 판을 지원한다. Windows의 최소 OS는 커널 버전
(`10.0.19041`처럼 빌드 번호까지 포함 가능)을 쓴다. 카사텀은 기존 Sparkle 공개키로 `sparkle_ed25519`를
설치 파일 바이트에 검증한다. 크기, SHA-256, 자산 서명 검사는 캐시에서 재사용한 설치 파일에도 적용된다.
매니페스트 응답이나 검증이 실패하면 그 앱의 설치를 중단한다. 설치된 판보다 높은 판만 설치한다.

#### 앱에서 런처의 선택 읽기

런처는 `config_dir/channels.json`을 같은 디렉터리의 임시 파일에서 원자적으로 교체한다. 문서 전체는 앱 ID에서
`"stable"` 또는 `"preview"`로 대응하는 UTF-8 JSON 객체다. 예를 들어 `{"kasaterm":"preview"}`는 카사텀의 미리보기 선택이다.
파일이나 앱 ID 키가 없으면 앱은 자체 설정을 따른다. 여러 앱의 키가 같이 있을 수 있다. 앱은 런처가 기록한 이 파일을 읽는다.

- macOS 기본 `config_dir`은 `~/Library/Application Support/KasaLauncher`다.
- Windows 기본 `config_dir`은 `%LOCALAPPDATA%\KasaLauncher`다.
- 두 플랫폼 모두 `KASALAUNCHER_CONFIG_DIR`가 설정돼 있으면 그 경로를 쓴다.

런처는 선택을 저장하면 해당 앱의 대기 중인 설치를 취소하고 채널을 다시 확인한다. 파일을 받는 중에도 선택을 바꿀 수 있다.
설치 도구 실행이나 앱 교체가 시작된 경우 설치가 끝난 뒤 채널을 바꿀 수 있다.

### 기기 로그인과 업데이트 요청

- 로그인은 시스템 브라우저에서 한다. 관문의 PKCE 되돌아오기 로그인이라, 이 기기 127.0.0.1 의 임의 포트가 받은 일회용 코드는 이 프로세스만 아는 verifier 가 있어야 토큰이 된다.
- 받는 토큰은 런처 전용(`kind: launcher`)이다. 판 올리기·업데이트 맡기기·로그아웃만 되고, 카사텀 칸이나 설정 동기화에는 닿지 않는다.
- 맡길 수 있는 일은 「카탈로그의 그 앱을 최신 판으로」뿐이다. 받는 기기는 늘 하던 대로 sha256·서명을 확인하고 설치한다.
- 받는 쪽은 관문에 25초씩 걸어 두고 기다려서, 누르면 1초 안에 시작한다. 진행 막대도 다른 기기 화면에서 따라 움직인다.
- Windows에서 컴퓨터 전체에 설치되는 MSI를 적용할 때는 대상 기기에서 관리자 승인이 필요하다.

관문 쪽 규약은 카사텀 레포 `crates/kasa-gateway/src/gateway_launcher.rs` 에 있다.

### iOS 빌드와 배포

- SwiftUI. 브랜드·문구는 맥과 같은 `apple/Brand.swift` + `brand/brand.json`, 앱 이름은 `catalog/catalog.json`.
- 로그인은 `ASWebAuthenticationSession` 으로 관문의 PKCE 되돌아오기(`kasalauncher://oauth`), 토큰은 키체인(이 기기에서만).
- `cd ios && xcodegen generate`로 Xcode 프로젝트를 생성한다. 배포는 서명 환경을 갖춘 맥에서 `ios/adhoc.sh`를 실행한다. 카사텀 설치 창구의 포인터는 `latest-com.debimarlene.kasalauncher`다.

### 로컬 앱(카사펫)

카사펫은 공개 릴리스 없이 로컬에서 빌드해 쓰는 앱이다.
카탈로그에 `"local": true` 로 두면 깔린 기기에서만 줄이 서고 「열기」만 한다. 업데이트 확인·설치·「내 기기」 보고에 끼지 않는다.
`macos.bundle_id` 를 주면 응용 프로그램 폴더에 없을 때 LaunchServices 가 아는 그 번들(지은 자리 `build/bin` 에서 띄워 쓰는 앱)을
찾는다 — Spotlight 가 훑지 않은 자리라 `mdfind` 로는 안 된다. 아이콘은 깔린 앱의 것을 그대로 쓴다(레포에 싣지 않는다).

### 카사브라우저 패키지

카사브라우저는 GitHub 릴리스가 아니라 카탈로그의 `channel` 주소(`https://update.kasa.page`)의 업데이트 창구로 나간다. 누구나 읽는
공개 창구라 다른 앱처럼 로그인 없이 보이고 받는다. 로그인은 「내 기기」에만 쓴다.

- 맥은 zip 의 `.app` 을 풀어 서명 팀을 확인하고 바꿔 넣는다. 같이 든 `kb` 는 `~/.local/share/kasa-browser-osr/` 에 놓고 `~/.local/bin/kb` 로 잇는다.
- Windows 는 `<폴더>.next` 에 풀어 `BUILD.json` 이 적은 파일마다 SHA-256 을 맞춘 뒤 폴더째 바꾼다(그 묶음엔 코드 서명이 없다).
- 브라우저는 창구 주소를 품고 있어 깐 뒤엔 아무도 안 쓸 때 스스로 바꿔 끼운다. 런처가 놓을 설정은 없다.
- 켜져 있는 브라우저는 바꿔 끼우지 않고 `kb command update.check` 로 깨우기만 한다. 두 쪽이 같은 폴더를 다투지 않게.
  스스로 업데이트를 못 하는 옛 판이 그 명령을 거절하면 받아 두고 꺼지기를 기다린다.
- 깔린 판은 맥은 실행 파일의 Go 빌드 기록(`vcs.time`), Windows 는 `BUILD.json` 의 `source_time` 에서 읽는다.

### 런처 자신의 업데이트(macOS)

런처는 카탈로그의 `"launcher": true` 줄(이 레포의 GitHub 릴리스)로 스스로를 본다. 화면 목록엔 안 서고, 확인(켤 때·30분마다)에서
새 판이 보이면 묻지 않고 받아 sha256·서명 팀(`L366799VND`)을 확인한 뒤 돌고 있는 번들 자리에 바꿔 넣고(옛 판은
`.KasaLauncher.app.previous`), 새 판을 띄운 뒤 끝난다. 설치된 번들로 떴을 때만 한다 — 화면이 `Bundle.main` 을 넘기고,
`KASALAUNCHER_CONFIG_DIR` 로 띄운 시험 실행은 넘기지 않는다. Windows 런처는 아직 스스로 바꾸지 않는다.

올리기: `build.zig.zon` 의 `.version` 을 올려 커밋하고 `macos/release.sh` — Developer ID 로 서명·공증한 dmg 를 `v<판>` 릴리스로 올린다
(서명 인증서와 공증 프로필 `AC_NOTARY` 가 있는 맥에서).

## 라이선스

[MIT](LICENSE)

---

[kasa.page](https://kasa.page/) · [이용약관](https://kasa.page/terms/) · [개인정보처리방침](https://kasa.page/privacy/) · 문의 [support@kasa.page](mailto:support@kasa.page)
