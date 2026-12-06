#!/usr/bin/env bash
# Phase 1.5: agent-devkit のためのホスト側の準備 (root、冪等)。設計: docs/design.md §2.6
#   sudo bash host/devkit-root.sh
#
# 1. ufw: SSH (22/tcp) と mosh (UDP 60000-60010) を tailscale0 からだけ許可する
#         (どこからでも 22 番を許す既存のルールがあれば消す)
# 2. dockerd: IP を書かずに公開したポートの既定の bind 先を 127.0.0.1 にする
# 3. 確認用に、ufw と tailscaled の iptables チェーンの状態を表示する
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "sudo で実行してください"; exit 1; }

step() { printf '\n== %s\n' "$*"; }

step "1. ufw"
command -v ufw >/dev/null || { echo "ufw がありません"; exit 1; }
# 先に tailscale0 からの許可を入れてから、広いルールを消す (今の SSH セッションを切らないため)
ufw allow in on tailscale0 to any port 22 proto tcp comment 'ssh (tailnet only)'
ufw allow in on tailscale0 to any port 60000:60010 proto udp comment 'mosh (agent-devkit)'
for rule in 22 22/tcp OpenSSH; do
  # 存在しないルールの削除はエラーになるので、ある場合だけ消す
  if ufw show added | grep -qE "^ufw allow ${rule}( |$)"; then
    ufw --force delete allow "$rule"
    echo "どこからでも許可していたルール ($rule) を消しました"
  fi
done
ufw status verbose

step "2. dockerd の既定の bind 先"
changed=$(python3 - <<'EOF'
import json, pathlib
p = pathlib.Path("/etc/docker/daemon.json")
text = p.read_text() if p.exists() else ""
cfg = json.loads(text) if text.strip() else {}
if cfg.get("ip") == "127.0.0.1":
    print("unchanged")
else:
    p.with_suffix(".json.bak").write_text(text or "{}")
    cfg["ip"] = "127.0.0.1"
    p.write_text(json.dumps(cfg, indent=4) + "\n")
    print("changed")
EOF
)
echo "$changed"
if [[ $changed == changed ]]; then
  echo "dockerd を再起動します (コンテナは restart ポリシーで復帰)"
  systemctl restart docker
fi
grep -q '"ip": "127.0.0.1"' /etc/docker/daemon.json && echo "daemon.json: ip = 127.0.0.1"

step "3. 確認用: iptables の INPUT と tailscale のチェーン"
iptables -S INPUT 2>/dev/null | head -8 || true
iptables -S ts-input 2>/dev/null || echo "(ts-input チェーンなし。nftables モードの可能性)"
nft list chain inet ts-input 2>/dev/null | head -20 || true

echo
echo "完了。外からの到達性の確認は docs/design.md のフェーズ 1.5 の完了条件を参照"
