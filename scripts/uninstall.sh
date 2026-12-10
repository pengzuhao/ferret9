#!/bin/bash
# Uninstall Ferret9 LaunchDaemon, CLI, and App.
# Preserves /var/db/ferret9 vault records unless --purge-data is passed explicitly.
set -euo pipefail

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "请使用 sudo 运行卸载脚本：sudo bash scripts/uninstall.sh [--purge-data]" >&2
  exit 1
fi

PURGE=0
if [[ "${1:-}" == "--purge-data" ]]; then
  PURGE=1
fi

echo "==> 停止并移除 com.ferret9.service"
launchctl bootout system/com.ferret9.service >/dev/null 2>&1 || true
rm -f /Library/LaunchDaemons/com.ferret9.service.plist
rm -f /Library/PrivilegedHelperTools/ferret9-service
rm -f /var/run/ferret9.sock

echo "==> 移除 CLI 与 App"
rm -f /usr/local/bin/ferret9 /usr/local/bin/coffer
rm -rf /Applications/Ferret9.app

if [[ "$PURGE" -eq 1 ]]; then
  echo "==> 按要求清空凭据库与 _ferret9 系统账号"
  rm -rf /var/db/ferret9
  dscl . -delete /Users/_ferret9 >/dev/null 2>&1 || true
  dscl . -delete /Groups/_ferret9 >/dev/null 2>&1 || true
else
  echo "==> 已保留 /var/db/ferret9（如需一并删除请加 --purge-data）"
fi

echo "Ferret9 卸载完成。"
