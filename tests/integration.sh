#!/bin/sh
# Tümleşik sınamalar: uygulamanın kendi komut üreticileri (Ops.*Stages, CompressOptions, RarRunner, RarJob)
# gömülü 7zz ile gerçek arşivler üzerinde çalıştırılır. Yalnızca $OUT altına yazar: varsayılan ~/Library/Caches/MacRAR-itest
# (Masaüstü iCloud ile eşitlenince silinen sınama dosyaları geri geliyor), MACRAR_ITEST_OUT ile değiştirilebilir.
set -e
cd "$(dirname "$0")/.."
OUT="${MACRAR_ITEST_OUT:-$HOME/Library/Caches/MacRAR-itest}"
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
MACRAR_ITEST_DIR="$OUT/work" MACRAR_REPO="$PWD" "$OUT/run"
