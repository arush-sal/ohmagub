#!/usr/bin/env bash
#
# ohmagub phase: gnome — desktop settings, 9 workspaces, per-workspace app
# assignment (Auto Move Windows), omakub extensions, i3-style keybindings,
# and your terminal dconf profile.

set -euo pipefail
OHMAGUB_PATH="${OHMAGUB_PATH:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
source "$OHMAGUB_PATH/lib/helpers.sh"
source "$OHMAGUB_PATH/config.sh"

log "Phase: gnome"
[ "${OHMAGUB_INSTALL_DESKTOP:-1}" = "1" ] || { warn "OHMAGUB_INSTALL_DESKTOP=0 — skipping"; exit 0; }
ensure_sudo
if ! has gnome-shell; then
  warn "GNOME not detected — gsettings/extension steps will be limited"
fi
REPO="$OHMAGUB_DOTFILES_PATH"

# ===========================================================================
# 1. General desktop settings (from setup.sh dconf + sensible defaults)
# ===========================================================================
log "GNOME settings"
gset org.gnome.desktop.interface color-scheme 'prefer-dark'
gset org.gnome.desktop.interface gtk-theme 'Yaru-dark'
gset org.gnome.desktop.interface clock-show-weekday true
gset org.gnome.desktop.interface show-battery-percentage true
gset org.gnome.desktop.interface enable-hot-corners false
# input (setup.sh:251-252)
gset org.gnome.desktop.peripherals.touchpad natural-scroll false
gset org.gnome.desktop.peripherals.touchpad tap-to-click true
# dock — the Ubuntu "sidebar". Disable it for a tiling workflow, or (if you
# keep it: OHMAGUB_DISABLE_DOCK=0) just autohide it.
if [ "${OHMAGUB_DISABLE_DOCK:-1}" = "1" ]; then
  if has gnome-extensions; then
    for d in ubuntu-dock@ubuntu.com dash-to-dock@micxgx.gmail.com; do
      gnome-extensions disable "$d" >/dev/null 2>&1 && step "disabled dock: $d" || true
    done
  fi
  ok "Ubuntu dock (sidebar) disabled — effective after logout"
else
  gset org.gnome.shell.extensions.dash-to-dock autohide true
  gset org.gnome.shell.extensions.dash-to-dock intellihide true
fi
# nautilus
gset org.gnome.nautilus.preferences default-folder-viewer 'list-view'
gset org.gnome.nautilus.preferences show-hidden-files true

# ===========================================================================
# 2. Nine static workspaces
# ===========================================================================
log "Workspaces: ${OHMAGUB_WORKSPACES} (static)"
gset org.gnome.mutter dynamic-workspaces false
gset org.gnome.desktop.wm.preferences num-workspaces "${OHMAGUB_WORKSPACES}"

# ===========================================================================
# 3. i3-style keybindings (Super+1..9 switch, Super+Shift+1..9 move)
# ===========================================================================
log "Keybindings"
wm='org.gnome.desktop.wm.keybindings'
for i in $(seq 1 "${OHMAGUB_WORKSPACES}"); do
  gset "$wm" "switch-to-workspace-$i" "['<Super>$i']"
  gset "$wm" "move-to-workspace-$i"   "['<Super><Shift>$i']"
done
gset "$wm" close             "['<Super><Shift>q']"
gset "$wm" toggle-fullscreen "['<Super>f']"
gset "$wm" toggle-maximized  "['<Super>Up']"

# custom launchers: Super+Return -> terminal, Super+E -> files
base='org.gnome.settings-daemon.plugins.media-keys'
root='/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings'
gset "$base" custom-keybindings "['$root/custom0/', '$root/custom1/']"
_custom() {
  local p="$base.custom-keybinding:$root/custom$1/"
  gsettings set "$p" name "$2" 2>/dev/null || true
  gsettings set "$p" command "$3" 2>/dev/null || true
  gsettings set "$p" binding "$4" 2>/dev/null || true
}
if is_desktop; then
  _custom 0 "Terminal" "gnome-terminal" "<Super>Return"
  _custom 1 "Files" "nautilus" "<Super>e"
fi

# ===========================================================================
# 4. Extensions: omakub set + Auto Move Windows (per-workspace apps)
# ===========================================================================
log "Extensions"
# gnome-shell-extensions provides auto-move-windows; manager + gext to install the rest.
apt_install gnome-shell-extensions gnome-shell-extension-manager pipx
unset _gschemas   # invalidate gset's schema cache — auto-move-windows' schema just appeared
pipx install gnome-extensions-cli >/dev/null 2>&1 || pipx upgrade gnome-extensions-cli >/dev/null 2>&1 || true
export PATH="$HOME/.local/bin:$PATH"

# A pipx venv restored from another machine can point at a python that doesn't
# exist here ("bad interpreter"); pipx still calls it "already installed".
# Probe gext, and rebuild the venv on this python if it's dead.
gext_ok=1
if ! out="$(gext --version 2>&1)"; then
  step "gext unusable (${out##*$'\n'}) — reinstalling on this python"
  pipx install --force gnome-extensions-cli >/dev/null 2>&1 || true
  hash -r
  if ! out="$(gext --version 2>&1)"; then
    fail "gext unusable after reinstall: ${out##*$'\n'}"
    gext_ok=0
  fi
