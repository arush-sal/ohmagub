#!/usr/bin/env bash
#
# ohmagub phase: apps — GUI applications (from OHMAGUB_DESKTOP_APPS) + fonts.
# Each app is a case below; add/remove by editing the list in config.sh.

set -euo pipefail
OHMAGUB_PATH="${OHMAGUB_PATH:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
source "$OHMAGUB_PATH/lib/helpers.sh"
source "$OHMAGUB_PATH/config.sh"

log "Phase: apps"
[ "${OHMAGUB_INSTALL_DESKTOP:-1}" = "1" ] || { warn "OHMAGUB_INSTALL_DESKTOP=0 — skipping GUI apps"; exit 0; }
ensure_sudo

install_app() {
  case "$1" in
    chrome)
      if ! is_installed google-chrome-stable; then
        step "Google Chrome"
        fetch https://dl.google.com/linux/linux_signing_key.pub /tmp/chrome.key
        sudo gpg --dearmor -o /etc/apt/keyrings/google-chrome.gpg < /tmp/chrome.key && rm -f /tmp/chrome.key
        echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/google-chrome.gpg] https://dl.google.com/linux/chrome/deb/ stable main" \
          | sudo tee /etc/apt/sources.list.d/google-chrome.list >/dev/null
        apt_dirty; apt_install google-chrome-stable
      fi
      sudo update-alternatives --install /usr/bin/x-www-browser x-www-browser /usr/bin/google-chrome-stable 100 >/dev/null 2>&1 || true
      sudo update-alternatives --set x-www-browser /usr/bin/google-chrome-stable >/dev/null 2>&1 || true
      ok "chrome"
      ;;
    slack)
      if snap list slack >/dev/null 2>&1; then
        ok "slack present"
      elif has snap; then
        step "Slack (snap)"
        # Fresh VMs: snapd may still be seeding — installs fail until it's ready.
        sudo snap wait system seed.loaded 2>/dev/null || true
        if out="$(sudo snap install slack 2>&1)"; then
          ok "slack installed"
        else
          fail "slack snap install: ${out##*$'\n'} (retry: sudo snap install slack)"
        fi
      else
        warn "snapd not available — skipping slack"
      fi
      ;;
    vlc)     apt_install vlc; ok "vlc" ;;
    deluge)  apt_install deluge-gtk deluged deluge-web; ok "deluge" ;;
    tilda)   apt_install tilda; ok "tilda" ;;
    gpaste)
      # GNOME-native clipboard manager (Wayland-friendly). Enabled in phase 80.
      apt_install gnome-shell-extension-gpaste
      ok "gpaste (enable in phase 80)"
      ;;
    copyq)
      apt_install copyq
      mkdir -p "$HOME/.config/autostart"
      [ -f /usr/share/applications/com.github.hluk.copyq.desktop ] && cp /usr/share/applications/com.github.hluk.copyq.desktop "$HOME/.config/autostart/" 2>/dev/null || true
      ok "copyq"
      ;;
    feh)     apt_install feh; ok "feh" ;;
    terminator) apt_install terminator; ok "terminator" ;;
    blueman) apt_install blueman; ok "blueman" ;;
    localsend)
      # asset naming: LocalSend-<ver>-linux-x86-64.deb / -linux-arm-64.deb
      if ! is_installed localsend; then
        case "$(uname -m)" in
          x86_64)  install_release_deb localsend/localsend 'linux-x86-64\.deb$' LocalSend 'LocalSend-%V-linux-x86-64.deb' ;;
          aarch64) install_release_deb localsend/localsend 'linux-arm-64\.deb$' LocalSend 'LocalSend-%V-linux-arm-64.deb' ;;
          *)       warn "localsend: unsupported arch $(uname -m)" ;;
        esac
      else ok "localsend present"; fi
      ;;
    gnome-tweaks) apt_install gnome-tweaks; ok "gnome-tweaks" ;;
    tailscale)
      # Official script: adds the apt repo for this release, installs, enables
      # the daemon. Not logged in until you run `sudo tailscale up`.
      if ! has tailscale; then
        step "Tailscale"
        if out="$(curl -fsSL https://tailscale.com/install.sh | sh 2>&1)"; then
          ok "tailscale installed — run 'sudo tailscale up' to join your tailnet"
        else
          fail "tailscale install: ${out##*$'\n'} (see https://tailscale.com/download/linux)"
        fi
      else
        ok "tailscale present"
      fi
      ;;
    obsidian)
      # asset naming: obsidian_<ver>_amd64.deb (no arm64 .deb published)
      if ! is_installed obsidian; then
        install_release_deb obsidianmd/obsidian-releases "_$(gh_arch)\.deb$" Obsidian "obsidian_%V_$(gh_arch).deb"
      else ok "obsidian present"; fi
      ;;
    claude-desktop)
      if ! is_installed claude-desktop; then
        step "Claude Desktop"
        # Official apt repo (amd64+arm64). Key is ASCII-armored; apt reads .asc directly.
        if out="$(sudo curl -fsSL -o /usr/share/keyrings/claude-desktop-archive-keyring.asc https://downloads.claude.ai/claude-desktop/key.asc 2>&1)"; then
          echo "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/claude-desktop-archive-keyring.asc] https://downloads.claude.ai/claude-desktop/apt/stable stable main" \
            | sudo tee /etc/apt/sources.list.d/claude-desktop.list >/dev/null
          apt_dirty
          if ! out="$(apt_install claude-desktop 2>&1)"; then fail "claude-desktop apt install: ${out##*$'\n'}"; fi
        else
          fail "claude-desktop: could not fetch the repo key: ${out##*$'\n'}"
        fi
      else ok "claude-desktop present"; fi
      ;;
    telegram)
      if snap list telegram-desktop >/dev/null 2>&1; then
        ok "telegram present"
      elif has snap; then
        step "Telegram (snap)"
        sudo snap wait system seed.loaded 2>/dev/null || true
        if out="$(sudo snap install telegram-desktop 2>&1)"; then
          ok "telegram installed"
        else
          fail "telegram snap install: ${out##*$'\n'} (retry: sudo snap install telegram-desktop)"
        fi
      else
        warn "snapd not available — skipping telegram"
      fi
      ;;
    wireshark)
      # Preseed first, else debconf prompts about non-root capture.
      debconf_preseed "wireshark-common wireshark-common/install-setuid boolean true"
      apt_install wireshark
      case " $(id -nG) " in *" wireshark "*) ;; *) if getent group wireshark >/dev/null; then
        sudo usermod -aG wireshark "$(whoami)"
        warn "added $(whoami) to the wireshark group — log out/in before capturing as non-root"
      fi ;; esac
      ok "wireshark"
      ;;
    chiaki-ng)
      # Pinned to gt7-dealership's version (config.sh). Extracted AppImage (no
      # FUSE needed) + wrapper preferring bundled libs.
      if [ "$(uname -m)" != "x86_64" ]; then
        warn "chiaki-ng: AppImage install is x86_64 only (this is $(uname -m))"
      else
        chiaki_dir="$HOME/Applications/chiaki-ng"
        chiaki_img="$chiaki_dir/chiaki-ng.AppImage"
        chiaki_wrap="$HOME/.local/bin/chiaki-ng"
        chiaki_url="https://github.com/chiaki-ng/chiaki-ng/releases/download/$OHMAGUB_CHIAKI_VERSION/chiaki-ng.AppImage_x86_64"
        # Wrapper body is compared byte-for-byte by gt7-dealership: keep identical.
        chiaki_body='#!/bin/sh
