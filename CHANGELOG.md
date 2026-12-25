# Changelog

All notable changes to **SFMBar** are documented in this file.

## [1.1.9] - 2026-12-25

### Added
- **Manual DNS Reset in Settings (`设置页一键重置 DNS`)**: Settings → 通用 → 网络与测速 now includes a **DNS 配置 → 重置 DNS** button. It runs the new `sfmbar-ctl reset-dns` command, which clears SFMBar's supplemental DNS state (`State:/Network/Service/io.sfmbar/DNS`), flushes the macOS DNS cache, and re-applies the TUN DNS while the kernel is running. The button shows `重置中…` / `已重置` feedback and reports failures in an alert.
- **Service Script Upgrade Note**: Existing installations should click **“重装”** next to 内核服务 in Settings → 内核 after upgrading so `/usr/local/libexec/sfmbar-ctl` includes the new `reset-dns` command. Fresh installations include it automatically.

### Changed
- **Used-Traffic Label Matches Progress Bar (`用量文案与进度条统一`)**: Subscription cards now display **已用** (used upload + download) instead of **剩余**, e.g. `已用 10.7 GB / 100 GB · 2027-06-26`, so the text and progress bar both represent used traffic. Hover tooltip and refresh-button tooltip were updated accordingly.

## [1.1.8] - 2026-12-25

### Fixed
- **False “Kernel Unexpectedly Exited” Alerts (`内核误判退出与误杀修复`)**: Under heavy CPU/IO load (e.g. Xcode builds), sing-box's loopback control API can occasionally respond slower than the old 0.35 s probe timeout. SFMBar would falsely conclude the kernel had exited, call `sfmbar-ctl stop` (killing the healthy kernel), and show a misleading shutdown log line such as `raw read: can't assign requested address`. The lightweight poll now uses a 1.0 s timeout and retries three times with 2.0 s timeouts before suspecting an exit, then confirms the actual process state through `sfmbar-ctl status`. The alert no longer calls `ctl stop` (it uses `refresh-dns`, which is a no-op while the kernel is alive and clears stale DNS only when stopped), fires at most once per exit, and strips ANSI escape codes from the log line shown in notifications.

## [1.1.7] - 2026-12-23

### Fixed
- **Automatic System DNS Re-Takeover (`DNS 自动重新接管`)**: macOS can drop SFMBar's volatile supplemental DNS state after sleep/wake, network changes, or VPN/interface transitions, causing the system to fall back to the ISP DNS and fail to resolve sites like Google. `sfmbar-ctl` now provides `refresh-dns` / `ensure-dns`, which re-applies the TUN DNS (`172.19.0.2`) and flushes the DNS cache only when it is missing (no-op when already healthy, clears stale state if the kernel is stopped). The app runs this check on network changes, after system wake, and every 30 seconds while connected.
- **Service Script Upgrade Note**: Existing installations should click **“重装”** next to 内核服务 in Settings → 内核 after upgrading so `/usr/local/libexec/sfmbar-ctl` includes the new `refresh-dns` command. Fresh installations include it automatically.

## [1.1.6] - 2026-12-15

### Fixed
- **Kernel Version Detection With `sfmbar-run` Wrapper (`内核版本误显示未安装`)**: `singBoxBinaryPath` now unwraps the real `SING_BOX` executable path from `/usr/local/libexec/sfmbar-run` (and `sfmbar-ctl`) instead of executing the wrapper script directly, fixing false “未安装” labels and config validation when using the crash-safe LaunchDaemon wrapper.
- **Instant Settings Window Launch (`设置窗口秒开`)**: Moved synchronous `osascript` login-item inspection and `sing-box version` queries off the main thread onto background queues with caching so opening Settings no longer stalls the UI.
- **Defensive Root Guard in `sfmbar-run`**: Rejects accidental non-root invocations immediately before registering the DNS cleanup `EXIT` trap.

## [1.1.5] - 2026-12-15

### Performance & Architecture
- **Hybrid WebSocket Traffic Monitor (`长连接低开销流量监控`)**: Replaced 1 Hz full `/connections` (~58 KB/s) HTTP polling with a persistent `ws://127.0.0.1:9090/traffic` stream (~27 bytes/s). When traffic is idle or below threshold, `/connections` is skipped completely; during active traffic, non-blocking `async/await` + minimal `Codable` decoding isolates proxy-only speed without locking the kernel table unnecessarily.
- **Zero-Lag Right-Click Menu (`右键菜单零阻塞`)**: `showContextMenu` now opens instantaneously from the cached state snapshot and refreshes asynchronously in the background instead of blocking the main thread on synchronous Clash API calls.
- **Bounded 64 KB Tail Log Reader (`尾部 O(1) 日志读取`)**: Kernel log viewing and error notifications now seek directly to the last 64 KB of `sing-box.log` with UTF-8 boundary safety instead of loading entire multi-MB log files into memory.
- **Extracted `ClashAPIClient` & Unit Tests (`核心单测接入 CI`)**: Separated Clash API / WebSocket logic into `Sources/ClashAPIClient.swift` and added 47 automated unit tests (`make test`, run in CI & Release workflows) covering config normalization, IPv6 policies, DNS loop prevention, custom/AI rule idempotency, tail log reading, traffic delta tracking, and log error analysis.

