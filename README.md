# home-infra

自宅の Ubuntu デスクトップ 1 台（Ryzen / RTX 5060 Ti 16GB）を、**開発用のビルド基盤**と**自作の生活支援システムの常駐先**として運用するための設定です。宣言的に書くこと、冪等であること、ロールバックできることを重視しています。

設計の詳細は [`docs/design.md`](docs/design.md) にあります。

## 全体像

```
 MacBook / iPhone ──(Tailscale)──▶ home (Ubuntu, RTX 5060 Ti)
                                    ├─ Docker: BuildKit リモートビルダー、Docker Hub ミラー、自宅用レジストリ
                                    ├─ Nix:    nix-daemon、リモートビルダー (nix-ssh)、harmonia バイナリキャッシュ
                                    ├─ ML:     uv + PyTorch (CUDA 13)、SIGTERM で中断・再開できる学習の雛形
                                    ├─ 電源:   夜間に自動で電源オフし、RTC で朝に自動起動
                                    └─ life-os: Discord ボット + スケジューラ + Claude Code headless + Ollama
```

| ディレクトリ | 内容 |
|---|---|
| [`docker/`](docker/) | Docker Hub のプルスルーミラーと自宅用レジストリ（compose）、BuildKit の共有ビルダー。Mac の `docker buildx build` を home で実行し、キャッシュを共有する |
| [`nix/`](nix/) | flake で systemd unit（harmonia、GC）をビルドして profile に入れる。世代管理でロールバックできる。制限付きユーザー `nix-ssh` をリモートビルダーにする |
| [`host/`](host/) | 常時稼働、SSH の強化、tailscale serve。[`host/power/`](host/power/) は夜間の電源オフと RTC 起動（`stay` で今夜だけ延期でき、延期は生活ログに記録される）。[`host/vpn/`](host/vpn/) は、外部の管理サーバーに頼らずに外から入るための WireGuard（試験中。[手順](docs/vpn.md)） |
| [`ml/`](ml/) | GPU での学習環境。夜間の電源オフでもチェックポイントから再開できる雛形と、VRAM を空ける `gpu-free` |
| [`lifeos/`](lifeos/) | 生活支援アプリ life-os を systemd ユーザー unit で常駐させる（sudo 不要） |
| [`desktop/`](desktop/) | 音楽や動画の再生中だけ、画面の自動オフを止める（再生中は自動ロックもかからない） |
| [`mac/`](mac/) | クライアント（Mac）側の設定手順 |

## 使い方（抜粋）

```bash
cp -rn local.example/. local/        # 時刻などの個人の値を書く（local/ は git 管理外）
sudo bash host/phase0-root.sh        # 常時稼働、Docker ミラー、tailscale
bash docker/setup-builder.sh         # 共有ビルダー
sudo bash nix/install-root.sh && sudo bash nix/setup-root.sh   # Nix、harmonia、リモートビルダー
sudo bash host/devkit-root.sh        # ufw (SSH と mosh は tailnet だけ)、dockerd の既定の bind 先
sudo bash host/diag-sudo-root.sh     # 確認用の読み取り専用コマンド (ufw status など) をパスワードなしの sudo で許す
sudo bash host/power/install.sh      # 夜間の電源オフ（local/power.conf を読む）
sudo bash host/vpn/install.sh        # WireGuard（local/vpn.conf を読む。手順は docs/vpn.md）
bash lifeos/install.sh               # life-os の常駐
bash desktop/install.sh              # 再生中は画面を消さない
```

root 用のスクリプトはすべて冪等で、何度実行しても同じ状態になります。
