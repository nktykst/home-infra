#!/usr/bin/env bash
# Phase 0: root 権限が必要なホスト設定。冪等なので何度実行してもよい。
#
#   sudo bash host/phase0-root.sh               # 1〜4 を実行
#   sudo bash host/phase0-root.sh --ssh-harden  # 5 だけ実行(Mac から鍵でログインできることを確認してから)
#
# 1. 常時稼働: サスペンド/休止を無効化、Wi-Fi 省電力オフ
# 2. arm64 イメージのビルド用に QEMU の binfmt を永続登録
# 3. dockerd に Docker Hub ミラー(127.0.0.1:5000)を設定して再起動
# 4. tailscale: 一般ユーザーを operator にし、自宅用レジストリ(:5001)だけを tailnet に公開
# 5. sshd: パスワード認証と root ログインを無効化
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "sudo で実行してください"; exit 1; }
ADMIN_USER="${SUDO_USER:?sudo で実行してください (一般ユーザーから)}"

step() { printf '\n== %s\n' "$*"; }

ssh_harden() {
  step "5. sshd の強化"
  local keys="/home/$ADMIN_USER/.ssh/authorized_keys"
  if [[ ! -s $keys ]]; then
    echo "中止: $keys が空です。先に Mac の公開鍵を登録してください"; exit 1
  fi
  echo "登録済みの鍵:"; ssh-keygen -lf "$keys"
  cat > /etc/ssh/sshd_config.d/10-life-infra.conf <<'EOF'
# life_infra/host/phase0-root.sh が管理
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
  sshd -t
  systemctl reload ssh
  echo "完了。今の SSH セッションは閉じずに、別ターミナルからログインできることを確認してください"
}

if [[ "${1:-}" == "--ssh-harden" ]]; then ssh_harden; exit 0; fi

step "1. 常時稼働"
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target >/dev/null
mkdir -p /etc/NetworkManager/conf.d
cat > /etc/NetworkManager/conf.d/90-wifi-powersave-off.conf <<'EOF'
# life_infra: Wi-Fi の省電力を無効化(2 = disable)
[connection]
wifi.powersave = 2
EOF
systemctl reload NetworkManager || true
echo "サスペンド無効化、Wi-Fi 省電力オフ"

step "2. QEMU binfmt (arm64 などのクロスビルド)"
if [[ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]]; then
  apt-get update -qq
  apt-get install -y -qq qemu-user-static || apt-get install -y -qq qemu-user-binfmt
  systemctl restart systemd-binfmt || true
fi
grep -E '^flags' /proc/sys/fs/binfmt_misc/qemu-aarch64

step "3. dockerd に Docker Hub ミラーを設定"
python3 - <<'EOF'
import json, pathlib
p = pathlib.Path("/etc/docker/daemon.json")
cfg = json.loads(p.read_text()) if p.exists() and p.read_text().strip() else {}
mirror = "http://127.0.0.1:5000"
changed = cfg.get("registry-mirrors") != [mirror]
cfg["registry-mirrors"] = [mirror]
if changed:
    p.with_suffix(".json.bak").write_text(p.read_text() if p.exists() else "{}")
    p.write_text(json.dumps(cfg, indent=4) + "\n")
print("changed" if changed else "unchanged")
EOF
if [[ "$(docker info --format '{{json .RegistryConfig.Mirrors}}')" != *127.0.0.1:5000* ]]; then
  echo "dockerd を再起動します(searxng / open-webui は restart ポリシーで復帰)"
  systemctl restart docker
fi
docker info --format 'mirrors: {{.RegistryConfig.Mirrors}}'

step "4. tailscale"
tailscale set --operator="$ADMIN_USER"
tailscale serve --bg --tcp 5001 tcp://127.0.0.1:5001
tailscale serve status

echo
echo "Phase 0 (root) 完了。Mac から鍵ログインを確認したら: sudo bash host/phase0-root.sh --ssh-harden"
