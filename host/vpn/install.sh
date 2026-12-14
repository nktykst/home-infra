#!/usr/bin/env bash
# WireGuard のサーバーの導入・設定反映 (root、冪等)。設計: docs/design.md §2.7、手順: docs/vpn.md
#   sudo bash host/vpn/install.sh          # local/vpn.conf を反映する
#   sudo bash host/vpn/install.sh remove   # 止めて、ufw と公開を戻す (鍵と端末の登録は残す)
#
# Tailscale の設定には触らない。並べて動かせる。
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "sudo で実行してください"; exit 1; }
cd "$(dirname "$0")"
CONF=../../local/vpn.conf   # 個人の値は git に入れない。雛形: local.example/vpn.conf
TAG=life-infra-vpn          # ufw のルールの目印
UNITS=/etc/systemd/system

step() { printf '\n== %s\n' "$*"; }
die() { echo "$*" >&2; exit 1; }

# 自分が入れた ufw のルールだけを消す
clear_ufw() {
  local line rules
  rules=$(ufw show added | grep -F "comment '$TAG'") || return 0
  while IFS= read -r line; do
    line=${line#ufw }
    # shellcheck disable=SC2086 # ufw が出した形のまま、単語に分けて渡す
    ufw --force delete ${line%% comment *} </dev/null
  done <<<"$rules"
}

# 今の設定に無い公開を止める: clear_forwards <残すポート...>
clear_forwards() {
  local f port
  for f in "$UNITS"/life-infra-vpn-*.socket; do
    [[ -f $f ]] || continue
    port=${f##*-}; port=${port%.socket}
    [[ " $* " != *" $port "* ]] || continue
    # 前回が途中で止まって片方しか無くても、片付けられるようにする
    systemctl disable "life-infra-vpn-$port.socket" || true
    systemctl stop "life-infra-vpn-$port.socket" "life-infra-vpn-$port.service" || true
    rm -f "/etc/systemd/system/life-infra-vpn-${port:?}.socket" "/etc/systemd/system/life-infra-vpn-${port:?}.service"
  done
}

command -v ufw >/dev/null || die "ufw がありません"

if [[ ${1:-} == remove ]]; then
  clear_forwards
  systemctl disable --now wg-quick@wg0 || true
  if ip link show wg0 >/dev/null 2>&1; then ip link delete wg0; fi # 手で起動していた場合
  clear_ufw
  systemctl daemon-reload
  echo "止めました。鍵と端末の登録は /etc/wireguard に残っています。ルーターのポートの転送も消してください"
  exit 0
fi
[[ $# -eq 0 ]] || die "使い方: install.sh [remove]"

step "1. 設定の検査"
[[ -f $CONF ]] || die "$CONF がありません: cp -rn local.example/. local/ して書き換えてください"
bash ./check-conf "$CONF"
# shellcheck source=/dev/null
. "$CONF"
# ufw が無効だと、0.0.0.0 で待ち受けているもの全部に、つながった端末から届いてしまう
LC_ALL=C ufw status | grep -q '^Status: active' || die "ufw が無効です。有効にしてから実行してください"
ip -json -4 route show | python3 -c '
import ipaddress, json, sys
net = ipaddress.ip_network(sys.argv[1] + ".0/24")
for r in json.load(sys.stdin):
    if r["dst"] != "default" and r.get("dev") != "wg0" and net.overlaps(ipaddress.ip_network(r["dst"])):
        sys.exit("SUBNET が今のネットワークと重なっています: {} ({})".format(r["dst"], r.get("dev")))
' "$SUBNET"

for p in $FORWARD_PORTS; do
  # 全部のアドレスで待ち受けているものとは、同じ番号を使えない
  if ss -H -ltn "sport = :$p" | awk '{print $4}' | grep -qE '^(0\.0\.0\.0|\*|\[::\]):'; then
    die "FORWARD_PORTS の $p は、0.0.0.0 で待ち受けているサービスがあります。OPEN_PORTS に $p/tcp と書いてください"
  fi
done
# 使われているポートに変えると、起動し直せずに wg0 ごと消える
now=$(wg show wg0 listen-port 2>/dev/null || true)
if [[ $now != "$PORT" && -n $(ss -H -lun "sport = :$PORT") ]]; then die "UDP $PORT はほかのものが使っています"; fi
old=$(sed -nE 's/^(ENDPOINT|PORT|MTU)=([^ ]*).*/\1=\2/p' /etc/life-infra/vpn.conf 2>/dev/null || true)

step "2. WireGuard"
if ! command -v wg >/dev/null || ! command -v qrencode >/dev/null; then
  apt-get update -qq
  apt-get install -y -qq wireguard-tools qrencode
fi
install -d -m 700 /etc/wireguard /etc/wireguard/peers
if [[ -e /etc/wireguard/wg0.conf ]] && ! head -1 /etc/wireguard/wg0.conf | grep -qF life-infra-vpn; then
  die "/etc/wireguard/wg0.conf は別の手段で作られています。確かめて、どけてから実行してください"
fi
if [[ ! -s /etc/wireguard/server.key ]]; then
  (umask 077; wg genkey >/etc/wireguard/server.key)
  echo "サーバーの鍵を作りました"
fi
# 端末のアドレスは登録したときの SUBNET で決まっている
if cat /etc/wireguard/peers/* 2>/dev/null | grep '^AllowedIPs = ' | grep -qvF "= $SUBNET."; then
  die "登録済みの端末のアドレスが SUBNET と合いません。SUBNET を戻すか、先に端末を remove してください"
fi
install -d /etc/life-infra
install -m 644 "$CONF" /etc/life-infra/vpn.conf
install -m 755 life-infra-vpn /usr/local/sbin/life-infra-vpn

step "3. ufw"
clear_ufw
for p in $OPEN_PORTS; do
  ufw allow in on wg0 to any port "${p%/*}" proto "${p#*/}" comment "$TAG"
done
for p in $FORWARD_PORTS; do
  ufw allow in on wg0 to any port "$p" proto tcp comment "$TAG"
done
ufw allow "$PORT/udp" comment "$TAG"

step "4. 起動"
systemctl enable wg-quick@wg0
life-infra-vpn up

step "5. 127.0.0.1 のサービスの公開"
# shellcheck disable=SC2086
clear_forwards $FORWARD_PORTS
unit() { # unit <名前>: 標準入力と中身が違えば書く。書いたら changed に残す
  local new; new=$(cat)
  if [[ "$(cat "$UNITS/$1" 2>/dev/null)" != "$new" ]]; then
    printf '%s\n' "$new" >"$UNITS/$1"
    changed=1
  fi
}
restart=" "
for p in $FORWARD_PORTS; do
  changed=""
  # wg0 より先に起動しても待ち受けられるように FreeBind にする
  unit "life-infra-vpn-$p.socket" <<UNIT
[Unit]
Description=life-infra VPN: port $p
[Socket]
ListenStream=$SUBNET.1:$p
FreeBind=true
[Install]
WantedBy=sockets.target
UNIT
  unit "life-infra-vpn-$p.service" <<UNIT
[Unit]
Description=life-infra VPN: forward to 127.0.0.1:$p
[Service]
ExecStart=/usr/lib/systemd/systemd-socket-proxyd 127.0.0.1:$p
DynamicUser=true
UNIT
  if [[ -n $changed ]]; then restart+="$p "; fi
done
systemctl daemon-reload
for p in $FORWARD_PORTS; do
  systemctl enable "life-infra-vpn-$p.socket"
  # 変わっていなければ触らない (転送中の接続を切らない)。止めるときは、間に接続が来て
  # service だけが起き直さないように、まとめて止める
  if [[ $restart == *" $p "* ]]; then
    systemctl stop "life-infra-vpn-$p.socket" "life-infra-vpn-$p.service"
  fi
  systemctl start "life-infra-vpn-$p.socket"
done

step "確認用"
wg show wg0 | grep -v 'private key'
ufw show added | grep -F "$TAG"
echo
new=$(sed -nE 's/^(ENDPOINT|PORT|MTU)=([^ ]*).*/\1=\2/p' /etc/life-infra/vpn.conf)
if [[ -n $old && $old != "$new" && -n $(ls /etc/wireguard/peers) ]]; then
  echo "注意: ENDPOINT、PORT、MTU のどれかが変わりました。登録済みの端末の設定と、ルーターの転送も同じ値に直してください"
fi
echo "完了。ルーターで UDP $PORT をこの PC へ転送し、端末は sudo life-infra-vpn add <名前> で足します (docs/vpn.md)"
