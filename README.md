# 카사런처 (KasaLauncher)

카사 앱(카사텀, 카사데스크, 카사라이트, 카사브라우저, 카사스튜디오)을 한곳에서 설치하고 업데이트하는 작은 앱이다.
맥은 메뉴 막대, Windows 는 알림 영역에 산다. 화면은 한국어·영어 두 벌이고 시스템 언어를 따른다(`KASALAUNCHER_LANG=ko|en` 으로 바꾼다).

## 구조

| 자리 | 내용 |
|---|---|
| `src/engine.zig` | 앱마다 설치된 판·최신 판·진행 상태. 뒤 일꾼 하나가 확인과 설치를 차례로 한다 |
| `src/github.zig` | 최신 판은 각 앱의 GitHub 릴리스에서 읽는다. 응답과 ETag 를 캐시하고, 한도(무인증 시간당 60회)에 걸리면 캐시를 쓴다 |
| `src/download.zig` | 받으면서 sha256 을 세고 GitHub 가 알려 준 값과 같을 때만 쓴다 |
| `src/fleet.zig` | 내 기기 — 카사 계정 로그인, 이 기기 판 올리기, 다른 기기에 업데이트 맡기기 |
| `src/relay.zig` | 카사 관문에 묻는 HTTP. 요청마다 마감을 둔다 |
| `src/channel.zig` | GitHub 릴리스가 아닌 앱(카사브라우저)의 업데이트 창구. 커밋 시각을 UTC 판 번호(`2026.11.27.0143`)로 바꾼다 |
| `src/macos.zig` | dmg 를 붙여 `.app` 을 꺼내고 서명 팀을 확인한 뒤 바꿔 넣는다. 옛 판은 `.이름.app.previous` 로 남는다 |
| `src/windows.zig` | 설치 목록(Uninstall 키)에서 판을 읽고, MSI 를 관리자 승인으로 설치한다 |
| `src/api.zig`, `include/kasalauncher.h` | 맥 화면이 쓰는 C 창구(정적 라이브러리) |
| `macos/` | Swift 메뉴 막대 화면과 앱 묶기 |
| `ios/` | 아이폰 런처(SwiftUI) — 내 기기 리모컨과 카사 아이폰 앱 설치 창구 |
| `apple/` | 맥·아이폰이 같이 쓰는 Swift(브랜드 읽기) |
| `src/winui.zig` | Windows 화면(Win32 + GDI+) |
| `catalog/catalog.json` | 런처가 아는 앱과 OS 별 설치 파일 규칙 |
| `brand/` | 이름·색·문구 한 벌(`brand.json`)과 로그인 단추 로고. 맥·Windows 화면과 브라우저 로그인 완료 페이지(`src/callback.html`)가 같이 쓴다 |

실행 중인 앱은 바꿔 넣지 않는다. 받아 둔 뒤 그 앱이 꺼지면 설치한다.

## 내 기기

카사 계정(Google·GitHub)으로 로그인하면 같은 계정의 런처들이 서로의 앱 판을 보고, 「모든 기기 업데이트」로 다른 기기에도 업데이트를 맡긴다.

- 로그인은 시스템 브라우저에서 한다. 관문의 PKCE 되돌아오기 로그인이라, 이 기기 127.0.0.1 의 임의 포트가 받은 일회용 코드는 이 프로세스만 아는 verifier 가 있어야 토큰이 된다.
- 받는 토큰은 런처 전용(`kind: launcher`)이다. 판 올리기·업데이트 맡기기·로그아웃만 되고, 카사텀 칸이나 설정 동기화에는 닿지 않는다.
- 맡길 수 있는 일은 「카탈로그의 그 앱을 최신 판으로」뿐이다. 받는 기기는 늘 하던 대로 sha256·서명을 확인하고 설치한다.
- 받는 쪽은 관문에 25초씩 걸어 두고 기다려서, 누르면 1초 안에 시작한다. 진행 막대도 다른 기기 화면에서 따라 움직인다.
- Windows 기기에 맡기면 그 기기 화면에 관리자 승인 창이 뜬다. 카사 앱 MSI 가 컴퓨터 전체 설치라서다.

관문 쪽 규약은 카사텀 레포 `crates/kasa-gateway/src/gateway_launcher.rs` 에 있다.

## 아이폰 런처(`ios/`)

데스크톱 런처들의 리모컨이자 카사 아이폰 앱의 설치 창구다. 같은 카사 계정으로 로그인하면 내 기기 목록과 진행 막대가 실시간으로 뜨고,
「모든 기기 업데이트」·기기별 「업데이트」로 데스크톱에 맡긴다. 아이폰 자신은 판을 올리지 않는다. 「이 아이폰」 칸은 관문이 관리자 계정에만
주는 Ad Hoc 판 목록(`/relay/launcher/ios-apps`)이고, 누르면 설치 페이지가 열린다.

- SwiftUI. 브랜드·문구는 맥과 같은 `apple/Brand.swift` + `brand/brand.json`, 앱 이름은 `catalog/catalog.json`.
- 로그인은 `ASWebAuthenticationSession` 으로 관문의 PKCE 되돌아오기(`kasalauncher://oauth`), 토큰은 키체인(이 기기에서만).
- 굽기: `cd ios && xcodegen generate`. 올리기: 맥미니에서 `ios/adhoc.sh`(카사텀 설치 창구, 포인터 `latest-com.debimarlene.kasalauncher`).

## 창구 앱(카사브라우저)

카사브라우저는 공개 릴리스가 아니라 토큰이 있어야 받는 업데이트 창구로 나간다. 관문은 상태 폴더의 `relay-launcher-channels.json` 에 적힌
계정의 런처에게만 창구 주소·토큰을 준다(`/relay/launcher/channels`). 로그인 안 했거나 허락이 없으면 그 줄은 「로그인 필요」로 잠긴다.

- 맥은 zip 의 `.app` 을 풀어 서명 팀을 확인하고 바꿔 넣는다. 같이 든 `kb` 는 `~/.local/share/kasa-browser-osr/` 에 놓고 `~/.local/bin/kb` 로 잇는다.
- Windows 는 `<폴더>.next` 에 풀어 `BUILD.json` 이 적은 파일마다 SHA-256 을 맞춘 뒤 폴더째 바꾼다(그 묶음엔 코드 서명이 없다).
- 깐 뒤 앱의 창구 설정(`update.json`)이 없으면 놓는다 — 그다음부터는 브라우저가 아무도 안 쓸 때 스스로 바꿔 끼운다.
- 이미 스스로 업데이트하는 브라우저가 켜져 있으면 런처는 바꿔 끼우지 않고 `kb command update.check` 로 깨우기만 한다. 두 쪽이 같은 폴더를 다투지 않게.
- 깔린 판은 맥은 실행 파일의 Go 빌드 기록(`vcs.time`), Windows 는 `BUILD.json` 의 `source_time` 에서 읽는다.

## 빌드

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