fi

if [ "$gext_ok" = 1 ]; then
  for uuid in "${OHMAGUB_GNOME_EXTENSIONS[@]}"; do
    step "install $uuid"
    # -F: write into ~/.local/share/gnome-shell/extensions directly. The default
    # D-Bus backend needs a running session bus, which an SSH run doesn't have.
    if ! out="$(gext -F install "$uuid" 2>&1 </dev/null)"; then
      fail "gext install $uuid: ${out##*$'\n'}"
    fi
  done
fi
# enable everything we installed, plus the apt-shipped ones (auto-move-windows,
# GPaste) — those are installed by phases 80/70 and only need enabling.
for uuid in "${OHMAGUB_GNOME_EXTENSIONS[@]}" "${OHMAGUB_SYSTEM_EXTENSIONS[@]}"; do
  ext_enable "$uuid"
done

# GPaste: clipboard history on Super+V. Its keys are single strings, not the
# string arrays the WM keybindings use.
gset org.gnome.GPaste show-history "${OHMAGUB_GPASTE_KEY}"
# GNOME 46+ ships toggle-message-tray as ['<Super>v', '<Super>m'], which would
# swallow the GPaste key. Drop Super+V, keep Super+M.
tray="$(gsettings get org.gnome.shell.keybindings toggle-message-tray 2>/dev/null || echo '')"
case "$tray" in
  *"<Super>v"*)
    gset org.gnome.shell.keybindings toggle-message-tray "['<Super>m']"
    step "freed <Super>v from the message tray"
    ;;
esac
ok "GPaste history -> ${OHMAGUB_GPASTE_KEY}"

# Auto Move Windows: build application-list from the workspace map. A map value
# may hold several ids (Chrome resolves to either google-chrome.desktop or
# com.google.Chrome.desktop depending on how the window was launched).
if [ "${#OHMAGUB_WORKSPACE_APPS[@]}" -gt 0 ]; then
  applist="["
  for ws in $(printf '%s\n' "${!OHMAGUB_WORKSPACE_APPS[@]}" | sort -n); do
    # shellcheck disable=SC2086  # deliberate split: one entry per .desktop id
    for app in ${OHMAGUB_WORKSPACE_APPS[$ws]}; do applist+="'$app:$ws', "; done
  done
  applist="${applist%, }]"
  gset org.gnome.shell.extensions.auto-move-windows application-list "$applist"
  ok "workspace app assignments: $applist"
fi

# Dock / overview-dash favourites, in the configured order. Works whether the
# dock is disabled (Activities dash) or kept (Ubuntu Dock reads the same key).
if [ "${#OHMAGUB_DOCK_FAVORITES[@]}" -gt 0 ]; then
  favs="["
  for app in "${OHMAGUB_DOCK_FAVORITES[@]}"; do favs+="'$app', "; done
  favs="${favs%, }]"
  gset org.gnome.shell favorite-apps "$favs"
  ok "dock favourites: $favs"
fi

# Autostart: copy each .desktop into ~/.config/autostart. Auto Move Windows
# then drops each window on its assigned workspace.
autostart_add() { # autostart_add <desktop-id>
  local id="$1" src="" d
  for d in "$HOME/.local/share/applications" /usr/share/applications /var/lib/snapd/desktop/applications; do
    [ -f "$d/$id" ] && { src="$d/$id"; break; }
  done
  [ -n "$src" ] || { warn "autostart: $id not installed — skipped"; return 0; }
  mkdir -p "$HOME/.config/autostart"
  # A restored entry may be a symlink to the very file we'd copy (cp: same file).
  if [ "$src" -ef "$HOME/.config/autostart/$id" ]; then
    step "autostart: $id (already linked to $src)"
    return 0
  fi
  if ! out="$(rm -f "$HOME/.config/autostart/$id" && cp -f "$src" "$HOME/.config/autostart/$id" 2>&1)"; then
    fail "autostart: $id: ${out##*$'\n'}"
    return 0
  fi
  step "autostart: $id"
}
if [ "${#OHMAGUB_AUTOSTART_APPS[@]}" -gt 0 ] && is_desktop; then
  for app in "${OHMAGUB_AUTOSTART_APPS[@]}"; do autostart_add "$app"; done
  ok "autostart entries written to ~/.config/autostart"
fi

# Tactile gap size (schema ships inside the extension).
tactile_schema="$HOME/.local/share/gnome-shell/extensions/tactile@lundal.io/schemas"
if [ -d "$tactile_schema" ]; then
  if ! out="$(gsettings --schemadir "$tactile_schema" set org.gnome.shell.extensions.tactile gap-size "${OHMAGUB_TILING_GAPS}" 2>&1)"; then
    fail "tactile gap-size: ${out##*$'\n'}"
  fi
