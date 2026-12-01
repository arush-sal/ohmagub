#!/usr/bin/env bash
#
# ohmagub phase: languages — Go (longsleep PPA), Node (nvm), Python (system).
# No mise, no pyenv (your dotfiles must be cleaned accordingly — see README).

set -euo pipefail
OHMAGUB_PATH="${OHMAGUB_PATH:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
source "$OHMAGUB_PATH/lib/helpers.sh"
source "$OHMAGUB_PATH/config.sh"

log "Phase: languages"
ensure_sudo

# --- Go (longsleep/golang-backports PPA) -----------------------------------
if ! has go; then
  step "adding ppa:longsleep/golang-backports"
  if ! out="$(sudo add-apt-repository -y ppa:longsleep/golang-backports 2>&1)"; then fail "add-apt-repository (golang) failed: ${out##*$'\n'}"; fi
  apt_dirty
  apt_install golang-go golang-doc golang-golang-x-tools
  ok "Go installed ($(go version 2>/dev/null || echo present))"
else
  ok "Go present ($(go version 2>/dev/null))"
fi
mkdir -p "$HOME/go/bin"

# --- Node (nvm) -------------------------------------------------------------
export NVM_DIR="$HOME/.nvm"
if [ ! -s "$NVM_DIR/nvm.sh" ]; then
  step "installing nvm"
  nvm_tag="$(curl -fsSL https://api.github.com/repos/nvm-sh/nvm/releases/latest | jq -r .tag_name 2>/dev/null || true)"
  [ -n "$nvm_tag" ] && [ "$nvm_tag" != "null" ] || nvm_tag="v0.40.1"
  curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/${nvm_tag}/install.sh" | GIT_CONFIG_GLOBAL=/dev/null bash
fi
# Load nvm into this shell and install the requested Node.
if [ -s "$NVM_DIR/nvm.sh" ]; then
  # shellcheck disable=SC1091
  . "$NVM_DIR/nvm.sh"
  step "nvm install ${OHMAGUB_NODE_VERSION}"
  if ! out="$(nvm install "${OHMAGUB_NODE_VERSION}" 2>&1)"; then fail "nvm install ${OHMAGUB_NODE_VERSION} failed: ${out##*$'\n'}"; fi
  nvm alias default "${OHMAGUB_NODE_VERSION}" >/dev/null 2>&1 || true
  ok "Node ready ($(node --version 2>/dev/null || echo '?')), npm $(npm --version 2>/dev/null || echo '?')"
else
  fail "nvm not available — Node not installed"
fi

# --- uv / bun / uv tools ----------------------------------------------------
# PATH for ~/.local/bin and ~/.bun/bin comes from the dotfiles; installers must
# not edit shell rc files (UV_NO_MODIFY_PATH; SHELL=/bin/sh makes bun's script
# hit its `*)` branch, which only prints a hint).
export PATH="$HOME/.local/bin:$PATH"
if [ "${OHMAGUB_INSTALL_UV:-1}" = "1" ]; then
  if [ ! -x "$HOME/.local/bin/uv" ]; then
    step "installing uv"
    if out="$({ curl -LsSf https://astral.sh/uv/install.sh | env UV_NO_MODIFY_PATH=1 sh; } 2>&1)"; then ok "uv installed"
    else fail "uv install failed: ${out##*$'\n'}"; fi
  else
    ok "uv present"
  fi
  if has uv; then
    for t in "${OHMAGUB_UV_TOOLS[@]}"; do
      # uv tool puts entry points in ~/.local/bin (piping `uv tool list` into
      # grep -q would SIGPIPE under pipefail and misreport "missing").
      if [ -x "$HOME/.local/bin/$t" ]; then ok "uv tool $t present"
      else
        step "uv tool install $t"
        if ! out="$(uv tool install "$t" 2>&1)"; then fail "uv tool $t failed: ${out##*$'\n'}"; fi
      fi
    done
  fi
fi
if [ "${OHMAGUB_INSTALL_BUN:-1}" = "1" ]; then
  if [ ! -x "$HOME/.bun/bin/bun" ]; then
    step "installing bun"
    if out="$({ curl -fsSL https://bun.sh/install | SHELL=/bin/sh bash; } 2>&1)"; then ok "bun installed"
    else fail "bun install failed (needs unzip): ${out##*$'\n'}"; fi
  else
    ok "bun present"
  fi
fi

# --- Python (system) --------------------------------------------------------
apt_install python3 python3-pip python3-venv python-is-python3
ok "Python ready ($(python3 --version 2>/dev/null))"

phase_done languages
