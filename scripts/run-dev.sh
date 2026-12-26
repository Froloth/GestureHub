#!/bin/zsh
# Launch the development GestureHub.app (bundle id dev.gesturehub.GestureHub.dev)
# in the background as a separate menu-bar-only instance with its own GESTUREHUB_STATE_DIR.
#
#   ./scripts/run-dev.sh [--app <path>] [--state-dir <path>] [--window] [-- <extra app args>...]
#   ./scripts/run-dev.sh --quit [--app <path>] [--state-dir <path>]
#
# Options:
#   --window   Omit --menubar so the app opens a window (takes focus from the user).
set -euo pipefail

zmodload zsh/system

ROOT=${0:A:h:h}
EXPECTED_BUNDLE_ID="dev.gesturehub.GestureHub.dev"
DEFAULT_STATE_DIR="$HOME/Library/Application Support/GestureHub"

APP="$ROOT/build/dev/GestureHub.app"
STATE_DIR="${GESTUREHUB_STATE_DIR:-$ROOT/build/dev/state}"
QUIT=0
WINDOW=0
typeset -a EXTRA_ARGS
EXTRA_ARGS=()

while (( $# > 0 )); do
  case "$1" in
    --app)
      [[ $# -ge 2 ]] || { echo "Missing value for --app" >&2; exit 64; }
      APP="$2"
      shift 2
      ;;
    --state-dir)
      [[ $# -ge 2 ]] || { echo "Missing value for --state-dir" >&2; exit 64; }
      STATE_DIR="$2"
      shift 2
      ;;
    --window)
      WINDOW=1
      shift
      ;;
    --quit)
      QUIT=1
      shift
      ;;
    --)
      shift
      EXTRA_ARGS=("$@")
      break
      ;;
    -h|--help)
      echo "usage: $0 [--app <path>] [--state-dir <path>] [--window] [--quit] [-- <app args>...]"
      echo "  --window  Omit --menubar so the app opens a window (takes focus)."
      exit 0
      ;;
    *)
      echo "Unknown option: $1 (pass app arguments after --)" >&2
      exit 64
      ;;
  esac
done

APP_ABS="${APP:A}"
PLIST="$APP_ABS/Contents/Info.plist"
APP_EXEC="$APP_ABS/Contents/MacOS/GestureHub"
[[ -f "$PLIST" ]] || { echo "App Info.plist not found: $PLIST" >&2; exit 1; }
[[ -x "$APP_EXEC" ]] || { echo "App executable not found or not executable: $APP_EXEC" >&2; exit 1; }

BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST" 2>/dev/null || true)
if [[ "$BUNDLE_ID" != "$EXPECTED_BUNDLE_ID" ]]; then
  echo "Refusing app with CFBundleIdentifier '$BUNDLE_ID' (expected '$EXPECTED_BUNDLE_ID'). Build with scripts/build-app.sh --dev." >&2
  exit 1
fi

STATE_ABS="${STATE_DIR:A}"
DEFAULT_ABS="${DEFAULT_STATE_DIR:A}"
if [[ "${STATE_ABS:l}" == "${DEFAULT_ABS:l}" || "${STATE_ABS:l}" == "${DEFAULT_ABS:l}/"* ]]; then
  echo "Refusing default state directory: $STATE_ABS" >&2
  exit 1
fi

PID_FILE="$STATE_ABS/dev-app.pid"

pid_matches_app() {
  local pid="$1"
  [[ "$pid" =~ '^[0-9]+$' ]] || return 1
  local cmd
  cmd=$(ps -p "$pid" -o command= 2>/dev/null || true)
  [[ "$cmd" == "$APP_EXEC" || "$cmd" == "$APP_EXEC "* ]]
}

list_app_pids() {
  ps -axo pid=,command= | awk -v exec="$APP_EXEC" '
    {
      pid = $1
      sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "")
      if ($0 == exec || index($0, exec " ") == 1) {
        print pid
      }
    }
  '
}

