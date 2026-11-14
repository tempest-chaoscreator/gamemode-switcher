#!/usr/bin/env bash
# Enter / exit Game Mode: snapshot desktop state, apply gaming optimizations,
# restore on exit. Called from the tempest.gamemode shell plugin.
#
# The on/off alert is drawn by ModeOsd.qml. This script does not notify.
# Do-not-disturb is on for the whole session, so a desktop notification
# would never appear.

set -u

SELF="$(readlink -f "$0")"
PLUGIN_DIR="$(dirname "$SELF")"
STATE_DIR="${GAMEMODE_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/gamemode}"
ACTIVE_FLAG="$STATE_DIR/active"
KEYS_FLAG="$STATE_DIR/keys"
RESTORE="$STATE_DIR/restore.json"
PLAYTIME_PID="$STATE_DIR/playtime.pid"
SUBMAP_LUA="$PLUGIN_DIR/gamemode-submap.lua"
SUBMAP_NAME="tempest-gamemode"

mkdir -p "$STATE_DIR"

have() { command -v "$1" >/dev/null 2>&1; }

dnd_on() {
  local state
  state="$(omarchy-shell notifications isDnd 2>/dev/null || echo off)"
  [[ "${state,,}" == "on" ]]
}

nightlight_on() {
  local json enabled
  json="$(omarchy-toggle-nightlight --status 2>/dev/null || echo '{}')"
  enabled="$(jq -r '.enabled // false' <<<"$json" 2>/dev/null || echo false)"
  [[ "$enabled" == "true" ]]
}

stay_awake_on() {
  [[ -f "$HOME/.local/state/omarchy/indicators/stay-awake" ]]
}

hypr_available() {
  have hyprctl && [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" || -n "$(hyprctl instances 2>/dev/null | head -n1)" ]]
}

hypr_value() {
  local opt="$1" raw
  raw="$(hyprctl getoption "$opt" -j 2>/dev/null || echo "")"
  [[ -n "$raw" ]] || { echo ""; return; }
  # Current hyprctl JSON uses bool/css/int. Older builds used custom/int only.
  jq -r '
    if has("bool") then (if .bool then "1" else "0" end)
    elif .int != null then (.int | tostring)
    elif .float != null then (.float | tostring)
    elif (.css // "") != "" then .css
    elif (.custom // "") != "" and .custom != "null" then .custom
    elif (.str // "") != "" then .str
    else empty
    end
  ' <<<"$raw" 2>/dev/null || true
}

# Hyprland 0.55+ (Lua config) rejects `hyprctl keyword`. Set via hl.config instead.
hypr_eval() {
  local out
  out="$(hyprctl eval "$1" 2>&1)" || return 1
  case "$out" in
    error:*|*": error "*) return 1 ;;
  esac
  return 0
}

hypr_lua_gap() {
  local val="$1"
  local -a g=()
  read -ra g <<<"$val"
  local part
  for part in "${g[@]}"; do
    [[ "$part" =~ ^-?[0-9]+([.][0-9]+)?$ ]] || { echo ""; return; }
  done
  case ${#g[@]} in
    1) printf '%s\n' "${g[0]}" ;;
    2) printf '{ top = %s, right = %s, bottom = %s, left = %s }\n' "${g[0]}" "${g[1]}" "${g[0]}" "${g[1]}" ;;
    3) printf '{ top = %s, right = %s, bottom = %s, left = %s }\n' "${g[0]}" "${g[1]}" "${g[2]}" "${g[1]}" ;;
    4) printf '{ top = %s, right = %s, bottom = %s, left = %s }\n' "${g[0]}" "${g[1]}" "${g[2]}" "${g[3]}" ;;
    *) echo "" ;;
  esac
}

hypr_lua_literal() {
  local opt="$1" val="$2"
  case "$opt" in
    *:enabled)
      case "$val" in
        1|true|TRUE) echo true ;;
        0|false|FALSE) echo false ;;
        *) echo "" ;;
      esac
      ;;
    *gaps_in|*gaps_out) hypr_lua_gap "$val" ;;
    *)
      if [[ "$val" =~ ^-?[0-9]+([.][0-9]+)?$ ]]; then
        printf '%s\n' "$val"
      else
        echo ""
      fi
      ;;
  esac
}

