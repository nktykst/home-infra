#!/usr/bin/env bash
# Phase 1-a: Nix (multi-user, 公式インストーラ) の導入。冪等。
#   sudo bash nix/install-root.sh
# 研究用サーバーのキャッシュは登録しない (独立させる)。
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "sudo で実行してください"; exit 1; }

if ! command -v nix >/dev/null && [[ ! -x /nix/var/nix/profiles/default/bin/nix ]]; then
  curl -fsSL https://nixos.org/nix/install -o /tmp/nix-install.sh
  sh /tmp/nix-install.sh --daemon --yes
fi

mkdir -p /etc/nix
cat > /etc/nix/nix.custom.conf <<'CONF'
# life_infra/nix/install-root.sh が管理
experimental-features = nix-command flakes
trusted-users = root
max-jobs = auto
cores = 0
keep-outputs = true
connect-timeout = 5
fallback = true
substituters = https://cache.nixos.org
trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=
CONF
grep -q 'nix.custom.conf' /etc/nix/nix.conf || echo '!include nix.custom.conf' >> /etc/nix/nix.conf
systemctl restart nix-daemon
/nix/var/nix/profiles/default/bin/nix --version
/nix/var/nix/profiles/default/bin/nix config show | grep -E '^(experimental-features|substituters|trusted-users) '
