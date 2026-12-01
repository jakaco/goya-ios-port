#!/bin/bash
# Root filesystem image for the card's partition 2 (rd=disk0s2): the debug ramdisk with our overlay
# (build/ramdisk/ramdisk.dmg, from build-ramdisk.sh), its HFS+ volume grown to ROOT_MB.
# Output: build/rootfs/root.hfs (raw HFS+, written to the partition as is by push-root.sh).
# Usage: build-rootfs.sh [ROOT_MB]   (default 1024)
set -euo pipefail
IOS=$(cd "$(dirname "$0")/.." && pwd)
MB=${1:-1024}
H=$IOS/toolchain/bin/hfsplus
SRC=$IOS/build/ramdisk/ramdisk.dmg
OUT=$IOS/build/rootfs/root.hfs
[ -f "$SRC" ] || { echo "no $SRC: run build-ramdisk.sh first"; exit 1; }
mkdir -p "$(dirname "$OUT")"
cp "$SRC" "$OUT"
# the ramdisk is a raw HFS+ volume (no UDIF wrapper): grow it in place
"$H" "$OUT" grow $((MB * 1024 * 1024)) >/dev/null
SIZE=$(stat -c %s "$OUT")
[ "$SIZE" = $((MB * 1024 * 1024)) ] || { echo "grow failed: $SIZE bytes"; exit 1; }
"$H" "$OUT" ls / >/dev/null
sha256sum "$OUT" | sed "s#$IOS/##"
ls -l "$OUT"
