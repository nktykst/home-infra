#!/usr/bin/env bash
# 音楽や動画の再生中だけ画面を消さないサービスを入れる (sudo 不要、冪等)
#   bash desktop/install.sh
# 外すとき: systemctl --user disable --now keep-screen-on
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
/usr/bin/python3 -c 'import gi' || { echo "python3-gi が要ります" >&2; exit 1; }
install -Dm755 "$HERE/keep-screen-on" "$HOME/.local/bin/keep-screen-on"
install -Dm644 "$HERE/keep-screen-on.service" "$HOME/.config/systemd/user/keep-screen-on.service"
systemctl --user daemon-reload
systemctl --user enable keep-screen-on
systemctl --user restart keep-screen-on
systemctl --user --no-pager --plain list-units keep-screen-on.service
