#!/bin/bash
# 맥 앱 묶기 — Zig 코어(정적 라이브러리)를 굽고 Swift 화면과 이어 KasaLauncher.app 을 만든다.
# 서명은 KASALAUNCHER_SIGN_ID 가 있으면 그 인증서, 없으면 이 기기용 ad-hoc 이다.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
OUT=${KASALAUNCHER_OUT:-$ROOT/build}
APP=$OUT/KasaLauncher.app
VERSION=$(sed -n 's/^ *\.version = "\(.*\)",/\1/p' build.zig.zon)

zig build -Doptimize=ReleaseSafe -Dtarget=aarch64-macos.14.0
mkdir -p "$OUT"
rm -rf "${APP:?}"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -target arm64-apple-macos14 \
  -import-objc-header include/kasalauncher.h \
  macos/Sources/*.swift apple/*.swift zig-out/lib/libkasalauncher.a \
  -framework CoreServices \
  -o "$APP/Contents/MacOS/KasaLauncher"

# 로그인 단추 로고는 회사 공식 SVG 를 그대로 싣는다(brand/README.md).
cp brand/providers/google.svg brand/providers/github.svg "$APP/Contents/Resources/"
# 앱 줄의 아이콘 — 안 깔린 앱도 그 앱 얼굴로 보이게 런처가 실어 온다.
mkdir -p "$APP/Contents/Resources/apps"
cp brand/apps/*.png "$APP/Contents/Resources/apps/"
cp brand/launcher-icon-128.png "$APP/Contents/Resources/"

# 앱 아이콘 — 캐릭터 넷이 모인 그림(brand/launcher-icon.png)에 맥 아이콘 격자 여백을 둔 판(macos/AppIcon-1024.png).
ICON_DIR=$(mktemp -d "${TMPDIR:-/tmp}/kasalauncher-icon.XXXXXX")
mkdir -p "$ICON_DIR/AppIcon.iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" macos/AppIcon-1024.png --out "$ICON_DIR/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) macos/AppIcon-1024.png --out "$ICON_DIR/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICON_DIR/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "${ICON_DIR:?}"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.kasa.launcher</string>
  <key>CFBundleName</key><string>KasaLauncher</string>
  <key>CFBundleDisplayName</key><string>카사런처</string>
  <key>CFBundleExecutable</key><string>KasaLauncher</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --options runtime --timestamp=none --sign "${KASALAUNCHER_SIGN_ID:--}" "$APP"
echo "$APP"
