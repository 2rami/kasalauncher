#!/usr/bin/env python3
"""서명이 끝난 아이폰 앱을 관문의 설치 창구에 놓는다 — adhoc.sh 가 부른다: adhoc_place.py <버전 폴더> <토큰> <카사텀 asc.py>

카사텀 폰 앱(카사텀 레포 mobile/tool/adhoc_seoul.py)과 같은 창구에 같은 순서로 놓고, 포인터만 latest-<번들 id> 를 쓴다.
놓기 전에 등록된 기기가 서명에 다 들었는지 본다. 빠진 기기에서는 설치가 말없이 실패한다."""
import hashlib
import os
import pathlib
import plistlib
import re
import shlex
import subprocess
import sys
import zipfile

HOST = os.environ.get("KASANET_RELAY_SSH", "kasanet-relay")
ROOT = os.environ.get("KASA_INSTALL_DIR", "/var/lib/kasa-relay/relay-install")
FILES = ["kasaterm.ipa", "meta.json"]
UDID = re.compile(r"\b(?:[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}|[0-9a-f]{40})\b")

# 관문 기계에서 root 로 돈다. 인자: 창구 폴더, 올린 폴더, 토큰, ipa 해시.
PLACE = r"""
import hashlib, json, os, pathlib, shutil, sys
root, up, token, want = pathlib.Path(sys.argv[1]), *sys.argv[2:5]
staged = root / up
if hashlib.sha256((staged / "kasaterm.ipa").read_bytes()).hexdigest() != want:
    sys.exit("올라간 파일이 만든 것과 다르다")
owner = root.stat()
def own(path, mode):
    os.chown(path, owner.st_uid, owner.st_gid)
    path.chmod(mode)
own(staged, 0o700)
for f in staged.iterdir():
    own(f, 0o600)
staged.rename(root / token)
bundle = lambda d: json.loads((d / "meta.json").read_text())["bundle_id"]
mine = bundle(root / token)
pointer = root / f"latest-{mine}"
before = pointer.read_text().strip() if pointer.exists() else ""
fresh = root / f"{pointer.name}.tmp"
fresh.write_text(token)
own(fresh, 0o600)
fresh.rename(pointer)
# 같은 창구에 다른 앱 버전도 있다. 이 앱의 지금·바로 앞 버전만 남긴다.
for d in root.iterdir():
    if not d.is_dir() or d.name.startswith(".up-") or d.name in (token, before):
        continue
    try:
        same = bundle(d) == mine
    except (OSError, ValueError, KeyError):
        continue
    if same:
        shutil.rmtree(d)
"""


def signed_devices(ipa):
    with zipfile.ZipFile(ipa) as z:
        name = next(n for n in z.namelist() if re.fullmatch(r"Payload/[^/]+\.app/embedded\.mobileprovision", n))
        profile = subprocess.run(["security", "cms", "-D"], input=z.read(name), capture_output=True, check=True).stdout
    return set(plistlib.loads(profile).get("ProvisionedDevices", []))


def main(out, token, asc):
    out = pathlib.Path(out)
    ipa = out / FILES[0]
    listed = subprocess.run([sys.executable, asc, "devices"], capture_output=True, text=True, check=True).stdout
    # 워치는 짝지은 아이폰으로 깔려 이 앱의 프로파일에 들 까닭이 없다.
    known = {udid for line in listed.splitlines() if re.search(r"\b(?:IPHONE|IPAD|IPOD)\b", line) for udid in UDID.findall(line)}
    inside = signed_devices(ipa)
    missing = known - inside
    print(f"서명에 든 기기 {len(inside)}대 · 등록된 기기 {len(known)}대")
    if not inside or missing:
        sys.exit(f"등록된 기기 {len(missing)}대가 서명에 없다 — 다시 빌드해 달라")
    up = f".up-{token}"
    ssh = ["ssh", "-o", "ConnectTimeout=10", HOST]
    receive = shlex.join(["sudo", "install", "-d", "-m", "700", f"{ROOT}/{up}"]) + " && " + shlex.join(["sudo", "tar", "-C", f"{ROOT}/{up}", "-xf", "-", "--no-same-owner"])
    with subprocess.Popen(["tar", "-C", str(out), "-cf", "-", *FILES], stdout=subprocess.PIPE, env={**os.environ, "COPYFILE_DISABLE": "1"}) as tar:
        subprocess.run([*ssh, receive], stdin=tar.stdout, check=True)
    if tar.returncode:
        sys.exit("올릴 묶음을 못 만들었다")
    place = shlex.join(["sudo", "python3", "-", ROOT, up, token, hashlib.sha256(ipa.read_bytes()).hexdigest()])
    subprocess.run([*ssh, place], input=PLACE, text=True, check=True)


if __name__ == "__main__":
    main(*sys.argv[1:4])
