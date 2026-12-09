# Changelog

All notable changes to **SFMBar** are documented in this file.

## [1.1.2] - 2026-12-09

### Fixed & Improved
- **Zero-Wait Offline Rule-Sets (`内置本地 .srs 规则集`)**: Release packages now bundle the 8 standard SagerNet `.srs` rule-sets (~1.2 MB) inside `SFMBar.app/Contents/Resources/rule-sets/`. `SFMBar` automatically resolves matching remote rule-sets to local files in `active.json` and refreshes them quietly every 72h in the background—eliminating new-machine startup `FATAL` failures from GitHub 503 or unreachable default nodes.
- **Immediate Startup Failure Alert & Initial Failover**: If `sing-box` fails to start, SFMBar now immediately clears DNS and shows the exact error notification; on successful startup, runs a lightweight initial failover check after 8 seconds to automatically switch away from dead default nodes.
- **Remote Subscription Auto-Optimization**: Automatically clamps oversized `tun.mtu` (>1500) to `1500` and routes `default_domain_resolver` through direct `cn` DNS when optimizing subscriptions.

## [1.1.1] - 2026-12-09

### Fixed & Improved
- **Zero-Dependency Bundled `sing-box` Kernel**: Release archives now bundle an official Universal (`arm64` + `x86_64`) `sing-box` binary inside `SFMBar.app/Contents/Resources/sing-box`, allowing offline one-click daemon installation on brand-new Macs without Homebrew or an existing proxy.
- **Fixed New-Machine Homebrew Installer Bug**: Fixed `sudo -u` missing `-H` / `HOME` in `Scripts/install_daemon.sh` that caused `/var/root` permission errors on fresh machines, and added direct official tarball download fallback.
- **Standalone Kernel Upgrade**: In-app kernel upgrade now supports both Homebrew `sing-box` and standalone `/usr/local/libexec/sfmbar-sing-box` installations.
- **Homebrew Cask Tap**: Published official tap `beansiayo/homebrew-tap` (`brew install --cask --no-quarantine beansiayo/tap/sfmbar`).

## [1.1.0] - 2026-12-09

### Added
- **App & CLI Process Routing (`按应用与 CLI 进程分流`)**: Force specific macOS apps or CLI binaries (`claude`, `codex`, `agy`, `gemini`, etc.) direct or via proxy using `process_name` + `.app` helper `process_path_regex` rules (strictly ordered after private/localhost rules), with `.app` / CLI / running-process picker and AI dev presets.
- **Exit IP & AI Unlock Audit (`出口体检`)**: One-click check displaying real exit IP, geo/ASN attribution, and live reachability for Claude, OpenAI, Gemini, and GitHub APIs.
- **On-Demand Domain Diagnostics (`链路诊断`)**: 5-step pipeline check (macOS DNS/FakeIP, kernel & active/landing nodes, node delay, TUN vs local mixed proxy HTTPS handshake timing, and root-cause verdict) with zero idle overhead.
- **AI Landing Proxy Chain (`AI 链式落地`)**: Route AI platform traffic cleanly through `Local → Transit Node → Clean Landing IP` (supports SOCKS5, HTTP/HTTPS, Shadowsocks, VLESS) with automatic `sing-box check` validation and live reload.
- **Sticky Node Failover (`节点故障自动切换`)**: Preserves IP stickiness while the active node is healthy; automatically switches to the fastest healthy node (excluding HK regions for AI groups) after 2 consecutive probe failures and posts a native notification.
- **Compact 4-Tab Settings & Customizable Global Hotkeys**: Redesigned Settings into 4 compact tabs (`外观 / 通用 / 快捷键 / 内核`) with an interactive native Carbon shortcut recorder (default `⌥⌘P` / `⌥⌘D`, zero Accessibility permissions).
- **In-App Update Checker**: Check latest SFMBar GitHub Releases directly from Settings.
- **Open-Source Packaging**: Added `README_EN.md`, Homebrew Cask formula (`Casks/sfmbar.rb`), and automatic Cask attachment in GitHub Releases.

## [1.0.0] - 2026-12-09

### Added
- Native Swift / AppKit macOS menu bar client for `sing-box` (macOS 13+, zero Electron).
- Standalone native `sing-box` LaunchDaemon management (`install_daemon.sh` / `uninstall_daemon.sh` bundled directly into `SFMBar.app`) with ephemeral `scutil` macOS DNS routing and automatic restore on stop/crash.
- Left-click instant TUN toggle, right-click compact menu with routing modes, node group selectors, animated in-place latency test, and one-click fastest node picker.
- Unified remote profile cards with inline remaining traffic, expiry date, used-ratio progress bar, and independent refresh button.
- Full Profile Manager window: add via remote subscription URL, local JSON import, or pasted JSON (validated with `sing-box check`), rename/edit URL, edit JSON, and delete.
- Custom Routing Rules & IPv6 policy: manage forced direct & proxy domain suffixes without hand-editing JSON, plus 4-mode IPv6 policy (`follow`, `ipv4_only`, `prefer_ipv4`, `prefer_ipv6`) coordinating TUN, FakeIP, and DNS AAAA rules with live reload.
- Native Connections & Logs diagnostics window: search/filter live connections, inspect matched rules & outbounds, close single/all connections, and view `sing-box.log`.
- Menu bar visual customization: 4 SF Symbol themes, 5 proxy-traffic indicators, 7 fixed-width zero-jitter speed styles, native template rendering for unfocused menu bar dimming, and rich hover tooltip summary.
- Reliability & power optimizations: `NWPathMonitor` stale-connection flush on network change, automatic pause on screen sleep/system sleep, launch auto-start, scheduled subscription auto-updates (12h/24h), native `UNUserNotificationCenter` alerts on unexpected kernel exit, and in-app `sing-box` version check & Homebrew upgrade.
