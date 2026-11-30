#!/usr/bin/env bash
#
# ohmagub :: uninstall.sh — undo ohmagub's own artifacts. Does NOT remove
# installed packages, your dotfiles, or the checkout (those are yours to keep).

set -euo pipefail
export OHMAGUB_PATH="${OHMAGUB_PATH:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
source "$OHMAGUB_PATH/lib/helpers.sh"
source "$OHMAGUB_PATH/config.sh"

log "Uninstalling ohmagub (config-level)"

# CLI + state
rm -f "$HOME/.local/bin/ohmagub"
ok "removed ohmagub CLI symlink"

# Disable the GNOME extensions ohmagub enabled (leaves them installed).
if has gnome-extensions; then
  for uuid in "${OHMAGUB_GNOME_EXTENSIONS[@]}" "${OHMAGUB_SYSTEM_EXTENSIONS[@]}"; do
    gnome-extensions disable "$uuid" >/dev/null 2>&1 || true
  done
  ok "disabled ohmagub GNOME extensions"
fi

# Reset the app-to-workspace assignment list + dock favourites.
if has gsettings; then
  gsettings reset org.gnome.shell.extensions.auto-move-windows application-list >/dev/null 2>&1 || true
  gsettings reset org.gnome.shell favorite-apps >/dev/null 2>&1 || true
  gsettings reset org.gnome.GPaste show-history >/dev/null 2>&1 || true
  gsettings reset org.gnome.shell.keybindings toggle-message-tray >/dev/null 2>&1 || true
fi

# Undo RDP enable (keeps cert/package).
has grdctl && { grdctl rdp disable >/dev/null 2>&1 || true; }

# Remove the autostart entries ohmagub copied in.
for app in "${OHMAGUB_AUTOSTART_APPS[@]}"; do rm -f "$HOME/.config/autostart/$app"; done
ok "removed ohmagub autostart entries"

warn "Left in place: installed packages, your dotfiles ($OHMAGUB_DOTFILES_PATH), and this checkout."
warn "Your keybindings/workspaces remain set — reset via GNOME Settings if desired."
ok "ohmagub artifacts removed. Log out/in to settle GNOME."
