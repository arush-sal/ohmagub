#!/usr/bin/env bash
#
# ohmagub :: lib/helpers.sh — shared, idempotent helpers sourced by every phase.

# ---------------------------------------------------------------------------
# Pretty output
# ---------------------------------------------------------------------------
if [ -t 1 ]; then
  _c_reset="$(printf '\033[0m')"; _c_blue="$(printf '\033[1;34m')"
  _c_green="$(printf '\033[1;32m')"; _c_yellow="$(printf '\033[1;33m')"
  _c_red="$(printf '\033[1;31m')"; _c_dim="$(printf '\033[2m')"
else
  _c_reset="" _c_blue="" _c_green="" _c_yellow="" _c_red="" _c_dim=""
fi
log()  { echo "${_c_blue}==>${_c_reset} $*"; }
step() { echo "${_c_dim}  ->${_c_reset} $*"; }
ok()   { echo "${_c_green}  OK${_c_reset} $*"; }
err()  { echo "${_c_red}  x ${_c_reset} $*" >&2; }
die()  { err "$*"; exit 1; }

# ---------------------------------------------------------------------------
# Outcome tracking. warn = advisory (optional thing skipped, action needed
# later); fail = a step that should have worked and didn't. Both land in the
# run's report file (one "LEVEL<TAB>phase<TAB>message" line each), which the
# engine summarises at the end. A file, not a counter, so fail() inside a
# subshell or pipeline still counts.
# ---------------------------------------------------------------------------
export OHMAGUB_REPORT="${OHMAGUB_REPORT:-$(mktemp -t ohmagub-report.XXXXXX)}"
export OHMAGUB_PHASE="${OHMAGUB_PHASE:-$(basename "$0" .sh)}"
_report() { printf '%s\t%s\t%s\n' "$1" "$OHMAGUB_PHASE" "$2" >> "$OHMAGUB_REPORT" 2>/dev/null || true; }
warn() { echo "${_c_yellow}  ! ${_c_reset} $*" >&2; _report WARN "$*"; }
fail() { echo "${_c_red}  x ${_c_reset} $*" >&2; _report FAIL "$*"; }
phase_fails() { grep -c "^FAIL"$'\t'"$OHMAGUB_PHASE"$'\t' "$OHMAGUB_REPORT" 2>/dev/null || true; }
# End every phase with this: exits 1 when any step of the phase called fail().
phase_done() { # phase_done <label>
  local n; n="$(phase_fails)"
  if [ "${n:-0}" -gt 0 ]; then err "Phase $1: $n step(s) FAILED"; exit 1; fi
  ok "Phase $1 complete"
}

# ---------------------------------------------------------------------------
# Predicates
# ---------------------------------------------------------------------------
has()          { command -v "$1" >/dev/null 2>&1; }
is_installed() { dpkg -s "$1" >/dev/null 2>&1; }
is_desktop()   { [ "${OHMAGUB_INSTALL_DESKTOP:-1}" = "1" ] && has gnome-shell; }

# The invoking (non-root) user's home, even when a step uses sudo.
user_home()    { echo "$HOME"; }

# ---------------------------------------------------------------------------
# sudo — warm up once, keep alive in the background for the whole run.
# Children inherit OHMAGUB_SUDO_READY so they don't spawn duplicate keep-alives.
# ---------------------------------------------------------------------------
ensure_sudo() {
  [ "${OHMAGUB_SUDO_READY:-}" = "1" ] && return 0
  [ "$(id -u)" -eq 0 ] && die "Run ohmagub as your normal user, not root — it uses sudo where needed."
  # `sudo -n true` first: with a NOPASSWD rule plus `%sudo ALL` (verifypw=all
  # default) `sudo -v` still demands a password, but -n true does not.
  sudo -n true 2>/dev/null || sudo -v || die "ohmagub needs sudo to install packages."
  # Refresh the timestamp until the top-level shell exits.
  ( while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) >/dev/null 2>&1 &
  export OHMAGUB_SUDO_READY=1
}

