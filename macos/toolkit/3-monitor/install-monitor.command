#!/bin/bash
# ============================================================================
#  Up 4evr — install-monitor.command   (Module 3)
# ----------------------------------------------------------------------------
#  Schedules monitor.sh to run on a fixed interval via launchd, so the machine
#  keeps logging specs and sending alerts on its own. Edit monitor.conf FIRST
#  (set APP_NAME, SLACK_WEBHOOK, thresholds, etc).
#
#     ./install-monitor.command [interval_seconds]   (default 300 = 5 min)
#  Re-run to change the interval. Use --remove to stop monitoring.
# ============================================================================
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
LA_DIR="$HOME/Library/LaunchAgents"
LOG_DIR="$HOME/Library/Logs/up4evr"
LABEL="com.up4evr.monitor"
PLIST="$LA_DIR/$LABEL.plist"
GUI="gui/$(id -u)"
MONITOR="$HERE/monitor.sh"
mkdir -p "$LA_DIR" "$LOG_DIR"

if [ -t 1 ]; then G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; DIM=$'\033[2m'; B=$'\033[1m'; Z=$'\033[0m'
else G=""; Y=""; R=""; DIM=""; B=""; Z=""; fi
pause(){ case "${TERM_PROGRAM:-}" in Apple_Terminal|iTerm.app) printf "\n%sPress return to close…%s " "$DIM" "$Z"; read -r _ ;; esac; }

# `launchctl bootout` returns before launchd has finished tearing the old job
# down; a bootstrap in that window fails with "Bootstrap failed: 5:
# Input/output error". Same helpers as 2-keep-alive/_ka-common.sh.
wait_for_bootout() {             # wait_for_bootout <label>, up to ~10 s
  local tries=0
  while launchctl print "$GUI/$1" >/dev/null 2>&1; do
    [ "$tries" -ge 20 ] && return 1
    sleep 0.5; tries=$((tries+1))
  done
  return 0
}
bootstrap_with_retry() {         # bootstrap_with_retry <plist>; 4 attempts, 1 s apart
  local attempt=1 err
  while :; do
    err="$(launchctl bootstrap "$GUI" "$1" 2>&1)" && return 0
    printf "%s  launchd refused (attempt %d of 4): %s%s\n" "$DIM" "$attempt" "${err:-no message}" "$Z" >&2
    [ "$attempt" -ge 4 ] && return 1
    sleep 1; attempt=$((attempt+1))
  done
}
# Bootstrap; if launchd keeps refusing, give up while the old job is still
# there, else try the legacy `load -w` and trust only what launchd then reports
# holding (`load -w` can exit 0 even when it failed).
load_monitor() {
  bootstrap_with_retry "$PLIST" && return 0
  launchctl print "$GUI/$LABEL" >/dev/null 2>&1 && return 1
  launchctl load -w "$PLIST"
  launchctl print "$GUI/$LABEL" >/dev/null 2>&1
}

if [ "${1:-}" = "--remove" ]; then
  launchctl bootout "$GUI/$LABEL" 2>/dev/null || launchctl unload "$PLIST" 2>/dev/null
  wait_for_bootout "$LABEL"
  rm -f "$PLIST"
  printf "%s✓ Monitoring stopped and removed.%s\n" "$G" "$Z"; pause; exit 0
fi

INTERVAL="${1:-300}"
if ! printf '%s' "$INTERVAL" | grep -Eq '^[0-9]+$'; then
  printf "%sInterval must be a number of seconds.%s\n" "$R" "$Z"; pause; exit 1
fi

chmod +x "$MONITOR" 2>/dev/null
[ -f "$HERE/../1-system-settings/check-settings.sh" ] && chmod +x "$HERE/../1-system-settings/check-settings.sh" 2>/dev/null

# unload any previous version first, and let launchd finish removing it
launchctl bootout "$GUI/$LABEL" 2>/dev/null || launchctl unload "$PLIST" 2>/dev/null
wait_for_bootout "$LABEL"

cat > "$PLIST" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>${LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>${MONITOR}</string>
    </array>
    <key>StartInterval</key><integer>${INTERVAL}</integer>
    <key>RunAtLoad</key><true/>
    <key>StandardOutPath</key><string>${LOG_DIR}/${LABEL}.out.log</string>
    <key>StandardErrorPath</key><string>${LOG_DIR}/${LABEL}.err.log</string>
</dict>
</plist>
PLISTEOF

if ! plutil -lint "$PLIST" >/dev/null 2>&1; then
  printf "%sGenerated plist failed validation; aborting.%s\n" "$R" "$Z"; rm -f "$PLIST"; pause; exit 1
fi

if load_monitor; then
  printf "%s✓ Monitoring every %s seconds.%s\n" "$G" "$INTERVAL" "$Z"
  printf "  Config : %s\n" "$HERE/monitor.conf"
  printf "  Logs   : %s/monitor-YYYYMMDD.log\n" "$LOG_DIR"
  printf "  Stop   : ./install-monitor.command --remove\n"
  [ -z "${SLACK_WEBHOOK:-}" ] && grep -q '^SLACK_WEBHOOK=""' "$HERE/monitor.conf" 2>/dev/null && \
    printf "  %sTip: set SLACK_WEBHOOK in monitor.conf and run ./monitor.sh --test-slack%s\n" "$DIM" "$Z"
else
  printf "%sFailed to load the monitor agent: monitoring is NOT running.%s\n" "$R" "$Z"
  printf "  Run this installer again in a few seconds, or:  launchctl bootstrap %s \"%s\"\n" "$GUI" "$PLIST"
  pause; exit 1
fi
pause
