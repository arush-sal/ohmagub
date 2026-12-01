#!/usr/bin/env bash
# ohmagub :: tests/engine_test.sh — the phase engine reports failures loudly:
# non-zero exit, end-of-run summary, persistent log/report, notification.
#   bash tests/engine_test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
fail=0
bad() { echo "FAIL: $*"; fail=1; }

# Sandbox checkout: real engine + helpers + config, fake phases.
mkdir -p "$t/oh/lib" "$t/oh/install/phases" "$t/home" "$t/stub"
cp "$src/install.sh" "$src/config.sh" "$t/oh/"; cp "$src/lib/helpers.sh" "$t/oh/lib/"
phase() { printf '#!/usr/bin/env bash\nset -euo pipefail\nsource "$OHMAGUB_PATH/lib/helpers.sh"\n%s\n' "$2" > "$t/oh/install/phases/$1.sh"; }
phase 10-good   'ok "fine"; phase_done good'
phase 20-soft   'warn "optional thing skipped"; fail "widget install failed"; (fail "from a subshell"); ok "kept going"; phase_done soft'
phase 30-crash  'false; echo unreachable'
# Stubs: sudo (both -n and -v succeed), notify-send records its call.
printf '#!/bin/sh\nexit 0\n' > "$t/stub/sudo"
printf '#!/bin/sh\necho "$@" >> "%s/notified"\n' "$t" > "$t/stub/notify-send"
chmod +x "$t/stub/"*

run() { HOME="$t/home" XDG_STATE_HOME="$t/home/.local/state" PATH="$t/stub:$PATH" \
        OHMAGUB_PATH="$t/oh" DBUS_SESSION_BUS_ADDRESS=fake bash "$t/oh/install.sh" "$@" 2>&1; }

out="$(run all)"; rc=$?
state="$t/home/.local/state/ohmagub"
[ "$rc" -ne 0 ] || bad "engine exit 0 despite failures"
grep -q "widget install failed" <<<"$out" || bad "summary lacks fail() message"
grep -q "from a subshell" <<<"$out" || bad "summary lacks fail() from a subshell"
grep -q "optional thing skipped" <<<"$out" || bad "summary lacks warn() message"
grep -qi "crash.*exit" <<<"$out" || bad "summary lacks the aborted phase"
grep -q "unreachable" <<<"$out" && bad "set -e did not stop the crashing phase"
[ -s "$state/last-run.log" ] || bad "no persistent log"
grep -q "kept going" "$state/last-run.log" 2>/dev/null || bad "log lacks phase output"
grep -q "widget install failed" "$state/last-run.report" 2>/dev/null || bad "report lacks failure"
grep -q "ohmagub" "$t/notified" 2>/dev/null || bad "no desktop notification on failure"

# A single phase run reports too, and exits non-zero on a soft fail.
out="$(run soft)"; rc=$?
[ "$rc" -ne 0 ] || bad "single phase with fail() exited 0"
grep -q "widget install failed" <<<"$out" || bad "single-phase summary lacks failure"

# A clean run exits 0 and its report has no FAIL lines.
rm -f "$t/oh/install/phases/20-soft.sh" "$t/oh/install/phases/30-crash.sh"
out="$(run all)"; rc=$?
[ "$rc" -eq 0 ] || bad "clean run exited $rc: $out"
grep -q '^FAIL' "$state/last-run.report" && bad "clean run report still has FAIL lines (not reset)"

# ensure_sudo must not demand a password when sudo -n works (NOPASSWD rule).
printf '#!/bin/sh\n[ "$1" = "-v" ] && { echo "password prompt" >&2; exit 1; }\nexit 0\n' > "$t/stub/sudo"
out="$(HOME="$t/home" PATH="$t/stub:$PATH" bash -c "source '$t/oh/lib/helpers.sh'; unset OHMAGUB_SUDO_READY; ensure_sudo && echo SUDO_OK" 2>&1)"
grep -q SUDO_OK <<<"$out" || bad "ensure_sudo used sudo -v although sudo -n works: $out"

[ "$fail" = 0 ] && echo "engine tests passed"
exit "$fail"
