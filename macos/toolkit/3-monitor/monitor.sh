#!/bin/bash
# ============================================================================
#  Up 4evr — monitor.sh   (Module 3)
# ----------------------------------------------------------------------------
#  One monitoring pass: append system specs to a rolling log, check the app is
#  alive, check expected display is present, detect system-settings drift
#  (by reusing Module 1's check-settings.sh), and Slack-alert on problems.
#  An alert is posted when it starts and when it clears, with a reminder every
#  REMIND_HOURS while it stands; the pass's state lives in LOG_DIR/alert-state.
#
#  Run it on a schedule with install-monitor.command, or by hand:
#     ./monitor.sh               run one pass (log + alerts)
#     ./monitor.sh --test-slack  send a test message to the configured webhook
#     ./monitor.sh --once-now    same as a normal pass, printing everything
# ============================================================================
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
[ -f "$HERE/monitor.conf" ] && source "$HERE/monitor.conf"

# defaults for anything not set in the conf
: "${APP_NAME:=}"; : "${EXPECTED_DISPLAY:=}"
: "${CPU_THRESHOLD:=90}"; : "${DISK_THRESHOLD:=90}"
: "${ALERT_ON_DRIFT:=1}"; : "${SETTINGS_DIR:=}"
: "${SLACK_WEBHOOK:=}"; : "${SLACK_USERNAME:=Up 4evr}"; : "${SLACK_ICON:=:satellite_antenna:}"
: "${DAILY_SUMMARY_HOUR:=}"; : "${LOG_DIR:=}"
: "${REMIND_HOURS=6}"; : "${HEARTBEAT_URL:=}"   # REMIND_HOURS blank = never remind
[ -z "$LOG_DIR" ] && LOG_DIR="$HOME/Library/Logs/up4evr"
[ -z "$SETTINGS_DIR" ] && SETTINGS_DIR="$HERE/../1-system-settings"
mkdir -p "$LOG_DIR" 2>/dev/null
LOG="$LOG_DIR/monitor-$(date +%Y%m%d).log"

HOST="$(scutil --get ComputerName 2>/dev/null || hostname)"
# Each alert has a stable key (cpu, disk, app, display, drift:<list>) and a text
# that may carry changing numbers. The key decides new / standing / cleared.
ALERT_KEYS=(); ALERTS=()
add_alert() { ALERT_KEYS+=("$1"); ALERTS+=("$2"); }

# --- JSON-escape + Slack post ------------------------------------------------
json_escape() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | awk 'BEGIN{ORS="\\n"}{print}' | sed 's/\\n$//'; }
slack_post() {
  [ -z "$SLACK_WEBHOOK" ] && return 0
  local text; text="$(json_escape "$1")"
  curl -fs -m 15 -X POST -H 'Content-type: application/json' \
    --data "{\"text\":\"${text}\",\"username\":\"${SLACK_USERNAME}\",\"icon_emoji\":\"${SLACK_ICON}\"}" \
    "$SLACK_WEBHOOK" >/dev/null 2>&1
}

# --- handle one-off modes ----------------------------------------------------
case "${1:-}" in
  --test-slack)
    if [ -z "$SLACK_WEBHOOK" ]; then echo "No SLACK_WEBHOOK set in monitor.conf."; exit 1; fi
    if slack_post ":wave: Up 4evr test message from *${HOST}* at $(date)"; then
      echo "Sent. Check your Slack channel."; else echo "Slack post failed (check the webhook URL)."; exit 1; fi
    exit 0 ;;
esac

# --- gather metrics ----------------------------------------------------------
# top -l 1 can't compute a CPU delta (reports 0%/100% idle); sample twice and
# read the SECOND "CPU usage" line, which is accurate.
CPU_IDLE="$(top -l 2 -n 0 2>/dev/null | awk '/CPU usage/{gsub("%","");for(i=1;i<=NF;i++)if($i=="idle")v=$(i-1)} END{print v}')"
[ -z "$CPU_IDLE" ] && CPU_IDLE=100
CPU_USED="$(awk -v i="$CPU_IDLE" 'BEGIN{printf "%.0f", 100-i}')"
DISK_USED="$(df -h / | awk 'NR==2{gsub("%","",$5); print $5}')"
UPTIME="$(uptime | sed 's/^ *//')"
TOP_MEM="$(ps axo rss=,comm= 2>/dev/null | sort -rn | head -4 | awk '{n=split($2,a,"/"); printf "    %.0f MB  %s\n", $1/1024, a[n]}')"
DISPLAYS="$(system_profiler SPDisplaysDataType 2>/dev/null | grep -E 'Resolution|Online|Display Type' | sed 's/^ *//')"

