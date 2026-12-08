#!/bin/bash
# ============================================================================
#  Up 4evr — keep-alive shared helpers  (sourced by the .command scripts)
# ============================================================================
LA_DIR="$HOME/Library/LaunchAgents"
LOG_DIR="$HOME/Library/Logs/up4evr"
PREFIX="com.up4evr.keepalive"          # we only ever touch labels with this prefix
GUI="gui/$(id -u)"

mkdir -p "$LOG_DIR" 2>/dev/null

if [ -t 1 ]; then G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; DIM=$'\033[2m'; B=$'\033[1m'; Z=$'\033[0m'
else G=""; Y=""; R=""; DIM=""; B=""; Z=""; fi

# Classify a user-supplied path. Echoes "MODE${US}PATH":
#   app${US}/path/Foo.app      -> launch via `open -W` (LaunchServices)
#   exec${US}/path/to/binary   -> run the binary directly
# Echoes nothing if the path is neither a .app bundle nor an executable file.
US=$(printf '\037')
classify_target() {
  local p="$1"
  p="${p%/}"                                   # strip trailing slash
  if [ -d "$p" ] && [[ "$p" == *.app ]]; then
    echo "app${US}${p}"
  elif [ -f "$p" ] && [ -x "$p" ]; then
    echo "exec${US}${p}"
  else
    echo ""
  fi
}

# Derive a clean label from an app/executable path.
label_for() {
  local p="$1" base
  base="$(basename "$p")"; base="${base%.app}"
  base="$(printf '%s' "$base" | tr ' /' '__' | tr -cd '[:alnum:]_.-')"
  echo "${PREFIX}.${base}"
}

# `launchctl bootout` returns before launchd has finished tearing the old job
# down. A bootstrap in that window fails with "Bootstrap failed: 5:
# Input/output error". So: after a bootout, wait until `launchctl print` can no
# longer find the job (up to ~10 s), and retry a refused bootstrap a few times.
# (install-monitor.command keeps its own copy of these two, so Module 3 stands
# alone.)
wait_for_bootout() {             # wait_for_bootout <label>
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

# launchctl load/unload that works on modern + legacy macOS.
# If bootstrap keeps refusing: give up while the old job is still there, else
# try the legacy `load -w` and trust only what launchd then reports holding
# (`load -w` can exit 0 even when it failed).
ka_load() {
  local label
  label="$(basename "$1" .plist)"
  bootstrap_with_retry "$1" && return 0
  launchctl print "$GUI/$label" >/dev/null 2>&1 && return 1
  launchctl load -w "$1"
  launchctl print "$GUI/$label" >/dev/null 2>&1
}
ka_unload() {
  launchctl bootout "$GUI/$1" 2>/dev/null || launchctl unload "$2"
  wait_for_bootout "$1"
}

# List plist files we manage (one path per line).
managed_plists() { ls "$LA_DIR/$PREFIX."*.plist 2>/dev/null; }

pause_if_clicked() {
  # When launched by double-click, keep the Terminal window readable.
  case "${TERM_PROGRAM:-}" in Apple_Terminal|iTerm.app) printf "\n%sPress return to close…%s " "$DIM" "$Z"; read -r _ ;; esac
}
