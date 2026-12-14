#!/usr/bin/env bash
# host/vpn のテスト。root も実際の WireGuard のインターフェースも使わない (wg の鍵の操作だけは本物)
#   bash tests/vpn.sh
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
W=$(mktemp -d)
trap 'rm -rf "${W:?}"' EXIT
command -v wg >/dev/null || { echo "wireguard-tools が要ります" >&2; exit 1; }
export REAL_WG; REAL_WG=$(command -v wg)

pass=0 fail=0
eq() { # eq <説明> <期待> <実際>
  if [[ $2 == "$3" ]]; then pass=$((pass + 1)); echo "ok   $1"
  else fail=$((fail + 1)); echo "NG   $1 (期待 '$2'、実際 '$3')"; fi
}
rc() { "$@" >"$W/out" 2>&1 && echo 0 || echo $?; }
has() { if grep -qF -- "$1" "$W/out"; then echo yes; else echo no; fi; }

# 作り物のコマンド。$W/up があれば wg0 が動いていることにし、$W/broken があれば反映に失敗させる
mkdir "$W/bin"
export W
stub() { { printf '#!%s\n' "$(command -v bash)"; cat; } >"$W/bin/$1"; chmod +x "$W/bin/$1"; }
stub wg <<'S'
case "$1" in
  show) [[ -e $W/up ]] || exit 1; [[ ${3:-} != latest-handshakes ]] || cat "$W/shakes" ;;
  syncconf) [[ ! -e $W/broken ]] || exit 1; echo sync >>"$W/calls"; cp "$3" "$W/synced" ;;
  *) exec "$REAL_WG" "$@" ;;
esac
S
stub wg-quick <<'S'
[[ $1 == strip ]] && grep -vE '^(Address|MTU) = ' "$2"
S
stub systemctl <<'S'
echo "$*" >>"$W/calls"
S
stub ip <<'S'
exit 1
S
stub qrencode <<'S'
cat >/dev/null; echo QR
S
export PATH="$W/bin:$PATH"

conf() { # conf <項目=値>... : 雛形を土台にした設定を作る
  sed 's/^ENDPOINT=[^ ]*/ENDPOINT=vpn.test/' "$HERE/local.example/vpn.conf" >"$W/vpn.conf"
  for kv in "$@"; do echo "$kv" >>"$W/vpn.conf"; done
}
check() { conf "$@"; rc bash "$HERE/host/vpn/check-conf" "$W/vpn.conf"; }

eq "雛形は、ENDPOINT を書き換えれば通る" 0 "$(check)"
eq "雛形のままの ENDPOINT は通さない" 1 "$(rc bash "$HERE/host/vpn/check-conf" "$HERE/local.example/vpn.conf")"
eq "ENDPOINT に余計な文字があれば通さない" 1 "$(check 'ENDPOINT="a b"')"
eq "PORT の範囲" "1 1 0" "$(check PORT=0) $(check PORT=65536) $(check PORT=65535)"
eq "MTU の範囲" "1 1 0" "$(check MTU=1279) $(check MTU=1421) $(check MTU=1420)"
eq "0 で始まる MTU は通さない" "1 1" "$(check MTU=0888) $(check MTU=0999)"
eq "Tailscale の範囲の SUBNET は通さない" 1 "$(check SUBNET=100.64.0)"
eq "プライベートでない SUBNET は通さない" "1 1 1" "$(check SUBNET=8.8.8) $(check SUBNET=172.32.0) $(check SUBNET=10.256.0)"
eq "SUBNET に /24 まで書いたら通さない" 1 "$(check SUBNET=10.86.0.0/24)"
eq "OPEN_PORTS の書き方" "1 1 1 0" "$(check OPEN_PORTS=22) $(check OPEN_PORTS=30:20/tcp) $(check OPEN_PORTS=22/icmp) $(check OPEN_PORTS=)"
eq "直接開けるポートと渡すポートの重なりは通さない" "1 1" "$(check FORWARD_PORTS=22) $(check OPEN_PORTS=5000:5100/tcp)"
eq "同じポートを 2 回渡さない" 1 "$(check 'FORWARD_PORTS="5001 5001"')"

