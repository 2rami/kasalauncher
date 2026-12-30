#!/usr/bin/env bash
# 아이폰 카사런처를 카사텀 폰 앱과 같은 설치 링크(Ad Hoc)로 올린다. 서명은 이 맥에서 끝내고, 완성된 파일만 관문에 놓는다.
#
#   ios/adhoc.sh                HEAD 를 깨끗이 복제해 빌드·서명 → 관문에 올리고 링크 공개
#   ios/adhoc.sh --no-publish   ipa 까지만
#
# 놓는 곳: ssh 별칭 KASANET_RELAY_SSH(기본 kasanet-relay)의 폴더 KASA_INSTALL_DIR(기본 /var/lib/kasa-relay/relay-install).
# 버전 포인터는 latest-com.debimarlene.kasalauncher 이고, 런처 자신과 다른 카사 아이폰 앱이 /relay/launcher/ios-apps 로 읽는다.
# 필요한 것: App Store Connect API 키(~/.config/kasaterm/asc/key.json), 카사텀 레포(KASATERM_REPO, 기본은 이 레포 옆 폴더 —
# 등록된 기기를 mobile/tool/asc.py 로 읽는다).
# 빌드 번호는 시각(yyMMddHHmm)이다 — 앱이 그 수로 「지금 쓰는 앱」인지 본다.
set -euo pipefail
publish=1
for a in "$@"; do
  case "$a" in
    --no-publish) publish=0 ;;
    *) echo "모르는 인자: $a" >&2; exit 2 ;;
  esac
done
team=L366799VND
cfg=$HOME/.config/kasaterm/asc
origin=${KASA_INSTALL_ORIGIN:-https://kasaterm.kasa.page}
export PATH=/opt/homebrew/bin:$PATH
[ -f "$cfg/key.json" ] || { echo "API 키가 없다 — $cfg/key.json" >&2; exit 1; }
command -v xcodegen >/dev/null || { echo "xcodegen 이 없다 — brew install xcodegen" >&2; exit 1; }
repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
asc=${KASATERM_REPO:-$repo/../kasaterm}/mobile/tool/asc.py
[ "$publish" = 0 ] || [ -f "$asc" ] || { echo "카사텀 레포가 없다 — KASATERM_REPO 로 알려 달라" >&2; exit 1; }
read -r key_id issuer p8 < <(python3 -c 'import json,os,sys; c=json.load(open(sys.argv[1])); print(c["key_id"], c["issuer_id"], os.path.expanduser(c["p8"]))' "$cfg/key.json")
# 배포 키체인이 검색 목록에 있으면 내보내기가 그 키를 집다 암호창에서 멈춘다. 미리 연다.
dist=$HOME/Library/Keychains/ios-dist.keychain-db
if [ -f "$dist" ] && security list-keychains -d user | tr -d '" ' | grep -qx "$dist"; then
  security unlock-keychain -p "$(cat "$cfg/ios-dist.pw")" "$dist"
fi
head=$(git -C "$repo" rev-parse --short HEAD)
work=$(mktemp -d -t kasalauncher-adhoc)
trap '[ "$publish" = 0 ] || rm -rf "${work:?}"' EXIT
# 공유 트리의 미커밋이 버전에 안 섞이게 HEAD 만 복제해 빌드한다.
git clone -q --no-hardlinks "$repo" "$work/src"
git -C "$work/src" checkout -q "$head"
ios=$work/src/ios
build=$(date +%y%m%d%H%M)
out=$work/out
mkdir -p "$out"
echo "빌드 — $head · 빌드 $build"
(cd "$ios" && xcodegen generate --quiet)
# 이 앱은 따로 바라는 권한이 없어 아카이브는 서명 없이 하고, 내보낼 때 Ad Hoc 으로 한 번만 서명한다.
xcodebuild -project "$ios/KasaLauncher.xcodeproj" -scheme KasaLauncher -configuration Release -destination generic/platform=iOS \
  -archivePath "$out/KasaLauncher.xcarchive" archive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CURRENT_PROJECT_VERSION="$build" \
  > "$out/xcodebuild.log" 2>&1 || { tail -30 "$out/xcodebuild.log" >&2; echo "아카이브 실패 — $out/xcodebuild.log" >&2; exit 1; }
cat > "$out/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>release-testing</string>
  <key>teamID</key><string>$team</string>
  <key>signingStyle</key><string>automatic</string>
  <key>thinning</key><string>&lt;none&gt;</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$out/KasaLauncher.xcarchive" -exportOptionsPlist "$out/export.plist" -exportPath "$out/export" \
  -allowProvisioningUpdates -authenticationKeyPath "$p8" -authenticationKeyID "$key_id" -authenticationKeyIssuerID "$issuer" \
  > "$out/export.log" 2>&1 || { tail -30 "$out/export.log" >&2; echo "서명 실패 — $out/export.log" >&2; exit 1; }
# 관문은 버전마다 파일 이름 하나(kasaterm.ipa)만 안다.
mv "$out/export/KasaLauncher.ipa" "$out/kasaterm.ipa"
python3 - "$out/KasaLauncher.xcarchive/Products/Applications/KasaLauncher.app/Info.plist" "$out/meta.json" <<'PY'
import json, plistlib, sys, time
p = plistlib.load(open(sys.argv[1], "rb"))
json.dump({"bundle_id": p["CFBundleIdentifier"], "version": p["CFBundleShortVersionString"], "build": p["CFBundleVersion"],
           "title": p.get("CFBundleDisplayName") or p["CFBundleName"], "uploaded": int(time.time())}, open(sys.argv[2], "w"),
          ensure_ascii=False)
PY
echo "ipa — $out/kasaterm.ipa ($(du -h "$out/kasaterm.ipa" | cut -f1))"
[ "$publish" = 1 ] || exit 0
token=$(python3 -c 'import secrets; print(secrets.token_urlsafe(24))')
python3 "$repo/ios/adhoc_place.py" "$out" "$token" "$asc"
url=$origin/relay/install/$token/
code=$(curl -s -o /dev/null -w '%{http_code}' "${url}manifest.plist")
[ "$code" = 200 ] || { echo "올렸지만 관문이 manifest 를 $code 로 답했다 — $url" >&2; exit 1; }
echo "올렸다 — 빌드 $build ($head)"
echo "설치 링크: $url"
