<p align="center">
  <img src="brand/launcher-icon-128.png" width="112" alt="">
</p>

<h1 align="center">KasaLauncher</h1>

<p align="center">Install and update every KASA app from one place.</p>

<p align="center">
  <a href="https://github.com/2rami/kasalauncher/releases/latest"><img src="https://img.shields.io/github/v/release/2rami/kasalauncher?style=flat-square&label=release&color=19B7F2&labelColor=141414" alt="release"></a>
  <img src="https://img.shields.io/badge/macOS%20%C2%B7%20Windows%20%C2%B7%20iOS-DCF26A?style=flat-square&labelColor=141414" alt="macOS · Windows · iOS">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/2rami/kasalauncher?style=flat-square&color=FBFAF6&labelColor=141414" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://kasa.page">Website</a> ·
  <a href="https://github.com/2rami/kasalauncher/releases/latest">Download</a> ·
  <a href="README.ko.md">한국어</a>
</p>

KasaLauncher sits in the macOS menu bar or the Windows notification area. It installs KASA apps, keeps them current, and lets you choose a stable or preview channel for each one. Sign in with a KASA Account and it can update your other machines as well.

## Install

Download from [Releases](https://github.com/2rami/kasalauncher/releases/latest):

| Platform | File |
|---|---|
| macOS (Apple Silicon) | `KasaLauncher-<version>-macos-arm64.dmg`, then drag it to Applications |
| Windows (x64) | `KasaLauncher-<version>-windows-x86_64.zip`, unzip and run `KasaLauncher.exe` |

The macOS launcher updates itself when a new version is out.

## Apps

| | App | |
|:-:|---|---|
| <img src="brand/apps/kasaterm.png" width="40" alt=""> | [KasaTerm](https://github.com/2rami/kasaterm) | A terminal you share with AI agents |
| <img src="brand/apps/kasadesk.png" width="40" alt=""> | [KasaDesk](https://github.com/2rami/kasadesk) | View another device's screen |
| <img src="brand/apps/kasalite.png" width="40" alt=""> | [KasaLite](https://github.com/2rami/kasalite) | KasaTerm, just the terminal |
| <img src="brand/apps/kasa-browser.png" width="40" alt=""> | KasaBrowser | A browser you share with agents |
| <img src="brand/apps/kasa-studio.png" width="40" alt=""> | [KasaStudio](https://github.com/2rami/kasa-studio) | Live2D streaming studio |
| <img src="brand/apps/kasarig.png" width="40" alt=""> | [KasaRig](https://github.com/2rami/kasarig) | Inspect and correct Live2D rigs |

All of them run on macOS and Windows. The list comes from [catalog/catalog.json](catalog/catalog.json), which also holds the file rules for each platform. KasaPet has no public build. It shows up only on a Mac where it is already installed.

## Installing and updating

Open the launcher and press Install or Update on an app's row. If the app is running, the launcher downloads the new version first and swaps it in after the app quits. Every file is checked against its SHA-256 and signature before it is installed, and only versions newer than the installed one are applied.

## Channels

Each app row has a Stable and a Preview option. The same choice is available from the command line:

```sh
kasalauncher-cli channel kasaterm preview   # switch KasaTerm to preview
kasalauncher-cli channel kasaterm           # show the current choice
```

Until you choose, an app follows Stable. KasaBrowser, the launcher itself and local apps update on their own schedule, so their rows have no channel menu.

## Your devices

Sign in with a KASA Account and the launchers on that account can see each other's app versions. Update all devices asks your other machines to update, and their progress bars move on your screen. Installing and checking for updates on this machine works without signing in. Machine-wide MSI installs on Windows still need an administrator to approve them on that machine.

## iPhone

The iPhone launcher is a remote for your desktop launchers. With the same KASA Account it shows your devices with live progress and can start an update on any of them. The iPhone does not update apps itself. Administrator accounts also see the Ad Hoc builds available for this iPhone and can open their install pages.

## Build from source

Requires Zig 0.17.

```sh
zig build test                                                   # core tests
zig build run -- status                                          # status without the UI
KASALAUNCHER_APPS_DIR=/tmp/apps zig build run -- install kasadesk  # install into a scratch folder
macos/build-app.sh                                               # build/KasaLauncher.app
zig build -Dtarget=x86_64-windows -Doptimize=ReleaseSafe         # zig-out/bin/KasaLauncher.exe
```

`KASALAUNCHER_APPS_DIR` keeps tests away from your real apps. Architecture, the update manifest format and the device protocol are described in [docs/architecture.md](docs/architecture.md) (Korean).

## License

[MIT](LICENSE). The sign-in logos in `brand/providers/` belong to their companies and are not covered by this license.

<p align="center"><sub>
  <a href="https://kasa.page">kasa.page</a> ·
  <a href="https://kasa.page/terms/">Terms</a> ·
  <a href="https://kasa.page/privacy/">Privacy</a> ·
  <a href="mailto:support@kasa.page">support@kasa.page</a>
</sub></p>