# chiaki-ng @VER@ (extracted AppImage). Prefer the bundled libs: on Ubuntu 26.04
# the system libSDL3 3.4.2 needs libxkbcommon >= 1.10, but the bundled (older)
# libxkbcommon wins, so SDL3 fails to load ("Failed loading SDL3 library").
R="$HOME/Applications/chiaki-ng/squashfs-root"
export LD_LIBRARY_PATH="$R/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$R/AppRun" "$@"'
        chiaki_body="${chiaki_body//@VER@/$OHMAGUB_CHIAKI_VERSION}"
        chiaki_img_ok() { [ -f "$1" ] && [ "$(stat -c %s "$1")" = "$OHMAGUB_CHIAKI_SIZE" ] \
          && [ "$(sha256sum "$1" | cut -d' ' -f1)" = "$OHMAGUB_CHIAKI_SHA256" ]; }

        if chiaki_img_ok "$chiaki_img" && [ -x "$chiaki_dir/squashfs-root/AppRun" ] \
           && [ -x "$chiaki_wrap" ] && [ "$(cat "$chiaki_wrap")" = "$chiaki_body" ]; then
          ok "chiaki-ng $OHMAGUB_CHIAKI_VERSION present"
        else
          step "chiaki-ng $OHMAGUB_CHIAKI_VERSION (AppImage)"
          mkdir -p "$chiaki_dir" "$HOME/.local/bin"
          if ! chiaki_img_ok "$chiaki_img"; then
            if ! out="$(curl -fL --retry 3 -sS -o "$chiaki_img.part" "$chiaki_url" 2>&1)"; then
              fail "chiaki-ng: download failed: ${out##*$'\n'}"
              rm -f "$chiaki_img.part"
            elif ! chiaki_img_ok "$chiaki_img.part"; then
              fail "chiaki-ng: download does not match pinned size $OHMAGUB_CHIAKI_SIZE / sha256 $OHMAGUB_CHIAKI_SHA256; not installed"
              rm -f "$chiaki_img.part"
            else
              mv "$chiaki_img.part" "$chiaki_img" && chmod +x "$chiaki_img"
              rm -rf "$chiaki_dir/squashfs-root"
            fi
          fi
          if chiaki_img_ok "$chiaki_img"; then
            if [ ! -x "$chiaki_dir/squashfs-root/AppRun" ]; then
              rm -rf "$chiaki_dir/squashfs-root"
              if ! out="$(cd "$chiaki_dir" && ./chiaki-ng.AppImage --appimage-extract 2>&1 >/dev/null)"; then
                fail "chiaki-ng: AppImage extraction failed: ${out##*$'\n'}"
              fi
            fi
            if [ -x "$chiaki_dir/squashfs-root/AppRun" ]; then
              printf '%s\n' "$chiaki_body" > "$chiaki_wrap" && chmod +x "$chiaki_wrap" \
                && ok "chiaki-ng $OHMAGUB_CHIAKI_VERSION installed -> ~/.local/bin/chiaki-ng"
            fi
          fi
        fi
      fi
      ;;
    *) warn "no installer for app '$1'" ;;
  esac
}

