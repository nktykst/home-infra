#!/usr/bin/env bash
# Phase 1-b: harmonia キャッシュ・nix-ssh リモートビルダー・GC を導入 (冪等)
#   sudo bash nix/setup-root.sh
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "sudo で実行してください"; exit 1; }
cd "$(dirname "$0")"
export PATH=/nix/var/nix/profiles/default/bin:$PATH
PROFILE=/nix/var/nix/profiles/life-infra
KEYDIR=/var/lib/life-infra/nix

echo "== 署名鍵"
install -d -m 700 "$KEYDIR"
if [[ ! -f $KEYDIR/homecache-1.sec ]]; then
  nix key generate-secret --key-name homecache-1 > "$KEYDIR/homecache-1.sec"
  chmod 400 "$KEYDIR/homecache-1.sec"
fi
nix key convert-secret-to-public < "$KEYDIR/homecache-1.sec" > "$KEYDIR/homecache-1.pub"
echo "公開鍵: $(cat $KEYDIR/homecache-1.pub)"

echo "== unit をビルドして profile に登録 (ロールバック: nix profile rollback --profile $PROFILE)"
nix build "path:$PWD#units" --profile "$PROFILE"
for u in harmonia.socket harmonia.service nix-gc-life-infra.service nix-gc-life-infra.timer; do
  # symlink だと enable の wants が古い世代の store パスを指すのでコピーする
  rm -f "/etc/systemd/system/$u"
  install -m 644 "$PROFILE/$u" "/etc/systemd/system/$u"
done
systemctl daemon-reload
systemctl reenable harmonia.socket nix-gc-life-infra.timer
systemctl start harmonia.socket nix-gc-life-infra.timer
systemctl restart harmonia.service 2>/dev/null || true

echo "== nix-ssh (リモートビルダー用、鍵は nix/builder-keys.pub)"
id nix-ssh >/dev/null 2>&1 || useradd --system --create-home --home-dir /var/lib/nix-ssh --shell /bin/sh nix-ssh
install -d -o nix-ssh -m 700 /var/lib/nix-ssh/.ssh
grep -vE '^\s*(#|$)' builder-keys.pub | sed 's#^#restrict,command="/nix/var/nix/profiles/default/bin/nix-daemon --stdio" #' \
  > /var/lib/nix-ssh/.ssh/authorized_keys || true
chown nix-ssh /var/lib/nix-ssh/.ssh/authorized_keys; chmod 600 /var/lib/nix-ssh/.ssh/authorized_keys
echo "登録鍵: $(grep -c . /var/lib/nix-ssh/.ssh/authorized_keys) 本"

echo "== nix.conf (trusted-users に nix-ssh、自動 GC)"
sed -i 's/^trusted-users = .*/trusted-users = root nix-ssh/' /etc/nix/nix.custom.conf
grep -q '^min-free' /etc/nix/nix.custom.conf || cat >> /etc/nix/nix.custom.conf <<'CONF'
min-free = 53687091200
max-free = 161061273600
CONF
systemctl restart nix-daemon

echo "== tailnet に公開 (:5080)"
tailscale serve --bg --tcp 5080 tcp://127.0.0.1:5080
sleep 1
curl -fsS http://127.0.0.1:5080/nix-cache-info
