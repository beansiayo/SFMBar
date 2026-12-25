<div align="center">

<img src="docs/assets/icon.png" width="96" height="96" alt="SFMBar Icon" />

# SFMBar

**极简原生的 macOS `sing-box` 菜单栏客户端**

纯 Swift / AppKit 编写 · 零 Electron · 原生 `LaunchDaemon` 驱动 · Universal 双架构

<p>
  <b>中文</b> · <a href="README_EN.md">English</a>
</p>

<p>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-111111?style=flat-square&logo=apple&logoColor=white" />
  <img alt="Swift 5" src="https://img.shields.io/badge/Swift-5%20%C2%B7%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white" />
  <img alt="sing-box" src="https://img.shields.io/badge/Kernel-sing--box-0A84FF?style=flat-square" />
  <img alt="License MIT" src="https://img.shields.io/badge/License-MIT-34C759?style=flat-square" />
  <img alt="Latest Release" src="https://img.shields.io/github/v/release/beansiayo/SFMBar?style=flat-square" />
</p>

<p>
  <a href="#核心特性">核心特性</a> ·
  <a href="#快速开始">快速开始</a> ·
  <a href="#工作原理">工作原理</a> ·
  <a href="#权限与安全">权限与安全</a> ·
  <a href="#开发与打包">开发与打包</a>
</p>

<br />

<img src="docs/screenshots/hero.png" width="880" alt="SFMBar 界面总览" />

</div>

<br />

## 为什么选择 SFMBar？

| 原生轻量 | 稳定可靠 | 细节克制 |
| :--- | :--- | :--- |
| 纯 Swift / AppKit 实现，无 Electron / WebView 负担，基于 `ws://` 长连接按需采样流量、息屏休眠自动停轮询，常驻 CPU 低于 `0.5%`。 | 直接托管原生 `sing-box` 守护服务（内置 Universal 内核，Homebrew 环境同样适用），通过 root 封装自动接管与还原系统 DNS，避免连接假死与 DNS 泄漏。 | 定宽零抖动菜单栏，右键菜单零阻塞秒弹，原生模板图自动适配深浅色与失焦状态，配置与用量信息集中呈现。 |

---

## 核心特性

- **菜单栏轻交互与自定义快捷键**：左键一键开关 TUN 代理，右键展开紧凑菜单；内置免辅助功能权限的原生全局快捷键（默认 `⌥⌘P` 开关代理、`⌥⌘D` 打开诊断，支持在设置页自由录制与修改）；悬停即可查看当前配置、节点、实时代理网速与已用流量。
- **稳定的开关体验**：快速「关 → 开」不会丢失第二次点击，菜单栏图标只在最终状态切换一次，不再出现内核启动过程中 on → off → on 的闪回。
- **外观定制与紧凑设置**：内置 4 套 SF Symbols 图标、5 种流量指示、7 种定宽零抖动网速样式，支持 3 秒实时预览；设置窗口采用「外观 / 通用 / 快捷键 / 内核」4 标签页紧凑布局。
- **原地测速、择优与节点徽标**：分组子菜单原地测速（不关闭菜单、带加载动画），每个分组行右侧以紧凑徽标显示当前节点（如 `🇺🇸 06` / `跟随` / `直连` / `落地`），支持 **「选最快节点」** 一键切换至最低延迟节点并即时刷新徽标。
- **统一配置与用量卡片**：支持远程订阅、本地导入与粘贴 JSON，导入前自动执行 `sing-box check` 校验；订阅卡片集中展示已用流量 / 总流量、到期时间、已用进度条与手动刷新，支持 12h / 24h 静默更新；设置页支持一键重置 DNS 配置。
- **域名 / 应用 / CLI 分流、AI 智能分组、AI 链式落地与 IPv6**：图形化维护强制直连与强制代理域名、桌面应用及 CLI 进程（自动同时匹配 `process_name` 与 `.app` 子进程，支持从 `.app` / CLI 二进制 / 运行中进程点选及 AI 研发预设，天然豁免本机与局域网）；当配置包含独立 AI 分组（如 `AI` / `OpenAI` / `Claude` / `GPT` / `Gemini`）时，已加入强制代理的 AI 域名与 AI 应用 / CLI 会自动分流到该分组，其余条目仍走主节点组；支持 **AI 链式落地**（机场中转 → 自有干净 SOCKS5 / HTTP / Shadowsocks / VLESS 落地 IP，保护 AI 账号）；提供 4 档 IPv6 策略并热重载。
- **连接排障、出口体检与高可靠**：内置实时连接筛选与断开、O(1) 尾部内核日志、按需 **域名链路诊断** 与 **出口体检**（真实出口 IP、归属地、ASN 与 Claude / OpenAI / Gemini / GitHub 放行检测）；支持 **粘性故障切换 + 15 秒级高频断连快切**（健康时锁死 IP 不乱跳，连续探针失败或短时高频断连自动切至其他健康节点）、网络切换自动清旧连接、内核异常退出由 root 封装自动恢复 DNS 并推送原生通知，以及内置 `sing-box` 内核与 SFMBar 应用版本更新检查。