conf
export LIFE_INFRA_VPN_CONF=$W/vpn.conf LIFE_INFRA_VPN_DIR=$W/wg
vpn() { bash "$HERE/host/vpn/life-infra-vpn" "$@"; }
D=$W/wg
eq "サーバーの鍵が無ければ追加を取り消す" "1 no" "$(rc vpn add phone) $([[ -e $D/peers/phone ]] && echo yes || echo no)"
(umask 077; wg genkey >"$D/server.key")
eq "追加すると、QR と設定を出す" "0 yes yes yes" "$(rc vpn add phone) $(has QR) $(has 'Endpoint = vpn.test:51820') $(has 'AllowedIPs = 10.86.0.1/32')"
priv=$(sed -n 's/^PrivateKey = //p' "$W/out")
eq "表示した秘密鍵は、登録した公開鍵と対になる" "PublicKey = $(wg pubkey <<<"$priv")" "$(grep PublicKey "$D/peers/phone")"
eq "端末の秘密鍵を保存しない" "" "$(grep -rlF -- "$priv" "$D" || true)"
eq "鍵の入るファイルは本人だけが読める" "600 600" "$(stat -c %a "$D/wg0.conf" "$D/peers/phone" | paste -sd' ')"
eq "同じ名前は足せない" 1 "$(rc vpn add phone)"
eq "使えない名前" "1 1 1 1" "$(rc vpn add) $(rc vpn add ../x) $(rc vpn add 'a b') $(rc vpn add Phone)"

pub=$(wg genkey | wg pubkey)
eq "端末で作った公開鍵を登録できる。QR は出さない" "0 no yes" "$(rc vpn add mac --pubkey "$pub") $(has QR) $(has '<端末の秘密鍵>')"
eq "同じ公開鍵は足せない" 1 "$(rc vpn add mac2 --pubkey "$pub")"
eq "形のおかしい公開鍵は足せない" 1 "$(rc vpn add mac2 --pubkey abc)"
eq "アドレスは重ならない" "10.86.0.2/32 10.86.0.3/32" "$(sed -n 's/^AllowedIPs = //p' "$D/wg0.conf" | sort | paste -sd' ')"

touch "$W/up"; : >"$W/calls"
eq "失効させると、つないだまま反映する" "0 sync" "$(rc vpn remove phone) $(paste -sd' ' "$W/calls")"
eq "失効した端末は、反映した内容に無い" 1 "$(grep -c '^\[Peer\]' "$W/synced")"
eq "無い端末は失効できない" 1 "$(rc vpn remove phone)"
eq "remove に場所を渡せない" 2 "$(rc vpn remove ../server.key)"
eq "空いたアドレスを使う" "0 10.86.0.2/32" "$(rc vpn add ipad) $(sed -n 's/^AllowedIPs = //p' "$D/peers/ipad")"
touch "$W/broken"
eq "反映に失敗したら、追加を取り消し、鍵も出さない" "1 no no" "$(rc vpn add tv) $(has PrivateKey) $([[ -e $D/peers/tv ]] && echo yes || echo no)"
eq "失効の反映に失敗したら、失効したと言わない" "1 no" "$(rc vpn remove ipad) $(has '失効させました')"
rm "$W/broken"
eq "失効は、apply をやり直せば反映される" "0 1" "$(rc vpn apply) $(grep -c '^\[Peer\]' "$W/synced")"
: >"$W/calls"; conf PORT=51821
eq "ポートを変えたら起動し直す" "0 stop wg-quick@wg0 start wg-quick@wg0" "$(rc vpn apply) $(paste -sd' ' "$W/calls")"
printf '%s\t0\n' "$pub" >"$W/shakes"
eq "一覧: つながっていない端末" "0 yes" "$(rc vpn list) $(has 起動してからの接続なし)"
printf '%s\t1700000000\n' "$pub" >"$W/shakes"
eq "一覧: 最後につながった時刻" "0 yes" "$(rc vpn list) $(has 2023-11-1)"

echo "$pass ok, $fail NG"
((fail == 0))