# --- evaluate conditions -----------------------------------------------------
# CPU
if [ "$CPU_USED" -ge "$CPU_THRESHOLD" ] 2>/dev/null; then
  add_alert cpu ":fire: High CPU on *${HOST}*: ${CPU_USED}% (threshold ${CPU_THRESHOLD}%)"
fi
# Disk
if [ -n "$DISK_USED" ] && [ "$DISK_USED" -ge "$DISK_THRESHOLD" ] 2>/dev/null; then
  add_alert disk ":floppy_disk: Disk almost full on *${HOST}*: ${DISK_USED}% (threshold ${DISK_THRESHOLD}%)"
fi
# App alive
APP_OK="n/a"
if [ -n "$APP_NAME" ]; then
  if pgrep -fi "$APP_NAME" >/dev/null 2>&1; then APP_OK="running"; else
    APP_OK="NOT running"
    add_alert app ":x: App *${APP_NAME}* is NOT running on *${HOST}*"
  fi
fi
# Display present
DISP_OK="n/a"
if [ -n "$EXPECTED_DISPLAY" ]; then
  if system_profiler SPDisplaysDataType 2>/dev/null | grep -q "$EXPECTED_DISPLAY"; then DISP_OK="present"; else
    DISP_OK="MISSING"
    add_alert display ":desktop_computer: Expected display (${EXPECTED_DISPLAY}) MISSING on *${HOST}*"
  fi
fi
# Settings drift — reuse Module 1
DRIFT_OK="skipped"; DRIFT_LIST=""
if [ "$ALERT_ON_DRIFT" = "1" ] && [ -f "$SETTINGS_DIR/check-settings.sh" ]; then
  DRIFT_LIST="$(bash "$SETTINGS_DIR/check-settings.sh" --drift 2>/dev/null | awk '{print $2}' | paste -sd, -)"
  if [ -n "$DRIFT_LIST" ]; then
    DRIFT_OK="DRIFT: $DRIFT_LIST"
    add_alert "drift:${DRIFT_LIST}" ":wrench: System settings drifted on *${HOST}*: ${DRIFT_LIST}"
  else
    DRIFT_OK="all settings OK"
  fi
fi

# --- write the log -----------------------------------------------------------
{
  echo "==================== $(date) ===================="
  echo "Host: $HOST"
  echo "Uptime: $UPTIME"
  echo "CPU used: ${CPU_USED}%   Disk used: ${DISK_USED}%"
  echo "App ($APP_NAME): $APP_OK"
  echo "Display ($EXPECTED_DISPLAY): $DISP_OK"
  echo "Settings: $DRIFT_OK"
  echo "Top memory:"
  printf '%s\n' "$TOP_MEM"
  echo "Displays:"
  printf '%s\n' "$DISPLAYS" | sed 's/^/    /'
  if [ "${#ALERTS[@]}" -gt 0 ]; then
    echo "ALERTS:"; for a in "${ALERTS[@]}"; do echo "    - $a"; done
  fi
  echo
} >> "$LOG"

# --- compare with the last pass: new, standing, cleared ---------------------
# alert-state holds one line per standing alert: key, since, last posted (epoch
# seconds) and text, tab-separated. A changed drift list is a new key; the old
# one then clears silently, since the new alert says the same thing.
STATE="$LOG_DIR/alert-state"; NOW="$(date +%s)"; TAB="$(printf '\t')"
REMIND_SECS="$(awk -v h="$REMIND_HOURS" 'BEGIN{printf "%d", h*3600}')"
touch "$STATE"
NEW_MSG=""; REMIND_MSG=""; CLEAR_MSG=""; NEW_STATE=""; CUR_KEYS=""; CUR_BASES=""
i=0
while [ "$i" -lt "${#ALERTS[@]}" ]; do
  key="${ALERT_KEYS[$i]}"; text="${ALERTS[$i]}"
  CUR_KEYS="$CUR_KEYS$key"$'\n'; CUR_BASES="$CUR_BASES${key%%:*}"$'\n'
  prev="$(awk -F'\t' -v k="$key" '$1==k' "$STATE")"
  if [ -z "$prev" ]; then
    since="$NOW"; last="$NOW"; NEW_MSG="$NEW_MSG"$'\n'"• $text"
  else
    since="$(printf '%s' "$prev" | cut -f2)"; last="$(printf '%s' "$prev" | cut -f3)"
    if [ "$REMIND_SECS" -gt 0 ] && [ $((NOW - last)) -ge "$REMIND_SECS" ]; then
      last="$NOW"; REMIND_MSG="$REMIND_MSG"$'\n'"• still standing ($(( (NOW - since) / 3600 ))h): $text"
    fi
  fi
  NEW_STATE="$NEW_STATE$key$TAB$since$TAB$last$TAB$text"$'\n'
  i=$((i + 1))
