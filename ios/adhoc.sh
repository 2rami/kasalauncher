#!/usr/bin/env bash
# 아이폰 카사런처를 카사텀 폰 앱과 같은 설치 링크(Ad Hoc)로 올린다 — 맥미니(설치 창구·서명 키가 있는 기계)에서 돈다.
#
#   ios/adhoc.sh                HEAD 를 깨끗이 복제해 굽고 → 서명 → 링크 공개
#   ios/adhoc.sh --no-publish   ipa 까지만
#
# 서명·올리기는 카사텀 설치 창구 그대로다(카사텀 레포 docs/ios-adhoc-install.md 「다른 앱」). 버전 포인터는
# latest-com.debimarlene.kasalauncher 이고, 런처 자신과 다른 카사 아이폰 앱이 /relay/launcher/ios-apps 로 읽는다.
# 서울 관문은 미니의 버전 폴더를 따로 받아 둔다 — 올린 뒤 카사텀 레포에서 tools/kasa-gateway-seoul/gateway.sh sync-install.
# 빌드 번호는 시각(yyMMddHHmm)이다 — 앱이 그 수로 「지금 쓰는 앱」인지 본다.
set -euo pipefail
publish=1
for a in "$@"; do
  case "$a" in
    --no-publish) publish=0 ;;
    *) echo "모르는 인자: $a" >&2; exit 2 ;;
  esac
done
bundle=com.debimarlene.kasalauncher
install=$HOME/.config/kasaterm/relay-install
signer=$HOME/.local/share/kasa-relay/adhoc/adhoc_sign.py
origin=${KASA_INSTALL_ORIGIN:-https://kasaterm.kasa.page}
export PATH=/opt/homebrew/bin:$PATH
[ -x "$signer" ] && [ -f "$HOME/.config/kasaterm/asc/adhoc/cert.json" ] || [ "$publish" = 0 ] \
  || { echo "이 기계에 설치 창구 서명 준비가 없다 — 맥미니에서 돌린다(adhoc_sign.py setup)" >&2; exit 1; }
command -v xcodegen >/dev/null || { echo "xcodegen 이 없다 — brew install xcodegen" >&2; exit 1; }
repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
head=$(git -C "$repo" rev-parse --short HEAD)
work=$(mktemp -d -t kasalauncher-adhoc)
trap '[ "$publish" = 0 ] || rm -rf "$work"' EXIT
# 공유 트리의 미커밋이 버전에 안 섞이게 HEAD 만 복제해 굽는다.
git clone -q --no-hardlinks "$repo" "$work/src"
git -C "$work/src" checkout -q "$head"
ios=$work/src/ios
build=$(date +%y%m%d%H%M)
out=$work/out
mkdir -p "$out"
echo "굽는다 — $head · 빌드 $build"
(cd "$ios" && xcodegen generate --quiet)
xcodebuild -project "$ios/KasaLauncher.xcodeproj" -scheme KasaLauncher -configuration Release -destination generic/platform=iOS \
  -archivePath "$out/KasaLauncher.xcarchive" archive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CURRENT_PROJECT_VERSION="$build" \
  > "$out/xcodebuild.log" 2>&1 || { tail -30 "$out/xcodebuild.log" >&2; echo "아카이브 실패 — $out/xcodebuild.log" >&2; exit 1; }
app=$out/KasaLauncher.xcarchive/Products/Applications/KasaLauncher.app
mkdir -p "$out/x/Payload"
ditto "$app" "$out/x/Payload/KasaLauncher.app"
# 관문은 버전마다 파일 이름 하나(kasaterm.ipa)만 안다.
(cd "$out/x" && zip -qry ../kasaterm.ipa Payload)
python3 - "$app/Info.plist" "$out/meta.json" <<'PY'
import json, plistlib, sys, time
p = plistlib.load(open(sys.argv[1], "rb"))
json.dump({"bundle_id": p["CFBundleIdentifier"], "version": p["CFBundleShortVersionString"], "build": p["CFBundleVersion"],
           "title": p.get("CFBundleDisplayName") or p["CFBundleName"], "uploaded": int(time.time())}, open(sys.argv[2], "w"),
          ensure_ascii=False)
PY
echo "ipa — $out/kasaterm.ipa ($(du -h "$out/kasaterm.ipa" | cut -f1))"
[ "$publish" = 1 ] || exit 0
token=$(python3 -c 'import secrets; print(secrets.token_urlsafe(24))')
mkdir -p "$install/.up-$token"
cp "$out/kasaterm.ipa" "$out/meta.json" "$install/.up-$token/"
"$signer" resign "$install/.up-$token"
cd "$install"
# 디렉터리 이름 바꾸기 → 포인터 갈아 끼우기 순이라 반쯤 올라간 버전을 아무도 안 본다.
mv ".up-$token" "$token"
pointer=latest-$bundle
prev=$(cat "$pointer" 2>/dev/null || true)
printf %s "$token" > "$pointer.tmp" && mv "$pointer.tmp" "$pointer"
shopt -s nullglob
for d in */; do
  d=${d%/}
  [ "$d" = "$token" ] || [ "$d" = "$prev" ] || ! grep -q "\"bundle_id\": *\"$bundle\"" "$d/meta.json" 2>/dev/null || rm -rf -- "$d"
done
echo "올렸다 — 빌드 $build ($head)"
echo "설치 링크: $origin/relay/install/$token/"
echo "서울에도 놓으려면 카사텀 레포에서: tools/kasa-gateway-seoul/gateway.sh sync-install"
