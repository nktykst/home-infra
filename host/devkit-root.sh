#!/usr/bin/env bash
# Phase 1.5: agent-devkit のためのホスト側の準備 (root、冪等)。設計: docs/design.md §2.6
#   sudo bash host/devkit-root.sh
#
# 1. ufw: SSH (22/tcp) と mosh (UDP 60000-60010) を tailscale0 からだけ許可する
#         (どこからでも 22 番を許す既存のルールがあれば消す。tailscale0 が無いときは消さない)
# 2. dockerd: IP を書かずに公開したポートの既定の bind 先を 127.0.0.1 にする
#    ("ip" は既定の bridge だけに効くので、新しく作るネットワークにも default-network-opts で同じ設定を入れる)
# 3. 確認用に、ufw と tailscaled のチェーン、待ち受けているポートを表示する
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "sudo で実行してください"; exit 1; }

step() { printf '\n== %s\n' "$*"; }

step "1. ufw"
command -v ufw >/dev/null || { echo "ufw がありません"; exit 1; }
LC_ALL=C ufw status | grep -q '^Status: active' || echo "警告: ufw が無効です。ルールは追加しますが、有効にするまで効きません"
# 先に tailscale0 からの許可を入れてから、広いルールを消す。消しても確立済みの接続 (今の SSH) は切れない
ufw allow in on tailscale0 to any port 22 proto tcp comment 'ssh (tailnet only)'
ufw allow in on tailscale0 to any port 60000:60010 proto udp comment 'mosh (agent-devkit)'
if ip link show tailscale0 >/dev/null 2>&1; then
  for action in allow limit; do
    for rule in 22 22/tcp OpenSSH; do
      # 存在しないルールの削除はエラーになるので、ある場合だけ消す (コメント付きでも消える)
      if ufw show added | grep -qE "^ufw ${action} ${rule}( |$)"; then
        ufw --force delete "$action" "$rule"
        if ufw show added | grep -qE "^ufw ${action} ${rule}( |$)"; then
          echo "警告: ufw ${action} ${rule} を消せませんでした"
        else
          echo "どこからでも許可していたルール (${action} ${rule}) を消しました"
        fi
      fi
    done
  done
else
  echo "警告: tailscale0 が無いので、広い SSH のルールは消しません (LAN から入れなくなるのを防ぐため)"
fi
echo "-- 残っている 22 番に関するルール (ポートの列挙などは手で確認する)"
ufw show added | grep -E '22|OpenSSH|ssh' || true
ufw status verbose

step "2. dockerd の既定の bind 先"
python3 - <<'EOF'
import json, os, pathlib, time
p = pathlib.Path("/etc/docker/daemon.json")
text = p.read_text() if p.exists() else ""
cfg = json.loads(text) if text.strip() else {}
KEY = "com.docker.network.bridge.host_binding_ipv4"
opts = cfg.get("default-network-opts", {}).get("bridge", {})
if cfg.get("ip") != "127.0.0.1" or opts.get(KEY) != "127.0.0.1":
    p.with_name(f"daemon.json.bak-{time.strftime('%Y%m%d%H%M%S')}").write_text(text or "{}")
    cfg["ip"] = "127.0.0.1"
    cfg.setdefault("default-network-opts", {}).setdefault("bridge", {})[KEY] = "127.0.0.1"
    tmp = p.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(cfg, indent=4) + "\n")
    os.replace(tmp, p)
    print("daemon.json を書き換えました")
else:
    print("daemon.json は設定済み")
EOF
python3 - <<'EOF' || { echo "daemon.json に ip か default-network-opts が入っていません"; exit 1; }
import json, sys
c = json.load(open("/etc/docker/daemon.json"))
b = c.get("default-network-opts", {}).get("bridge", {})
sys.exit(0 if c.get("ip") == "127.0.0.1" and b.get("com.docker.network.bridge.host_binding_ipv4") == "127.0.0.1" else 1)
EOF
systemctl is-active -q docker || { echo "dockerd が止まっているので起動します"; systemctl start docker; }
# 書き換えた後に dockerd が再起動していなければ再起動する (前回の実行が途中で止まった場合も拾う)
started=$(date -d "$(systemctl show docker -p ActiveEnterTimestamp --value)" +%s 2>/dev/null || echo 0)
modified=$(stat -c %Y /etc/docker/daemon.json)
if (( modified > started )); then
  echo "dockerd を再起動します (コンテナは restart ポリシーで復帰)"
  systemctl restart docker
else
  echo "dockerd は設定を読み込み済み"
fi
# default-network-opts は新しく作るネットワークにだけ効く。既存のものは作り直すまで 0.0.0.0 に bind する
echo "-- 0.0.0.0 に bind するままの既存の bridge ネットワーク (compose down → up などで作り直す)"
nets=$(docker network ls -q --filter driver=bridge) || { echo "docker network ls に失敗しました"; exit 1; }
for n in $nets; do
  docker network inspect -f '{{.Name}} {{index .Options "com.docker.network.bridge.host_binding_ipv4"}}' "$n"
done | awk '$2 != "127.0.0.1" {print "  " $1; found=1} END {if (!found) print "  (なし)"}'

step "3. 確認用"
echo "-- iptables (IPv4)"
iptables -S INPUT 2>/dev/null | head -8 || true
iptables -S ts-input 2>/dev/null || echo "(ts-input チェーンなし)"
echo "-- ip6tables (IPv6。tailnet の fd7a:… はこちらを通る)"
ip6tables -S INPUT 2>/dev/null | head -8 || true
ip6tables -S ts-input 2>/dev/null || echo "(ts-input チェーンなし)"
echo "-- nftables (tailscaled が nftables モードの場合)"
nft list chain ip ts-filter ts-input 2>/dev/null || echo "(ip ts-filter ts-input なし)"
nft list chain ip6 ts-filter ts-input 2>/dev/null || echo "(ip6 ts-filter ts-input なし)"
echo "-- 待ち受けているポート (127.0.0.1 と ::1 以外)"
ss -ltnu | awk 'NR==1 || ($5 !~ /^(127\.|\[::1\])/)'
echo "-- Docker のポート"
docker ps --format '{{.Names}}\t{{.Ports}}'

cat <<'MSG'

完了。残りの作業:
- 手作業: tailnet の管理画面で MagicDNS と HTTPS 証明書を有効にする
- 外からの到達性を確かめる (docs/design.md のフェーズ 1.5 の完了条件)
MSG
