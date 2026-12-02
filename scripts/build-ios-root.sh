#!/bin/bash
# Milestone 5 root filesystem (WSL): the decrypted iOS 6.1.3 iPad2,1 root (extract-rootfs.sh) prepared to
# boot on goyawifi from the card's partition 2 (rd=disk0s2). Apple's files stay local: this script only
# rearranges the user's own copy.
#
# Changes to the stock root:
#   - grown to ROOT_MB (default 2048; push-root.sh sizes p2 to match)
#   - /etc/fstab: / is /dev/disk0s2 (rw); no separate /private/var partition
#   - /System/Library/LaunchDaemons -> LaunchDaemons.stock; the new LaunchDaemons holds only the jobs
#     named in LAUNCHD_STOCK (default none). iOS 6 launchctl loads a stock job from the copy embedded
#     in its binary, only if the job's plist file exists, and never reads other plist files.
#   - our jobs, started by /etc/rc.goya.boot through /etc/launchd.conf (bsexec): the report
#     (/etc/rc.goya once at boot, output on the console), sync every 30 s, getty (console login)
#   - debug tools from the darwin-on-arm ramdisk (src/ramdisk): shells, coreutils-style tools, getty,
#     login, ioreg, fdisk, sysctl; plus the few dylibs they need that the iOS 6 shared cache lacks
#   - root's password cleared (console login with the side keys / pxa_autotype)
# Usage: build-ios-root.sh [ROOT_MB]   env LAUNCHD_STOCK="com.apple.notifyd com.apple.syslogd ..."
# Output: build/rootfs/root.hfs (push-root.sh writes it to p2)
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
H=$IOS/toolchain/bin/hfsplus
MB=${1:-2048}
SRC=$IOS/build/ios/10B329/rootfs.hfs
RD=$IOS/src/ramdisk/ramdisk.dmg
OUT=$IOS/build/rootfs/root.hfs
W=$HOME/build-ios-root
[ -f "$SRC" ] || { echo "no $SRC: run extract-rootfs.sh"; exit 1; }
rm -rf "$W"; mkdir -p "$W" "$(dirname "$OUT")"
cp "$SRC" "$OUT"
"$H" "$OUT" grow $((MB * 1024 * 1024)) >/dev/null
[ "$(stat -c %s "$OUT")" = $((MB * 1024 * 1024)) ] || { echo "grow failed"; exit 1; }
cd "$W"

put() {  # put <local> <path in image> <mode>
  "$H" "$OUT" rm "$2" >/dev/null 2>&1 || true
  "$H" "$OUT" add "$1" "$2" >/dev/null
  "$H" "$OUT" chmod "$3" "$2" >/dev/null
}

# fstab: the card's p2 is the whole system
printf '/dev/disk0s2 / hfs rw 0 1\n' > fstab
put fstab /private/etc/fstab 644

# root password: empty (the stock one is "alpine")
"$H" "$OUT" extract /private/etc/master.passwd master.passwd
sed -i -E 's/^root:[^:]*:/root::/' master.passwd
grep -q '^root::' master.passwd || { echo "master.passwd: no root entry"; exit 1; }
put master.passwd /private/etc/master.passwd 600

# Launch jobs: stock set aside, ours in place
"$H" "$OUT" mv /System/Library/LaunchDaemons /System/Library/LaunchDaemons.stock >/dev/null
"$H" "$OUT" mkdir /System/Library/LaunchDaemons >/dev/null
"$H" "$OUT" chmod 755 /System/Library/LaunchDaemons >/dev/null
for j in ${LAUNCHD_STOCK:-}; do
  "$H" "$OUT" extract "/System/Library/LaunchDaemons.stock/$j.plist" "$j.plist"
  put "$j.plist" "/System/Library/LaunchDaemons/$j.plist" 644
  echo "stock job enabled: $j"
