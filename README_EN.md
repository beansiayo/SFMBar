<div align="center">

<img src="docs/assets/icon.png" width="96" height="96" alt="SFMBar Icon" />

# SFMBar

**Minimalist native macOS menu bar client for `sing-box`**

Pure Swift / AppKit · Zero Electron · Native `LaunchDaemon` · Universal (`arm64` + `x86_64`)

<p>
  <a href="README.md">中文</a> · <b>English</b>
</p>

<p>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-111111?style=flat-square&logo=apple&logoColor=white" />
  <img alt="Swift 5" src="https://img.shields.io/badge/Swift-5%20%C2%B7%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white" />
  <img alt="sing-box" src="https://img.shields.io/badge/Kernel-sing--box-0A84FF?style=flat-square" />
  <img alt="License MIT" src="https://img.shields.io/badge/License-MIT-34C759?style=flat-square" />
  <img alt="Latest Release" src="https://img.shields.io/github/v/release/beansiayo/SFMBar?style=flat-square" />
</p>

<p>
  <a href="#features">Features</a> ·
  <a href="#quick-start">Quick Start</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="#permissions--security">Permissions & Security</a> ·
  <a href="#build--release">Build & Release</a>
</p>

<br />

<img src="docs/screenshots/hero.png" width="880" alt="SFMBar Overview" />

</div>

<br />

## Why SFMBar?

| Native & Lightweight | Rock-Solid Stability | Thoughtfully Minimal |
| :--- | :--- | :--- |
| Written in pure Swift & AppKit with zero Electron or WebView overhead. Uses a `ws://` traffic stream with lazy proxy sampling, pauses on sleep, and idles under `0.5%` CPU. | Manages the native `sing-box` LaunchDaemon (bundled Universal kernel or Homebrew) through a crash-safe root wrapper that always restores volatile macOS DNS—even if the menu bar app is closed. | Fixed-width zero-jitter menu bar, non-blocking instant right-click menu, native template icons for Light/Dark/unfocused dimming, and built for CLI & AI coding workflows. |

---

## Features

- **Effortless Menu Bar & Customizable Hotkeys**: Left-click to toggle TUN proxy, right-click for a compact menu; customizable native global shortcuts (default `⌥⌘P` toggle proxy, `⌥⌘D` diagnostics, interactive key recorder) requiring zero Accessibility permissions; hover tooltip summarizes active profile, node, speed, and used traffic.
- **Stable Toggle Experience**: Rapid off → on taps are queued instead of dropped, and the menu bar icon switches only once to the final state—no on → off → on flicker while the kernel starts.
- **Appearance, Speed Meter & Compact Tabbed Settings**: 4 SF Symbol icon themes, 5 traffic activity indicators, and 7 fixed-width zero-jitter speed styles with a 3-second live preview, organized in a clean 4-tab macOS Settings window.
- **In-Place Latency Test, Node Badges & Fast Error-Aware Failover**: Test group delays in place without closing the menu, see a compact current-node badge on every group row (`🇺🇸 06` / `Follow` / `Direct` / `Landing`), pick the fastest node in one click with the badge refreshing instantly, and enable sticky failover with 15-second error-burst recovery (keeps the same exit IP while healthy; switches automatically on consecutive probe failures or repeated transport resets/timeouts).
- **Unified Profile & Quota Cards**: Add remote subscriptions, local JSON files, or pasted JSON (pre-validated with `sing-box check`); view used / total traffic, expiry date, usage progress bar, and manual refresh in one card, with 12h/24h silent auto-updates and a one-click DNS reset in Settings.
- **Domain / App / CLI Routing, AI-Aware Grouping, AI Landing Chain & IPv6**: Manage forced direct/proxy domain suffixes, desktop apps, and CLI binaries (matches both `process_name` and `.app` helper sub-processes while preserving localhost/LAN direct rules; includes `.app` / CLI / running-process picker & AI dev presets); when the active profile has a dedicated AI group (`AI` / `OpenAI` / `Claude` / `GPT` / `Gemini`), forced-proxy AI domains and AI apps/CLIs are routed to that group automatically while other entries keep using the primary group; route AI traffic through a clean landing chain (`Transit → SOCKS5 / HTTP / Shadowsocks / VLESS`); switch between 4 IPv6 modes with live reload.
- **Live Connections, Domain Diagnostics & Exit Audit**: Search and close live connections, tail `sing-box.log`, copy terminal proxy commands, and run on-demand 5-step domain diagnostics or Exit IP & AI unlock checks (Claude / OpenAI / Gemini / GitHub)—plus in-app `sing-box` kernel and SFMBar update checks.

