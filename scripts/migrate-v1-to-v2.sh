#!/bin/bash
# Seamless, reversible migration from Ferret9 v0.x/v1 (/var/db/ferret9) to Ferret9 v2 (~/.ferret9/vault.f9v).
# - Reads /var/db/ferret9/*.json read-only (NEVER deletes or modifies your v1 backup!)
# - Imports all records into encrypted v2 vault and verifies 100% fingerprint parity
# - Installs ferret9, ferret9d, Ferret9.app, stops old LaunchDaemon, starts zero-sudo LaunchAgent
# - Runs `ferret9 doctor` and `ferret9 list` to verify!
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
V1_DIR="/var/db/ferret9"
STAGE="$(mktemp -d /tmp/ferret9-v2-migrate.XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT

echo "==> 1/5 准备 Ferret9 v2 (ferret9d + ferret9 + Ferret9.app)"
if [[ "${1:-}" == "--skip-build" && -d /tmp/Ferret9.app && -x "$ROOT/build/bin/ferret9d" && -x "$ROOT/build/bin/ferret9-cli" ]]; then
  cp -R /tmp/Ferret9.app "$STAGE/Ferret9.app"
else
  bash "$ROOT/scripts/package.sh" "$STAGE/Ferret9-v2.pkg" >/dev/null
fi

echo "==> 2/5 导出 v1 凭据只读副本（不改动 /var/db/ferret9 原数据）"
if [[ -d "$V1_DIR" ]]; then
  EXPORT_DIR="$STAGE/v1-export"
  mkdir -p "$EXPORT_DIR"
  sudo sh -c "cp '$V1_DIR'/*.json '$EXPORT_DIR'/ 2>/dev/null || true"
  sudo chown -R "$(id -u):$(id -g)" "$EXPORT_DIR"
  chmod -R 600 "$EXPORT_DIR"/*.json 2>/dev/null || true
else
  echo "未发现 $V1_DIR，跳过 v1 数据导出。"
  EXPORT_DIR=""
fi

echo "==> 3/5 停止旧版 LaunchDaemon 与旧版 App，安装 v2 二进制与 App"
osascript -e 'tell application "Ferret9" to quit' 2>/dev/null || true
sudo launchctl bootout system/com.ferret9.service >/dev/null 2>&1 || true

sudo install -m 755 "$ROOT/build/bin/ferret9-cli" /usr/local/bin/ferret9
sudo install -m 755 "$ROOT/build/bin/ferret9d" /usr/local/bin/ferret9d
sudo ln -sfn ferret9 /usr/local/bin/coffer
sudo rm -rf /Applications/Ferret9.app
sudo cp -R "$STAGE/Ferret9.app" /Applications/Ferret9.app

echo "==> 4/5 安装并启动零 sudo 用户态服务 ferret9d（由 ferret9d 独占持有 Keychain 主密钥）"
/usr/local/bin/ferret9 daemon install
for _ in $(seq 1 20); do
  [[ -S "$HOME/.ferret9/ferret9d.sock" ]] && break
  sleep 0.25
done

echo "==> 5/5 经由 ferret9d 迁入 v2 AES-256-GCM 加密库并核验指纹"
if [[ -n "$EXPORT_DIR" ]]; then
  /usr/local/bin/ferret9 migrate --from-v1 "$EXPORT_DIR"
fi

open /Applications/Ferret9.app
/usr/local/bin/ferret9 doctor
/usr/local/bin/ferret9 list

echo
echo "✅ Ferret9 v2 迁移完成！旧版备份仍完整保留在 /var/db/ferret9（确认稳定后再手动清理）。"
