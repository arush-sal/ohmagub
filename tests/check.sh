#!/usr/bin/env bash
# ohmagub :: tests/check.sh — static checks, no network, no sudo.
#   bash tests/check.sh
set -uo pipefail
cd "$(dirname "$0")/.."
fail=0
bad() { echo "FAIL: $*"; fail=1; }

# 1. every script parses
for f in lib/*.sh install/phases/*.sh *.sh bin/*; do
  bash -n "$f" || bad "syntax: $f"
done

# 2. every configured desktop app has an installer case in phase 70
OHMAGUB_PATH="$PWD"; source config.sh
for app in "${OHMAGUB_DESKTOP_APPS[@]}"; do
  grep -qE "^    ${app}\)" install/phases/70-apps.sh || bad "no install_app case for '$app'"
done

# 3. every OHMAGUB_INSTALL_* flag in config.sh is read by some phase
for flag in $(grep -oE '^export OHMAGUB_INSTALL_[A-Z_]+' config.sh | sed 's/^export //'); do
  [ "$flag" = OHMAGUB_INSTALL_DESKTOP ] && continue
  grep -q "$flag" install/phases/*.sh || bad "$flag is never read by a phase"
done

# 4. shellcheck errors (warnings tolerated: the scripts predate this check)
if command -v shellcheck >/dev/null; then
  shellcheck -S error -x lib/*.sh install/phases/*.sh ./*.sh || bad "shellcheck"
fi

[ "$fail" = 0 ] && echo "all checks passed"
exit "$fail"
