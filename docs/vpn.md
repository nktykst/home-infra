# WireGuard で home に入る

外の事業者の管理サーバーや中継を使わず、端末から home へ直接つなぐ。考え方は [設計書 §2.7](design.md)。

Tailscale には触らないので、並べて動かせる。確認が済むまで Tailscale は外さない。

## 1. 前もって確かめる

- **自宅の回線に外から届くか:** ルーターの管理画面で WAN 側の IPv4 アドレスを見て、外のサイトで見える自分のアドレスと比べる。違うときは、回線業者が間に NAT を挟んでいて、この構成は使えない。IPv4 over IPv6 の回線（MAP-E など）では、同じに見えても使える番号が限られることがある。ルーターの画面で割り当てられた番号を確かめ、その中から `PORT` を選ぶ（DS-Lite では使えない）
- **アドレスが変わるか:** 固定 IP でなければ、`ENDPOINT` にはアドレスではなく、自動で更新される名前（ルーターの DDNS か、自分のドメイン）を書く。アドレスを直接書くのは試すときだけにする

## 2. home に入れる

```bash
cp -n local.example/vpn.conf local/vpn.conf   # ENDPOINT などを書き換える
sudo bash host/vpn/install.sh
```

設定を変えたときも同じコマンドで反映する。何度実行してもよい。

`ENDPOINT`、`PORT`、`MTU` を変えたら、**登録済みの端末の設定も同じ値に直す**（`PORT` はルーターの転送も）。直すまで、端末はつながらない。`PORT` を変えるときは、VPN 越しではなく home の前か Tailscale から行う。

## 3. ルーター

1. home の LAN のアドレスを、DHCP の予約で固定する
2. **UDP** の `PORT`（既定は 51820）だけを、home へ転送する。TCP や SSH（22 番）は転送しない

## 4. 端末を足す

**端末ごとに別の名前で登録する。** 1 つの設定を 2 台で使うと、接続を取り合う。

`add` は秘密鍵を含む設定を表示する。home の端末か SSH の中で自分で実行し、出力をチャットや AI のセッション、スクリーンショットに残さない。

### iPhone
1. App Store の WireGuard を入れる
2. home で `sudo life-infra-vpn add iphone` を実行する
3. アプリの「QR コードから作成」で読み取る

### Mac
秘密鍵を Mac の外に出さずに登録できる。

1. WireGuard のアプリで「空のトンネルを追加」を選び、表示された公開鍵を控える
2. home で `sudo life-infra-vpn add mac --pubkey <公開鍵>` を実行する
3. 表示された設定を、`PrivateKey` の行だけ Mac のものに替えて貼る

## 5. 確かめる

**スマホの Wi-Fi を切り**、Tailscale もオフにしてから、WireGuard をオンにする。

- [ ] SSH のアプリで `10.86.0.1`（`SUBNET` の `.1`）に入れる
- [ ] home の `sudo life-infra-vpn list` に、つながった時刻が出る
- [ ] 許可していないポートに届かない。home の `ss -ltn` で `0.0.0.0` と出るもので試す（`127.0.0.1` だけのものは、ufw に関係なく届かないので確認にならない）
- [ ] home を再起動した後も、操作なしでつながる（つながり直すまで 20 秒ほどかかることがある）

つながらないときは、この順に見る。

| 見るもの | 分かること |
|---|---|
| `sudo life-infra-vpn list` の時刻 | 新しければ VPN はつながっている。SSH の鍵や ufw を疑う。時刻は home の起動のたびに消える |
| 自宅の Wi-Fi にいないか | ルーターによっては、中から自分の外側のアドレスにつなげない。モバイル回線で試す |
| 自宅のアドレスが変わっていないか | 端末は名前を引き直さないので、WireGuard を一度オフにしてオンにする |
| `sudo wg show wg0` の `listening port` | 設定の `Endpoint` の番号と同じか |
| ルーターの転送先 | UDP か、home の今のアドレスか |
| 夜間か | 電源オフの間（`local/power.conf`）はつながらない |

## 6. 届くもの

端末から届くのは、`local/vpn.conf` に書いたポートだけ。例外は、Docker が 0.0.0.0 に公開したポートで、ufw を通らないので届く。公開は `127.0.0.1:` に bind する（[設計書 §2.6](design.md)）。

| 項目 | 内容 |
|---|---|
| `OPEN_PORTS` | 直接届いてよいポート。SSH と mosh |
| `FORWARD_PORTS` | 127.0.0.1 で待ち受けるサービスの TCP のポート。`tailscale serve --tcp` の代わりで、同じ番号で出す |

ここに書いていないものは、SSH の転送でも開ける。例: `ssh -L 8790:127.0.0.1:8790 home` の後に `http://localhost:8790`。

`FORWARD_PORTS` は中身をそのまま渡すだけで、`tailscale serve --https` と違って HTTPS にはならない。通信は WireGuard が暗号化するが、ブラウザは HTTP のページとして扱う。また、アクセスに使われた名前を検査するサービス（agent-devkit のダッシュボードなど）は、IP アドレスで開くと拒否する。

## 7. 端末を失くしたとき

```bash
sudo life-infra-vpn remove iphone
```

その場でつながらなくなる。**Tailscale を並べて動かしている間は、tailnet の管理画面からもその端末を消す**（tailnet からは全部のポートに届く）。SSH の鍵も入れていたなら、`~/.ssh/authorized_keys` からも消す。

## 8. 戻す

```bash
sudo bash host/vpn/install.sh remove
```

WireGuard を止め、足した ufw のルールと公開を消す。鍵と端末の登録は `/etc/wireguard` に残るので、入れ直せば同じ端末がそのままつながる。ルーターの転送も消す。
