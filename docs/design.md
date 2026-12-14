# home-infra 設計書 v1

最終更新: 2026-12-14

このマシン（家の Ryzen / RTX 5060 Ti、以下 **home**）を、**趣味・仕事の開発基盤**と**生活支援システム（life-os）の常駐先**として運用するための設計。

研究用のサーバー（以下 **lab**、設定は別リポジトリ）は研究専用とし、趣味や仕事の開発には使わない。

> 公開版について: 具体的な時刻・ホスト名・個人の事情はこのリポジトリに入れず、gitignore した `local/` に置いている（雛形は `local.example/`）。本書の時刻は `local/` の値を指す名前で書く。

## 0. 前提

| 項目 | 内容 |
|---|---|
| home | Ubuntu 26.04 / x86_64 / 16 スレッド / 32GB / RTX 5060 Ti 16GB / NVMe 1.8TB / Wi-Fi（有線ポートあり） |
| ネットワーク | Tailscale。WireGuard への置き換えを試している（§2.7）。外に開けるのは WireGuard の UDP 1 つだけ |
| クライアント | MacBook Air（`air24`、nix-darwin、ストレージ 256GB）、iPhone |
| lab | NixOS、harmonia キャッシュ、研究用の開発環境。**home からは使わない** |
| 仕事 | Docker 必須 |
| メール | Gmail（仕事の Slack 通知もここに届く）。Slack トークンは使えない |
| 既存リポジトリ | `life-os`（生活アシスタントの骨格）、`receipt-recipe-app`（要件のみ）、`dev-env`（Nix の devShell）、lab の Nix 設定 |

## 1. 役割分担

| マシン | 役割 |
|---|---|
| **home** | 趣味・仕事の開発、Docker と Nix のビルド、キャッシュ、life-os の常駐、（将来）lab のバックアップを受け取る restic の置き場所 |
| lab | 研究のみ（開発、キャッシュ、データ） |
| air24 | 画面。ビルドは home に任せる。研究の作業は lab に SSH して行う |
| iPhone | Discord（life-os の窓口：通知・ボタン・写真） |

原則: **研究は lab、それ以外は home、Mac は画面**。

```
 air24 / iPhone ──(Tailscale)──▶ home
                                  ├─ 開発: SSH + tmux / VS Code Remote-SSH / Neovim / Claude Code
                                  ├─ Docker: BuildKit リモートビルダー、Hub ミラー、自宅用レジストリ
                                  ├─ Nix: nix-daemon、リモートビルダー（nix-ssh）、harmonia キャッシュ
                                  └─ life-os（Discord ボット、スケジューラ、Claude Code headless、Ollama）
```

## 2. 開発基盤

### 2.1 稼働時間とリモート開発
- **夜間は電源を切る**（騒音と明るさのため。2026-11-25 決定）。`host/power/`
  - `WARN_AT` に警告（デスクトップ通知・wall・Discord）→ **`SHUTDOWN_AT` に電源オフ** → RTC で **`WAKE_AT` に自動起動**（値は `local/power.conf`。就寝の 15 分後に切り、起床時刻に起動する）
  - `life-infra-power stay` で今夜だけスキップできる。スキップした記録は生活ログにも入れる
  - BIOS 側で「ErP Ready = 無効」「RTC からの起動を許可」が必要。`sudo rtcwake -m off -s 180` で確認する
  - 夜間は Mac から home に接続できない。夜に動かす処理（バックアップ、GC、Gmail の取得）は日中か起動直後に行う
- 稼働中に勝手にスリープしないよう、自動サスペンドは無効にする（`systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target`）
- Wi-Fi の省電力を無効にする。可能なら有線を使う
- BIOS で停電後の自動起動（AC Power Recovery = ON）を設定する
- SSH はパスワード認証を無効にして鍵認証のみにする。Tailscale 経由でのみ接続する
- air24 の `~/.ssh/config` に `Host home` を設定する。VS Code / Cursor の Remote-SSH、tmux を使う
- 開発中のサーバーは `tailscale serve` で HTTPS に出して確認する（§2.6）

### 2.2 Docker（仕事・趣味）
- air24 から `docker buildx create --name home --driver docker-container ssh://home` でリモートビルダーを登録し、`docker buildx use home` で切り替える
  - amd64 はネイティブでビルドする。arm64 は QEMU（`tonistiigi/binfmt`）で対応する
