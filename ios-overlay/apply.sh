# Extra commands run by the boot overlay (after files and daemons).
# syslogd's file output (etc/syslog.conf) only appends to an existing file.
touch /var/log/syslog
# Timer check: does a short sleep come back? (the 30 s sync loop and the late diagnostics never woke)
( sleep 2; echo "goya: sleep 2 woke" ) </dev/null >/dev/console 2>&1 &
# Late diagnostics on the console (and so the RAM log): which jobs are still alive, what syslogd
# collected, and crash reports.
( sleep 45
  exec </dev/null >/dev/console 2>&1   # reopen: getty revoked the console fds at login
  echo "==== late diagnostics"
  ps ax
  echo "---- /var/log/syslog"
  cat /var/log/syslog
  echo "---- crash reports"
  ls -l /var/mobile/Library/Logs/CrashReporter /var/logs/CrashReporter 2>&1
  echo "==== end of late diagnostics" ) </dev/null >/dev/console 2>&1 &
# powerd: IOPMCopyPowerProfiles adds defaults into the nested dictionaries of
# powerd.bundle/com.apple.SystemPowerProfileDefaults.plist, which SCPreferences returns immutable here
# (CFDictionaryAddValue traps). Test: without that plist the defaults step is skipped.
B=/System/Library/CoreServices/powerd.bundle
[ -f $B/com.apple.SystemPowerProfileDefaults.plist ] && mv $B/com.apple.SystemPowerProfileDefaults.plist $B/com.apple.SystemPowerProfileDefaults.plist.goya-off
# SpringBoard (SBPlatformController) and MobileGestalt load SpringBoard.app/<model>.plist; the model
# is samsung,goyawifi. Use the iPad 2 (K93AP) one, copied on the device (no Apple file in the repo).
S=/System/Library/CoreServices/SpringBoard.app
[ -f "$S/samsung,goyawifi.plist" ] || cp "$S/K93AP.plist" "$S/samsung,goyawifi.plist"
