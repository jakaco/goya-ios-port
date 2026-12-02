#!/bin/bash
# Write the boot overlay to the SD card's partition 3 (add-overlay-partition.sh), tablet in TWRP.
# Git Bash, MSYS_NO_PATHCONV=1. Takes seconds, instead of pushing the whole root image.
#
# Usage: push-overlay.sh [DIR]          (default ios-overlay/)
#   DIR/files/...   copied into the root at the same path (mode kept: executable or 644)
#   DIR/daemons     stock launch jobs to enable, one name per line (# comments): the root's
#                   /System/Library/LaunchDaemons is reset to exactly these, copied from
#                   LaunchDaemons.stock. iOS 6 launchctl then loads its embedded copy of each.
#   DIR/apply.sh    extra commands, run last
# /etc/rc.goya.boot runs the overlay at every boot, before launchctl looks at the launch jobs, so a
# change takes effect on the next boot. "push-overlay.sh --clear" empties it (the root keeps what the
# last overlay wrote).
#
# On the card: sector 0 = "GOYAOVL1 <bytes>\n" (zero-padded), then the shell script.
set -euo pipefail
S=47900ae3dafbd000
IOS=$(cd "$(dirname "$0")/.." && pwd)
A="adb -s $S"
OUT=$IOS/build/card/overlay.bin
mkdir -p "$(dirname "$OUT")"
[ "$($A shell 'cat /sys/block/mmcblk1/device/type' | tr -d '\r')" = SD ] || { echo "mmcblk1 is not an SD card"; exit 1; }
[ "$($A shell '[ -b /dev/block/mmcblk1p3 ] && echo yes' | tr -d '\r')" = yes ] || { echo "no partition 3: run add-overlay-partition.sh"; exit 1; }

if [ "${1:-}" = --clear ]; then
  $A shell 'dd if=/dev/zero of=/dev/block/mmcblk1p3 bs=512 count=1 2>/dev/null && sync && echo "overlay cleared"'
  exit 0
fi
DIR=${1:-$IOS/ios-overlay}
[ -d "$DIR" ] || { echo "no $DIR"; exit 1; }

BODY=$IOS/build/card/overlay.sh
{
  echo '#!/bin/sh'
  echo "# goya boot overlay, made $(date -u '+%Y-%m-%d %H:%M:%S') UTC"
  echo 'echo "overlay: applying ('"$(date -u '+%Y-%m-%d %H:%M')"')"'
  if [ -d "$DIR/files" ]; then
    (cd "$DIR/files" && find . -type f | sort) | while read -r f; do
      p=${f#.}
      mode=644; [ -x "$DIR/files/$f" ] && mode=755
      echo "mkdir -p '$(dirname "$p")'"
      echo "xxd -r -p > '$p.ovl' <<'GOYA_EOF'"
      xxd -p "$DIR/files/$f"
      echo 'GOYA_EOF'
      echo "mv -f '$p.ovl' '$p' && chmod $mode '$p' && echo 'overlay: $p'"
    done
  fi
  if [ -f "$DIR/daemons" ]; then
    echo 'rm -f /System/Library/LaunchDaemons/*.plist'
    sed 's/#.*//; s/\r$//' "$DIR/daemons" | awk 'NF{print $1}' | while read -r j; do
      echo "cp /System/Library/LaunchDaemons.stock/$j.plist /System/Library/LaunchDaemons/ && echo 'overlay: job $j'"
    done
  fi
  [ -f "$DIR/apply.sh" ] && sed 's/\r$//' "$DIR/apply.sh"
  echo 'sync'
  echo 'echo "overlay: done"'
  echo 'exit 0'
} > "$BODY"
LEN=$(stat -c %s "$BODY")
[ "$LEN" -lt $((63 * 1024 * 1024)) ] || { echo "overlay too big ($LEN bytes)"; exit 1; }
{ printf 'GOYAOVL1 %d\n' "$LEN" | dd bs=512 conv=sync 2>/dev/null; cat "$BODY"; } > "$OUT"
# pad to whole sectors
truncate -s $(( ( $(stat -c %s "$OUT") + 511) / 512 * 512 )) "$OUT"
SUM=$(sha256sum "$OUT" | cut -d' ' -f1)
N=$(( $(stat -c %s "$OUT") / 512 ))
$A push "$(cygpath -m "$OUT" 2>/dev/null || echo "$OUT")" /tmp/overlay.bin >/dev/null
$A shell "dd if=/tmp/overlay.bin of=/dev/block/mmcblk1p3 bs=512 2>/dev/null && sync && \
          [ \"\$(dd if=/dev/block/mmcblk1p3 bs=512 count=$N 2>/dev/null | sha256sum | cut -d' ' -f1)\" = $SUM ] && \
          echo 'overlay written: $LEN bytes, read back OK'; rm -f /tmp/overlay.bin"
