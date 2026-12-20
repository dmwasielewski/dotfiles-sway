#!/bin/bash
set -e

DOTFILES="$HOME/dotfiles-sway"
if [[ -f "$DOTFILES/scripts/lib-install.sh" ]]; then
    source "$DOTFILES/scripts/lib-install.sh"
    setup_logging "packages.sh"
    require_sudo_session
fi

# Run this once after fresh install, then reboot
echo "==> Layering system packages (reboot required after)..."

# mako        - notification daemon
# libva-utils - VA-API hardware acceleration tools
# clipman     - clipboard history manager
# distrobox   - Ubuntu container support
# unzip       - convenience for font installation (setup.sh falls back to python3 -m zipfile if absent)
# qemu-kvm    - KVM virtualisation engine
# libvirt     - virtualisation management daemon
# libvirt-daemon-config-network - default NAT network for VMs
# virt-manager  - GUI VM manager
# virt-viewer   - VM display viewer
# virt-install  - CLI VM creation tool
# bridge-utils  - network bridging for VMs
# wtype       - Wayland keyboard input injection (used by voice typing)
# alsa-utils  - arecord audio recording (used by voice typing)
# neovim      - modern text editor (Vim fork), available system-wide
# gitleaks    - secret scanner, enforced by the repo pre-push hook
# ripgrep/fd-find/fzf/wl-clipboard/python3-virtualenv/ShellCheck/libwebp-tools/nodejs/npm/make
#             - CLI dependencies used by Chris Titus Tech's Neovim config
# webkit2gtk4.1 - WebKitGTK runtime for Stirling PDF and Whispering Open (Tauri).
#             Whispering Open renders its whole UI
#             through it; without it the RPM-installed binary is a blank window.
#             Present in the Sway base image, but layered explicitly so the app
#             also works on minimal Fedora spins that lack it.
# ffmpegthumbnailer - yazi video-thumbnail previews (PDF previews use poppler-utils,
#             which is already in the Fedora base; yazi itself is NOT in Fedora repos
#             and is installed user-local via scripts/setup-yazi.sh, not here).
#             yazi previews images directly via foot's sixel support.
# age         - file encryption for the secrets vault's repo backup (vault.age).
#             cryptsetup (LUKS2 for the vault) is already in the base image.
# gcc/glibc-devel build Stirling's tiny app-scoped GTK clipboard compatibility shim.
# wl-mirror    - mirrors the laptop screen to HDMI (scripts/display-menu.sh).
PACKAGES="zstd less util-linux gcc glibc-devel mako libva-utils clipman distrobox unzip qemu-kvm libvirt libvirt-daemon-config-network virt-manager virt-viewer virt-install bridge-utils wtype alsa-utils neovim gitleaks ripgrep fd-find fzf wl-clipboard python3-virtualenv ShellCheck libwebp-tools nodejs npm make webkit2gtk4.1 ffmpegthumbnailer age tailscale wl-mirror"

# Configure the vendor repo before the single package-layering transaction.
run_step TAILSCALE_REPO_SETUP "Preparing Tailscale repository" \
    bash "$DOTFILES/scripts/setup-tailscale.sh" --repo-only

# tailscale: official host daemon and Linux tray (configured after reboot in P2).
# Intel GPU check
if lspci | grep -qi "Intel.*Graphics"; then
    echo "==> Intel GPU detected - adding intel-media-driver"
    PACKAGES="$PACKAGES intel-media-driver"
fi

# Filter out packages rpm-ostree would refuse. Two distinct states count as
# "nothing to do", and checking only the first is a real bug:
#   installed  — present in the BOOTED rpm database, what `rpm -q` sees
#   requested  — layered into a deployment that has not been booted yet
# A package in the second state is invisible to `rpm -q`, so it was passed to
# `rpm-ostree install`, which aborts the ENTIRE transaction with
# "Package/capability 'mako' is already requested". Any interrupted layering
# leaves packages in exactly that state, so re-running packages.sh — which is
# what resuming phase 1 does — could never succeed (observed 2026-08-19 in the
# test VM, after an earlier run was killed mid-download).
REQUESTED="$(rpm-ostree status --json 2>/dev/null | python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
names = set()
for dep in data.get("deployments", []):
    for key in ("requested-packages", "packages"):
        names.update(dep.get(key) or [])
print(" ".join(sorted(names)))
' 2>/dev/null || true)"

MISSING=()
for pkg in $PACKAGES; do
    if rpm -q "$pkg" &>/dev/null 2>&1; then
        echo "==> $pkg already installed — skipping"
    elif [[ " $REQUESTED " == *" $pkg "* ]]; then
        echo "==> $pkg already requested (pending reboot) — skipping"
    else
        MISSING+=("$pkg")
    fi
done

if [ ${#MISSING[@]} -eq 0 ]; then
    echo "==> All packages already installed — nothing to do."
else
    echo "==> Installing new packages: ${MISSING[*]}"
    sudo rpm-ostree install "${MISSING[@]}"
fi

# AMD GPU check
if lspci | grep -qi "AMD\|ATI"; then
    echo "==> AMD GPU detected - mesa-va-drivers should already be present"
    echo "==> If video is not smooth after reboot, run: vainfo"
fi

# Check for nomodeset (breaks AMD GPU)
if rpm-ostree kargs | grep -q "nomodeset"; then
    echo "==> WARNING: nomodeset detected - removing it (breaks AMD GPU acceleration)"
    sudo rpm-ostree kargs --delete=nomodeset
fi

# Verify hardware acceleration
echo "==> Verifying hardware acceleration..."
if ls /dev/dri/renderD128 &>/dev/null; then
    echo "==> render node found - hardware acceleration available"
else
    echo "==> WARNING: /dev/dri/renderD128 missing - check GPU drivers"
fi

# Firewall
echo "==> Configuring firewall..."
if sudo firewall-cmd --permanent --query-service=dhcpv6-client >/dev/null 2>&1; then
    sudo firewall-cmd --remove-service=dhcpv6-client --permanent
else
    echo "==> dhcpv6-client already absent from the permanent firewall config — skipping"
fi
sudo firewall-cmd --reload

# NordVPN CLI
bash "$DOTFILES/scripts/setup-nordvpn.sh"

# AdGuard for Linux CLI
bash "$DOTFILES/scripts/setup-adguard.sh"

# ChatGPT desktop app (ChatGPT + ChatGPT Work + Codex in one window).
# Non-blocking on purpose, unlike the two above: this pulls 420 MB from a third
# party whose Linux build is still labelled preview. A fresh unattended install
# must not be lost because that CDN is having a bad day — the failure lands in
# the install-state summary and verify.sh reports it, same as whispering-open.
if declare -F run_step_warn >/dev/null 2>&1; then
    run_step_warn "CHATGPT_SETUP" "Setting up the ChatGPT desktop app" \
        bash "$DOTFILES/scripts/setup-chatgpt.sh"
else
    bash "$DOTFILES/scripts/setup-chatgpt.sh" \
        || echo "==> WARNING: ChatGPT desktop setup failed — continuing"
fi

echo "==> Done. Please reboot: systemctl reboot"
print_state_summary