for app in "${OHMAGUB_DESKTOP_APPS[@]}"; do install_app "$app"; done

# --- fonts (setup.sh install_fonts) ----------------------------------------
step "fonts"
apt_install fonts-firacode fonts-noto-color-emoji fonts-noto-mono fonts-font-awesome fontconfig
# Capture instead of piping into `grep -q`: grep exits at the first match, the
# resulting SIGPIPE makes fc-list exit 141, and under `set -o pipefail` that
# turns the whole check into a false "missing" every single run.
have_nerd_font() { case " $(fc-list 2>/dev/null || true) " in *"FiraCode Nerd Font"*) return 0 ;; *) return 1 ;; esac; }

if have_nerd_font; then
  ok "FiraCode Nerd Font present"
else
  step "FiraCode Nerd Font"
  # XDG font dir; ~/.fonts still works but fontconfig 2.15 treats it as legacy.
  fontdir="$HOME/.local/share/fonts"
  tmp="$(mktemp -d)"
  if ! out="$(curl -fsSL -S -o "$tmp/FiraCode.zip" "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/FiraCode.zip" 2>&1)"; then
    fail "FiraCode Nerd Font: download failed: ${out##*$'\n'}"
  elif ! has unzip; then
    fail "FiraCode Nerd Font: unzip missing — run phase 00 first"
  elif ! unzip_out="$(unzip -o "$tmp/FiraCode.zip" -d "$tmp/FiraCode" 2>&1)"; then
    fail "FiraCode Nerd Font: unzip failed — ${unzip_out##*$'\n'}"
  else
    mkdir -p "$fontdir"
    # v3 asset names are FiraCodeNerdFont*-*.ttf; older ones were FiraCode*.ttf.
    mapfile -d '' faces < <(find "$tmp/FiraCode" -type f -iname 'Fira*.tt[fc]' ! -iname '*windows*' -print0)
    [ "${#faces[@]}" -gt 0 ] && cp -f "${faces[@]}" "$fontdir/"
    # Scope the rebuild to the dir we just wrote. A bare `fc-cache -f` walks the
    # system dirs too and fails with "/usr/share/fonts/truetype: failed to write
    # cache" as an unprivileged user — those caches belong to root and are
    # maintained by the fontconfig apt trigger. Keep the guard regardless: this
    # must never abort the phase, and never be silenced.
    if ! fc_out="$(fc-cache -f "$fontdir" 2>&1)"; then
      warn "fc-cache reported a problem (fonts may still be fine): ${fc_out##*$'\n'}"
    fi
    if [ "${#faces[@]}" -eq 0 ]; then
      fail "FiraCode Nerd Font: no Fira*.ttf inside the zip — asset layout changed upstream"
    elif have_nerd_font; then
      ok "FiraCode Nerd Font installed (${#faces[@]} faces -> $fontdir)"
    else
      fail "FiraCode Nerd Font: copied ${#faces[@]} faces to $fontdir but fontconfig can't see them yet"
    fi
  fi
  rm -rf "$tmp"
fi

phase_done apps
