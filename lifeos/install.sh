#!/usr/bin/env bash
# life-os を home で常駐させる (sudo 不要、冪等)。
#   bash lifeos/install.sh
# 前提: linger 有効 (loginctl show-user $USER -p Linger)。
# ~/src/life-os を LIFEOS_REPO の LIFEOS_REF (既定 main) に合わせて動かす。
# 設定は local/lifeos/settings.toml (git 管理外)。無ければ local.example/ から生成する。
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(dirname "$HERE")"
APP="$HOME/src/life-os"
UNITS="$HOME/.config/systemd/user"
LOCAL="$REPO/local/lifeos"

REF="${LIFEOS_REF:-main}"
LIFEOS_REPO="${LIFEOS_REPO:-nktykst/life-os}"

render() { sed -e "s#@HOME@#$HOME#g" -e "s#@REPO@#$REPO#g" "$1"; }
mkdir -p "$LOCAL"
if [[ ! -f $LOCAL/settings.toml ]]; then
  render "$REPO/local.example/lifeos/settings.toml" > "$LOCAL/settings.toml"
  echo "$LOCAL/settings.toml を雛形から作りました。時刻を自分の生活に合わせて書き換えてください"
fi
cat > "$LOCAL/mcp.json" <<JSON
{
  "mcpServers": {
    "lifeos": {
      "command": "$HOME/.local/bin/uv",
      "args": ["run", "--directory", "$APP", "lifeos-mcp"]
    }
  }
}
JSON

[[ -d $APP/.git ]] || gh repo clone "$LIFEOS_REPO" "$APP"
git -C "$APP" fetch -q --prune origin
git -C "$APP" switch -q "$REF"
git -C "$APP" pull -q --ff-only origin "$REF"
(cd "$APP" && uv sync --locked -q --extra discord)
ln -sfn "$LOCAL/settings.toml" "$APP/config/settings.toml"

mkdir -p "$UNITS"
for u in "$HERE"/systemd/*.service; do ln -sfn "$u" "$UNITS/$(basename "$u")"; done
systemctl --user daemon-reload
systemctl --user enable --now lifeos-server.service lifeos-jobs.service

if grep -qE '^DISCORD_BOT_TOKEN=.+' "$APP/.env" 2>/dev/null; then
  systemctl --user enable --now lifeos-discord.service
  systemctl --user restart lifeos-discord.service
else
  echo "DISCORD_BOT_TOKEN が $APP/.env に無いので Discord ボットは起動しない"
  systemctl --user disable --now lifeos-discord.service 2>/dev/null || true
fi
systemctl --user restart lifeos-server.service lifeos-jobs.service
ok=0; for _ in $(seq 60); do curl -fsS http://127.0.0.1:8765/health 2>/dev/null && { ok=1; break; }; sleep 1; done; echo
[[ $ok == 1 ]] || echo "警告: /health が 60 秒以内に応答しませんでした (journalctl --user -u lifeos-server)"
systemctl --user --no-pager --plain list-units 'lifeos-*'