---

## 快速开始

### 环境要求

- **macOS 13.0+**（Apple Silicon / Intel）
- Release 预编译包已内置 Universal `sing-box` 内核，**新机无需预先安装 Homebrew 或配置代理**即可离线启用内核。

### 1. 安装应用

**方式一：Homebrew Cask（推荐，一行命令）**

```bash
brew install --cask --no-quarantine beansiayo/tap/sfmbar
```

升级已安装版本：

```bash
brew upgrade --cask sfmbar
```

**方式二：直接下载预编译包（免 Homebrew）**

前往 [Releases](https://github.com/beansiayo/SFMBar/releases/latest) 下载 `SFMBar-*-macos-universal.zip`（支持 Apple Silicon 与 Intel，已内置 `sing-box` 内核），解压后将 `SFMBar.app` 拖入 `/Applications`（保留一份即可）。

> 若首次打开提示「无法验证开发者」，执行以下任一操作放行：
> - 在终端运行 `xattr -dr com.apple.quarantine /Applications/SFMBar.app`
> - 或前往「系统设置 → 隐私与安全性」点击 **仍要打开**

**方式三：从源码编译**

```bash
git clone https://github.com/beansiayo/SFMBar.git
cd SFMBar
make install
```

### 2. 启用原生内核服务（仅需授权 1 次）

- **方式一（推荐）**：右键菜单栏 SFMBar 图标 → 点击 **「安装并开启原生内核…」**，在系统授权弹窗确认一次即可。
- **方式二（终端）**：
  ```bash
  make daemon-install
  ```

完成后，右键菜单 → **「配置管理 → 管理配置…」** 导入远程订阅或本地 `sing-box` 配置即可使用。

---

## 工作原理

```mermaid
flowchart LR
    UI["SFMBar.app<br/>Swift / AppKit"] -->|"HTTP 127.0.0.1:9090<br/>Clash API"| SB["sing-box<br/>LaunchDaemon"]
    UI -->|"sudo -n sfmbar-ctl<br/>start / stop / restart"| CTL["/usr/local/libexec/sfmbar-ctl"]
    CTL -->|"launchctl + scutil"| SB
    UI -->|"配置与缓存"| DATA["~/Library/Application Support/SFMBar/"]
    SB -->|"加载 active.json"| DATA
```

---

## 权限与安全

TUN 模式创建虚拟网卡和路由表需要 `root` 权限。为避免每次开关代理重复输入密码，`Scripts/install_daemon.sh` 按最小权限原则仅安装以下 4 个系统文件：

| 路径 | 说明 |
| :--- | :--- |
| `/Library/LaunchDaemons/io.sfmbar.singbox.plist` | 原生 `sing-box` 后台守护服务配置 |
| `/usr/local/libexec/sfmbar-ctl` | 仅 `root` 可写的控制脚本（`start` / `stop` / `restart` / `status`） |
| `/usr/local/libexec/sfmbar-run` | 仅 `root` 可写的托管封装（`EXIT` 时必定清理系统 DNS 并在 >5 MB 时轮转日志） |
| `/etc/sudoers.d/sfmbar-singbox` | 仅允许当前用户免密调用 `/usr/local/libexec/sfmbar-ctl`（经 `visudo -cf` 校验） |

代理开启时仅通过 `scutil` 在内存中临时注册系统 DNS 规则；无论关闭代理、内核异常退出（即使菜单栏 App 已关闭）、卸载或系统重启，都会自动清除，不会改动持久化系统网络配置。所有用户配置、缓存与日志均保存在 `~/Library/Application Support/SFMBar/`。

---

## 开发与打包

```bash
make build             # 编译当前架构至 build/SFMBar.app（不影响正在运行的实例）
make universal         # 编译 Apple Silicon + Intel 通用版本
make test              # 运行核心配置、DNS、流量与日志解析单元测试
make install           # 编译安装至 ~/Applications/SFMBar.app 并启动
make dist              # 生成通用发布包 dist/SFMBar-<version>-macos-universal.zip 与 SHA-256
make icon              # 重新生成 Resources/AppIcon.icns
make daemon-install    # 安装或重装原生 sing-box 后台服务
make daemon-uninstall  # 卸载后台服务（保留本地配置）
make clean             # 清理 build/ 与 dist/
```

推送形如 `v1.1.5` 的 Git 标签时，GitHub Actions（`.github/workflows/release.yml`）会自动运行单测、构建通用二进制并发布 Release：

```bash
git tag v1.1.5
git push origin v1.1.5
```

---

## 卸载

1. 在设置窗口点击 **「内核与配置 → 卸载」**（或执行 `make daemon-uninstall`）移除后台守护服务；
2. 删除 `/Applications/SFMBar.app`（若安装在其它位置则删除对应 App）；
3. 如需一并清理配置与缓存，删除 `~/Library/Application Support/SFMBar`。

---

## 致谢与协议

- 代理内核基于 [SagerNet/sing-box](https://github.com/SagerNet/sing-box)。
- 本项目采用 [MIT License](LICENSE) 开源。