# ---------------------------------------------------------------------------
# apt — batched, quiet, non-interactive, install-only-what's-missing.
# ---------------------------------------------------------------------------
export DEBIAN_FRONTEND=noninteractive
# sudo runs with env_reset, so an exported DEBIAN_FRONTEND does NOT reach
# apt-get — packages with debconf questions (postfix, mailutils, iperf3...)
# would open a dialog and hang a TTY-less run. Pass it through explicitly on
# every apt-get; use APT_SUDO in place of `sudo apt-get`.
APT_SUDO=(sudo DEBIAN_FRONTEND=noninteractive apt-get)
_apt_updated=0
apt_update_once() { [ "$_apt_updated" = "1" ] && return 0; step "apt update"; "${APT_SUDO[@]}" update -y -qq; _apt_updated=1; }
apt_dirty()       { _apt_updated=0; }
apt_install() {
  local missing=() want=() p
  for p in "$@"; do is_installed "$p" || missing+=("$p"); done
  [ ${#missing[@]} -eq 0 ] && return 0
  apt_update_once
  # Package sets differ across releases (24.04 vs 26.04): skip what this
  # release doesn't ship instead of aborting the whole phase under `set -e`.
  for p in "${missing[@]}"; do
    if apt-cache show "$p" >/dev/null 2>&1; then
      want+=("$p")
    else
      warn "apt: '$p' not available on this Ubuntu release — skipped"
    fi
  done
  [ ${#want[@]} -eq 0 ] && return 0
  step "apt install: ${want[*]}"
  "${APT_SUDO[@]}" install -y -qq "${want[@]}"
}
apt_remove() { local p; for p in "$@"; do is_installed "$p" && "${APT_SUDO[@]}" remove -y -qq "$p" || true; done; }

# Preseed debconf answers so a package installs without asking. Values are
# fed verbatim to debconf-set-selections (one "pkg key type value" per line).
debconf_preseed() { printf '%s\n' "$@" | sudo debconf-set-selections; }

# ---------------------------------------------------------------------------
# Downloads
# ---------------------------------------------------------------------------
fetch()       { curl -fsSL "$1" -o "$2"; }
install_deb() { local tmp; tmp="$(mktemp --suffix=.deb)"; step "downloading $(basename "$1")"; fetch "$1" "$tmp"; "${APT_SUDO[@]}" install -y -qq "$tmp"; rm -f "$tmp"; }
# Fetch a single binary to /usr/local/bin (root-owned, executable).
install_bin() { # install_bin <url> <name>
  step "installing $2"
  sudo curl -fsSL "$1" -o "/usr/local/bin/$2" && sudo chmod +x "/usr/local/bin/$2"
}

# GitHub arch string for release assets.
gh_arch() { case "$(uname -m)" in x86_64) echo amd64 ;; aarch64) echo arm64 ;; *) echo amd64 ;; esac; }

# Recent release tags, newest first, WITHOUT the API: api.github.com allows only
# 60 unauthenticated requests/hour per IP and a full install burns through that,
# while releases.atom is not rate-limited.
gh_release_tags() {
  curl -fsSL "https://github.com/$1/releases.atom" 2>/dev/null \
    | grep -o 'releases/tag/[^"<&]*' | sed 's|releases/tag/||' | head -10 || true
}

# Install the newest .deb from a GitHub repo whose asset name matches a regex.
install_release_deb() {
  # install_release_deb <owner/repo> <asset-regex> <human name> [name-template]
  # name-template makes this work when the API is rate-limited: %V is replaced
  # with the version (tag minus a leading "v"), e.g. 'LocalSend-%V-linux-x86-64.deb'.
  local repo="$1" pat="$2" name="$3" tmpl="${4:-}" url auth=()
  # A token lifts the API limit from 60/hour to 5000; use one if the env has it.
  local tok="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
  [ -n "$tok" ] && auth=(-H "Authorization: Bearer $tok")
  # Scan recent releases, not just /latest: projects ship platform-only point
  # releases (LocalSend v1.18.1 was Android-only), and /latest would then match
  # nothing even though the previous release has the .deb. Newest first, drafts
  # and prereleases excluded.
  # '|| true' guards the head/SIGPIPE + no-match cases under set -o pipefail.
  url="$(curl -fsSL "${auth[@]}" "https://api.github.com/repos/$repo/releases?per_page=10" 2>/dev/null \
        | jq -r '.[] | select(.draft == false and .prerelease == false) | .assets[].browser_download_url' \
        | grep -E "$pat" | head -1 || true)"

  # API unavailable (403 rate limit) or it returned nothing: rebuild the URL from
  # the atom feed's tags and probe each candidate until one exists.
  if [ -z "$url" ] && [ -n "$tmpl" ]; then
    local tag ver cand
    for tag in $(gh_release_tags "$repo"); do
      ver="${tag#v}"
      cand="https://github.com/$repo/releases/download/$tag/${tmpl//%V/$ver}"
      if curl -fsIL -o /dev/null "$cand" 2>/dev/null; then
        url="$cand"; step "$name: resolved without the API ($tag)"; break
      fi
    done
  fi

  if [ -n "$url" ]; then
    install_deb "$url"
    ok "$name installed"
  else
    fail "$name: could not resolve a .deb (/$pat/ unmatched — API rate-limited and no tag matched the template?)"
  fi
}

