#!/usr/bin/env bash
set -euo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
  echo "请使用 sudo 运行此脚本：sudo $0" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TARGET_USER="${SUDO_USER:-$(stat -f '%Su' /dev/console)}"
TARGET_HOME="$(dscl . -read "/Users/$TARGET_USER" NFSHomeDirectory | awk '{print $2}')"
DATA_DIR="$TARGET_HOME/Library/Application Support/SFMBar"
BUNDLED_SB="$SCRIPT_DIR/sing-box"
MANAGED_SB="/usr/local/libexec/sfmbar-sing-box"

mkdir -p "$DATA_DIR/configs" /usr/local/libexec /Library/LaunchDaemons /etc/sudoers.d
chown -R "$TARGET_USER:staff" "$DATA_DIR"

SING_BOX_BIN=""

# 1. Prefer bundled sing-box inside SFMBar.app (100% offline, works on brand-new Macs without Homebrew)
if [[ -f "$BUNDLED_SB" ]]; then
  cp -f "$BUNDLED_SB" "$MANAGED_SB"
  chown root:wheel "$MANAGED_SB"
  chmod 755 "$MANAGED_SB"
  /usr/bin/xattr -dr com.apple.quarantine "$MANAGED_SB" >/dev/null 2>&1 || true
  if "$MANAGED_SB" version >/dev/null 2>&1; then
    SING_BOX_BIN="$MANAGED_SB"
  fi
fi

# 2. Reuse existing Homebrew or previously installed managed sing-box
if [[ -z "$SING_BOX_BIN" ]]; then
  for CAND in "/opt/homebrew/bin/sing-box" "/usr/local/bin/sing-box" "$MANAGED_SB"; do
    if [[ -x "$CAND" ]] && "$CAND" version >/dev/null 2>&1; then
      SING_BOX_BIN="$CAND"
      break
    fi
  done
fi

# 3. Fallback: Homebrew install with proper user HOME (fixes /var/root permission error)
if [[ -z "$SING_BOX_BIN" ]]; then
  BREW_BIN=""
  if [[ -x "/opt/homebrew/bin/brew" ]]; then
    BREW_BIN="/opt/homebrew/bin/brew"
  elif [[ -x "/usr/local/bin/brew" ]]; then
    BREW_BIN="/usr/local/bin/brew"
  fi
  if [[ -n "$BREW_BIN" ]]; then
    echo "正在通过 Homebrew 安装 sing-box..."
    if sudo -H -u "$TARGET_USER" env HOME="$TARGET_HOME" PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin" "$BREW_BIN" install sing-box; then
      for CAND in "/opt/homebrew/bin/sing-box" "/usr/local/bin/sing-box"; do
        if [[ -x "$CAND" ]]; then
          SING_BOX_BIN="$CAND"
          break
        fi
      done
    fi
  fi
fi

# 4. Fallback: Direct official GitHub Release tarball download (works even without Homebrew)
if [[ -z "$SING_BOX_BIN" ]]; then
  echo "正在直接下载官方 sing-box 二进制..."
  ARCH="$(uname -m)"
  SB_ARCH="amd64"
  [[ "$ARCH" == "arm64" ]] && SB_ARCH="arm64"
  TMP_DL="$(mktemp -d)"
  trap 'rm -rf "$TMP_DL"' EXIT
  SB_VER="$(/usr/bin/curl -fsSL --max-time 15 https://formulae.brew.sh/api/formula/sing-box.json 2>/dev/null | /usr/bin/python3 -c 'import sys,json; print(json.load(sys.stdin)["versions"]["stable"])' 2>/dev/null || true)"
  if [[ -n "$SB_VER" ]]; then
    DL_URL="https://github.com/SagerNet/sing-box/releases/download/v${SB_VER}/sing-box-${SB_VER}-darwin-${SB_ARCH}.tar.gz"
    if /usr/bin/curl -fsSL --max-time 45 "$DL_URL" -o "$TMP_DL/sb.tar.gz"; then
      /usr/bin/tar -xzf "$TMP_DL/sb.tar.gz" -C "$TMP_DL"
      EXTRACTED="$(find "$TMP_DL" -name sing-box -type f | head -n 1 || true)"
      if [[ -n "$EXTRACTED" ]]; then
        cp -f "$EXTRACTED" "$MANAGED_SB"
        chown root:wheel "$MANAGED_SB"
        chmod 755 "$MANAGED_SB"
        /usr/bin/xattr -dr com.apple.quarantine "$MANAGED_SB" >/dev/null 2>&1 || true
        if "$MANAGED_SB" version >/dev/null 2>&1; then
          SING_BOX_BIN="$MANAGED_SB"
        fi
      fi
    fi
  fi
fi

