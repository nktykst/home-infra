#!/usr/bin/env bash
# 確認用の読み取り専用コマンドを、パスワードなしの sudo で実行できるようにする (root、冪等)
#   sudo bash host/diag-sudo-root.sh          # 入れる
#   sudo bash host/diag-sudo-root.sh remove   # 外す
#
# Claude Code (sudo のパスワードを入力できない) が、ファイアウォールの状態を自分で確かめるためのもの。
# 許すのは引数まで固定した表示だけのコマンドで、ワイルドカードは使わない。
# 設定を変えるコマンド (ufw allow/delete、iptables -A など) は含めない。
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "sudo で実行してください"; exit 1; }
DEST=/etc/sudoers.d/90-diag-readonly

if [[ ${1:-} == remove ]]; then
  rm -f "$DEST"; echo "外しました: $DEST"; exit 0
fi

USER_NAME="${SUDO_USER:?sudo 経由で実行してください (許可する一般ユーザーを SUDO_USER から取る)}"
id "$USER_NAME" >/dev/null

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
cat >"$tmp" <<SUDOERS
# host/diag-sudo-root.sh が生成。確認用の読み取り専用コマンドだけ (引数まで固定)
Cmnd_Alias DIAG_RO = \\
  /usr/sbin/ufw status, \\
  /usr/sbin/ufw status numbered, \\
  /usr/sbin/ufw status verbose, \\
  /usr/sbin/ufw show added, \\
  /usr/sbin/iptables -S, \\
  /usr/sbin/ip6tables -S, \\
  /usr/sbin/iptables -L -n -v, \\
  /usr/sbin/ip6tables -L -n -v, \\
  /usr/sbin/nft list ruleset, \\
  /usr/bin/ss -ltnup
${USER_NAME} ALL=(root) NOPASSWD: DIAG_RO
SUDOERS

visudo -cf "$tmp" >/dev/null || { echo "sudoers の文法エラー"; exit 1; }
if [[ -f $DEST ]] && cmp -s "$tmp" "$DEST"; then
  echo "設定済み: $DEST"
else
  install -m 0440 -o root -g root "$tmp" "$DEST"
  echo "入れました: $DEST"
fi
visudo -c >/dev/null || { echo "sudoers 全体の検査に失敗。$DEST を消します"; rm -f "$DEST"; exit 1; }
sudo -l -U "$USER_NAME" | grep -A12 'NOPASSWD' || true