# Install a pipx app and make sure its command actually runs. A pipx home
# restored from another Ubuntu release can't be fixed in place: its venvs (and
# shared/ venv) point at a python this release lacks, and an older pipx refuses
# its newer metadata, so `pipx install --force` fails too. Then move the dead
# venv -- or the whole pipx home when shared/ is dead -- aside, drop launchers
# that pointed into it, and install fresh. Never deletes the old venvs.
pipx_ensure() { # pipx_ensure <package> <command>
  local pkg="$1" cmd="$2" out aside home bindir
  has pipx || { fail "pipx not found (needed for $pkg)"; return 1; }
  # Ask pipx where it lives (legacy ~/.local/pipx, XDG_DATA_HOME); fall back
  # to its defaults.
  home="${PIPX_HOME:-$(pipx environment --value PIPX_HOME 2>/dev/null || true)}"
  bindir="${PIPX_BIN_DIR:-$(pipx environment --value PIPX_BIN_DIR 2>/dev/null || true)}"
  : "${home:=$HOME/.local/share/pipx}" "${bindir:=$HOME/.local/bin}"
  "$bindir/$cmd" --version >/dev/null 2>&1 && return 0
  pipx install "$pkg" >/dev/null 2>&1 || pipx install --force "$pkg" >/dev/null 2>&1 || true
  "$bindir/$cmd" --version >/dev/null 2>&1 && return 0
  aside="$home.broken-$(date +%Y%m%d%H%M%S)"
  if [ -L "$home/shared/bin/python" ] && [ ! -e "$home/shared/bin/python" ]; then
    mv "$home" "$aside" || { fail "cannot move dead pipx home $home aside"; return 1; }
    warn "pipx home had a dead python (restored from another release): moved to $aside; reinstall its other apps: $(ls "$aside/venvs" 2>/dev/null | grep -vx "$pkg" | tr '\n' ' ')"
  elif [ -d "$home/venvs/$pkg" ]; then
    { mkdir -p "$aside" && mv "$home/venvs/$pkg" "$aside/"; } || { fail "cannot move dead $pkg venv aside"; return 1; }
    step "moved dead $pkg venv to $aside"
  fi
  # Launchers whose target is now gone (only pipx's: they point into $home).
  find "$bindir" -maxdepth 1 -xtype l -lname "$home/*" -delete 2>/dev/null || true
  if ! out="$(pipx install "$pkg" 2>&1)"; then
    fail "pipx install $pkg: ${out##*$'\n'}"; return 1
  fi
  if ! out="$("$bindir/$cmd" --version 2>&1)"; then
    fail "$cmd unusable after a fresh pipx install: ${out##*$'\n'}"; return 1
  fi
  step "$pkg reinstalled ($out)"
}

