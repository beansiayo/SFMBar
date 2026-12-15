#!/usr/bin/env bash
set -euo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
  echo "请使用 sudo 运行此脚本：sudo $0" >&2
  exit 1
fi

LABEL="io.sfmbar.singbox"
/usr/sbin/scutil >/dev/null 2>&1 <<'SCUTIL_EOF' || true
remove State:/Network/Service/io.sfmbar/DNS
quit
SCUTIL_EOF
/usr/bin/dscacheutil -flushcache >/dev/null 2>&1 || true
/usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true
launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
rm -f "/Library/LaunchDaemons/$LABEL.plist" \
      "/usr/local/libexec/sfmbar-ctl" \
      "/usr/local/libexec/sfmbar-run" \
      "/usr/local/libexec/sfmbar-sing-box" \
      "/etc/sudoers.d/sfmbar-singbox"

echo "已卸载 SFMBar 原生 sing-box 服务"
