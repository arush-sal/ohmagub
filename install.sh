#!/usr/bin/env bash
#
# ohmagub :: install.sh — the phase engine.
#   bash install.sh              run every phase in order (full setup)
#   bash install.sh <name|num>   run a single phase (e.g. "preflight" or "00")
#   bash install.sh list         list phases
#
# Phases live in install/phases/NN-name.sh (core, numbered) plus optional
# un-numbered phases (keys.sh, cron.sh) that only run when named explicitly.

set -euo pipefail
export OHMAGUB_PATH="${OHMAGUB_PATH:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
# Every run leaves a log + a machine-readable report of each warn/fail here.
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/ohmagub"
export OHMAGUB_REPORT="$STATE_DIR/last-run.report"
source "$OHMAGUB_PATH/lib/helpers.sh"
source "$OHMAGUB_PATH/config.sh"

PHASES_DIR="$OHMAGUB_PATH/install/phases"

# All core (numbered) phase files, in order.
core_phases() { find "$PHASES_DIR" -maxdepth 1 -name '[0-9][0-9]-*.sh' 2>/dev/null | sort; }

# Resolve "preflight" or "00" or "00-preflight" to a phase file path.
resolve_phase() {
  local q="$1" f
  for f in "$PHASES_DIR"/*.sh; do
    [ -f "$f" ] || continue
    local base; base="$(basename "$f" .sh)"      # e.g. 00-preflight
    local num="${base%%-*}" name="${base#*-}"    # 00 , preflight
    if [ "$q" = "$base" ] || [ "$q" = "$name" ] || [ "$q" = "$num" ]; then
      echo "$f"; return 0
    fi
  done
  return 1
}

list_phases() {
  echo "Core phases (run in this order by 'ohmagub install'):"
  local f
  for f in $(core_phases); do
    local base; base="$(basename "$f" .sh)"
    printf "  %-4s %s\n" "${base%%-*}" "${base#*-}"
  done
  echo "Optional phases (run explicitly, e.g. 'ohmagub phase keys'):"
  for f in "$PHASES_DIR"/*.sh; do
    [ -f "$f" ] || continue
    local base; base="$(basename "$f" .sh)"
    case "$base" in [0-9][0-9]-*) ;; *) printf "  %-4s %s\n" "-" "$base" ;; esac
  done
}

run_phase_file() {
  local f="$1" name rc=0
  [ -f "$f" ] || die "phase not found: $f"
  name="$(basename "$f" .sh)"
  log "Running phase: $name"
  OHMAGUB_PATH="$OHMAGUB_PATH" OHMAGUB_PHASE="$name" bash "$f" || rc=$?
  # A crash (set -e) leaves no fail() line of its own; record it.
  if [ "$rc" -ne 0 ] && [ "$(OHMAGUB_PHASE="$name" phase_fails)" = "0" ]; then
    OHMAGUB_PHASE="$name" _report FAIL "phase aborted (exit $rc) — see the log above the failure"
  fi
  return "$rc"
}

# Desktop notification (helpers.sh points SSH runs at the user's session bus).
# Never fatal.
notify() { # notify <urgency> <title> <body>
  has notify-send || return 0
  [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] || return 0
  notify-send -u "$1" -a ohmagub "$2" "$3" >/dev/null 2>&1 || true
}

# End-of-run summary from the report; exit status reflects any FAIL.
summary() {
  local nfail nwarn level phase msg
  nfail="$(grep -c '^FAIL' "$OHMAGUB_REPORT" 2>/dev/null || true)"
  nwarn="$(grep -c '^WARN' "$OHMAGUB_REPORT" 2>/dev/null || true)"
  echo
  log "Summary (${nfail:-0} failed, ${nwarn:-0} warnings)  report: $OHMAGUB_REPORT  log: $STATE_DIR/last-run.log"
  while IFS=$'\t' read -r level phase msg; do
    case "$level" in
      FAIL) echo "${_c_red}  FAIL${_c_reset} [$phase] $msg" ;;
      WARN) echo "${_c_yellow}  warn${_c_reset} [$phase] $msg" ;;
    esac
  done < <(sort -s -k1,1 "$OHMAGUB_REPORT" 2>/dev/null || true)
  if [ "${nfail:-0}" -gt 0 ]; then
    err "ohmagub: ${nfail} step(s) FAILED — fix, then re-run the phase: ohmagub phase <name>"
    notify critical "ohmagub: ${nfail} step(s) failed" "$(grep '^FAIL' "$OHMAGUB_REPORT" | cut -f2- | tr '\t' ' ' | head -5)"
    return 1
  fi
  ok "ohmagub: done, nothing failed."
  notify normal "ohmagub finished" "no failures (${nwarn:-0} warnings)"
}

main() {
  local target="${1:-all}" f files=()
  case "$target" in
    list|--list|-l) list_phases; return ;;
    all) mapfile -t files < <(core_phases) ;;
    *) f="$(resolve_phase "$target")" || die "unknown phase '$target' (try: bash install.sh list)"; files=("$f") ;;
  esac
  # Fresh report + log per run; tee keeps the terminal output too.
  mkdir -p "$STATE_DIR"
  : > "$OHMAGUB_REPORT" && : > "$STATE_DIR/last-run.log" || die "cannot write run log/report in $STATE_DIR"
  exec > >(tee "$STATE_DIR/last-run.log") 2>&1
  local teepid=$! rc=0 anyrc=0
  ensure_sudo
  # Exit codes count too, not just the report, so a lost report line can't
  # turn a failed run into "nothing failed".
  for f in "${files[@]}"; do run_phase_file "$f" || anyrc=1; done
  [ "$target" = all ] && echo "${_c_dim}   Log out and back in for shell, docker group, and GNOME extensions to take effect.${_c_reset}"
  summary || rc=1
  [ "$anyrc" = 0 ] || rc=1
  # tee is asynchronous: close our end and wait, so the summary is flushed to
  # the terminal and the log before the shell returns.
  exec >&- 2>&-; wait "$teepid" 2>/dev/null || true
  exit "$rc"
}
main "$@"