fi
# Space Bar: show workspace numbers, keep empty ones visible.
spacebar_schema="$HOME/.local/share/gnome-shell/extensions/space-bar@luchrioh/schemas"
if [ -d "$spacebar_schema" ]; then
  if ! out="$(gsettings --schemadir "$spacebar_schema" set org.gnome.shell.extensions.space-bar.behavior show-empty-workspaces true 2>&1)"; then
    fail "space-bar show-empty-workspaces: ${out##*$'\n'}"
  fi
fi

# ===========================================================================
# 5. Terminal profile (loaded verbatim — the su custom-command is intentional)
# ===========================================================================
# GNOME 48 ships Console/Ptyxis by default; your whole terminal setup (dconf
# profile, x-terminal-emulator, Super+Return) targets gnome-terminal, so ensure
# it's installed — this also provides the Terminal.Legacy.Settings schema.
apt_install gnome-terminal
unset _gschemas   # invalidate gset's schema cache — gnome-terminal just added one
if [ -f "$REPO/gnome/gnome-terminal-profiles.dconf" ] && is_desktop; then
  step "loading your GNOME Terminal profile"
  if ! out="$(dconf load /org/gnome/terminal/legacy/profiles:/ < "$REPO/gnome/gnome-terminal-profiles.dconf" 2>&1)"; then
    fail "dconf load terminal profile: ${out##*$'\n'}"
  fi
  gset org.gnome.Terminal.Legacy.Settings default-show-menubar false
  # The dump carries `list` but no `default`, so gnome-terminal keeps opening
  # the stock profile and the custom-command/colors never apply. Point default
  # at the first profile in the list.
  prof="$(gsettings get org.gnome.Terminal.ProfilesList list 2>/dev/null || echo '')"
  uuid="$(printf '%s' "$prof" | tr -d "[]' " | cut -d, -f1)"
  if [ -n "$uuid" ]; then
    gset org.gnome.Terminal.ProfilesList default "$uuid"
    ok "terminal profile loaded, default -> $uuid"
  else
    warn "terminal profile loaded but no profile UUID found — default unchanged"
  fi
else
  warn "no gnome-terminal-profiles.dconf in your dotfiles — skipping terminal profile"
fi

# ===========================================================================
# 6. GNOME Remote Desktop (RDP, user session) — localhost + SSH tunnel use
# ===========================================================================
if [ "${OHMAGUB_ENABLE_RDP:-0}" = "1" ] && is_desktop; then
  log "Remote Desktop (RDP)"
  apt_install gnome-remote-desktop openssl
  rdp_dir="$HOME/.local/share/gnome-remote-desktop/certificates"
  mkdir -p "$rdp_dir"
  if [ ! -f "$rdp_dir/rdp-tls.crt" ] || [ ! -f "$rdp_dir/rdp-tls.key" ]; then
    step "generating self-signed RDP TLS cert (10y)"
    if ! out="$(umask 077; openssl req -x509 -newkey rsa:3072 -nodes -days 3650 -subj "/CN=$(hostname)-rdp" \
      -keyout "$rdp_dir/rdp-tls.key" -out "$rdp_dir/rdp-tls.crt" 2>&1)"; then
      fail "RDP: openssl cert generation: ${out##*$'\n'}"
    fi
    chmod 600 "$rdp_dir/rdp-tls.key" 2>/dev/null || true
  fi
  if [ -z "${OHMAGUB_RDP_USER:-}" ] || [ -z "${OHMAGUB_RDP_PASSWORD:-}" ]; then
    warn "RDP: set OHMAGUB_RDP_USER and OHMAGUB_RDP_PASSWORD in config.local.sh and rerun this phase — RDP left disabled"
  elif ! has grdctl; then
    fail "RDP: grdctl not found after installing gnome-remote-desktop"
  elif out="$({ grdctl rdp set-tls-cert "$rdp_dir/rdp-tls.crt" \
    && grdctl rdp set-tls-key "$rdp_dir/rdp-tls.key" \
    && grdctl rdp set-credentials "$OHMAGUB_RDP_USER" "$OHMAGUB_RDP_PASSWORD" \
    && grdctl rdp disable-view-only \
    && grdctl rdp enable \
    && systemctl --user enable --now gnome-remote-desktop.service; } 2>&1)"; then
    ok "RDP enabled on :3389 (user $OHMAGUB_RDP_USER)"
    step "tunnel in with: ssh -L 3389:localhost:3389 $(hostname)   then RDP to localhost:3389"
    warn "gnome-remote-desktop listens on ALL interfaces — firewall 3389 yourself (ohmagub does not)"
  else
    # Never echo $out unscrubbed: it can't contain the password, but keep to the last line.
    fail "RDP: grdctl/systemctl failed: ${out##*$'\n'} (needs a running GNOME session with a keyring; run this phase from a desktop login)"
  fi
fi

echo "${_c_dim}   LOG OUT and back in to activate extensions, workspace assignments, and keybindings.${_c_reset}"
phase_done gnome
