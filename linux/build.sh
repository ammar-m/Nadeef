#!/bin/bash
# Builds static nadeef binaries for Linux servers (amd64 + arm64) into dist/.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p dist
for arch in amd64 arm64; do
  CGO_ENABLED=0 GOOS=linux GOARCH=$arch go build -trimpath -ldflags "-s -w" -o "dist/nadeef-linux-$arch" .
  echo "✓ dist/nadeef-linux-$arch ($(du -h "dist/nadeef-linux-$arch" | cut -f1))"
done
