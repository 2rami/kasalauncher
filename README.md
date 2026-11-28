# 카사런처 (KasaLauncher)

카사 앱(카사텀, KasaDesk, KasaLite, 카사 스튜디오)을 한곳에서 설치하고 업데이트하는 작은 앱이다.
맥은 메뉴 막대, Windows 는 알림 영역에 산다.

## 구조

| 자리 | 내용 |
|---|---|
| `src/engine.zig` | 앱마다 설치된 판·최신 판·진행 상태. 뒤 일꾼 하나가 확인과 설치를 차례로 한다 |
| `src/github.zig` | 최신 판은 각 앱의 GitHub 릴리스에서 읽는다. 응답과 ETag 를 캐시하고, 한도(무인증 시간당 60회)에 걸리면 캐시를 쓴다 |
| `src/download.zig` | 받으면서 sha256 을 세고 GitHub 가 알려 준 값과 같을 때만 쓴다 |
| `src/macos.zig` | dmg 를 붙여 `.app` 을 꺼내고 서명 팀을 확인한 뒤 바꿔 넣는다. 옛 판은 `.이름.app.previous` 로 남는다 |
| `src/windows.zig` | 설치 목록(Uninstall 키)에서 판을 읽고, MSI 를 관리자 승인으로 설치한다 |
| `src/api.zig`, `include/kasalauncher.h` | 맥 화면이 쓰는 C 창구(정적 라이브러리) |
| `macos/` | Swift 메뉴 막대 화면과 앱 묶기 |
| `src/winui.zig` | Windows 화면(Win32 + GDI+) |
| `catalog/catalog.json` | 런처가 아는 앱과 OS 별 설치 파일 규칙 |

실행 중인 앱은 바꿔 넣지 않는다. 받아 둔 뒤 그 앱이 꺼지면 설치한다.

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
