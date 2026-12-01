#!/usr/bin/env bash
#
# ohmagub phase: cli — command-line tooling that isn't a language or a dev/k8s
# tool. bin (binary manager) + tmux (gpakosz base + your overlay) + ripgrep.

set -euo pipefail
OHMAGUB_PATH="${OHMAGUB_PATH:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
source "$OHMAGUB_PATH/lib/helpers.sh"
source "$OHMAGUB_PATH/config.sh"

log "Phase: cli"
ensure_sudo
apt_install ripgrep jq

REPO="$OHMAGUB_DOTFILES_PATH"

# --- bin (marcosnils/bin) — installs single-file binaries from GitHub -------
if ! has bin; then
  # Asset naming is lowercase, e.g. bin_0.29.0_linux_amd64 (goreleaser default).
  pat="linux_$(gh_arch)"
  # '|| true': head closes the pipe early -> SIGPIPE upstream -> with pipefail
  # the pipeline reports failure even on success, which would abort the phase.
  url="$(curl -fsSL https://api.github.com/repos/marcosnils/bin/releases/latest 2>/dev/null \
        | jq -r '.assets[].browser_download_url' | grep "$pat" | head -1 || true)"
  # The API allows 60 unauthenticated requests/hour per IP; a full install can
  # exhaust it and return 403. Rebuild the URL from the (unlimited) atom feed.
  if [ -z "$url" ]; then
    for tag in $(gh_release_tags marcosnils/bin); do
      cand="https://github.com/marcosnils/bin/releases/download/$tag/bin_${tag#v}_${pat}"
      if curl -fsIL -o /dev/null "$cand" 2>/dev/null; then
        url="$cand"; step "bin: resolved without the API ($tag)"; break
      fi
    done
  fi
  if [ -n "$url" ]; then
    install_bin "$url" bin
    ok "bin installed"
  else
    warn "couldn't resolve a bin release asset for $pat"
  fi
else
  ok "bin present"
fi

# bin config: install binaries into ~/go/bin (setup.sh:164-176)
mkdir -p "$HOME/.bin" "$HOME/go/bin"
if [ ! -f "$HOME/.bin/config.json" ]; then
  cat > "$HOME/.bin/config.json" <<EOF
{
    "default_path": "$HOME/go/bin",
    "bins": {}
}
EOF
  ok "bin config -> ~/.bin/config.json (default_path ~/go/bin)"
fi

# Reinstall every binary listed in the config (restored from dotfiles by phase
# 20) so the toolset is reproducible. bin reads its GitHub token from
# GITHUB_AUTH_TOKEN; each listed tool costs API calls.
binconf="$HOME/.bin/config.json"
if has bin && [ "$(jq '.bins | length' "$binconf" 2>/dev/null || echo 0)" -gt 0 ]; then
  tok="${GITHUB_AUTH_TOKEN:-${GITHUB_TOKEN:-${GH_TOKEN:-}}}"
  if [ -n "$tok" ]; then export GITHUB_AUTH_TOKEN="$tok"
  else step "no GitHub token: ~30 API calls may hit the 60/hour limit; export GITHUB_TOKEN and rerun 'ohmagub phase 30-cli'"; fi

  # Pin release assets (OHMAGUB_BIN_ASSETS) so bin never opens its picker.
  for name in "${!OHMAGUB_BIN_ASSETS[@]}"; do
    if tmpconf="$(jq --arg n "$name" --arg a "${OHMAGUB_BIN_ASSETS[$name]}" \
        '.bins |= with_entries(if (.key | endswith("/" + $n)) then .value.selected_asset = $a else . end)' \
        "$binconf" 2>&1)"; then
      # Rewrite only on change, and in place: config.json may be a symlink
      # into the dotfiles repo, and mv would silently replace the link.
      [ "$tmpconf" = "$(jq . "$binconf")" ] || printf '%s\n' "$tmpconf" > "$binconf"
    else
      fail "bin config: pinning asset for $name: ${tmpconf##*$'\n'}"
    fi
  done

  # One binary at a time: `bin ensure` (all) aborts on its first error and
  # skips the rest. stdin is closed so a stray prompt fails fast (EOF).
  # bin resolves an argument via PATH, or by basename when the file is absent,
  # so pass the full path only for binaries that already exist.
  step "bin ensure"
  ensured=0
  while IFS= read -r binpath; do
    arg="${binpath//\$HOME/$HOME}"; arg="${arg//\$\{HOME\}/$HOME}"
    [ -x "$arg" ] || arg="$(basename "$binpath")"
    if out="$(bin ensure "$arg" </dev/null 2>&1)"; then
      ensured=$((ensured + 1))
    else
      fail "bin ensure $(basename "$binpath"): ${out##*$'\n'}"
    fi
  done < <(jq -r '.bins | keys[]' "$binconf")
  ok "bin tools ensured: $ensured"
fi

# --- tmux: gpakosz/.tmux (oh-my-tmux) base + your arush overlay -------------
apt_install tmux
if [ ! -d "$HOME/.tmux/.git" ]; then
  step "installing gpakosz/.tmux"
  rm -rf "$HOME/.tmux"
  git_public clone --depth=1 https://github.com/gpakosz/.tmux.git "$HOME/.tmux" >/dev/null 2>&1
fi
ln -sf "$HOME/.tmux/.tmux.conf" "$HOME/.tmux.conf"
[ -e "$HOME/.tmux.conf.local" ] || ln -sf "$HOME/.tmux/.tmux.conf.local" "$HOME/.tmux.conf.local"
ensure_line "$HOME/.tmux.conf.local" "if '[ -f ~/.tmux/arush.tmux ]' 'source ~/.tmux/arush.tmux'"

# overlay your tmux modules from the dotfiles repo
if [ -d "$REPO/.tmux" ]; then
  for t in "$REPO"/.tmux/*.tmux; do
    [ -f "$t" ] && cp "$t" "$HOME/.tmux/$(basename "$t")"
  done
  ok "tmux overlay (arush.tmux/kube.tmux/minikube.tmux) applied"
fi

# --- yt-dlp (maintained replacement for setup.sh's youtube-dl) --------------
if ! has yt-dlp; then
  if apt-cache show yt-dlp >/dev/null 2>&1; then
    apt_install yt-dlp
  else
    # universal binary (needs python3, which Ubuntu desktop ships)
    install_bin "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp" yt-dlp
  fi
  ok "yt-dlp installed"
else
  ok "yt-dlp present"
fi

phase_done cli
