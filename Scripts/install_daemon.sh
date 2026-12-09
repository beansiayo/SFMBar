#!/usr/bin/env bash
set -euo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
  echo "请使用 sudo 运行此脚本：sudo $0" >&2
  exit 1
fi

TARGET_USER="${SUDO_USER:-$(stat -f '%Su' /dev/console)}"
TARGET_HOME="$(dscl . -read "/Users/$TARGET_USER" NFSHomeDirectory | awk '{print $2}')"
DATA_DIR="$TARGET_HOME/Library/Application Support/SFMBar"

if [[ -x "/opt/homebrew/bin/sing-box" ]]; then
  SING_BOX_BIN="/opt/homebrew/bin/sing-box"
elif [[ -x "/usr/local/bin/sing-box" ]]; then
  SING_BOX_BIN="/usr/local/bin/sing-box"
else
  BREW_BIN=""
  if [[ -x "/opt/homebrew/bin/brew" ]]; then
    BREW_BIN="/opt/homebrew/bin/brew"
  elif [[ -x "/usr/local/bin/brew" ]]; then
    BREW_BIN="/usr/local/bin/brew"
  fi
  if [[ -n "$BREW_BIN" ]]; then
    echo "正在通过 Homebrew 自动安装 sing-box..."
    sudo -u "$TARGET_USER" "$BREW_BIN" install sing-box
    if [[ -x "/opt/homebrew/bin/sing-box" ]]; then
      SING_BOX_BIN="/opt/homebrew/bin/sing-box"
    elif [[ -x "/usr/local/bin/sing-box" ]]; then
      SING_BOX_BIN="/usr/local/bin/sing-box"
    fi
  fi
fi

if [[ -z "${SING_BOX_BIN:-}" ]]; then
  echo "未找到 sing-box，请先安装 Homebrew 并执行 brew install sing-box" >&2
  exit 1
fi

mkdir -p "$DATA_DIR/configs" /usr/local/libexec /Library/LaunchDaemons /etc/sudoers.d
chown -R "$TARGET_USER:staff" "$DATA_DIR"

CTL_PATH="/usr/local/libexec/sfmbar-ctl"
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

cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$SING_BOX_BIN</string>
        <string>run</string>
        <string>-c</string>
        <string>$DATA_DIR/active.json</string>
        <string>-D</string>
        <string>$DATA_DIR</string>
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
  /usr/bin/python3 -c '
import json, ipaddress, sys
try:
    with open(sys.argv[1]) as f:
        d = json.load(f)
    for ib in d.get("inbounds", []):
        if ib.get("type") == "tun":
            for a in ib.get("address", []):
                if ":" not in a:
                    print(str(ipaddress.IPv4Interface(a).ip + 1))
                    raise SystemExit(0)
except Exception:
    pass
print("172.19.0.2")
' "\$ACTIVE_CFG" 2>/dev/null || echo "172.19.0.2"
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
  stop-sfm)
    /usr/sbin/scutil --nc stop SFM >/dev/null 2>&1 || true
    killall io.nekohasekai.sfamt.system >/dev/null 2>&1 || true
    ;;
  *)
    echo "Usage: \$0 {start|stop|restart|status|stop-sfm}" >&2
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
