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
  macos/Sources/*.swift zig-out/lib/libkasalauncher.a \
  -o "$APP/Contents/MacOS/KasaLauncher"

# 로그인 단추 로고는 회사 공식 SVG 를 그대로 싣는다(brand/README.md).
cp brand/providers/google.svg brand/providers/github.svg "$APP/Contents/Resources/"

ICON_DIR=$(mktemp -d "${TMPDIR:-/tmp}/kasalauncher-icon.XXXXXX")
swift macos/make-icon.swift "$ICON_DIR/AppIcon.iconset"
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
