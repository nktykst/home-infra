# Mac から home を使う

以下、`<home-host>` は home の tailnet 上の名前(MagicDNS)、`<user>` は home のユーザー名。SSH では `home` という別名で扱う。

## 1. SSH
`~/.ssh/config`:
```
Host home
  HostName <home-host>
  User <user>
  IdentityFile ~/.ssh/id_ed25519_home   # 無ければ ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519_home
  ServerAliveInterval 30
```
公開鍵を home に登録: `ssh-copy-id -i ~/.ssh/id_ed25519_home.pub home`
→ `ssh home` がパスワード無しで通ったら、home で `sudo bash host/phase0-root.sh --ssh-harden`。

VS Code / Cursor: Remote-SSH で `home` に接続。tmux はサーバー側で使う。

## 2. Docker のビルドを home で実行する
```bash
docker context create home --docker host=ssh://home
# home 上の共有ビルダー "home" (BuildKit, Hub ミラー経由, キャッシュ上限 150GB) を Mac から登録
docker buildx create --name home --driver docker-container \
  --driver-opt network=host --driver-opt image=moby/buildkit:v0.26.2 home
docker buildx use home
```
注意: buildx はビルダーのコンテナを `buildx_buildkit_home0` という名前で探すので、home 側で
`docker/setup-builder.sh` を実行済みならそのコンテナ(=キャッシュ)を共有する。

使い方:
```bash
docker buildx build --platform linux/amd64 -t localhost:5001/myapp:dev --push .   # home のレジストリへ
docker buildx build --platform linux/amd64,linux/arm64 ...                        # arm64 は QEMU
docker buildx build --load ...   # 結果を Mac のローカル Docker に取り込む(転送が発生する)
```
`localhost:5001` は home 上のビルダーから見たアドレス。

## 3. home のレジストリから Mac に pull する
レジストリは tailnet に `<home-host>:5001`(HTTP)で公開している。
Mac の Docker(Docker Desktop / OrbStack)の daemon 設定に追加:
```json
{ "insecure-registries": ["<home-host>:5001"] }
```
```bash
docker pull <home-host>:5001/myapp:dev
```
