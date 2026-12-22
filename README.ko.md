<p align="center">
  <img src="brand/launcher-icon-128.png" width="112" alt="">
</p>

<h1 align="center">KasaLauncher</h1>

<p align="center">카사 앱을 한곳에서 설치하고 업데이트한다.</p>

<p align="center">
  <a href="https://github.com/2rami/kasalauncher/releases/latest"><img src="https://img.shields.io/github/v/release/2rami/kasalauncher?style=flat-square&label=release&color=19B7F2&labelColor=141414" alt="릴리스"></a>
  <img src="https://img.shields.io/badge/macOS%20%C2%B7%20Windows%20%C2%B7%20iOS-DCF26A?style=flat-square&labelColor=141414" alt="macOS · Windows · iOS">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/2rami/kasalauncher?style=flat-square&color=FBFAF6&labelColor=141414" alt="MIT 라이선스"></a>
</p>

<p align="center">
  <a href="https://kasa.page">웹사이트</a> ·
  <a href="https://github.com/2rami/kasalauncher/releases/latest">다운로드</a> ·
  <a href="README.md">English</a>
</p>

카사런처(KasaLauncher)는 macOS 메뉴 막대나 Windows 알림 영역에 산다. 카사 앱을 설치하고, 늘 최신으로 두고, 앱마다 정식과 미리보기 채널을 고르게 해 준다. KASA 계정으로 로그인하면 내 다른 기기의 업데이트까지 맡길 수 있다.

## 설치

[Releases](https://github.com/2rami/kasalauncher/releases/latest)에서 받는다.

| 플랫폼 | 파일 |
|---|---|
| macOS (Apple Silicon) | `KasaLauncher-<버전>-macos-arm64.dmg`, 열어서 응용 프로그램 폴더로 옮긴다 |
| Windows (x64) | `KasaLauncher-<버전>-windows-x86_64.zip`, 풀고 `KasaLauncher.exe`를 실행한다 |

macOS 런처는 새 버전이 나오면 스스로 업데이트한다.

## 앱

| | 앱 | |
|:-:|---|---|
| <img src="brand/apps/kasaterm.png" width="40" alt=""> | [KasaTerm](https://github.com/2rami/kasaterm) | AI 에이전트와 함께 쓰는 터미널 |
| <img src="brand/apps/kasadesk.png" width="40" alt=""> | [KasaDesk](https://github.com/2rami/kasadesk) | 다른 기기 화면을 보는 뷰어 |
| <img src="brand/apps/kasalite.png" width="40" alt=""> | [KasaLite](https://github.com/2rami/kasalite) | 터미널만 남긴 가벼운 카사텀 |
| <img src="brand/apps/kasa-browser.png" width="40" alt=""> | KasaBrowser | 에이전트와 같이 쓰는 브라우저 |
| <img src="brand/apps/kasa-studio.png" width="40" alt=""> | [KasaStudio](https://github.com/2rami/kasa-studio) | Live2D 방송 작업실 |
| <img src="brand/apps/kasarig.png" width="40" alt=""> | [KasaRig](https://github.com/2rami/kasarig) | Live2D 리그를 살펴보고 고친다 |

모두 macOS와 Windows에서 돈다. 목록은 [catalog/catalog.json](catalog/catalog.json)에서 오고, 플랫폼별 설치 파일 규칙도 거기 있다. 카사펫은 공개 배포 버전이 없어서 이미 깔린 맥에서만 줄이 보인다.

## 설치와 업데이트

런처를 열고 앱 줄의 설치나 업데이트를 누른다. 앱이 켜져 있으면 새 버전을 먼저 받아 두고, 앱이 꺼진 뒤 바꿔 넣는다. 모든 파일은 설치 전에 SHA-256과 서명을 확인하고, 깔린 버전보다 높은 버전만 넣는다.

## 채널

앱 줄마다 정식과 미리보기를 고를 수 있다. 명령줄에서도 같다.

```sh
kasalauncher-cli channel kasaterm preview   # 카사텀을 미리보기로
kasalauncher-cli channel kasaterm           # 지금 고른 채널 보기
```

고르기 전에는 정식을 따른다. 카사브라우저, 런처 자신, 로컬 앱은 각자 업데이트하므로 채널 메뉴가 없다.

## 내 기기

KASA 계정으로 로그인하면 같은 계정의 런처끼리 서로의 앱 버전을 본다. 「모든 기기 업데이트」를 누르면 다른 기기에도 업데이트를 맡기고, 그 진행 막대가 내 화면에서 움직인다. 이 기기의 설치와 업데이트 확인은 로그인 없이도 된다. Windows에서 컴퓨터 전체에 깔리는 MSI는 그 기기에서 관리자 승인이 필요하다.

## 아이폰

아이폰 런처는 데스크톱 런처들의 리모컨이다. 같은 KASA 계정이면 내 기기와 진행 막대가 실시간으로 뜨고, 어느 기기에든 업데이트를 맡길 수 있다. 아이폰 자신은 앱을 업데이트하지 않는다. 관리자 계정에는 이 아이폰에 깔 수 있는 Ad Hoc 버전 목록도 보이고, 누르면 설치 페이지가 열린다.

## 소스에서 빌드

Zig 0.17이 필요하다.

```sh
zig build test                                                   # 코어 시험
zig build run -- status                                          # 화면 없이 상태 보기
KASALAUNCHER_APPS_DIR=/tmp/apps zig build run -- install kasadesk  # 격리 폴더에 설치
macos/build-app.sh                                               # build/KasaLauncher.app
zig build -Dtarget=x86_64-windows -Doptimize=ReleaseSafe         # zig-out/bin/KasaLauncher.exe
```

`KASALAUNCHER_APPS_DIR`를 주면 실제 앱을 건드리지 않는다. 구조, 업데이트 매니페스트 형식, 기기 규약은 [docs/architecture.md](docs/architecture.md)에 있다.

## 라이선스

[MIT](LICENSE). `brand/providers/`의 로그인 로고는 각 회사의 것이라 이 라이선스에 들지 않는다.

<p align="center"><sub>
  <a href="https://kasa.page">kasa.page</a> ·
  <a href="https://kasa.page/terms/">이용약관</a> ·
  <a href="https://kasa.page/privacy/">개인정보처리방침</a> ·
  <a href="mailto:support@kasa.page">support@kasa.page</a>
</sub></p>
