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

# launchctl load/unload that works on modern + legacy macOS.
ka_load()   { launchctl bootstrap "$GUI" "$1" 2>/dev/null || launchctl load -w "$1"; }
ka_unload() { launchctl bootout "$GUI/$1" 2>/dev/null || launchctl unload "$2"; }

# List plist files we manage (one path per line).
managed_plists() { ls "$LA_DIR/$PREFIX."*.plist 2>/dev/null; }

# Is a path somewhere macOS privacy controls (TCC) keep launchd jobs out of?
# Desktop, Documents, Downloads, iCloud Drive, and external or network volumes.
# Echoes a short name for the place and returns 0 if so; returns 1 if not.
# A copy lives in ../3-monitor/install-monitor.command: keep the two in sync.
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

pause_if_clicked() {
  # When launched by double-click, keep the Terminal window readable.
  case "${TERM_PROGRAM:-}" in Apple_Terminal|iTerm.app) printf "\n%sPress return to close…%s " "$DIM" "$Z"; read -r _ ;; esac
}
