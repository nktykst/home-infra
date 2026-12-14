# local/ の雛形

`local/` は gitignore されていて、個人の値とメモはすべてここに置く。初回は次のようにコピーして書き換える。

```bash
cp -rn local.example/. local/
```

| ファイル | 使う場所 |
|---|---|
| `power.conf` | `host/power/install.sh`（電源オフ・警告・起床の時刻） |
| `vpn.conf` | `host/vpn/install.sh`（WireGuard の接続先とポート） |
| `lifeos/settings.toml` | `lifeos/install.sh`（無ければ雛形から生成する） |
| `private-patterns.txt` | `scripts/check-public.sh`（公開前の個人情報チェック） |
| `notes.md`（任意） | 個人の事情や実際の目標時刻のメモ。設計書 `docs/design.md` の値の部分 |

ルートの `CLAUDE.local.md`（gitignore）には、Claude Code に渡す個人の文脈を書く。
