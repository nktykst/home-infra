# life_infra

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
| [`host/`](host/) | 常時稼働、SSH の強化、tailscale serve。[`host/power/`](host/power/) は夜間の電源オフと RTC 起動（`stay` で今夜だけ延期でき、延期は生活ログに記録される） |
| [`ml/`](ml/) | GPU での学習環境。夜間の電源オフでもチェックポイントから再開できる雛形と、VRAM を空ける `gpu-free` |
| [`lifeos/`](lifeos/) | 生活支援アプリ life-os を systemd ユーザー unit で常駐させる（sudo 不要） |
| [`mac/`](mac/) | クライアント（Mac）側の設定手順 |

## 個人情報の扱い

このリポジトリは公開を前提にしており、個人に依存する値は入れていません。

- 個人の値（生活の時刻、ホスト名、メモ）は gitignore した `local/` に置きます。repo にあるのは雛形の [`local.example/`](local.example/) と、それを読み込むコードだけです
- ユーザー名やホームのパスは、実行時に `SUDO_USER` や `$HOME` から決めます
- [`scripts/check-public.sh`](scripts/check-public.sh) が、コミットされる内容に個人情報が混ざっていないか検査します。検査するのは共通のパターン（Tailscale の IP、tailnet ID、ホームの絶対パス、秘密鍵、トークン）と、`local/private-patterns.txt` に書いた個人のパターンです。pre-commit フックでも実行されます。CI では共通パターンだけを検査し、個人のパターンはローカルの pre-commit フックで検査します

```bash
cp -rn local.example/. local/          # 個人の値を書く
git config core.hooksPath .githooks # コミット前の検査を有効にする
```

## 使い方（抜粋）

```bash
sudo bash host/phase0-root.sh        # 常時稼働、Docker ミラー、tailscale
bash docker/setup-builder.sh         # 共有ビルダー
sudo bash nix/install-root.sh && sudo bash nix/setup-root.sh   # Nix、harmonia、リモートビルダー
sudo bash host/power/install.sh      # 夜間の電源オフ（local/power.conf を読む）
bash lifeos/install.sh               # life-os の常駐
```

root 用のスクリプトはすべて冪等で、何度実行しても同じ状態になります。

## 開発の進め方

変更はすべて Issue → ブランチ → PR → レビュー → squash merge の順で進めます。実装とレビューには Claude Code を使い、レビューは実装の文脈を持たないサブエージェントに、diff と設計書だけを読ませて独立に行わせています（[`CLAUDE.md`](CLAUDE.md)）。