hypr_lua_config() {
  local opt="$1" lit="$2" acc
  acc="$lit"
  local rest="$opt"
  local -a keys=()
  while [[ "$rest" == *:* ]]; do
    keys+=("${rest%%:*}")
    rest="${rest#*:}"
  done
  keys+=("$rest")
  local i
  for (( i=${#keys[@]}-1; i>=0; i-- )); do
    acc="{ ${keys[i]} = ${acc} }"
  done
  printf '%s\n' "$acc"
}

hypr_set() {
  local opt="$1" val="$2" lit cfg
  [[ -n "$val" ]] || return 0
  lit="$(hypr_lua_literal "$opt" "$val")"
  if [[ -n "$lit" ]]; then
    cfg="$(hypr_lua_config "$opt" "$lit")"
    hypr_eval "hl.config(${cfg})" && return 0
  fi
  # hyprlang sessions still accept keyword.
  hyprctl keyword "$opt" "$val" >/dev/null 2>&1 || true
}

hypr_submap() {
  hyprctl submap 2>/dev/null | tr -d '[:space:]'
}

keys_locked() {
  hypr_available || return 1
  [[ "$(hypr_submap)" == "$SUBMAP_NAME" ]]
}

enter_key_lock() {
  hypr_available || return 0
  [[ -f "$SUBMAP_LUA" ]] || return 0
  # The flag is what a later Hyprland reload reads. Write it only after the
  # submap is actually in place, so a failed eval cannot re-lock later.
  if hypr_eval "dofile([[${SUBMAP_LUA}]]); tempest_gamemode_keys('on')"; then
    touch "$KEYS_FLAG"
  fi
}

exit_key_lock() {
  rm -f "$KEYS_FLAG"
  hypr_available || return 0
  if [[ ! -f "$SUBMAP_LUA" ]]; then
    hyprctl eval 'hl.dispatch(hl.dsp.submap("reset"))' >/dev/null 2>&1 || true
    return 0
  fi
  hypr_eval "dofile([[${SUBMAP_LUA}]]); tempest_gamemode_keys('off')" || \
    hyprctl eval 'hl.dispatch(hl.dsp.submap("reset"))' >/dev/null 2>&1 || true
}

power_profile() {
  have powerprofilesctl && powerprofilesctl get 2>/dev/null || echo ""
}

set_power_profile() {
  local profile="$1"
  [[ -n "$profile" ]] || return 0
  have powerprofilesctl && powerprofilesctl set "$profile" >/dev/null 2>&1 || true
}

set_dnd() {
  omarchy-shell notifications setDnd "$1" >/dev/null 2>&1 || true
}

set_nightlight() {
  local want="$1"
  local now
  now="$(nightlight_on && echo true || echo false)"
  if [[ "$now" != "$want" ]]; then
    omarchy-toggle-nightlight >/dev/null 2>&1 || true
  fi
}

set_stay_awake() {
  if [[ "$1" == "true" ]]; then
    omarchy-toggle-idle stay-awake >/dev/null 2>&1 || true
  else
    omarchy-toggle-idle allow-idle >/dev/null 2>&1 || true
  fi
}

snapshot() {
  local hypr_json="{}"
  if hypr_available; then
    hypr_json="$(jq -cn \
      --arg animations "$(hypr_value animations:enabled)" \
      --arg blur "$(hypr_value decoration:blur:enabled)" \
      --arg shadow "$(hypr_value decoration:shadow:enabled)" \
      --arg gaps_in "$(hypr_value general:gaps_in)" \
      --arg gaps_out "$(hypr_value general:gaps_out)" \
      --arg border "$(hypr_value general:border_size)" \
      --arg rounding "$(hypr_value decoration:rounding)" \
      '{
        animations: $animations,
        blur: $blur,
        shadow: $shadow,
        gaps_in: $gaps_in,
        gaps_out: $gaps_out,
        border: $border,
        rounding: $rounding
      }')"
  fi

  local tmp="$RESTORE.new"
  if ! jq -cn \
    --argjson dnd "$(dnd_on && echo true || echo false)" \
    --argjson nightlight "$(nightlight_on && echo true || echo false)" \
    --argjson stayAwake "$(stay_awake_on && echo true || echo false)" \
    --arg power "$(power_profile)" \
    --argjson hypr "$hypr_json" \
    '{
      dnd: $dnd,
      nightlight: $nightlight,
      stayAwake: $stayAwake,
      power: $power,
      hypr: $hypr
    }' >"$tmp"
  then
    rm -f "$tmp"
    return 1
  fi
  # Same directory, so the replace is atomic. A failed jq must not leave a
  # truncated restore behind, or exit would put the desktop back wrong.
  mv -f "$tmp" "$RESTORE"
}

# Visual overrides live in gamemode-submap.lua so a config reload can reapply
# the same table. The keyword path is only for a Hyprland that rejects eval.
apply_hypr_gaming() {
  hypr_available || return 0
  if [[ -f "$SUBMAP_LUA" ]] && hypr_eval "dofile([[${SUBMAP_LUA}]]); tempest_gamemode_apply()"; then
    return 0
  fi
  hypr_set animations:enabled 0
  hypr_set decoration:blur:enabled 0
  hypr_set decoration:shadow:enabled 0
  hypr_set general:gaps_in 0
  hypr_set general:gaps_out 0
  hypr_set general:border_size 1
  hypr_set decoration:rounding 0
}

apply_gaming() {
  set_dnd on
  set_nightlight false
  set_stay_awake true
  set_power_profile performance
  apply_hypr_gaming
}

restore_desktop() {
  [[ -f "$RESTORE" ]] || return 0
  local json animations
  json="$(cat "$RESTORE")"

  # Game Mode does not hide the bar. Restoring that flag used to undo a
  # bar toggle the user made while playing.
  if [[ "$(jq -r '.dnd // false' <<<"$json")" == "true" ]]; then
    set_dnd on
  else
    set_dnd off
  fi
  set_nightlight "$(jq -r '.nightlight // false' <<<"$json")"
  set_stay_awake "$(jq -r '.stayAwake // false' <<<"$json")"
  set_power_profile "$(jq -r '.power // empty' <<<"$json")"

  if hypr_available; then
    animations="$(jq -r '.hypr.animations // empty' <<<"$json")"
    if [[ -z "$animations" && -z "$(jq -r '.hypr.gaps_in // empty' <<<"$json")" ]]; then
      hyprctl reload >/dev/null 2>&1 || true
    else
      hypr_set animations:enabled "$animations"
      hypr_set decoration:blur:enabled "$(jq -r '.hypr.blur // empty' <<<"$json")"
      hypr_set decoration:shadow:enabled "$(jq -r '.hypr.shadow // empty' <<<"$json")"
      hypr_set general:gaps_in "$(jq -r '.hypr.gaps_in // empty' <<<"$json")"
      hypr_set general:gaps_out "$(jq -r '.hypr.gaps_out // empty' <<<"$json")"
      hypr_set general:border_size "$(jq -r '.hypr.border // empty' <<<"$json")"
      hypr_set decoration:rounding "$(jq -r '.hypr.rounding // empty' <<<"$json")"
    fi
  fi

  rm -f "$RESTORE"
}

# One enter or exit at a time. A second toggle waits, then runs to completion,
# so the last press is the one that sticks.
hold_mode_lock() {
  mkdir -p "$STATE_DIR"
  exec 200>"$STATE_DIR/mode.ctl"
  flock -w 30 200
}

playtime_running() {
  local pid
  [[ -f "$PLAYTIME_PID" ]] || return 1
  pid="$(cat "$PLAYTIME_PID" 2>/dev/null || true)"
  [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null
}

# True when a watcher holds playtime.lock, even if it has not written the pid yet.
_playtime_lock_held() {
  [[ -e "$STATE_DIR/playtime.lock" ]] || return 1
  flock -n "$STATE_DIR/playtime.lock" -c true && return 1
  return 0
}

# Called from the flock subshell. `local` is illegal in a bare ( ) body.
_start_playtime_locked() {
  local i
  [[ -f "$ACTIVE_FLAG" ]] || return 0
  if _playtime_lock_held; then
    for i in $(seq 1 40); do
      if playtime_running; then
        return 0
      fi
      if ! _playtime_lock_held; then
        break
      fi
      sleep 0.05
    done
    # Still held and still no pid we can see: leave that watcher alone.
    if _playtime_lock_held; then
      return 0
    fi
  fi
  [[ -f "$ACTIVE_FLAG" ]] || return 0
  : > "$STATE_DIR/playtime.err"
  # setsid detaches the watcher from this script. nice and idle I/O keep it
  # behind the game. The python process takes its own lock and writes the pid.
  # Drop fd 9 and fd 200 first: setsid keeps them, and an inherited flock
  # would hold enter/exit shut for the whole session.
  PLAYTIME_STATE_DIR="$STATE_DIR" \
    setsid -f bash -c \
      '{ exec 9>&-; } 2>/dev/null || true
       { exec 200>&-; } 2>/dev/null || true
       exec nice -n 19 ionice -c 3 python3 "$1"' \
      _ "$PLUGIN_DIR/playtime.py" >>"$STATE_DIR/playtime.err" 2>&1 < /dev/null || true
  for i in $(seq 1 30); do
    if _playtime_lock_held && playtime_running; then
      return 0
    fi
    [[ -f "$ACTIVE_FLAG" ]] || return 0
    sleep 0.05
  done
}

start_playtime() {
  [[ -f "$PLUGIN_DIR/playtime.py" ]] || return 0
  mkdir -p "$STATE_DIR"
  (
    flock -w 15 9 || exit 0
    _start_playtime_locked
  ) 9>"$STATE_DIR/playtime.ctl"
}

# Called from the flock subshell. See _start_playtime_locked.
_stop_playtime_locked() {
  local i pid
  for i in $(seq 1 20); do
    if playtime_running; then
      break
    fi
    # Still starting: the lock is held but the pid file is not there yet.
    if ! _playtime_lock_held; then
      return 0
    fi
    sleep 0.05
  done
  pid="$(cat "$PLAYTIME_PID" 2>/dev/null || true)"
  [[ -n "$pid" ]] || return 0
  kill -TERM "$pid" 2>/dev/null || true
  for i in $(seq 1 40); do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 0.05
  done
  kill -KILL "$pid" 2>/dev/null || true
  for i in $(seq 1 10); do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 0.05
  done
}

stop_playtime() {
  mkdir -p "$STATE_DIR"
  (
    flock -w 15 9 || exit 0
    _stop_playtime_locked
  ) 9>"$STATE_DIR/playtime.ctl"
}

_enter_locked() {
  local do_lock_keys=true
  for arg in "$@"; do
    case "$arg" in
      --lock-keys) do_lock_keys=true ;;
      --no-lock-keys) do_lock_keys=false ;;
    esac
  done

  if [[ ! -f "$ACTIVE_FLAG" ]]; then
    # A crash between snapshot and the flag leaves the original desktop in
    # the restore file. Entering again must not photograph the half-applied
    # session over it. A truncated file is not that snapshot.
    if [[ -f "$RESTORE" ]] && ! jq -e 'type == "object"' "$RESTORE" >/dev/null 2>&1; then
      rm -f "$RESTORE"
    fi
    if [[ ! -f "$RESTORE" ]]; then
      snapshot || return 1
    fi
    apply_gaming
    if $do_lock_keys; then
      enter_key_lock
    else
      rm -f "$KEYS_FLAG"
    fi
    touch "$ACTIVE_FLAG"
  fi
  start_playtime
}