---

## Quick Start

### Requirements

- **macOS 13.0+** (Apple Silicon & Intel)
- Prebuilt Release packages bundle a Universal `sing-box` binary—**no Homebrew or pre-existing proxy required** on fresh Macs.

### 1. Install SFMBar

**Option A: Homebrew Cask (Recommended)**

```bash
brew install --cask --no-quarantine beansiayo/tap/sfmbar
```

To upgrade an existing install:

```bash
brew upgrade --cask sfmbar
```

**Option B: Download Prebuilt Universal Binary (Zero Dependencies)**

Download `SFMBar-*-macos-universal.zip` from [Releases](https://github.com/beansiayo/SFMBar/releases/latest), unzip, and drag `SFMBar.app` to `/Applications`.

> SFMBar is not notarized by Apple. On first launch, clear quarantine via:
> ```bash
> xattr -dr com.apple.quarantine /Applications/SFMBar.app
> ```

**Option C: Build from Source**

```bash
git clone https://github.com/beansiayo/SFMBar.git
cd SFMBar
make install
```

### 2. Enable Native `sing-box` Daemon (One-Time Authorization)

- **Via UI (Recommended)**: Right-click the menu bar icon → **「安装并开启原生内核…」** and confirm once.
- **Via Terminal**: `make daemon-install`

Import your remote subscription or local `sing-box` JSON via **「配置管理 → 管理配置…」** and you are ready to go.

---

## Architecture

```mermaid
flowchart LR
    UI["SFMBar.app<br/>Swift / AppKit"] -->|"HTTP 127.0.0.1:9090<br/>Clash API"| SB["sing-box<br/>LaunchDaemon"]
    UI -->|"sudo -n sfmbar-ctl<br/>start / stop / restart"| CTL["/usr/local/libexec/sfmbar-ctl"]
    CTL -->|"launchctl + scutil"| SB
    UI -->|"Profiles & Cache"| DATA["~/Library/Application Support/SFMBar/"]
    SB -->|"Loads active.json"| DATA
```

---

## Permissions & Security

Creating a TUN interface and system routes requires `root`. Following the principle of least privilege, `Scripts/install_daemon.sh` installs only 4 system files:

| Path | Purpose |
| :--- | :--- |
| `/Library/LaunchDaemons/io.sfmbar.singbox.plist` | Native `sing-box` LaunchDaemon definition |
| `/usr/local/libexec/sfmbar-ctl` | Root-owned minimal control script (`start` / `stop` / `restart` / `status`) |
| `/usr/local/libexec/sfmbar-run` | Root-owned crash-safe wrapper (clears volatile DNS on `EXIT` and rotates logs >5 MB) |
| `/etc/sudoers.d/sfmbar-singbox` | Passwordless `sudo` strictly scoped to `/usr/local/libexec/sfmbar-ctl` (validated via `visudo -cf`) |

While the proxy is active, macOS system DNS is routed via volatile in-memory `scutil` state (`State:/Network/Service/io.sfmbar/DNS`) and automatically cleared on stop, kernel crash (even if the GUI app is closed), uninstall, or reboot—never mutating persistent system network preferences.

---

## Build & Release

```bash
make build             # Build for host arch -> build/SFMBar.app
make universal         # Build Universal (arm64 + x86_64) binary
make test              # Run unit tests for config, DNS, traffic, and log helpers
make install           # Build & launch ~/Applications/SFMBar.app
make dist              # Package Universal .zip + SHA-256 checksum
make daemon-install    # Install/reinstall native sing-box LaunchDaemon
make daemon-uninstall  # Uninstall LaunchDaemon (preserves profiles)
make clean             # Remove build/ and dist/
```

---

## Uninstall

1. Open Settings and uninstall the kernel service (or run `make daemon-uninstall`).
2. Move `/Applications/SFMBar.app` to Trash.
3. Optionally delete `~/Library/Application Support/SFMBar` to remove profiles and cache.

---

## License

- Powered by [SagerNet/sing-box](https://github.com/SagerNet/sing-box).
- Released under the [MIT License](LICENSE).