- `registry:2` を 2 つ動かす（Tailscale 内からのみアクセスできる）
  - `mirror`（:5000）… Docker Hub のプルスルーキャッシュ。home の dockerd の `registry-mirrors` と buildkitd の mirror に設定する
  - `registry`（:5001）… 自宅用のレジストリ。ビルドしたイメージを air24 から取得する
- BuildKit の gc でキャッシュ上限を決める（初期値 150GB）。週 1 回 `docker system prune` を systemd timer で実行する
- **仕事の秘密情報**（社内レジストリの認証など）は home の専用ディレクトリに分けて置き、life-os 側からは参照しない

### 2.3 Nix（趣味用の独立したビルド・キャッシュ）
lab と同じ構成に揃えて、操作方法を共通にする。

| 項目 | 内容 |
|---|---|
| Nix 本体 | multi-user のインストール、flakes 有効、nixpkgs 26.05 |
| ホストの設定管理 | `nix/flake.nix` が systemd unit 一式をビルドし、profile `/nix/var/nix/profiles/life-infra` に入れて `/etc/systemd/system` にリンクする（世代管理でロールバックできる）。system-manager は必要になったら検討 |
| キャッシュ | **harmonia**（署名鍵 `homecache-1`、`127.0.0.1:5080` を tailscale serve で tailnet に公開）。home の store をそのまま配信する |
| リモートビルダー | 制限付きの `nix-ssh` ユーザー（`ssh-ng://nix-ssh@home`）。air24 の nix-darwin から登録する |
| `trusted-users` | root のみ（lab と同じ方針） |
| substituters（home と air24） | `http://home`（harmonia）+ `cache.nixos.org`。**lab は登録しない** |
| 開発環境 | `dev-env` の devShell を home でも使う。ただし研究固有の flake は home で使わない |
| GC | 週 1 回、30 日より古い世代を削除。ディスク残量の監視もする |

air24 は研究でも Nix のビルドを続けるので、**`nix-target lab|home` で daemon の設定（ビルド先と取得するキャッシュ）を切り替える**（air24 の nix-darwin 設定は lab 側のリポジトリにある）。lab は labcache-1 とビルダー、home は homecache-1 とビルダー。既定は home。Nix ではリモートビルダーをコマンドごとに選べない（trusted user 以外）ため、この方式にする。

tailnet は lab と home で別。home を lab 側の tailnet に Share して、air24 から両方に届くようにする。

**決定（2026-11-25）**: home のホスト設定は `life_infra/nix/` に置き、lab の設定とは分ける（air24 側のビルダー・キャッシュの設定だけは lab 側のリポジトリで変更する）。

### 2.4 機械学習
- RTX 5060 Ti 16GB。PyTorch は uv と CUDA 13.0 版のホイールで使う（ホストに CUDA Toolkit は入れない）。Docker からも GPU を使える（nvidia-container-toolkit）
- 雛形は `ml/template`。SIGTERM を受けたらチェックポイントを保存して終了し、翌朝に再開できる（夜間の電源オフに対応）
- VRAM は Ollama・ComfyUI と共有する。学習前に `ml/gpu-free` でモデルを降ろす。life-os は GPU 使用中なら Ollama を避ける
- 詳細は `ml/README.md`

### 2.5 バックアップ
- life-os の DB と home の設定を、restic で毎日バックアップする（送り先は未決定）
- （将来）lab から home へのバックアップを受け取る append-only の rest-server。DECISIONS.md の「後で足すもの」

