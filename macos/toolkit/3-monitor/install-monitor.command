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

# Same check as protected_location in ../2-keep-alive/_ka-common.sh (modules
# don't depend on each other, so each carries its own copy).
# Is a path somewhere macOS privacy controls (TCC) keep launchd jobs out of?
# Desktop, Documents, Downloads, iCloud Drive, and external or network volumes.
# Echoes a short name for the place and returns 0 if so; returns 1 if not.
protected_location() {
  local p="$1" dir name="" home r link n=0
  while [ -L "$p" ] && [ "$n" -lt 10 ]; do        # follow a symlinked file
    link="$(readlink "$p")"
    case "$link" in /*) p="$link" ;; *) p="$(dirname "$p")/$link" ;; esac
    n=$((n+1))
  done
  if [ -d "$p" ]; then dir="$p"; else dir="$(dirname "$p")"; name="/$(basename "$p")"; fi
  r="$(cd "$dir" 2>/dev/null && pwd -P)"; [ -n "$r" ] && dir="$r"
  home="$HOME"; r="$(cd "$HOME" 2>/dev/null && pwd -P)"; [ -n "$r" ] && home="$r"
  # Mac disks ignore case by default, so compare in lower case.
  p="$(printf '%s' "$dir$name/" | tr '[:upper:]' '[:lower:]')"
  home="$(printf '%s' "$home" | tr '[:upper:]' '[:lower:]')"
  case "$p" in
    "$home/desktop/"*)                    echo "your Desktop folder" ;;
    "$home/documents/"*)                  echo "your Documents folder" ;;
    "$home/downloads/"*)                  echo "your Downloads folder" ;;
    "$home/library/mobile documents/"*)   echo "iCloud Drive" ;;
    /volumes/*)                           echo "an external or network volume (/Volumes)" ;;
    *) return 1 ;;
  esac
}

if [ "${1:-}" = "--remove" ]; then
  launchctl bootout "$GUI/$LABEL" 2>/dev/null || launchctl unload "$PLIST" 2>/dev/null
  rm -f "$PLIST"
  printf "%s✓ Monitoring stopped and removed.%s\n" "$G" "$Z"; pause; exit 0
fi

INTERVAL="${1:-300}"
if ! printf '%s' "$INTERVAL" | grep -Eq '^[0-9]+$'; then
  printf "%sInterval must be a number of seconds.%s\n" "$R" "$Z"; pause; exit 1
fi

# launchd runs the monitor as /bin/bash, which macOS privacy controls keep out
# of some folders. Check before touching any agent already installed.
if where="$(protected_location "$HERE")"; then
  printf "%s⚠ This toolkit is in %s.%s\n" "$Y" "$where" "$Z"
  printf "  macOS privacy controls keep launchd jobs out of Desktop, Documents,\n"
  printf "  Downloads, iCloud Drive and external or network volumes. launchd runs\n"
  printf "  the monitor as /bin/bash, which has no access there, so every run would\n"
  printf "  fail with \"Operation not permitted\", seen only in:\n"
  printf "    %s\n" "$LOG_DIR/$LABEL.err.log"
  printf "  %sFix:%s move the whole toolkit folder somewhere else, e.g.\n" "$B" "$Z"
  printf "       ~/Library/Application Support/up4evr/  or  ~/up4evr/\n"
  printf "       and run install-monitor.command again from there.\n"
  printf "  Or, if you know you want it, give /bin/bash Full Disk Access in System\n"
  printf "  Settings → Privacy & Security → Full Disk Access (every bash script\n"
  printf "  then gets it).\n\n"
  if [ ! -t 0 ]; then
    printf "%sNot installed:%s no terminal to ask. Run it in Terminal to confirm.\n" "$R" "$Z"
    pause; exit 1
  fi
  printf "%sInstall anyway? [y/N] %s" "$Y" "$Z"
  read -r ans; case "$ans" in y|Y|yes|YES) ;; *) echo "Not installed."; pause; exit 0 ;; esac
fi

chmod +x "$MONITOR" 2>/dev/null
[ -f "$HERE/../1-system-settings/check-settings.sh" ] && chmod +x "$HERE/../1-system-settings/check-settings.sh" 2>/dev/null

# unload any previous version first
launchctl bootout "$GUI/$LABEL" 2>/dev/null || launchctl unload "$PLIST" 2>/dev/null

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

if launchctl bootstrap "$GUI" "$PLIST" 2>/dev/null || launchctl load -w "$PLIST"; then
  printf "%s✓ Monitoring every %s seconds.%s\n" "$G" "$INTERVAL" "$Z"
  printf "  Config : %s\n" "$HERE/monitor.conf"
  printf "  Logs   : %s/monitor-YYYYMMDD.log\n" "$LOG_DIR"
  printf "  Stop   : ./install-monitor.command --remove\n"
  [ -z "${SLACK_WEBHOOK:-}" ] && grep -q '^SLACK_WEBHOOK=""' "$HERE/monitor.conf" 2>/dev/null && \
    printf "  %sTip: set SLACK_WEBHOOK in monitor.conf and run ./monitor.sh --test-slack%s\n" "$DIM" "$Z"
else
  printf "%sFailed to load the monitor agent.%s\n" "$R" "$Z"; pause; exit 1
fi
pause