if (( QUIT )); then
  [[ -f "$PID_FILE" ]] || { echo "No dev app PID file: $PID_FILE" >&2; exit 1; }
  pid=$(<"$PID_FILE")
  if ! kill -0 "$pid" 2>/dev/null; then
    typeset -a running_pids
    running_pids=("${(@f)$(list_app_pids)}")
    running_pids=(${running_pids:#})
    rm -f "$PID_FILE"
    if (( ${#running_pids} > 0 )); then
      echo "Recorded PID $pid is not running, but another process of $APP_EXEC is still running (PID: ${running_pids})." >&2
      exit 1
    fi
    echo "Dev app PID $pid is not running (removed stale PID file)." >&2
    exit 0
  fi
  if ! pid_matches_app "$pid"; then
    echo "Refusing to stop PID $pid: command does not match $APP_EXEC" >&2
    exit 1
  fi
  kill -TERM "$pid"
  for _ in {1..100}; do
    if ! kill -0 "$pid" 2>/dev/null; then
      rm -f "$PID_FILE"
      echo "Stopped dev app PID $pid" >&2
      exit 0
    fi
    sleep 0.1
  done
  echo "Dev app PID $pid did not exit after SIGTERM." >&2
  exit 1
fi

mkdir -p "$STATE_ABS"

# Kernel-released lock beside the app bundle, shared regardless of TMPDIR and cleared on SIGKILL.
LOCK_FILE="${APP_ABS:h}/.run-dev.lock"
LOCK_FD=""
release_lock() {
  if [[ -n "$LOCK_FD" ]]; then
    zsystem flock -u "$LOCK_FD" 2>/dev/null || true
    LOCK_FD=""
  fi
}
trap release_lock EXIT

: >> "$LOCK_FILE"
if ! zsystem flock -t 15 -f LOCK_FD "$LOCK_FILE"; then
  echo "Timed out waiting for launch lock: $LOCK_FILE" >&2
  exit 1
fi

# Read, refuse, and clear stale PID files only while holding the lock.
if [[ -f "$PID_FILE" ]]; then
  existing_pid=$(<"$PID_FILE")
  if [[ "$existing_pid" =~ '^[0-9]+$' ]] && kill -0 "$existing_pid" 2>/dev/null; then
    if pid_matches_app "$existing_pid"; then
      echo "Dev app is already running (PID $existing_pid). Stop it with --quit first." >&2
      exit 1
    fi
    existing_cmd=$(ps -p "$existing_pid" -o command= 2>/dev/null || true)
    if [[ "$existing_cmd" == *"/Contents/MacOS/GestureHub" || "$existing_cmd" == *"/Contents/MacOS/GestureHub "* ]]; then
      echo "Refusing start: state directory PID file names a running GestureHub process from another app path (PID $existing_pid)." >&2
      exit 1
    fi
  fi
  rm -f "$PID_FILE"
fi

typeset -a before_pids
before_pids=("${(@f)$(list_app_pids)}")

typeset -a open_cmd
open_cmd=(
  open -n -g -j
  --env "GESTUREHUB_STATE_DIR=$STATE_ABS"
  --stdout "$STATE_ABS/dev-app.out"
  --stderr "$STATE_ABS/dev-app.err"
  "$APP_ABS"
)
typeset -a launch_args
launch_args=()
if (( ! WINDOW )); then
  launch_args+=(--menubar)
fi
if (( ${#EXTRA_ARGS} > 0 )); then
  launch_args+=("${EXTRA_ARGS[@]}")
fi
if (( ${#launch_args} > 0 )); then
  open_cmd+=(--args "${launch_args[@]}")
fi

"${open_cmd[@]}"

new_pid=""
for _ in {1..100}; do
  typeset -a after_pids
  after_pids=("${(@f)$(list_app_pids)}")
  for cand in "${after_pids[@]}"; do
    [[ -z "$cand" ]] && continue
    if (( ${before_pids[(Ie)$cand]} == 0 )); then
      new_pid="$cand"
      break 2
    fi
  done
  sleep 0.1
done

if [[ -z "$new_pid" ]]; then
  echo "warning: launched $APP_ABS but could not record its PID (it may have exited early)" >&2
else
  print -r -- "$new_pid" > "$PID_FILE"
  echo "DEV_APP_PID=$new_pid" >&2
fi

release_lock
print -r -- "GESTUREHUB_STATE_DIR=$STATE_ABS"
