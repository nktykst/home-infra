#!/usr/bin/env bash
# home 上で共有ビルダー "home" を作る(冪等)。Mac からは mac/README.md の手順で同じものを使う。
set -euo pipefail
cd "$(dirname "$0")"
docker compose up -d
if ! docker buildx inspect home >/dev/null 2>&1; then
  docker buildx create --name home --driver docker-container \
    --driver-opt network=host --driver-opt image=moby/buildkit:v0.26.2 \
    --buildkitd-config "$PWD/buildkitd.toml" --bootstrap
fi
docker buildx inspect home | grep -E 'Name|Status|Platforms'
