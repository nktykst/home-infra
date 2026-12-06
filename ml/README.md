# 機械学習 (home: RTX 5060 Ti 16GB)

| 項目 | 内容 |
|---|---|
| GPU | RTX 5060 Ti 16GB (Blackwell / sm_120)。ドライバ 595 (CUDA 13.2) |
| Python | **uv** + PyTorch の CUDA 13.0 版ホイール (`template/pyproject.toml`)。CUDA 本体はホイールに同梱されるので、ホストに CUDA Toolkit は不要 |
| コンテナ | nvidia-container-toolkit 導入済み。`docker run --gpus all ...` / compose は下記 |
| Nix | ツール類 (uv, python, git-lfs 等) は Nix の devShell、CUDA を使う Python 依存は uv のホイールに任せる (Ubuntu 上の Nix から GPU ドライバを見せる手間を避ける) |
| 開発 | Mac から VS Code Remote-SSH で home に入り、Jupyter / .py を実行 |
| 記録 | TensorBoard (`uv run tensorboard --logdir runs --bind_all` → `http://<home>:6006`)。必要になったら MLflow を compose で足す |

## 始め方
```bash
cp -r <repo>/ml/template ~/src/myexp && cd ~/src/myexp
<repo>/ml/gpu-free      # Ollama のモデルを降ろして VRAM を空ける
uv run train.py
```

## 注意
- **VRAM の取り合い**: Ollama (qwen3.x 12–18GB) や ComfyUI と 16GB を共有する。学習前に `gpu-free`。
  life-os は GPU が使用中なら Ollama を使わず Claude 側に回す設計にする。
- **夜間の電源オフ (`local/power.conf` の `SHUTDOWN_AT`)**: 長い学習は SIGTERM でチェックポイントを保存して
  終わる作りにする (`template/train.py`)。翌朝 `WAKE_AT` に起動したら同じコマンドで再開。どうしても夜通し回すときだけ
  `life-infra-power stay` (騒音と明るさは我慢、生活ログにも残る)。
- データ・チェックポイントは `~/ml-data/` にまとめ、git には入れない。

## Docker で GPU を使う (compose)
```yaml
services:
  train:
    image: nvidia/cuda:13.0.1-runtime-ubuntu24.04
    deploy:
      resources:
        reservations:
          devices: [{ driver: nvidia, count: all, capabilities: [gpu] }]
```