### Reliability
- **Fast Error-Burst Auto-Failover (`高频断连 15 秒级切节点`)**: Added an O(1) `stat()`-gated log monitor that detects active manual nodes suffering repeated `connection reset by peer` / `i/o timeout` bursts (≥5 errors within 45s) and triggers rapid failover while avoiding other noisy nodes (with 90s cooldown).
- **Crash-Safe Root Daemon Wrapper (`内核退出自动恢复系统 DNS`)**: LaunchDaemon now runs `sing-box` through `/usr/local/libexec/sfmbar-run` with an `EXIT` trap that always clears the volatile macOS DNS override (`State:/Network/Service/io.sfmbar/DNS`) and rotates logs >5 MB, guaranteeing DNS recovery even if `SFMBar.app` is closed when the kernel exits. Also removed the implicit `/usr/bin/python3` dependency from `sfmbar-ctl`.

## [1.1.4] - 2026-12-11

### Fixed
- **App Update Check Behind Rate-Limited VPN Exits (`应用更新检查失败`)**: The in-app update checker now falls back to the GitHub Releases Atom feed and the `releases/latest` redirect when the unauthenticated REST API returns HTTP 403 — shared VPN exit IPs are frequently rate-limited, which previously surfaced as a generic “检查失败”. If every fallback fails, the button becomes **“前往 Releases”** so the download page is always reachable, and a 403 now reports **“GitHub 限流，稍后重试”** instead of the generic error.

## [1.1.3] - 2026-12-11

### Added
- **AI-Aware Routing Split (`AI 域名/应用自动走 AI 分组`)**: When the active profile contains a dedicated AI selector group (e.g. `AI`, `OpenAI`, `Claude`, `GPT`, `Gemini`), AI-related forced-proxy domains and app/CLI process names are automatically routed to that group, while other forced-proxy entries keep using the primary node group. The AI development preset now relies on this split and keeps only `github.com` / `huggingface.co` in the explicit proxy-domain list.
- **Node Group Badges (`分组当前节点徽标`)**: Menu group rows now show a compact right-aligned badge for the current node (`🇺🇸 06`, `跟随`, `直连`, `落地`) without widening the menu; the badge refreshes after “选最快节点”.

### Fixed
- **Menu Bar Icon Double-Flicker (`图标开关闪烁`)**: The 1-second traffic poll could reset the icon to “off” using the stale `state.isConnected` value while a toggle was still starting, producing an on → off → on flicker. The poll now leaves the optimistic icon untouched until the toggle completes.
- **Dropped Clicks During Toggle (`快速开关丢点击`)**: Clicking off and then quickly on (or vice versa) while the daemon was still starting/stopping silently dropped the second click. The latest intent is now queued and executed immediately after the in-flight toggle finishes.
- **Stale Poll Results (`旧状态覆盖新状态`)**: The 8-second lightweight status poll and full state refresh now carry a generation token, so a response initiated before a toggle can no longer overwrite the post-toggle state or icon.
- **Faster Start-Failure Feedback (`启动失败反馈`)**: If `sfmbar-ctl start` fails immediately (e.g. `sing-box check` rejects the config), the app now skips the 5-second readiness wait and surfaces the command output in the failure notification.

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
