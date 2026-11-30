#!/bin/sh
# Tümleşik sınamalar: uygulamanın kendi komut üreticileri (Ops.*Stages, CompressOptions, RarRunner, RarJob)
# gömülü 7zz ile gerçek arşivler üzerinde çalıştırılır. Yalnızca build/itest/ altına yazar.
set -e
cd "$(dirname "$0")/.."
OUT=build/itest
SEVENZIP=tools/7zz
[ -x "$SEVENZIP" ] || SEVENZIP="$(dirname "$PWD")/7zip/7zz"
[ -x "$SEVENZIP" ] || { echo "Eksik: 7zz (önce ./fetch-tools.sh)"; exit 1; }
rm -rf "$OUT"
mkdir -p "$OUT"
cp "$SEVENZIP" "$OUT/7zz"
SRCS=$(ls Sources/*.swift | grep -v '/main.swift$')
# shellcheck disable=SC2086
swiftc -swift-version 5 -framework AppKit -framework UniformTypeIdentifiers -framework Quartz \
  -module-name MacRAR $SRCS tests/integration/main.swift -o "$OUT/run"
MACRAR_ITEST_DIR="$PWD/$OUT/work" "$OUT/run"