_exit_locked() {
  # Flush the open slice before the active flag disappears. The flag has to
  # be gone before restore: an empty snapshot reloads Hyprland, and a reload
  # while the flag still exists runs tempest_gamemode_resume() and puts the
  # gaming visuals back.
  stop_playtime
  exit_key_lock
  rm -f "$ACTIVE_FLAG"
  if [[ -f "$RESTORE" ]]; then
    restore_desktop
  fi
  rm -f "$RESTORE"
}

cmd_enter() {
  hold_mode_lock || return 0
  _enter_locked "$@"
}

cmd_exit() {
  hold_mode_lock || return 0
  _exit_locked
}

# The chip and the key read the on/off flag before this script runs. Two fast
# presses can both see the same value. Decide again under the lock so they
# alternate, and the last press is the one that sticks.
cmd_toggle() {
  hold_mode_lock || return 0
  if [[ -f "$ACTIVE_FLAG" ]]; then
    _exit_locked
  else
    _enter_locked "$@"
  fi
}

cmd_ensure_watch() {
  [[ -f "$ACTIVE_FLAG" ]] || return 0
  start_playtime
}

cmd_status() {
  jq -cn \
    --argjson active "$([[ -f "$ACTIVE_FLAG" ]] && echo true || echo false)" \
    --argjson keysLocked "$(keys_locked && echo true || echo false)" \
    '{active: $active, keysLocked: $keysLocked}'
}

cmd_keys() {
  # Wait out an enter or exit. Applying the lock after the session has already
  # ended would turn the submap back on with Game Mode off.
  hold_mode_lock || return 0
  if [[ ! -f "$ACTIVE_FLAG" ]]; then
    return 0
  fi
  case "${1:-}" in
    on) enter_key_lock ;;
    off) exit_key_lock ;;
    *)
      echo "Usage: gamemode.sh keys on|off" >&2
      return 1
      ;;
  esac
}

case "${1:-}" in
  enter) shift; cmd_enter "$@" ;;
  exit) cmd_exit ;;
  toggle) shift; cmd_toggle "$@" ;;
  status) cmd_status ;;
  keys) shift; cmd_keys "$@" ;;
  ensure-watch) cmd_ensure_watch ;;
  # Stops only the watcher. Exit calls stop_playtime() itself. This arm is the CLI and the tests.
  watch-stop) stop_playtime ;;
  *)
    echo "Usage: gamemode.sh enter [--no-lock-keys] | exit | toggle [--no-lock-keys] | status | keys on|off | ensure-watch | watch-stop" >&2
    exit 1
    ;;
esac
