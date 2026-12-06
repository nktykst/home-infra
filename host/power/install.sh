#!/usr/bin/env bash
# 夜間電源オフの導入・設定反映 (冪等): sudo bash host/power/install.sh
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "sudo で実行してください"; exit 1; }
cd "$(dirname "$0")"
ADMIN_USER="${SUDO_USER:?sudo で実行してください (一般ユーザーから)}"
CONF=../../local/power.conf   # 個人の時刻は git に入れない。雛形: local.example/power.conf
[[ -f $CONF ]] || { echo "$CONF がありません: cp -rn local.example/. local/ して時刻を書いてください"; exit 1; }
# 反映する前に検査する。stay の判定が日付単位なので、0 時をまたぐ時刻は受け付けない
# shellcheck source=/dev/null
for t in $(. "$CONF"; echo "$WARN_AT $SHUTDOWN_AT"); do
  [[ $t =~ ^(1[2-9]|2[0-3]):[0-5][0-9]$ ]] || { echo "WARN_AT / SHUTDOWN_AT は 12:00〜23:59 にしてください ($t)"; exit 1; }
done
install -d /etc/life-infra
install -m 644 "$CONF" /etc/life-infra/power.conf
install -m 755 life-infra-power /usr/local/bin/life-infra-power
install -d -o "$ADMIN_USER" -m 755 /var/lib/life-infra
. /etc/life-infra/power.conf

for kind in warn off; do
  at=$([[ $kind == warn ]] && echo "$WARN_AT" || echo "$SHUTDOWN_AT")
  cat > /etc/systemd/system/life-infra-power-$kind.service <<UNIT
[Unit]
Description=life-infra nightly power ($kind)
[Service]
Type=oneshot
ExecStart=/usr/local/bin/life-infra-power $kind
UNIT
  cat > /etc/systemd/system/life-infra-power-$kind.timer <<UNIT
[Unit]
Description=life-infra nightly power ($kind) at $at
[Timer]
OnCalendar=*-*-* $at:00
Persistent=false
[Install]
WantedBy=timers.target
UNIT
done
systemctl daemon-reload
systemctl enable --now life-infra-power-warn.timer life-infra-power-off.timer
life-infra-power status
