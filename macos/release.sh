#!/bin/bash
# 맥 버전을 Developer ID 로 굽고 공증해 GitHub 릴리스로 올린다. 깔린 런처들은 30분 안에 이 버전을 보고 스스로 바꿔 넣는다.
# 버전은 build.zig.zon 의 `.version` — 올리고 커밋한 뒤 부른다.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(sed -n 's/^ *\.version = "\(.*\)",/\1/p' build.zig.zon)
TAG="v$VERSION"
TEAM=L366799VND
REPO=2rami/kasalauncher
PROFILE=${KASALAUNCHER_NOTARY_PROFILE:-AC_NOTARY}

if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then echo "$TAG 은 이미 있다 — build.zig.zon 의 버전을 올려라" >&2; exit 1; fi
if [ -n "$(git status --porcelain)" ]; then echo "커밋 안 된 변경이 있다" >&2; exit 1; fi
ID=$(security find-identity -v -p codesigning | sed -n "s/.*\"\(Developer ID Application: .*($TEAM)\)\".*/\1/p" | head -1)
if [ -z "$ID" ]; then echo "팀 $TEAM 의 Developer ID Application 인증서가 없다" >&2; exit 1; fi

OUT=$(mktemp -d "${TMPDIR:-/tmp}/kasalauncher-release.XXXXXX")
KASALAUNCHER_OUT="$OUT" KASALAUNCHER_SIGN_ID="$ID" bash macos/build-app.sh >/dev/null
APP="$OUT/KasaLauncher.app"
# 공증은 보안 타임스탬프를 바란다 — build-app.sh 는 개발 굽기라 타임스탬프 없이 서명한다.
codesign --force --options runtime --timestamp --sign "$ID" "$APP"
codesign --verify --deep --strict "$APP"

STAGE="$OUT/stage"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/KasaLauncher.app"
ln -s /Applications "$STAGE/Applications"
DMG="$OUT/KasaLauncher-$VERSION-macos-arm64.dmg"
hdiutil create -volname KasaLauncher -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
codesign --force --sign "$ID" --timestamp "$DMG"

RESULT=$(xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait --output-format json)
if ! printf '%s' "$RESULT" | grep -q '"status":"Accepted"'; then echo "공증 거절: $RESULT" >&2; exit 1; fi
xcrun stapler staple "$DMG" >/dev/null
spctl -a -t open --context context:primary-signature "$DMG"

git tag "$TAG"
git push origin "$TAG"
gh release create "$TAG" "$DMG" --repo "$REPO" --title "카사런처 $VERSION" --notes "카사런처 $VERSION (macOS arm64). 깔린 런처는 스스로 이 버전으로 바꿔 넣는다."
echo "$TAG 올림 — $DMG"