if [[ -z "$SING_BOX_BIN" ]]; then
  echo "未能自动获取 sing-box 内核。建议下载 GitHub Release 完整版（已内置内核），或手动执行 brew install sing-box 后重试。" >&2
  exit 1
fi

CTL_PATH="/usr/local/libexec/sfmbar-ctl"
WRAPPER_PATH="/usr/local/libexec/sfmbar-run"
PLIST_PATH="/Library/LaunchDaemons/io.sfmbar.singbox.plist"
SUDOERS_PATH="/etc/sudoers.d/sfmbar-singbox"
LABEL="io.sfmbar.singbox"

# Clean up any legacy pre-open-source daemon plist if present
for OLD_PLIST in /Library/LaunchDaemons/com.*.sfmbar.singbox.plist; do
  if [[ -f "$OLD_PLIST" ]]; then
    OLD_LABEL="$(basename "$OLD_PLIST" .plist)"
    launchctl bootout "system/$OLD_LABEL" >/dev/null 2>&1 || true
    rm -f "$OLD_PLIST"
  fi
done

# Crash-safe root wrapper: guarantees volatile macOS DNS override is cleared
# immediately on ANY sing-box exit (normal stop, panic, OOM, SIGKILL), even if GUI is closed.
cat > "$WRAPPER_PATH" <<EOF
#!/usr/bin/env bash
set -euo pipefail

if [[ "\$(id -u)" -ne 0 ]]; then
  echo "sfmbar-run must be executed as root" >&2
  exit 1
fi

SING_BOX="$SING_BOX_BIN"
DATA_DIR="$DATA_DIR"
ACTIVE_CFG="$DATA_DIR/active.json"
LOG_FILE="$DATA_DIR/sing-box.log"
CHILD_PID=""

clear_dns() {
  /usr/sbin/scutil >/dev/null 2>&1 <<'SCUTIL_EOF' || true
remove State:/Network/Service/io.sfmbar/DNS
quit
SCUTIL_EOF
  /usr/bin/dscacheutil -flushcache >/dev/null 2>&1 || true
  /usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true
}

on_signal() {
  if [[ -n "\$CHILD_PID" ]] && kill -0 "\$CHILD_PID" 2>/dev/null; then
    kill -TERM "\$CHILD_PID" 2>/dev/null || true
    wait "\$CHILD_PID" 2>/dev/null || true
  fi
  exit 0
}

trap 'clear_dns' EXIT
trap 'on_signal' INT TERM HUP

if [[ -f "\$LOG_FILE" ]]; then
  LOG_BYTES="\$(stat -f '%z' "\$LOG_FILE" 2>/dev/null || echo 0)"
  if [[ "\$LOG_BYTES" -gt 5242880 ]]; then
    : > "\$LOG_FILE"
  fi
fi

"\$SING_BOX" run -c "\$ACTIVE_CFG" -D "\$DATA_DIR" &
CHILD_PID=\$!
wait "\$CHILD_PID"
EOF
chown root:wheel "$WRAPPER_PATH"
chmod 755 "$WRAPPER_PATH"

cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$WRAPPER_PATH</string>
    </array>
    <key>WorkingDirectory</key>
    <string>$DATA_DIR</string>
    <key>RunAtLoad</key>
    <false/>
    <key>KeepAlive</key>
    <false/>
    <key>StandardOutPath</key>
    <string>$DATA_DIR/sing-box.log</string>
    <key>StandardErrorPath</key>
    <string>$DATA_DIR/sing-box.log</string>
    <key>EnvironmentVariables</key>
    <dict>
        <key>GOGC</key>
        <string>100</string>
    </dict>
</dict>
</plist>
EOF
chown root:wheel "$PLIST_PATH"
chmod 644 "$PLIST_PATH"

cat > "$CTL_PATH" <<EOF
#!/usr/bin/env bash
set -euo pipefail

LABEL="$LABEL"
PLIST="$PLIST_PATH"
SING_BOX="$SING_BOX_BIN"
DATA_DIR="$DATA_DIR"
ACTIVE_CFG="$DATA_DIR/active.json"
LOG_FILE="$DATA_DIR/sing-box.log"

is_running() {
  pgrep -f "\$SING_BOX run -c \$ACTIVE_CFG" >/dev/null 2>&1
}

ensure_loaded() {
  if ! launchctl print "system/\$LABEL" >/dev/null 2>&1; then
    launchctl bootstrap system "\$PLIST"
  fi
}

