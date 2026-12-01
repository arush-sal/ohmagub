#!/usr/bin/env bash
# ohmagub :: tests/pipx_repair_test.sh — pipx_ensure repairs a pipx home
# restored from another Ubuntu release (dead shared python, metadata newer
# than this pipx). pipx is a stub: nothing real is installed or touched.
set -uo pipefail
src="$(cd "$(dirname "$0")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
fail=0
bad() { echo "FAIL: $*"; fail=1; }

export HOME="$t/home" PIPX_HOME="$t/home/.local/share/pipx" PIPX_BIN_DIR="$t/home/.local/bin"
mkdir -p "$t/stub" "$PIPX_BIN_DIR" "$PIPX_HOME/shared/bin" "$PIPX_HOME/venvs/gnome-extensions-cli/bin" "$PIPX_HOME/venvs/ansible"
# Restored state: shared python and venv python dangle; launcher points into it.
ln -s /nonexistent/python3.14 "$PIPX_HOME/shared/bin/python"
printf '#!/nonexistent/python3.14\n' > "$PIPX_HOME/venvs/gnome-extensions-cli/bin/gext"
chmod +x "$PIPX_HOME/venvs/gnome-extensions-cli/bin/gext"
ln -s "$PIPX_HOME/venvs/gnome-extensions-cli/bin/gext" "$PIPX_BIN_DIR/gext"
ln -s /usr/bin/true "$PIPX_BIN_DIR/unrelated"   # not pipx's: must survive

# Stub pipx: refuses while the shared python is dead (like pipx 1.4.3 on
# 26.04 metadata); otherwise installs a working launcher.
cat > "$t/stub/pipx" <<'STUB'
#!/bin/sh
[ "$1" = install ] || exit 1
pkg="$2"; [ "$pkg" = --force ] && pkg="$3"
if [ -L "$PIPX_HOME/shared/bin/python" ] && [ ! -e "$PIPX_HOME/shared/bin/python" ]; then
  echo "Unknown metadata version 0.5. Perhaps it was installed with a later version of pipx." >&2; exit 1
fi
mkdir -p "$PIPX_HOME/venvs/$pkg/bin" "$PIPX_HOME/shared/bin"
printf '#!/bin/sh\necho "gext 0.11.0"\n' > "$PIPX_HOME/venvs/$pkg/bin/gext"; chmod +x "$PIPX_HOME/venvs/$pkg/bin/gext"
ln -sf "$PIPX_HOME/venvs/$pkg/bin/gext" "$PIPX_BIN_DIR/gext"
STUB
chmod +x "$t/stub/pipx"
export PATH="$t/stub:$PATH"

# shellcheck disable=SC1091
source "$src/lib/helpers.sh"
out="$(pipx_ensure gnome-extensions-cli gext 2>&1)"; rc=$?
[ "$rc" -eq 0 ] || bad "pipx_ensure failed (rc=$rc): $out"
"$PIPX_BIN_DIR/gext" --version 2>/dev/null | grep -q 'gext 0.11.0' || bad "gext not working after repair"
ls -d "$PIPX_HOME".broken-* >/dev/null 2>&1 || bad "broken pipx home was not moved aside"
grep -q ansible <<<"$out" || bad "did not name the other pipx apps needing reinstall: $out"
[ -L "$PIPX_BIN_DIR/unrelated" ] || bad "removed a launcher that pipx doesn't own"

# Healthy: second call is a no-op (no new aside dir).
n="$(ls -d "$PIPX_HOME".broken-* | wc -l)"
pipx_ensure gnome-extensions-cli gext >/dev/null 2>&1 || bad "healthy pipx_ensure failed"
[ "$(ls -d "$PIPX_HOME".broken-* | wc -l)" = "$n" ] || bad "healthy run moved pipx home again"

[ "$fail" = 0 ] && echo "pipx repair tests passed"
exit "$fail"