done
sed 's/\r$//' "$IOS/ramdisk/overlay/etc/rc.goya" > rc.goya
put rc.goya /private/etc/rc.goya 755
# iOS 6 launchctl knows only the job plists embedded in its binary: neither its bootstrap-mode
# "load" nor a later "launchctl load" reads a plist file ("no plist was returned"). So
# /etc/launchd.conf runs /etc/rc.goya.boot (bsexec), which starts our jobs itself, in the
# background so that launchctl's boot sequence carries on.
printf '%s\n' 'bsexec .. /bin/sh /etc/rc.goya.boot' > launchd.conf
put launchd.conf /private/etc/launchd.conf 644
cat > rc.goya.boot <<'EOF'
#!/bin/sh
# Run by launchctl at boot through /etc/launchd.conf. Starts, in the background:
#   - the bring-up report (/etc/rc.goya, once; output on the console and the RAM log)
#   - update: sync every 30 s (writes to the card were lost on a reset otherwise)
#   - getty on the console, respawned when the login session ends
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
exec </dev/null >/dev/console 2>&1
# Boot overlay (scripts/push-overlay.sh) on the card's p3: sector 0 "GOYAOVL1 <bytes>", then a shell
# script. Runs before launchctl checks which launch jobs exist, so it can change them for this boot.
if [ -c /dev/rdisk0s3 ]; then
  { hdr=$(dd if=/dev/rdisk0s3 bs=512 count=1 2>/dev/null); } 2>/dev/null   # bash drops the NULs
  set -- $hdr
  if [ "${1:-}" = GOYAOVL1 ] && [ "${2:-0}" -gt 0 ]; then
    dd if=/dev/rdisk0s3 of=/tmp/goya-overlay.sh bs=512 skip=1 count=$(( ($2 + 511) / 512 )) 2>/dev/null
    /bin/sh /tmp/goya-overlay.sh
  fi
fi
echo "rc.goya.boot: starting report, update and getty"
( while :; do sleep 30; sync; done ) &
( /bin/sh /etc/rc.goya
  while :; do /usr/libexec/getty std.9600 console; sleep 1; done ) &
exit 0
EOF
put rc.goya.boot /private/etc/rc.goya.boot 755

# Debug tools from the ramdisk (never replacing an iOS binary)
copy_tool() {  # copy_tool <path>
  # ('hfsplus ls' succeeds even for a missing path: look in the parent's listing)
  if "$H" "$OUT" ls "$(dirname "$1")" | awk 'NR>1{print $NF}' | grep -qx "$(basename "$1")"; then return; fi
  "$H" "$RD" extract "$1" tool
  put tool "$1" 755
}
for t in $("$H" "$RD" ls /bin | awk 'NR>1 && $1 ~ /^10/ {print $NF}'); do copy_tool "/bin/$t"; done
"$H" "$OUT" symlink /bin/sh bash >/dev/null     # as on the ramdisk: sh -> bash
for t in login uptime id ioreg sw_vers clear hostname whoami who; do copy_tool "/usr/bin/$t"; done
copy_tool /usr/sbin/fdisk
copy_tool /sbin/sysctl
copy_tool /sbin/dmesg
copy_tool /usr/libexec/getty
"$H" "$RD" extract /etc/gettytab gettytab
put gettytab /private/etc/gettytab 644
# dylibs the tools need that are not in the iOS 6 dyld shared cache
for l in libreadline.6.0.dylib libhistory.6.0.dylib libncurses.5.dylib libgcc_s_v6.1.dylib libz.1.2.3.dylib; do
  "$H" "$RD" extract "/usr/lib/$l" lib
  put lib "/usr/lib/$l" 755
done

"$H" "$OUT" ls /System/Library/LaunchDaemons | awk 'NR>1{print $NF}' | tr '\n' ' '; echo
"$H" "$OUT" ls /bin | awk 'NR>1{print $NF}' | tr '\n' ' '; echo
ls -l "$OUT"