resolve_tun_dns() {
  local cidr ip
  cidr="\$(grep -Eo '"172\.19\.[0-9]+\.[0-9]+/[0-9]{1,2}"' "\$ACTIVE_CFG" 2>/dev/null | head -n 1 | tr -d '"' || true)"
  if [[ -z "\$cidr" ]]; then
    cidr="\$(grep -Eo '"[0-9]+\.[0-9]+\.[0-9]+\.1/(2[4-9]|30)"' "\$ACTIVE_CFG" 2>/dev/null | head -n 1 | tr -d '"' || true)"
  fi
  ip="\${cidr%%/*}"
  if [[ "\$ip" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] && [[ "\${BASH_REMATCH[4]}" -lt 254 ]]; then
    echo "\${BASH_REMATCH[1]}.\${BASH_REMATCH[2]}.\${BASH_REMATCH[3]}.\$((\${BASH_REMATCH[4]} + 1))"
    return 0
  fi
  echo "172.19.0.2"
}

flush_macos_dns() {
  /usr/bin/dscacheutil -flushcache >/dev/null 2>&1 || true
  /usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true
}

set_system_dns() {
  local dns_ip
  dns_ip="\$(resolve_tun_dns)"
  /usr/sbin/scutil >/dev/null 2>&1 <<SCUTIL_EOF || true
d.init
d.add ServerAddresses * \$dns_ip
d.add SupplementalMatchDomains * ""
d.add SupplementalMatchOrders * # 1
d.add SearchOrder # 1
set State:/Network/Service/io.sfmbar/DNS
quit
SCUTIL_EOF
  flush_macos_dns
}

clear_system_dns() {
  /usr/sbin/scutil >/dev/null 2>&1 <<SCUTIL_EOF || true
remove State:/Network/Service/io.sfmbar/DNS
quit
SCUTIL_EOF
  flush_macos_dns
}

do_refresh_dns() {
  if ! is_running; then
    clear_system_dns
    return 0
  fi
  local dns_ip
  dns_ip="\$(resolve_tun_dns)"
  if /usr/sbin/scutil --dns 2>/dev/null | /usr/bin/grep -Fq "nameserver[0] : \$dns_ip"; then
    return 0
  fi
  set_system_dns
}

do_reset_dns() {
  clear_system_dns
  if is_running; then
    set_system_dns
  fi
}

do_stop() {
  clear_system_dns
  if is_running; then
    launchctl kill SIGTERM "system/\$LABEL" >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
      if ! is_running; then
        return 0
      fi
      sleep 0.2
    done
    pkill -9 -f "\$SING_BOX run -c \$ACTIVE_CFG" >/dev/null 2>&1 || true
  fi
}

do_start() {
  if [[ ! -f "\$ACTIVE_CFG" ]]; then
    echo "missing active.json" >&2
    exit 1
  fi
  "\$SING_BOX" check -c "\$ACTIVE_CFG" >/dev/null
  # Stop legacy SFM VPN tunnel if active so TUN routes never collide
  /usr/sbin/scutil --nc stop SFM >/dev/null 2>&1 || true
  : > "\$LOG_FILE"
  ensure_loaded
  launchctl kickstart -k "system/\$LABEL"
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    if /usr/bin/curl -sf --max-time 0.3 http://127.0.0.1:9090/configs >/dev/null 2>&1; then
      set_system_dns
      return 0
    fi
    sleep 0.2
  done
}

case "\${1:-status}" in
  start)
    do_start
    ;;
  stop)
    do_stop
    ;;
  restart)
    do_stop
    sleep 0.3
    do_start
    ;;
  status)
    if is_running; then
      echo "Connected"
    else
      echo "Disconnected"
    fi
    ;;
  refresh-dns|ensure-dns)
    do_refresh_dns
    ;;
  reset-dns)
    do_reset_dns
    ;;
  stop-sfm)
    /usr/sbin/scutil --nc stop SFM >/dev/null 2>&1 || true
    killall io.nekohasekai.sfamt.system >/dev/null 2>&1 || true
    ;;
  *)
    echo "Usage: \$0 {start|stop|restart|status|refresh-dns|reset-dns|stop-sfm}" >&2
    exit 2
    ;;
esac
EOF
chown root:wheel "$CTL_PATH"
chmod 755 "$CTL_PATH"

cat > "$SUDOERS_PATH" <<EOF
$TARGET_USER ALL=(root) NOPASSWD: $CTL_PATH
EOF
chown root:wheel "$SUDOERS_PATH"
chmod 440 "$SUDOERS_PATH"
if ! visudo -cf "$SUDOERS_PATH" >/dev/null; then
  rm -f "$SUDOERS_PATH"
  echo "sudoers 校验失败，已自动回滚" >&2
  exit 1
fi

launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
launchctl bootstrap system "$PLIST_PATH"

# Stop old SFM tunnel & stuck system extension so CPU drops immediately
/usr/sbin/scutil --nc stop SFM >/dev/null 2>&1 || true
killall io.nekohasekai.sfamt.system >/dev/null 2>&1 || true

if [[ -f "$DATA_DIR/active.json" ]]; then
  "$CTL_PATH" start
fi

echo "SFMBar 原生 sing-box 服务安装完成 ($SING_BOX_BIN)"