### 2.6 開発環境と検証基盤（agent-devkit）
Mac からは SSH（mosh + tmux）で home に入り、開発をすべて home で行う。ツール・dotfiles・Claude Code の hook・検証基盤・雛形は、機械に依存しないので別のリポジトリ [agent-devkit](https://github.com/nktykst/agent-devkit) で管理する。ここでは、ホスト側に要ることだけを扱う。

- **mosh**: ufw で `tailscale0` からの UDP 60000–60010 だけを許可する（root 用スクリプト）
- **アプリの公開**: 開発中のアプリと検証の証拠は `127.0.0.1` で待ち受け、`tailscale serve` で tailnet に HTTPS で出す。ufw にポートの範囲は開けない。一般ユーザーが serve を実行できるよう、`tailscale set --operator=<user>` を root で実行しておく（`host/phase0-root.sh` で済んでいる）。tailnet の管理画面で MagicDNS と HTTPS 証明書を有効にする（手作業）
- **Docker のポート**: Docker が公開したポートは ufw を通らず、LAN 全体に出てしまう。compose の `ports:` は必ず `127.0.0.1:` に bind する（§2.2 のミラーとレジストリも、この形になっている）。書き換えられない仕事の案件や `docker run -p` に備えて、dockerd の `daemon.json` に `"ip": "127.0.0.1"` を設定し、IP を書かずに公開したポートの既定の bind 先にする。`ip` は既定の bridge にしか効かず、compose などが作るユーザー定義のネットワークでは 0.0.0.0 に bind される（確認済み）ので、`default-network-opts` で bridge の `com.docker.network.bridge.host_binding_ipv4` も 127.0.0.1 にする。これは新しく作るネットワークにだけ効くので、既存のネットワークは作り直す（`host/devkit-root.sh` が一覧を出す）
- **tailnet 内の通信**: tailscaled の iptables のチェーン（`ts-input`）は ufw より先に評価され、`tailscale0` からの通信をすべて受け入れる（確認済み）。このため ufw では tailnet 内のポートを絞れず、tailnet の端末からは、0.0.0.0 か tailscale の IP で待ち受けているポートにすべて届く（127.0.0.1 で待ち受けるものは `tailscale serve` を通したものだけが届く）。mosh の項の ufw ルールも、`ts-input` がある間は冗長になる。今の tailnet には自分の端末しかないので、**Tailscale の ACL は入れない**。他の人と共有するときに ACL で絞る。LAN からホストへの通信は ufw で止まる（既定で incoming を拒否し、SSH は tailscale0 からだけ許可する。LAN からの SSH を許すルールも消した）。Docker の公開ポートは ufw を通らないので、上の 127.0.0.1 への bind で防ぐ

### 2.7 外からの接続を自前にする（WireGuard）
Tailscale は、端末どうしを引き合わせる管理サーバーと、直接つながらないときの中継を、外部の事業者に頼っている。これに依存しないよう、WireGuard で home に直接つなぐ構成を用意する。手順は [`vpn.md`](vpn.md)。

- **構成**: home がサーバーになり、端末は home にだけつなぐ。端末どうしや、自宅の LAN への中継には使わない。端末の設定の `AllowedIPs` は home だけにし、設定を書き換えられても ufw の既定の routed deny が TCP と UDP を止める（ping の転送は ufw が既定で許すので通る）
- **並べて動かす**: Tailscale の設定には触らない。外すのは、確認が済んでから別に決める
- **外に開けるポート**: ルーターで WireGuard の UDP を 1 つだけ転送する。WireGuard は、登録した鍵を持たない相手には応答しない
- **中で届くポート**: Tailscale と違って ufw が効くので、`wg0` からは `local/vpn.conf` に書いたポートだけを許す。Docker が 0.0.0.0 に公開したポートだけは ufw を通らないので、§2.6 の 127.0.0.1 への bind で防ぐ。127.0.0.1 のサービスは、systemd の socket と `systemd-socket-proxyd` で、選んだものだけを VPN の中のアドレスに出す
- **鍵**: サーバーの鍵と端末の登録は `/etc/wireguard`（root だけが読める）に置く。端末の秘密鍵は home に保存しない。端末ごとに事前共有鍵も使う
- **残る依存**: 回線業者と、固定 IP でない場合の名前の更新（DDNS かドメイン）。VPS の中継は、外から届かない回線か、夜間にも入口が要るときに考える
- **Tailscale を外す前に決めること**
  - HTTPS（今は `tailscale serve --https`）。証明書には自分のドメインが要る
  - agent-devkit のうち、Tailscale を前提にしている部分（ダッシュボードが受け付ける名前、開発中のアプリのプレビュー）
  - air24 の Nix のキャッシュとビルダー、レジストリの接続先の名前
  - SSH と mosh の ufw のルール（今は `tailscale0` から許している）
- lab は対象にしない（大学のネットワークの決まりを確かめてから、別に考える）

## 3. 生活支援: life-os を育てる

新しく作らず、自作の `life-os`（別リポジトリ。`lifeos/install.sh` の `LIFEOS_REPO`）を土台にする。life-os の決定事項は引き継ぐ。
- 窓口は **Discord ボット**（写真の送信、ボタン、スマホ通知）
- 重い処理は **Max プランの Claude Code の headless 実行**、軽い処理は **Ollama（5060 Ti）**。API の従量課金は使わない
- 記憶は 1 つの DB（SQLite）

今回の範囲は次の 3 つ。会議録音・英会話・音声・在席検知は保留する（2026-11-25 決定）。

### 3.1 睡眠と食事の時刻固定（最優先）

起床・食事・就寝の「目印」の時刻を決め、毎日の実際の時刻との**ズレ（分）**を記録して、生活リズムを少しずつ目標に寄せる。目印の時刻は `local/lifeos/settings.toml` の `[rhythm]` に書く（雛形は `local.example/lifeos/settings.toml`）。

| 目印（`[rhythm]` のキー） | 意味 |
|---|---|
| `wake` | 起床。**最優先で固定**し、休日も ±1 時間以内にする |
| `breakfast` | 朝食（朝日を浴びることも促す） |
| `lunch` | 昼食 |
| `caffeine_cutoff` | カフェイン終了 |
| `dinner` | 夕食（献立の提案はその 30 分前） |
| `wind_down` | おやすみ準備（以降は TODO の通知を止める） |
| `power_warn` / `power_off` | 電源オフの予告と電源オフ（`local/power.conf` と揃える） |
| `bedtime` | 就寝 |

現在の生活時刻が目標から大きく離れている場合は、最初の 1 週間は記録だけにして、その後**週 15 分ずつ**近づける。

**記録（最小限）**: 睡眠そのものは計測しない（スマートフォンの睡眠推定は精度が低く役に立たないため。2026-11-25 決定）。睡眠は「測る」より「決まった時刻に PC が切れる」仕組みで守る。
| 記録 | 方法 |
|---|---|
| 起床 | 朝のブリーフィング（Discord）の「起きた」ボタンを押した時刻 |
| 夜更かし | `life-infra-power stay` の使用と、`power_warn` 以降の PC 操作（home 側で自動記録） |
| 食事 | Discord に食事の写真を送る（時刻の記録 + 献立・栄養の傾向分析） |

**通知（Discord）**: 起床時の朝のブリーフィング、食事の 30 分前、`wind_down` のおやすみ準備、`power_warn` の電源オフ予告。`power_off` に home が電源オフになること自体が、就寝を促す仕組みになる。

**評価**: 「できた・できなかった」ではなく、**目標とのズレ（分）**を記録する。指標は起床時刻のばらつき、食事時刻のズレ、`stay` の回数、平日と休日の起床時刻の差。ズレが大きかった日（`reason_threshold_minutes` 以上）は翌朝に理由をボタンで聞く。日曜夜の週次レビューで、Claude が来週のルールを 1 つだけ提案する。

life-os の変更点: `schedule.sleep_hours` を `[bedtime, wake]` にする。wake・meal・stay のイベント種別、食事時刻の通知、ズレの集計を Planner に追加する。

### 3.2 Gmail（Slack を含む）→ TODO
- Slack 側でメンションと DM の「メール通知」をオンにして、個人 Gmail に届くようにする
- Gmail API（OAuth、`gmail.readonly`）で 15 分ごとに差分を取得する（`historyId`）
- **2 段階で処理する**
  1. Ollama で振り分ける（「対応が必要か」の判定と、宣伝メールの除外）。メール本文は外に出さない
  2. 必要と判定されたものだけ、1 日 3 回（朝のブリーフィング・昼・夕方）まとめて Claude Code に渡し、`{title, due, requester, url, confidence}` を抽出する（利用枠の節約）
- 確信度が低いものは Discord で「登録する？」と聞き、ボタンで承認する（life-os の Tasks にある確認の流れを再利用する）
- 締切のあるものは Google カレンダーに登録する（life-os の `integrations/calendar.py` を使う）。iPhone のカレンダーアプリで Google アカウントを表示すれば一緒に見られる
- 朝のブリーフィングに「今日やること」と「返信が必要なメール」を入れる

### 3.3 冷蔵庫 → 献立・買い物リスト
`receipt-recipe-app/docs/requirements.md` を Kitchen の仕様として取り込む（Supabase と Vercel は使わず、life-os の DB を使う）。
| 入力 | 方法 |
|---|---|
| 購入 | 店のレシートを Discord に送る → Claude で品目・数量・価格を抽出 → 表記ゆれを正規化し、推定消費期限を付ける → ボタンで確認して登録 |
| 補正 | 週 1〜2 回、冷蔵庫の写真を送る → 差分を提示して確認する |
| 消費 | 献立の「作った」ボタンで材料を減らす。期限が近いものは「まだある？」と聞く |

- 19:00 に、期限が近い食材を優先した夕食案を 3 つ出す。不足している食材も示す
- 買い物リストは Discord に表示し、店でチェックできるようにする
- 食事の写真（§3.1）と献立の履歴から、「最近作っていない」ものを優先する

### 3.4 home での常駐
- `lifeos/install.sh`（sudo 不要）が `~/src/life-os` を main（`LIFEOS_REF` で変更可）に切り替えて更新し、`local/lifeos/settings.toml`（無ければ `local.example/` から生成）をリンクし、`local/lifeos/mcp.json` を `$HOME` から生成して、systemd ユーザー unit（server / jobs / discord）を有効にする。linger 有効なのでログイン前でも朝の自動起動後に立ち上がる
- Orchestrator は `127.0.0.1:8765` だけで待ち受ける。外からは Discord 経由でのみ触る
- `life-infra-power stay` は life-os の `POST /rhythm {kind: stay}` に記録する

## 4. リポジトリ構成（予定）

```
life_infra/                 # home のホスト設定
├─ docs/design.md
├─ host/                    # 常時稼働、sshd、dockerd、buildkitd、timer、WireGuard（vpn/）
├─ docker/                  # mirror / registry の compose
├─ nix/                     # flake: system-manager（harmonia、nix-ssh、nix.conf）+ home-manager
├─ lifeos/                  # life-os の常駐設定（systemd、install.sh）
├─ desktop/                 # 再生中は画面を消さない（ユーザーのサービス）
├─ local.example/           # 個人の値の雛形。実物は local/（gitignore）
├─ scripts/                 # check-public.sh（公開前の個人情報チェック）
└─ mac/                     # air24 側の設定手順（docker buildx、ssh config）
life-os/                    # アプリ本体（別リポジトリ。home に clone）
```

## 5. フェーズ

表は追加した順に並んでいる。番号は依存関係の順を表す（例: 1.5 は 1 の後、2 の前に行える）。

| Phase | 内容 | 完了条件 |
|---|---|---|
| 0 | 常時稼働、SSH の強化、Docker のリモートビルダー・ミラー・レジストリ | air24 で `docker buildx build` すると home で実行され、2 回目以降はキャッシュが効く |
| 1 | Nix の導入、system-manager、harmonia、nix-ssh ビルダー、air24 の設定変更 | air24 の `nix build` が home で実行され、結果が home のキャッシュから配信される |
| 2 | life-os を home で稼働（Discord、Claude Code headless、Ollama）+ 起床・食事の時刻管理 | 起床・食事の記録が 1 週間分溜まり、通知が届く |
| 3 | Gmail（Slack の通知を含む）→ TODO、Google カレンダー | 毎朝 TODO が届き、誤抽出が少ない |
| 4 | Kitchen（レシート・冷蔵庫）→ 献立・買い物リスト | 店で買い物リストを使える |
| 1.5 | agent-devkit のためのホスト側の準備（ufw で mosh を許可、外からの到達性の確認） | UDP 60000–60010 が tailscale0 からだけ届く（mosh でのログインは agent-devkit の Phase 1 で確かめる）/ LAN から 22 番・mosh のポート・Docker の公開ポート（5000、5001）に届かない / `docker run -p 8080:80` が 127.0.0.1 にだけ bind される。compose が作るユーザー定義のネットワークでも同じか確かめ、効かなければ手当てを決める |
| 0.5 | 夜間の電源オフと RTC での起動、機械学習の環境 | `SHUTDOWN_AT` に電源が切れ、`WAKE_AT` に起動し、GPU で雛形の学習が動く |
| 5 | バックアップ、監視（Discord 通知）、lab からのバックアップ受け取り | 復元の演習が 1 回成功する |

## 6. 未決事項
- [x] home の Nix 設定の置き場所 → `life_infra/nix/`
- [ ] バックアップ先（外付け HDD / クラウド）
- [ ] 実際の生活時刻（Phase 2 の最初の 1 週間で計測）
- [ ] Slack の通知メールの設定（どのチャンネルの何を対象にするか）
- [x] life-os の範囲 → 今回の 3 機能に絞る