done
while IFS="$TAB" read -r key since last text; do
  [ -z "$key" ] && continue
  printf '%s' "$CUR_KEYS" | grep -qxF "$key" && continue
  printf '%s' "$CUR_BASES" | grep -qxF "${key%%:*}" && continue
  CLEAR_MSG="$CLEAR_MSG"$'\n'"• :white_check_mark: cleared: $text"
done < "$STATE"

# --- post the changes -------------------------------------------------------
if [ -n "$NEW_MSG" ]; then head=":rotating_light: *Up 4evr alert — ${HOST}*"
elif [ -n "$REMIND_MSG" ]; then head=":hourglass: *Up 4evr reminder — ${HOST}*"
else head="*Up 4evr — ${HOST}*"; fi
msg="$head$NEW_MSG$REMIND_MSG$CLEAR_MSG"
# Keep the old state if Slack is unreachable, so the next pass posts it again.
if [ "$msg" = "$head" ] || slack_post "$msg"; then
  printf '%s' "$NEW_STATE" > "$STATE.tmp" && mv "$STATE.tmp" "$STATE"
else
  echo "$(date): Slack post failed; will retry next pass" >> "$LOG"
fi

# --- daily summary, listing any standing alerts -----------------------------
if [ -n "$DAILY_SUMMARY_HOUR" ]; then
  STAMP="$LOG_DIR/.heartbeat-$(date +%Y%m%d)"
  if [ "$(date +%H)" = "$(printf '%02d' "$DAILY_SUMMARY_HOUR" 2>/dev/null || echo "$DAILY_SUMMARY_HOUR")" ] && [ ! -f "$STAMP" ]; then
    if [ "${#ALERTS[@]}" -eq 0 ]; then
      daily=":white_check_mark: *${HOST}* healthy — "
    else
      daily=":large_yellow_circle: *${HOST}* daily summary, ${#ALERTS[@]} standing alert(s) — "
    fi
    daily="${daily}app ${APP_OK}, CPU ${CPU_USED}%, disk ${DISK_USED}%, ${DRIFT_OK}. Uptime: ${UPTIME}"
    i=0; while [ "$i" -lt "${#ALERTS[@]}" ]; do daily="$daily"$'\n'"• ${ALERTS[$i]}"; i=$((i + 1)); done
    slack_post "$daily" && touch "$STAMP"
  fi
fi

# --- dead-man's switch: ping an external heartbeat every pass ---------------
# The service (healthchecks.io, Cronitor, ...) alerts when the pings stop, which
# covers what this script can't report: the machine off, frozen or offline.
HB="n/a"
if [ -n "$HEARTBEAT_URL" ]; then
  if curl -fsS -m 10 "$HEARTBEAT_URL" >/dev/null 2>&1; then HB="pinged"; else
    HB="ping FAILED"; echo "$(date): heartbeat ping failed" >> "$LOG"
  fi
fi

# --- console echo (handy when run by hand) -----------------------------------
if [ "${1:-}" = "--once-now" ] || [ -t 1 ]; then
  echo "Host $HOST | CPU ${CPU_USED}% | Disk ${DISK_USED}% | App($APP_NAME) $APP_OK | Display($EXPECTED_DISPLAY) $DISP_OK | $DRIFT_OK"
  echo "Logged to $LOG   Heartbeat: $HB"
  [ -n "$NEW_MSG$REMIND_MSG$CLEAR_MSG" ] && echo "Changes this pass:$NEW_MSG$REMIND_MSG$CLEAR_MSG"
  [ "${#ALERTS[@]}" -gt 0 ] && { echo "Alerts:"; for a in "${ALERTS[@]}"; do echo "  - $a"; done; } || echo "No alerts."
fi
