#!/usr/bin/env bash
#
# ohmagub phase: dev — Docker, Kubernetes stack, GitHub CLI, gcloud, AI CLIs.
# k8s install preference: bin > apt > direct binary.

set -euo pipefail
OHMAGUB_PATH="${OHMAGUB_PATH:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
source "$OHMAGUB_PATH/lib/helpers.sh"
source "$OHMAGUB_PATH/config.sh"

log "Phase: dev"
ensure_sudo
export PATH="$HOME/go/bin:$HOME/.local/bin:$PATH"

# ---------------------------------------------------------------------------
# Docker (official convenience script) + group + enable
# ---------------------------------------------------------------------------
if [ "${OHMAGUB_INSTALL_DOCKER:-1}" = "1" ]; then
  if ! has docker; then
    step "installing Docker (get.docker.com)"
    curl -fsSL https://get.docker.com | sudo sh
  else
    ok "docker present"
  fi
  # Add the invoking user to the docker group (idempotent; -aG is a no-op if
  # already a member). Takes effect on next login.
  sudo groupadd -f docker
  sudo usermod -aG docker "$(whoami)"
  warn "added $(whoami) to the docker group — log out/in to use docker without sudo"
  sudo systemctl enable --now docker >/dev/null 2>&1 || true
fi

# ---------------------------------------------------------------------------
# Kubernetes stack (bin > apt > direct)
# ---------------------------------------------------------------------------
bin_try() {
  has bin || return 1
  # Interactive picker when opted in AND stdin is a real terminal; otherwise
  # auto-select quietly (works unattended / under curl|bash where there's no TTY).
  if [ "${OHMAGUB_BIN_INTERACTIVE:-0}" = "1" ] && [ -t 0 ]; then
    echo "  (bin: pick the asset for $1)"
    bin install "$1"
  else
    bin install "$1" >/dev/null 2>&1
  fi
}
want() { case " ${OHMAGUB_K8S_TOOLS[*]} " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

# kubectl — apt (pkgs.k8s.io), minor auto-detected from the stable channel.
if want kubectl && ! has kubectl; then
  minor="v$(curl -fsSL https://dl.k8s.io/release/stable.txt | sed 's/^v//' | cut -d. -f1-2)"
  step "adding kubernetes apt repo ($minor)"
  sudo mkdir -p /etc/apt/keyrings
  fetch "https://pkgs.k8s.io/core:/stable:/${minor}/deb/Release.key" /tmp/k8s.key
  sudo gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg < /tmp/k8s.key && rm -f /tmp/k8s.key
  echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${minor}/deb/ /" \
    | sudo tee /etc/apt/sources.list.d/kubernetes.list >/dev/null
  apt_dirty; apt_install kubectl
  ok "kubectl installed ($minor)"
fi

# helm — bin, fallback to get-helm-3.
if want helm && ! has helm; then
  bin_try github.com/helm/helm \
    || { out="$({ curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash; } 2>&1)" \
         || fail "helm install failed: ${out##*$'\n'}"; }
  has helm && ok "helm installed"
fi

# kubectx — bin, then the raw script (no API).
if want kubectx && ! has kubectx; then
  bin_try github.com/ahmetb/kubectx \
    || install_bin https://raw.githubusercontent.com/ahmetb/kubectx/master/kubectx kubectx \
    || true
  has kubectx && ok "kubectx installed" || fail "kubectx install failed"
fi

# kubens — direct raw script (bin installs only one binary from the kubectx repo).
if want kubens && ! has kubens; then
  install_bin https://raw.githubusercontent.com/ahmetb/kubectx/master/kubens kubens \
    && ok "kubens installed" || fail "kubens install failed"
fi

# k9s — bin, then the official .deb (bin can't pick among k9s's apk/deb/rpm/
# tar.gz assets; the .deb name has no version so latest/download needs no API).
if want k9s && ! has k9s; then
  bin_try github.com/derailed/k9s \
    || install_deb "https://github.com/derailed/k9s/releases/latest/download/k9s_linux_$(gh_arch).deb" \
    || true
  has k9s && ok "k9s installed" || fail "k9s install failed (bin + .deb)"
fi

# kind — bin, then the direct binary (latest/download, no API — dodges rate limits).
if want kind && ! has kind; then
  bin_try github.com/kubernetes-sigs/kind \
    || install_bin "https://github.com/kubernetes-sigs/kind/releases/latest/download/kind-linux-$(gh_arch)" kind \
    || true
  has kind && ok "kind installed" || fail "kind install failed (bin + direct)"
fi

# ---------------------------------------------------------------------------
# GitHub CLI + extensions
# ---------------------------------------------------------------------------
if ! has gh; then
  step "adding GitHub CLI apt repo"
  sudo mkdir -p /etc/apt/keyrings
  fetch https://cli.github.com/packages/githubcli-archive-keyring.gpg /tmp/gh.gpg
  sudo install -m 0644 /tmp/gh.gpg /etc/apt/keyrings/githubcli-archive-keyring.gpg && rm -f /tmp/gh.gpg
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
    | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
  apt_dirty; apt_install gh
fi
for ext in "${OHMAGUB_GH_EXTENSIONS[@]}"; do
  step "gh extension: $ext"
  GIT_CONFIG_GLOBAL=/dev/null gh extension install "$ext" >/dev/null 2>&1 || warn "  $ext skipped (needs 'gh auth login' or already installed)"
done

# ---------------------------------------------------------------------------
# Google Cloud SDK (gated)
# ---------------------------------------------------------------------------
if [ "${OHMAGUB_INSTALL_GCLOUD:-1}" = "1" ] && ! has gcloud; then
  step "adding google-cloud-sdk apt repo"
  sudo mkdir -p /etc/apt/keyrings
  fetch https://packages.cloud.google.com/apt/doc/apt-key.gpg /tmp/gcloud.gpg
  sudo gpg --dearmor -o /etc/apt/keyrings/cloud.google.gpg < /tmp/gcloud.gpg 2>/dev/null || sudo cp /tmp/gcloud.gpg /etc/apt/keyrings/cloud.google.gpg
  rm -f /tmp/gcloud.gpg
  echo "deb [signed-by=/etc/apt/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" \
    | sudo tee /etc/apt/sources.list.d/google-cloud-sdk.list >/dev/null
  apt_dirty; apt_install google-cloud-cli && ok "gcloud installed"
fi

# ---------------------------------------------------------------------------
# Claude Code — native installer (no npm needed) -> ~/.local/bin/claude
# ---------------------------------------------------------------------------
if [ "${OHMAGUB_INSTALL_CLAUDE_CODE:-1}" = "1" ]; then
  if [ ! -x "$HOME/.local/bin/claude" ]; then
    step "installing Claude Code (native)"
    if out="$({ curl -fsSL https://claude.ai/install.sh | bash; } 2>&1)"; then ok "Claude Code installed"
    else fail "Claude Code install failed: ${out##*$'\n'}"; fi
  else
    ok "claude present"
  fi
  # A stale npm-global copy can shadow the native one.
  [ "$(command -v claude 2>/dev/null)" = "$HOME/.local/bin/claude" ] \
    || { has claude && warn "another claude ($(command -v claude)) is on PATH; put ~/.local/bin first"; } || true
fi

# ---------------------------------------------------------------------------
# AWS CLI v2 (official installer -> /usr/local/aws-cli, /usr/local/bin/aws)
# ---------------------------------------------------------------------------
if [ "${OHMAGUB_INSTALL_AWS:-1}" = "1" ] && ! has aws; then
  step "installing AWS CLI v2"
  tmp="$(mktemp -d)"
  ( cd "$tmp" \
    && fetch "https://awscli.amazonaws.com/awscli-exe-linux-$(uname -m).zip" awscli.zip \
    && unzip -q awscli.zip && sudo ./aws/install >/dev/null ) \
    && ok "AWS CLI installed" || fail "AWS CLI install failed"
  rm -rf "$tmp"
fi

# ---------------------------------------------------------------------------
# terraform (HashiCorp apt repo)
# ---------------------------------------------------------------------------
if [ "${OHMAGUB_INSTALL_TERRAFORM:-1}" = "1" ] && ! has terraform; then
  step "adding HashiCorp apt repo"
  # A dist missing from the repo would make `apt update` fail and abort the
  # phase, so fall back to noble when this release's codename isn't published.
  cn="$(. /etc/os-release && echo "${VERSION_CODENAME:-noble}")"
  curl -fsI -o /dev/null "https://apt.releases.hashicorp.com/dists/$cn/Release" || cn=noble
  ks=/usr/share/keyrings/hashicorp-archive-keyring.gpg
  if curl -fsSL https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor --yes -o "$ks"; then
    echo "deb [arch=$(dpkg --print-architecture) signed-by=$ks] https://apt.releases.hashicorp.com $cn main" \
      | sudo tee /etc/apt/sources.list.d/hashicorp.list >/dev/null
    apt_dirty; apt_install terraform && ok "terraform installed"
  else
    fail "terraform: couldn't fetch HashiCorp key"
  fi
fi

# ---------------------------------------------------------------------------
# rtk (rtk-ai/rtk) -> /usr/local/bin/rtk. Version-less latest/download URL: no
# API. Only musl x86_64 and gnu aarch64 assets exist.
# ---------------------------------------------------------------------------
if [ "${OHMAGUB_INSTALL_RTK:-1}" = "1" ] && ! has rtk; then
  step "installing rtk"
  case "$(uname -m)" in aarch64) tgt=aarch64-unknown-linux-gnu ;; *) tgt=x86_64-unknown-linux-musl ;; esac
  tmp="$(mktemp -d)"
  fetch "https://github.com/rtk-ai/rtk/releases/latest/download/rtk-$tgt.tar.gz" "$tmp/rtk.tgz" \
    && tar -xzf "$tmp/rtk.tgz" -C "$tmp" rtk && sudo install -m 0755 "$tmp/rtk" /usr/local/bin/rtk \
    && ok "rtk installed" || fail "rtk install failed"
  rm -rf "$tmp"
fi

# ---------------------------------------------------------------------------
# Codex CLI (npm global — needs Node from phase 40)
# ---------------------------------------------------------------------------
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"
if [ "${OHMAGUB_INSTALL_CODEX:-1}" = "1" ] && ! has codex; then
  if has npm; then
    step "npm i -g @openai/codex"
    if out="$(npm install -g @openai/codex 2>&1)"; then ok "Codex CLI installed"
    else fail "Codex CLI install failed: ${out##*$'\n'}"; fi
  else
    fail "npm not found (run phase 40 first) — Codex CLI not installed"
  fi
fi

phase_done dev