# Never block on a credential prompt during install — fail fast instead.
export GIT_TERMINAL_PROMPT=0
# Clone/fetch a PUBLIC repo hermetically: ignore the user's global git config so
# their `insteadOf` https->SSH rewrite can't force credentials. Use for every
# internal clone. GIT_NO_GLOBAL is the prefix for tools that shell out to git.
export GIT_NO_GLOBAL="GIT_CONFIG_GLOBAL=/dev/null"
git_public() { GIT_CONFIG_GLOBAL=/dev/null git "$@"; }

# Over SSH / TTY-less runs DBUS_SESSION_BUS_ADDRESS is often unset. GLib tools
# find $XDG_RUNTIME_DIR/bus on their own, but notify-send/dbus-send-based tools
# (and runs where XDG_RUNTIME_DIR is unset) don't. Export the user's bus
# socket explicitly when it exists.
if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -S "/run/user/$(id -u)/bus" ]; then
  export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus"
fi

# ---------------------------------------------------------------------------
# GNOME helpers (no-op off-desktop)
# ---------------------------------------------------------------------------
gset() {
  # gset <schema> <key> <value> — skip quietly if the schema isn't installed
  # (e.g. an optional extension/app is absent), warn only on a real set failure.
  is_desktop || return 0
  [ -n "${_gschemas:-}" ] || _gschemas=" $(gsettings list-schemas 2>/dev/null | tr '\n' ' ') "
  case "$_gschemas" in
    *" $1 "*) local out; out="$(gsettings set "$1" "$2" "$3" 2>&1)" || fail "gsettings $1 $2: ${out##*$'\n'}" ;;
    *) step "skip (schema not present): $1" ;;
  esac
}
dconf_load() { is_desktop || return 0; dconf load "$1" < "$2"; }

# Enable a GNOME Shell extension. `gnome-extensions enable` fails for an
# extension the running shell hasn't scanned yet (anything apt-installed during
# this same run), so fall back to writing the UUID into enabled-extensions —
# gnome-shell picks it up at the next login either way.
ext_enable() { # ext_enable <uuid>
  is_desktop || return 0
  if gnome-extensions enable "$1" >/dev/null 2>&1; then step "enabled $1"; return 0; fi
  local cur="$(gsettings get org.gnome.shell enabled-extensions 2>/dev/null || echo '@as []')"
  case "$cur" in *"'$1'"*) step "already enabled: $1"; return 0 ;; esac
  cur="${cur#@as }"
  [ "$cur" = "[]" ] && cur="['$1']" || cur="${cur%]}, '$1']"
  gsettings set org.gnome.shell enabled-extensions "$cur" 2>/dev/null \
    && step "enabled $1 (via enabled-extensions)" \
    || fail "could not enable $1"
}

# ---------------------------------------------------------------------------
# File helpers
# ---------------------------------------------------------------------------
backup_once() { [ -e "$1" ] || return 0; [ -e "$1.ohmagub.bak" ] && return 0; cp -a "$1" "$1.ohmagub.bak"; step "backed up $1"; }
ensure_line() { local f="$1" l="$2"; touch "$f"; grep -qxF "$l" "$f" || echo "$l" >> "$f"; }
ensure_block() {
  local file="$1" marker="$2"
  local begin="# >>> ohmagub:${marker} >>>" end="# <<< ohmagub:${marker} <<<"
  touch "$file"
  if grep -qF "$begin" "$file"; then
    sed -i "/$(printf '%s' "$begin" | sed 's/[][\/.*^$]/\\&/g')/,/$(printf '%s' "$end" | sed 's/[][\/.*^$]/\\&/g')/d" "$file"
  fi
  { echo "$begin"; cat; echo "$end"; } >> "$file"
}

export OHMAGUB_PATH="${OHMAGUB_PATH:-$HOME/.local/share/ohmagub}"
