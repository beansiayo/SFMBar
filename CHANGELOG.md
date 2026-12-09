# Changelog

All notable changes to **SFMBar** are documented in this file.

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
