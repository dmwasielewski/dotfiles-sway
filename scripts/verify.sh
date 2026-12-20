#!/bin/bash
# verify.sh — post-install verification checklist
# Run at any time to see what's installed, what's missing, and how to fix it.
# Works from inside the selected toolbox or directly on the host.

set -euo pipefail

STATE_FILE="$HOME/.dotfiles-install-state"
LOG_FILE="${DOTFILES_LOG_FILE:-$HOME/.dotfiles-install.log}"
DOTFILES="${DOTFILES:-$HOME/dotfiles-sway}"
TOOLBOX_CONTAINER="${TOOLBOX_CONTAINER:-damianf}"
UBUNTU_DEV_CONTAINER="${UBUNTU_DEV_CONTAINER:-damianu}"
DISTROBOX_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/distrobox"

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

PASS=0
PENDING=0
PENDINGS=()
PENDING_FIXES=()
FAIL=0
WARN=0
declare -a FAILURES=()
declare -a FIXES=()

pass()    { echo -e "  ${GREEN}✓${NC}  $1"; ((PASS+=1)); }
fail()    { echo -e "  ${RED}✗${NC}  $1"; ((FAIL+=1)); FAILURES+=("$1"); FIXES+=("${2:-}"); }
warn()    { echo -e "  ${YELLOW}⚠${NC}  $1"; ((WARN+=1)); }
# A third verdict, distinct from pass/fail. Some things the install genuinely
# cannot finish by itself: a group membership needs a fresh login, a VPN needs
# the user's credentials. Reporting those as failures makes a correct unattended
# install report failure forever — the orchestrator's phase 2 ends in
# `verify.sh --profile post-reboot`, so whatever this calls a failure, the whole
# install calls a failure. "Waiting for you" is not "broken".
pending() { echo -e "  ${CYAN}◔${NC}  $1"; ((PENDING+=1)); PENDINGS+=("$1"); PENDING_FIXES+=("${2:-}"); }
section() { echo -e "\n${BOLD}${BLUE}━━━ $1 ━━━${NC}"; }

PROFILE="full"
for arg in "$@"; do
    case "$arg" in
        --profile=*) PROFILE="${arg#*=}" ;;
        --profile)   PROFILE="__next__" ;;
        *) [[ "$PROFILE" == "__next__" ]] && PROFILE="$arg" ;;
    esac
done
case "$PROFILE" in phase1|post-reboot|full) ;; *) echo "unknown profile: $PROFILE" >&2; exit 2 ;; esac

# Which section groups run in each profile.
profile_includes() { # $1 profile, $2 section
    case "$1" in
        phase1)      [[ "$2" == base ]] ;;
        post-reboot) [[ "$2" == base || "$2" == kvm || "$2" == containers ]] ;;
        full)        return 0 ;;
        *)           return 1 ;;
    esac
}

# Allow sourcing (tests) to load functions without executing the checks.
(return 0 2>/dev/null) && return 0

# Detect if running inside a toolbox container
IN_TOOLBOX=false
[[ -f /run/.toolboxenv ]] && IN_TOOLBOX=true

host() {
    if $IN_TOOLBOX; then
        flatpak-spawn --host "$@" 2>/dev/null
    else
        "$@" 2>/dev/null
    fi
}

rpm_installed()    { host rpm -q "$1" &>/dev/null; }
flatpak_installed(){ host flatpak list --app 2>/dev/null | grep -q "$1"; }
symlink_ok()       { [[ -L "$1" ]] && [[ -e "$1" ]]; }

mkdir -p "$DISTROBOX_CACHE_DIR"

# ─────────────────────────────────────────────────────────────────────────
echo ""
echo -e "${BOLD}${CYAN}╔══════════════════════════════════════════╗${NC}"
echo -e "${BOLD}${CYAN}║   dotfiles-sway — install verification   ║${NC}"
echo -e "${BOLD}${CYAN}╚══════════════════════════════════════════╝${NC}"
echo -e "  $(date '+%Y-%m-%d %H:%M')"

# ── Install state from state file ────────────────────────────────────────
if [[ -f "$STATE_FILE" ]]; then
    section "Install state (from $STATE_FILE)"
    while IFS='=' read -r key val; do
        case "$val" in
            done)    echo -e "  ${GREEN}✓${NC}  $key" ;;
            failed)  echo -e "  ${RED}✗${NC}  $key" ;;
            pending) echo -e "  ${YELLOW}…${NC}  $key (pending)" ;;
            skipped) echo -e "  ${YELLOW}⚠${NC}  $key (skipped)" ;;
        esac
    done < "$STATE_FILE"
else
    section "Install state"
    echo -e "  ${YELLOW}⚠${NC}  No state file found ($STATE_FILE)"
    echo -e "      Run bootstrap.sh to start installation."
fi

section "Install log"
if [[ -f "$LOG_FILE" ]]; then
    LOG_SIZE=$(du -h "$LOG_FILE" 2>/dev/null | awk '{print $1}')
    LOG_MTIME=$(date -r "$LOG_FILE" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo "unknown")
    pass "Install log exists ($LOG_FILE, $LOG_SIZE, updated $LOG_MTIME)"
else
    warn "Install log not found ($LOG_FILE) — it will be created by bootstrap.sh or setup scripts"
fi

# The unattended install grants this user passwordless sudo for the
# provisioning window and removes it in P3 (BACKLOG #16). The file itself is
# unreadable here (/etc/sudoers.d is 0750 root), so test the effect: once the
# install recorded completion, sudo should ask for a password again (`-k` ignores
# a cached password from a recent sudo, so only a NOPASSWD rule passes). A warning,
# not a failure: the disposable VM's kickstart grants NOPASSWD on purpose.
section "Provisioning sudo"
if grep -q '^INSTALL_COMPLETE=.' "$STATE_FILE" 2>/dev/null && sudo -k -n true 2>/dev/null; then
    warn "Passwordless sudo is still active after the install completed — if not intended: sudo rm /etc/sudoers.d/10-dotfiles-provisioning"
else
    pass "No leftover provisioning sudo after a completed install"
fi

# ── 1. Config symlinks ───────────────────────────────────────────────────
section "1. Config symlinks"

check_symlink() {
    local label="$1" target="$2"
    if symlink_ok "$target"; then
        pass "$label"
    else
        fail "$label missing ($target)" "bash ~/dotfiles-sway/setup.sh"
    fi
}

if bash "$DOTFILES/scripts/setup-login-appearance.sh" --check; then
    pass "SDDM and swaylock use the managed login wallpaper"
else
    fail "Login/lock appearance incomplete" "bash ~/dotfiles-sway/scripts/setup-login-appearance.sh"
fi

if [[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/home-network.json" ]]; then
    if python3 "$DOTFILES/scripts/home-network.py" check >/dev/null &&
       systemctl --user is-enabled --quiet home-network.service &&
       systemctl --user is-active --quiet home-network.service; then
        pass "Opt-in home network automation enabled and running"
    else
        fail "Home network automation needs attention" "bash ~/dotfiles-sway/scripts/setup-home-network.sh; journalctl --user -u home-network.service"
    fi
else
    pass "Home network automation not opted in"
fi

check_symlink "sway/config"                    "$HOME/.config/sway/config"
check_symlink "sway/config.d/90-swayidle.conf" "$HOME/.config/sway/config.d/90-swayidle.conf"
check_symlink "waybar/config"        "$HOME/.config/waybar/config"
check_symlink "waybar/style.css"     "$HOME/.config/waybar/style.css"
check_symlink "foot/foot.ini"        "$HOME/.config/foot/foot.ini"
check_symlink "mako/config"          "$HOME/.config/mako/config"
check_symlink ".bashrc"              "$HOME/.bashrc"
check_symlink "claude/settings.json" "$HOME/.claude/settings.json"
check_symlink "whispering-open.desktop" "$HOME/.local/share/applications/whispering-open.desktop"
check_symlink "nvim Chris Titus Tech config" "$HOME/.config/nvim"
check_symlink "power-menu"                 "$HOME/.local/bin/power-menu"
check_symlink "deepseek"                   "$HOME/.local/bin/deepseek"
check_symlink "deepseek-tui"               "$HOME/.local/bin/deepseek-tui"
check_symlink "adguard-waybar"             "$HOME/.local/bin/adguard-waybar"
check_symlink "onedrive-waybar" "$HOME/.local/bin/onedrive-waybar"
check_symlink "nordvpn-waybar"             "$HOME/.local/bin/nordvpn-waybar"
check_symlink "nordvpn-whitelist-domain"   "$HOME/.local/bin/nordvpn-whitelist-domain"
check_symlink "updates-waybar"             "$HOME/.local/bin/updates-waybar"
check_symlink "updates-do"                 "$HOME/.local/bin/updates-do"
check_symlink "updates-menu"               "$HOME/.local/bin/updates-menu"
for helper in updates-display.py updates-os-details.py; do
    if [[ -x "$DOTFILES/scripts/$helper" ]]; then pass "$helper available"
    else fail "$helper missing" "Restore the updater scripts from Git"; fi
done
for cmd in flock less zstd; do
    if host sh -c "command -v $cmd" >/dev/null; then pass "Updater dependency $cmd"
    else fail "Updater dependency $cmd missing" "Run packages.sh and boot the new deployment"; fi
done
if grep -q 'updates-waybar --refresh' "$DOTFILES/waybar/config" &&
   grep -q 'updates-do --history' "$DOTFILES/waybar/config"; then
    pass "Waybar refresh and history actions"
else
    fail "Waybar updater bindings missing" "Restore waybar/config from Git"
fi
# The update menu pipes this into dnf containers after a signature failure
# (vendor signing-key rotation). Missing = that recovery silently never runs.
if [[ -x "$DOTFILES/scripts/container-key-refresh.sh" ]]; then
    pass "container signing-key refresh helper present"
else
    fail "container signing-key refresh helper missing or not executable" "chmod +x $DOTFILES/scripts/container-key-refresh.sh"
fi
check_symlink "damianf entry shortcut"     "$HOME/.local/bin/damianf"
check_symlink "damianu entry shortcut"     "$HOME/.local/bin/damianu"
check_symlink "bat cross-distro wrapper"   "$HOME/.local/bin/bat"
check_symlink "fd cross-distro wrapper"    "$HOME/.local/bin/fd"
check_symlink "rg system wrapper"          "$HOME/.local/bin/rg"
check_symlink "environment.d/locale.conf"  "$HOME/.config/environment.d/locale.conf"

# Verify the installed Sway layout as well as the package/symlink checks.
section "1a. Personal Windows workspace"
SWAY_CONFIG="$HOME/.config/sway/config"
VM_LAYOUT_OK=true
for rule in \
    'exec ~/dotfiles-sway/scripts/launch-win11edu-damian.sh --no-start' \
    'assign [app_id="(?i)^virt-manager$" title="^win11edu-damian on "] workspace number 6' \
    'assign [class="(?i)^virt-manager$" title="^win11edu-damian on "] workspace number 6' \
    'for_window [app_id="(?i)^virt-manager$" title="^win11edu-damian on "] move container to workspace number 6' \
    'for_window [class="(?i)^virt-manager$" title="^win11edu-damian on "] move container to workspace number 6'; do
    if ! grep -Fxq "$rule" "$SWAY_CONFIG"; then
        VM_LAYOUT_OK=false
    fi
done
if $VM_LAYOUT_OK; then
    pass "Windows console at login (no auto-start) and workspace 6 routing"
else
    fail "Windows VM workspace 6 configuration missing" "Update ~/dotfiles-sway and run bash ~/dotfiles-sway/setup.sh"
fi
if grep -Fxq '"$HOME/dotfiles-sway/scripts/launch-win11edu-damian.sh" --no-start &' "$DOTFILES/scripts/autostart.sh"; then
    pass "Windows VM manual autostart shortcut"
else
    fail "Windows VM missing from autostart.sh" "Update ~/dotfiles-sway"
fi

if [[ -x "$DOTFILES/scripts/launch-win11edu-damian.sh" ]]; then
    pass "Personal Windows VM launcher executable"
else
    fail "Personal Windows VM launcher missing or not executable" "bash ~/dotfiles-sway/setup.sh"
fi

if grep -Fq 'exec virt-manager --connect "$URI" --show-domain-console "$VM"' "$DOTFILES/scripts/launch-win11edu-damian.sh"; then
    pass "Personal Windows uses the shared virt-manager console"
else
    fail "Personal Windows console launcher missing" "Update ~/dotfiles-sway/scripts/launch-win11edu-damian.sh"
fi

# VM manager routing is separate from the personal Windows console.
VM_MANAGERS_OK=true
for rule in \
    'assign [app_id="(?i)^virt-manager$"] workspace number 7' \
    'assign [class="(?i)^virt-manager$"] workspace number 7' \
    'assign [app_id="(?i)^(org\.virtualbox\.VirtualBox|VirtualBox.*)$"] workspace number 7' \
    'assign [class="(?i)^VirtualBox.*$"] workspace number 7'; do
    if ! grep -Fxq "$rule" "$SWAY_CONFIG"; then
        VM_MANAGERS_OK=false
    fi
done
if $VM_MANAGERS_OK; then
    pass "VM managers routed to workspace 7"
else
    fail "VM manager workspace 7 routing missing" "Update ~/dotfiles-sway and run bash ~/dotfiles-sway/setup.sh"
fi
if grep -Eq '^[[:space:]]*(exec(_always)?[[:space:]]+)?(virt-manager|[Vv]irtual[Bb]ox)([[:space:]]|$)' \
    "$SWAY_CONFIG" "$DOTFILES/scripts/autostart.sh"; then
    fail "VM manager starts automatically" "Keep VM managers manual; only launch the personal Windows console at login"
else
    pass "VM managers launch manually only"
fi

# AI desktop apps: ChatGPT on ws4 (XWayland class + app_id), Claude on ws5.
section "1a2. AI desktop workspaces"
AI_LAYOUT_OK=true
for rule in \
    'exec chatgpt' \
    'exec ~/.local/bin/claude-desktop' \
    'assign [class="(?i)^chatgpt$"] workspace number 4' \
    'assign [app_id="(?i)^chatgpt$"] workspace number 4' \
    'assign [app_id="^com\.anthropic\.Claude$"] workspace number 5'; do
    if ! grep -Fxq "$rule" "$SWAY_CONFIG"; then
        AI_LAYOUT_OK=false
    fi
done
if $AI_LAYOUT_OK; then
    pass "ChatGPT ws4 and Claude Desktop ws5 startup and routing"
else
    fail "AI desktop workspace configuration missing" "Update ~/dotfiles-sway and run bash ~/dotfiles-sway/setup.sh"
fi
if grep -Fxq '"$HOME/.local/bin/claude-desktop" &' "$DOTFILES/scripts/autostart.sh"; then
    pass "Claude Desktop in manual autostart shortcut"
else
    fail "Claude Desktop missing from autostart.sh" "Update ~/dotfiles-sway"
fi
# Obsidian is on demand now; a stale title rule would pull it onto ChatGPT's ws4.
if grep -Eq '^[[:space:]]*(exec .*[Oo]bsidian|assign .*[Oo]bsidian)' "$SWAY_CONFIG" "$DOTFILES/scripts/autostart.sh"; then
    fail "Obsidian still autostarted or routed to a workspace" "Remove the Obsidian exec/assign lines"
else
    pass "Obsidian launches on demand (no autostart, no workspace)"
fi

# ── 1a3. Battery charge limit (Waybar battery toggle) ─────────────────────
section "1a3. Battery charge limit"
BATT_FIX="bash ~/dotfiles-sway/scripts/setup-battery-charge-limit.sh"
if grep -Fq '"custom/battery",' "$DOTFILES/waybar/config"; then
    pass "Waybar uses the charge-limit battery module"
else
    fail "Waybar battery module is not custom/battery" "Update ~/dotfiles-sway/waybar/config"
fi
BATT_CHECK="$(bash "$DOTFILES/scripts/setup-battery-charge-limit.sh" --check 2>&1)" && BATT_RC=0 || BATT_RC=$?
if [[ "$BATT_CHECK" == *"not supported"* ]]; then
    pass "Battery charge limit not supported on this hardware — skipped"
elif [[ "$BATT_RC" -eq 0 ]]; then
    BATT_ATTR="$(ls /sys/class/power_supply/*/charge_control_end_threshold 2>/dev/null | head -1)"
    BATT_WANT="$(cat "${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/battery-charge-limit" 2>/dev/null || echo 80)"
    if [[ "$(cat "$BATT_ATTR" 2>/dev/null)" == "$BATT_WANT" ]]; then
        pass "Battery charge limit ${BATT_WANT}% applied, toggle works without sudo"
    else
        fail "Battery charge limit is $(cat "$BATT_ATTR" 2>/dev/null)%, saved choice is ${BATT_WANT}%" "$BATT_FIX"
    fi
else
    fail "Battery charge-limit toggle not installed ($(tr '\n' ';' <<< "$BATT_CHECK"))" "$BATT_FIX"
fi

# ── 1b. Whispering Open ───────────────────────────────────────────────────
section "1b. Whispering Open"

if [[ -x "$HOME/.local/bin/whispering-open" ]]; then
    pass "Whispering Open launcher binary"
    whisper_entry="${XDG_CONFIG_HOME:-$HOME/.config}/autostart/Whispering Open.desktop"
    if [[ -f "$whisper_entry.before-dotfiles" ]]; then
        fail "Whispering Open backup can start a second service" "bash $DOTFILES/scripts/setup-whispering-autostart.sh && systemctl --user daemon-reload"
    elif grep -q 'current-binary' "$whisper_entry" 2>/dev/null && ! grep -Eiq '^Hidden=true' "$whisper_entry"; then
        warn "Whispering Open uses legacy autostart — run scripts/setup-whispering-autostart.sh"
    fi
else
    warn "Whispering Open not installed yet — run: bash ~/dotfiles-sway/scripts/setup-whispering-open.sh"
fi

if [[ -f "$HOME/.local/opt/whispering-open/current-binary" ]]; then
    pass "Whispering Open install metadata"
else
    warn "Whispering Open install metadata missing — GitHub release may not have been downloaded yet"
fi


# ── 1a. Locale & 24h time format ───────────────────────────────────────────
section "1a. Locale & 24h time format"

if grep -q "import-environment LC_TIME" "$HOME/.config/sway/config" 2>/dev/null; then
    pass "sway config imports LC_TIME"
else
    fail "sway config missing LC_TIME import" "echo 'exec_always systemctl --user import-environment LC_TIME' >> ~/.config/sway/config"
fi

# Thunderbird's flatpak ID is variant-dependent (Flathub rebased the plain
# org.mozilla.Thunderbird to org.mozilla.thunderbird_esr), so discover whatever is
# installed instead of hardcoding it. Reused for the presence check further down.
# `|| true` is load-bearing: verify.sh runs under `set -euo pipefail`, and a grep
# that matches nothing exits 1, which pipefail propagates out of the command
# substitution and set -e turns into a silent abort of the WHOLE script. Since
# Flathub rebased the plain ID onto _esr, `grep -vi esr` matches nothing on this
# machine, so verify.sh stopped right here — after ~10% of its checks — and still
# looked like it had finished. Not finding an optional app is not an error.
TB_ID="$(host flatpak list --app --columns=application 2>/dev/null | grep -iE '^org\.mozilla\.thunderbird' | grep -vi esr | head -n1 || true)"
[[ -z "$TB_ID" ]] && TB_ID="$(host flatpak list --app --columns=application 2>/dev/null | grep -iE '^org\.mozilla\.thunderbird' | head -n1 || true)"

if [[ -n "$TB_ID" ]] && host flatpak override --user --show "$TB_ID" 2>/dev/null | grep -Fxq "LC_TIME=en_GB.UTF-8"; then
    pass "Thunderbird flatpak override LC_TIME  ($TB_ID)"
else
    warn "Thunderbird flatpak override LC_TIME=en_GB.UTF-8 missing for ${TB_ID:-the installed variant}"
fi

if [[ -f "$HOME/.config/environment.d/locale.conf" ]] && grep -q "LC_TIME=en_GB.UTF-8" "$HOME/.config/environment.d/locale.conf" 2>/dev/null; then
    pass "LC_TIME=en_GB.UTF-8 in environment.d/locale.conf"
else
    fail "LC_TIME not set in environment.d/locale.conf" "mkdir -p ~/.config/environment.d && echo LC_TIME=en_GB.UTF-8 > ~/.config/environment.d/locale.conf"
fi

# ── 2. System packages (rpm-ostree) ──────────────────────────────────────
section "2. System packages (rpm-ostree)"

HOST_PKGS=(
    "mako:notification daemon"
    "clipman:clipboard manager"
    "distrobox:Ubuntu container support"
    "unzip:required by setup.sh"
    "qemu-kvm:KVM virtualisation"
    "libvirt:virtualisation daemon"
    "virt-manager:VM GUI"
    "virt-viewer:VM display viewer"
    "virt-install:VM CLI creation"
    "bridge-utils:VM networking"
    "libva-utils:VA-API hardware acceleration"
    "gitleaks:secret scanner"
    "ripgrep:Neovim search dependency"
    "fd-find:Neovim file finder dependency"
    "fzf:Neovim fuzzy finder dependency"
    "wl-clipboard:Neovim Wayland clipboard integration"
    "python3-virtualenv:Neovim Python tooling dependency"
    "ShellCheck:Neovim shell linting dependency"
    "libwebp-tools:Neovim Markdown image paste conversion"
    "nodejs:Neovim Node-based tooling"
    "npm:Neovim Node package tooling"
    "make:Neovim build/tooling dependency"
)

for entry in "${HOST_PKGS[@]}"; do
    pkg="${entry%%:*}"
    desc="${entry##*:}"
    if [[ "$pkg" == "nodejs" ]] && host which node &>/dev/null 2>&1; then
        pass "$pkg  ($desc)"
    elif [[ "$pkg" == "npm" ]] && host which npm &>/dev/null 2>&1; then
        pass "$pkg  ($desc)"
    elif rpm_installed "$pkg"; then
        pass "$pkg  ($desc)"
    else
        fail "$pkg  MISSING ($desc)" "bash ~/dotfiles-sway/packages.sh && systemctl reboot"
    fi
done

if host lspci 2>/dev/null | grep -qi "Intel.*Graphics"; then
    if rpm_installed "intel-media-driver"; then
        pass "intel-media-driver  (Intel GPU)"
    else
        fail "intel-media-driver  MISSING (Intel GPU detected)" \
             "rpm-ostree install intel-media-driver && systemctl reboot"
    fi
fi

# ── 3. Flatpak apps ───────────────────────────────────────────────────────
section "3. Flatpak apps"

if host flatpak remotes 2>/dev/null | grep -q '^flathub'; then
    pass "Flathub remote"
else
    fail "Flathub remote missing" "flatpak remote-add --if-not-exists --user flathub https://flathub.org/repo/flathub.flatpakrepo"
fi

declare -A FLATPAKS=(
    ["com.visualstudio.code"]="VSCode"
    ["md.obsidian.Obsidian"]="Obsidian"
    ["org.libreoffice.LibreOffice"]="LibreOffice"
    ["com.bitwarden.desktop"]="Bitwarden"
    ["com.spotify.Client"]="Spotify"
    ["org.telegram.desktop"]="Telegram Desktop"
    ["com.obsproject.Studio"]="OBS Studio"
    ["io.mpv.Mpv"]="mpv"
    ["org.jdownloader.JDownloader"]="JDownloader"
    ["com.vixalien.sticky"]="Sticky"
    ["org.kde.kdenlive"]="Kdenlive"
    ["org.gnome.Calculator"]="GNOME Calculator"
    ["com.simplenote.Simplenote"]="Simplenote"
)

for id in "${!FLATPAKS[@]}"; do
    label="${FLATPAKS[$id]}"
    if flatpak_installed "$id"; then
        pass "$label  ($id)"
    else
        fail "$label  MISSING" "flatpak install -y --user flathub $id"
    fi
done

# Thunderbird checked separately — its ID is variant-dependent (discovered above).
if [[ -n "$TB_ID" ]]; then
    pass "Thunderbird  ($TB_ID)"
else
    fail "Thunderbird  MISSING" "flatpak install -y --user flathub org.mozilla.thunderbird_esr"
fi

# Native on-demand filesystem; authentication is a separate user step.
if profile_includes "$PROFILE" containers; then
    section "OneDrive files on demand (onedriver)"
    ONEDRIVER_FIX="bash ~/dotfiles-sway/scripts/setup-onedriver.sh"
    for binary in onedriver onedriver-launcher; do
        if host "$HOME/.local/bin/$binary" --version >/dev/null; then
            pass "$binary loads host libraries"
        else fail "$binary missing or cannot load" "$ONEDRIVER_FIX"; fi
    done
    for item in "$HOME/.local/bin/onedriver" "$HOME/.local/bin/onedriver-launcher" \
                "$HOME/.local/share/applications/onedriver-launcher.desktop" \
                "$HOME/.config/systemd/user/onedriver@.service" \
                "$HOME/.local/share/icons/hicolor/scalable/apps/onedriver.svg"; do
        if symlink_ok "$item"; then pass "Onedriver symlink: $item"
        else fail "Onedriver symlink missing: $item" "$ONEDRIVER_FIX"; fi
    done
    if [[ -s "$HOME/.local/share/dotfiles-updates/onedriver" ]]; then
        pass "Onedriver update manifest"
    else fail "Onedriver update manifest missing" "$ONEDRIVER_FIX"; fi
    if host podman container exists onedrive; then
        pass "Onedriver package extraction container"
    else fail "Onedriver package container missing (updates)" "$ONEDRIVER_FIX"; fi
    if host test -r /dev/fuse && host test -w /dev/fuse && host which fusermount3 >/dev/null; then
        pass "Host FUSE available"
    else fail "Host FUSE unavailable" "Check /dev/fuse and fusermount3 on the host"; fi
    if [[ -d "$HOME/OneDrive" ]]; then
        pass "Default on-demand mount directory exists"
    else fail "~/OneDrive mount directory missing" "$ONEDRIVER_FIX"; fi
    if host mountpoint -q "$HOME/OneDrive"; then
        pass "~/OneDrive is mounted (content transfers not tested)"
    else
        pending "Onedriver Microsoft login and mount" "Super+D → Onedriver → + → ~/OneDrive"
    fi
fi

section "Default folder opener"
if [[ "$(host xdg-mime query default inode/directory)" == thunar.desktop ]]; then
    pass "Thunar opens folders from desktop apps"
else
    fail "Default folder opener is not Thunar" "xdg-mime default thunar.desktop inode/directory"
fi

# ── 4. Fonts ──────────────────────────────────────────────────────────────
section "4. Fonts"

if ls "$HOME/.local/share/fonts/JetBrainsMono/"*.ttf &>/dev/null 2>&1; then
    pass "JetBrainsMono Nerd Font"
else
    fail "JetBrainsMono Nerd Font  MISSING" "bash ~/dotfiles-sway/setup.sh"
fi

if find "$HOME/.local/share/fonts/FontAwesome" -type f \( -name '*.otf' -o -name '*.ttf' \) 2>/dev/null | grep -q .; then
    pass "Font Awesome"
else
    warn "Font Awesome — check ~/.local/share/fonts/FontAwesome/"
fi

if profile_includes "$PROFILE" containers; then
# ── 5. Toolbox ────────────────────────────────────────────────────────────
section "5. Toolbox '$TOOLBOX_CONTAINER' (dev environment)"

if host toolbox list 2>/dev/null | grep -qw "$TOOLBOX_CONTAINER"; then
    pass "Toolbox '$TOOLBOX_CONTAINER' exists"

    # Probe ONCE and ask the container for everything it has, instead of running
    # `toolbox run` separately for every tool. Each invocation is another chance
    # for an infrastructure hiccup — a container mid-start, a busy host — to be
    # reported as a missing tool, and one call per tool multiplies that by the
    # number of tools. On 2026-08-19 the VM run reported bat, fd, sgpt and claude
    # missing from a container where they were present, with passes interleaved
    # between the failures; the files predated the check by half an hour. The
    # probe was flaky, not the install.
    TOOLBOX_TOOLS=""
    TOOLBOX_PROBE_OK=0
    if TOOLBOX_TOOLS="$(host toolbox run --container "$TOOLBOX_CONTAINER" bash -lc \
            'for t in "$@"; do command -v "$t" >/dev/null 2>&1 && printf "%s\n" "$t"; done' _ \
            node npm gh claude codex deepseek sgpt git nvim btop duf bat ncdu rg fzf fd \
            2>/dev/null)"; then
        TOOLBOX_PROBE_OK=1
    fi

    check_toolbox_tool() {
        local tool="$1" label="${2:-$1}"
        if [[ "$TOOLBOX_PROBE_OK" -ne 1 ]]; then
            # "I could not ask" is not "it is not there" — the distinction this
            # whole audit is about. Do not turn it into a failure.
            warn "$label — could not query toolbox '$TOOLBOX_CONTAINER'"
        elif grep -qx -- "$tool" <<<"$TOOLBOX_TOOLS"; then
            pass "$label"
        else
            fail "$label  MISSING in toolbox" "bash ~/dotfiles-sway/scripts/setup-damian-container.sh"
        fi
    }

    check_toolbox_tool "node"   "node (Node.js)"
    check_toolbox_tool "npm"    "npm"
    check_toolbox_tool "gh"     "gh (GitHub CLI)"
    check_toolbox_tool "claude" "claude (Claude Code)"
    check_toolbox_tool "codex"  "codex (OpenAI Codex CLI)"
    check_toolbox_tool "deepseek" "deepseek (DeepSeek TUI)"
    check_toolbox_tool "sgpt"   "sgpt (ShellGPT)"
    check_toolbox_tool "git"    "git"
    check_toolbox_tool "nvim"   "nvim (Neovim, from dnf)"
    check_toolbox_tool "btop"   "btop (process monitor)"
    check_toolbox_tool "duf"    "duf (disk usage overview)"
    check_toolbox_tool "bat"    "bat (pager with syntax highlighting)"
    check_toolbox_tool "ncdu"   "ncdu (interactive disk usage)"
    check_toolbox_tool "rg"     "rg (ripgrep search)"
    check_toolbox_tool "fzf"    "fzf (fuzzy finder)"
    check_toolbox_tool "fd"     "fd (file finder)"

    if host toolbox run --container "$TOOLBOX_CONTAINER" bash -c \
        'expected="$(readlink -f "$HOME/dotfiles-sway/scripts/deepseek-wrapper.sh")" && test "$(readlink -f ~/.local/bin/deepseek 2>/dev/null)" = "$expected" && test "$(readlink -f ~/.local/bin/deepseek-tui 2>/dev/null)" = "$expected" && test "$(readlink -f ~/.npm-global/bin/deepseek 2>/dev/null)" = "$expected" && test "$(readlink -f ~/.npm-global/bin/deepseek-tui 2>/dev/null)" = "$expected"' &>/dev/null 2>&1; then
        pass "DeepSeek TUI low-motion wrapper installed"
    else
        warn "DeepSeek TUI low-motion wrapper missing — rerun bash ~/dotfiles-sway/scripts/setup-damian-container.sh"
    fi

    if host toolbox run --container "$TOOLBOX_CONTAINER" bash -c \
        'PATH="$HOME/.npm-global/bin:$PATH" command -v markdownlint-cli2' &>/dev/null 2>&1; then
        pass "markdownlint-cli2 (Neovim Markdown linting)"
    else
        fail "markdownlint-cli2  MISSING in toolbox/global npm prefix" \
             "bash ~/dotfiles-sway/scripts/setup-damian-container.sh"
    fi

    # Plugins — check settings.json
    for plugin in superpowers code-simplifier context7; do
        if host toolbox run --container "$TOOLBOX_CONTAINER" bash -c \
            "grep -q '$plugin' ~/.claude/settings.json 2>/dev/null" 2>/dev/null; then
            pass "Claude plugin: $plugin"
        else
            fail "Claude plugin: $plugin  MISSING" \
                 "toolbox enter $TOOLBOX_CONTAINER → claude plugin install ${plugin}@claude-plugins-official --yes"
        fi
    done

    # API key
    if host toolbox run --container "$TOOLBOX_CONTAINER" bash -c \
        '[[ -n "${ANTHROPIC_API_KEY:-}" ]] || grep -q ANTHROPIC_API_KEY ~/.bashrc.d/ai-keys.bash 2>/dev/null || grep -q ANTHROPIC_API_KEY ~/.bashrc 2>/dev/null' 2>/dev/null; then
        pass "ANTHROPIC_API_KEY available"
    else
        warn "ANTHROPIC_API_KEY not found — put it in ~/.bashrc.d/ai-keys.bash for Claude Code"
    fi

    if host toolbox run --container "$TOOLBOX_CONTAINER" bash -c \
        'test -s ~/.config/shell_gpt/.sgptrc && ! grep -q "^OPENAI_API_KEY=missing-shellgpt-api-key$" ~/.config/shell_gpt/.sgptrc || [[ -n "${OPENAI_API_KEY:-}" ]] || [[ -n "${SHELLGPT_API_KEY:-}" ]] || [[ -n "${GEMINI_API_KEY:-}" ]] || test -s ~/.config/voice-type/gemini-api-key' 2>/dev/null; then
        pass "ShellGPT API config present"
    else
        warn "ShellGPT API config placeholder — provide ~/.config/voice-type/gemini-api-key, GEMINI_API_KEY, OPENAI_API_KEY/SHELLGPT_API_KEY, or a private env file before running setup-damian-container.sh"
    fi

    if host toolbox run --container "$TOOLBOX_CONTAINER" bash -c \
        'grep -q "^DEFAULT_MODEL=gemini/" ~/.config/shell_gpt/.sgptrc 2>/dev/null && { [[ -n "${GEMINI_API_KEY:-}" ]] || test -s ~/.config/voice-type/gemini-api-key || grep -q GEMINI_API_KEY ~/.bashrc.d/shellgpt-gemini.bash 2>/dev/null; }' 2>/dev/null; then
        pass "ShellGPT Gemini config shares voice typing key source"
    fi

    if host toolbox run --container "$TOOLBOX_CONTAINER" bash -c \
        'test -x ~/.local/bin/sgpt && grep -q "real_sgpt=" ~/.local/bin/sgpt 2>/dev/null && grep -q "SGPT_FALLBACK_MODEL" ~/.local/bin/sgpt 2>/dev/null && grep -q "gemini/gemini-2.5-flash-lite" ~/.local/bin/sgpt 2>/dev/null' 2>/dev/null; then
        pass "ShellGPT executable fallback configured"
    else
        warn "ShellGPT executable fallback not configured — rerun bash ~/dotfiles-sway/scripts/setup-damian-container.sh"
    fi

else
    fail "Toolbox '$TOOLBOX_CONTAINER'  NOT FOUND" "bash ~/dotfiles-sway/scripts/setup-damian-container.sh"
fi

# ── 5a. Ubuntu dev Distrobox ─────────────────────────────────────────────
section "5a. Distrobox '$UBUNTU_DEV_CONTAINER' (Ubuntu dev CLI parity)"

if host podman container exists "$UBUNTU_DEV_CONTAINER" 2>/dev/null; then
    pass "Distrobox '$UBUNTU_DEV_CONTAINER' exists"

    UBUNTU_DEV_VERSION=$(host distrobox enter --name "$UBUNTU_DEV_CONTAINER" -- bash -lc \
        '. /etc/os-release && printf "%s" "$VERSION_ID"' 2>/dev/null || echo "unknown")
    if [[ "$UBUNTU_DEV_VERSION" == "26.04" ]]; then
        pass "Ubuntu 26.04 in $UBUNTU_DEV_CONTAINER container"
    else
        fail "$UBUNTU_DEV_CONTAINER container is Ubuntu $UBUNTU_DEV_VERSION, expected 26.04" \
             "distrobox stop $UBUNTU_DEV_CONTAINER --yes && distrobox rm $UBUNTU_DEV_CONTAINER --force && bash ~/dotfiles-sway/scripts/setup-ubuntu-dev-container.sh"
    fi

    # One probe for the whole container — see the note on the toolbox check above.
    UBUNTU_TOOLS=""
    UBUNTU_PROBE_OK=0
    if UBUNTU_TOOLS="$(host distrobox enter --name "$UBUNTU_DEV_CONTAINER" -- bash -lc \
            'for t in "$@"; do command -v "$t" >/dev/null 2>&1 && printf "%s\n" "$t"; done' _ \
            node npm gh claude codex deepseek sgpt git nvim btop duf bat ncdu rg fzf fd \
            2>/dev/null)"; then
        UBUNTU_PROBE_OK=1
    fi

    check_ubuntu_dev_tool() {
        local tool="$1" label="${2:-$1}"
        if [[ "$UBUNTU_PROBE_OK" -ne 1 ]]; then
            warn "$label — could not query container '$UBUNTU_DEV_CONTAINER'"
        elif grep -qx -- "$tool" <<<"$UBUNTU_TOOLS"; then
            pass "$label"
        else
            # A miss here has been wrong before. On 2026-08-19 four tools were
            # reported MISSING in a container that had them, while six others in
            # the SAME batch probe passed and the install state recorded all ten
            # as installed; re-probing by hand found all four present. The
            # mechanism was never established, and two obvious stories do not
            # survive contact with the evidence: a cold-container repro on the
            # host (2026-09-02) did not reproduce it, and "~/.local/bin missing
            # from PATH" cannot explain it either — `rg` lives in that same
            # directory and passed.
            #
            # So re-probe the single tool before calling it missing, and when the
            # second probe disagrees with the first, say so instead of quietly
            # passing. This keeps an unattended install from failing on a ghost
            # while making the ghost visible for the first time — a silent retry
            # would have destroyed the only evidence there is.
            if host distrobox enter --name "$UBUNTU_DEV_CONTAINER" -- \
                    bash -lc 'command -v "$1" >/dev/null 2>&1' _ "$tool" 2>/dev/null; then
                warn "$label — absent from the batch probe but present on a second look (BACKLOG 11: please report this line)"
            else
                fail "$label  MISSING in $UBUNTU_DEV_CONTAINER container" \
                     "bash ~/dotfiles-sway/scripts/setup-ubuntu-dev-container.sh"
            fi
        fi
    }

    check_ubuntu_dev_tool "node"   "node (Node.js)"
    check_ubuntu_dev_tool "npm"    "npm"
    check_ubuntu_dev_tool "gh"     "gh (GitHub CLI)"
    check_ubuntu_dev_tool "claude" "claude (Claude Code)"
    check_ubuntu_dev_tool "codex"  "codex (OpenAI Codex CLI)"
    check_ubuntu_dev_tool "deepseek" "deepseek (DeepSeek TUI)"
    check_ubuntu_dev_tool "sgpt"   "sgpt (ShellGPT)"
    check_ubuntu_dev_tool "git"    "git"
    check_ubuntu_dev_tool "nvim"   "nvim (Neovim, from apt)"
    check_ubuntu_dev_tool "btop"   "btop (process monitor)"
    check_ubuntu_dev_tool "duf"    "duf (disk usage overview)"
    check_ubuntu_dev_tool "bat"    "bat (pager with syntax highlighting)"
    check_ubuntu_dev_tool "ncdu"   "ncdu (interactive disk usage)"
    check_ubuntu_dev_tool "rg"     "rg (ripgrep search)"
    check_ubuntu_dev_tool "fzf"    "fzf (fuzzy finder)"
    check_ubuntu_dev_tool "fd"     "fd (file finder)"

    if host distrobox enter --name "$UBUNTU_DEV_CONTAINER" -- bash -lc \
        'expected="$(readlink -f "$HOME/dotfiles-sway/scripts/deepseek-wrapper.sh")" && test "$(readlink -f ~/.local/bin/deepseek 2>/dev/null)" = "$expected" && test "$(readlink -f ~/.local/bin/deepseek-tui 2>/dev/null)" = "$expected" && test "$(readlink -f ~/.npm-global/bin/deepseek 2>/dev/null)" = "$expected" && test "$(readlink -f ~/.npm-global/bin/deepseek-tui 2>/dev/null)" = "$expected"' &>/dev/null 2>&1; then
        pass "DeepSeek TUI low-motion wrapper installed in $UBUNTU_DEV_CONTAINER"
    else
        warn "DeepSeek TUI low-motion wrapper missing in $UBUNTU_DEV_CONTAINER — rerun bash ~/dotfiles-sway/scripts/setup-ubuntu-dev-container.sh"
    fi

    if host distrobox enter --name "$UBUNTU_DEV_CONTAINER" -- bash -lc \
        'PATH="$HOME/.npm-global/bin:$PATH" command -v markdownlint-cli2' &>/dev/null 2>&1; then
        pass "markdownlint-cli2 in $UBUNTU_DEV_CONTAINER"
    else
        fail "markdownlint-cli2  MISSING in $UBUNTU_DEV_CONTAINER/global npm prefix" \
             "bash ~/dotfiles-sway/scripts/setup-ubuntu-dev-container.sh"
    fi

    if host distrobox enter --name "$UBUNTU_DEV_CONTAINER" -- python3 -c "import faster_whisper" &>/dev/null 2>&1; then
        pass "faster-whisper in $UBUNTU_DEV_CONTAINER"
    else
        fail "faster-whisper  MISSING in $UBUNTU_DEV_CONTAINER" \
             "bash ~/dotfiles-sway/scripts/setup-ubuntu-dev-container.sh"
    fi

    if host distrobox enter --name "$UBUNTU_DEV_CONTAINER" -- bash -lc \
        'test -s ~/.config/shell_gpt/.sgptrc && ! grep -q "^OPENAI_API_KEY=missing-shellgpt-api-key$" ~/.config/shell_gpt/.sgptrc || [[ -n "${OPENAI_API_KEY:-}" ]] || [[ -n "${SHELLGPT_API_KEY:-}" ]] || [[ -n "${GEMINI_API_KEY:-}" ]] || test -s ~/.config/voice-type/gemini-api-key' &>/dev/null 2>&1; then
        pass "ShellGPT API config present in $UBUNTU_DEV_CONTAINER"
    else
        warn "ShellGPT API config placeholder in $UBUNTU_DEV_CONTAINER — provide a private key source and rerun bash ~/dotfiles-sway/scripts/setup-ubuntu-dev-container.sh"
    fi
else
    fail "Distrobox '$UBUNTU_DEV_CONTAINER'  NOT FOUND" "bash ~/dotfiles-sway/scripts/setup-ubuntu-dev-container.sh"
fi

# Tailscale is configured after the package-layering reboot (P2).
section "5c. Tailscale"
TS_FIX="bash ~/dotfiles-sway/scripts/setup-tailscale.sh"
if rpm_installed tailscale; then
    pass "Tailscale host package"
else
    fail "Tailscale host package missing" "bash ~/dotfiles-sway/packages.sh; systemctl reboot"
fi
if host systemctl is-enabled --quiet tailscaled && host systemctl is-active --quiet tailscaled; then
    pass "Tailscale daemon enabled and running"
else
    fail "Tailscale daemon not ready" "$TS_FIX"
fi
if symlink_ok "$HOME/.config/systemd/user/tailscale-systray.service" && host systemctl --user is-enabled --quiet tailscale-systray.service; then
    pass "Tailscale tray autostart"
else
    fail "Tailscale tray autostart missing" "$TS_FIX"
fi
if host systemctl --user is-active --quiet graphical-session.target; then
    if host systemctl --user is-active --quiet tailscale-systray.service; then
        pass "Tailscale tray running in graphical session"
    else
        fail "Tailscale tray not running" "$TS_FIX"
    fi
fi
if TS_PREFS="$(host tailscale debug prefs)"; then
    if printf '%s' "$TS_PREFS" | python3 -c 'import json,os,sys; sys.exit(json.load(sys.stdin).get("OperatorUser") != os.environ["USER"])'; then
        pass "Tailscale user operator"
    else
        fail "Tailscale user operator missing" "$TS_FIX"
    fi
else
    fail "Cannot query Tailscale preferences" "$TS_FIX"
fi
if TS_STATUS="$(host tailscale status --json)"; then
    TS_STATE="$(printf '%s' "$TS_STATUS" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("BackendState", "Unknown"))')"
    if [[ "$TS_STATE" == Running ]]; then
        pass "Tailscale connected"
    elif [[ "$TS_STATE" == Stopped ]] &&
         host systemctl --user is-active --quiet home-network.service &&
         host python3 "$DOTFILES/scripts/home-network.py" is-home; then
        pass "Tailscale stopped while home policy is active (expected)"
    else
        pending "Tailscale account/connection ($TS_STATE)" "Use Tailscale tray menu or run: tailscale up"
    fi
else
    fail "Cannot query Tailscale status" "$TS_FIX"
fi

# ── 5b. NordVPN ──────────────────────────────────────────────────────────
section "5b. NordVPN"

if host which nordvpn &>/dev/null 2>&1; then
    pass "NordVPN CLI"
else
    fail "NordVPN CLI  MISSING" "bash ~/dotfiles-sway/scripts/setup-nordvpn.sh"
fi

if host systemctl list-unit-files nordvpnd.service 2>/dev/null | grep -q '^nordvpnd\.service'; then
    if host systemctl is-enabled --quiet nordvpnd && host systemctl is-active --quiet nordvpnd; then
        pass "NordVPN background service (enabled and running)"
    elif host systemctl is-enabled --quiet nordvpnd; then
        # Enabled but not up yet — it starts on the next boot. setup-nordvpn.sh
        # has done everything it can; the login that follows is Damian's step,
        # documented as manual in README.
        pending "NordVPN service enabled but not started yet — starts on next boot" \
                "sudo systemctl start nordvpnd, then: nordvpn login"
    else
        fail "NordVPN background service neither running nor enabled" \
             "sudo systemctl enable --now nordvpnd"
    fi
else
    warn "NordVPN background service unit not found yet — reboot after rpm-ostree install may still be required"
fi

if [[ -x "$HOME/.local/bin/nordvpn-waybar" ]]; then
    pass "NordVPN Waybar status helper"
else
    fail "NordVPN Waybar status helper  MISSING" "bash ~/dotfiles-sway/setup.sh"
fi

if host id -nG 2>/dev/null | grep -qw nordvpn; then
    pass "User in nordvpn group"
else
    warn "User not in nordvpn group yet — re-run bash ~/dotfiles-sway/scripts/setup-nordvpn.sh and log out/in"
fi

NORDVPN_POLICY="${DOTFILES_NORDVPN_POLICY:-${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/nordvpn-homelab.json}"
if [[ -f "$NORDVPN_POLICY" ]]; then
    if host python3 "$DOTFILES/scripts/nordvpn-homelab.py" check >/dev/null; then
        pass "NordVPN private homelab exceptions present (not a reachability test)"
    else
        fail "NordVPN private homelab exceptions missing/invalid" \
             "python3 ~/dotfiles-sway/scripts/nordvpn-homelab.py apply"
    fi
fi

# ── Repo hygiene ─────────────────────────────────────────────────────────
section "Repo working tree"

# setup.sh runs `chmod +x scripts/*.sh`. Any script recorded in git as 644 is
# therefore flipped to 755 on every install, leaving a permanent mode-only diff —
# and `git pull --ff-only` refuses to run against a dirty tree. The effect is that
# the documented update path stops working after the first setup.sh, silently:
# bootstrap.sh sees local changes and skips the pull. Observed 2026-08-19 in the
# test VM, where it blocked the orchestrator resume outright.
MODE_DRIFT="$(cd "$HOME/dotfiles-sway" 2>/dev/null && git diff --summary 2>/dev/null | grep -c "mode change" || true)"
if [[ "${MODE_DRIFT:-0}" -eq 0 ]]; then
    pass "No file-mode drift between the working tree and git"
else
    fail "$MODE_DRIFT script(s) differ from git by file mode only — this blocks 'git pull --ff-only'" \
         "cd ~/dotfiles-sway && git diff --summary | grep 'mode change'  # then: git update-index --chmod=+x <file>"
fi

section "Stirling PDF desktop"
STIRLING_FIX="bash ~/dotfiles-sway/scripts/setup-stirling-pdf.sh"
STIRLING_BIN="$HOME/.local/bin/stirling-pdf"
STIRLING_DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
if [[ -s "$HOME/.local/lib/stirling-pdf/clipboard-compat.so" ]]; then
    pass "Stirling PDF GTK clipboard compatibility shim"
elif [[ "$PROFILE" == phase1 ]]; then
    warn "Stirling PDF GTK clipboard shim pending post-reboot compiler setup"
else
    fail "Stirling PDF GTK clipboard shim missing" "bash ~/dotfiles-sway/scripts/setup-stirling-runtime.sh"
fi
if [[ -x "$STIRLING_BIN" ]]; then
    pass "Stirling PDF executable"
    STIRLING_ROOT="$(readlink -f "$HOME/.local/opt/stirling-pdf/current")"
    if [[ -x "$STIRLING_ROOT/usr/lib/Stirling PDF/runtime/jre/bin/java" ]] && \
       compgen -G "$STIRLING_ROOT/usr/lib/Stirling PDF/libs/stirling-pdf-*.jar" >/dev/null; then
        pass "Stirling PDF bundled Java and PDF backend"
    else
        fail "Stirling PDF backend incomplete" "$STIRLING_FIX"
    fi
    STIRLING_LDD="$(ldd "$STIRLING_ROOT/usr/bin/Stirling-PDF" 2>&1)"
    if [[ "$STIRLING_LDD" == *"not found"* ]]; then
        fail "Stirling PDF runtime libraries missing" "bash ~/dotfiles-sway/packages.sh  # reboot afterwards"
    else
        pass "Stirling PDF shared libraries resolved"
    fi
else
    fail "Stirling PDF executable missing" "$STIRLING_FIX"
fi
for item in "$STIRLING_DATA/applications/stirling-pdf.desktop" \
            "$STIRLING_DATA/icons/hicolor/128x128/apps/Stirling-PDF.png" \
            "$STIRLING_DATA/dotfiles-updates/stirling-pdf"; do
    if [[ -s "$item" ]]; then pass "$item"; else fail "$item missing" "$STIRLING_FIX"; fi
done

# ── 5b. ChatGPT desktop app ──────────────────────────────────────────────
section "5b. ChatGPT desktop (incl. Codex)"

# The app is installed user-local (~/.local/opt), NOT layered onto the OS image.
# See scripts/setup-chatgpt.sh for why: upstream's %post writes under /var, which
# is read-only inside rpm-ostree's scriptlet sandbox, and the failure aborts the
# whole atomic transaction — every OS update with it.
CHATGPT_LAUNCHER="$HOME/.local/bin/chatgpt"
CHATGPT_MANIFEST="${XDG_DATA_HOME:-$HOME/.local/share}/dotfiles-updates/chatgpt"

if [[ -x "$CHATGPT_LAUNCHER" ]]; then
    pass "ChatGPT desktop app  ($(readlink -f "$CHATGPT_LAUNCHER" | sed 's:.*/opt/::; s:/usr/lib/.*::'))"
else
    fail "ChatGPT desktop app  MISSING" "bash ~/dotfiles-sway/scripts/setup-chatgpt.sh"
fi

if [[ -f "${XDG_DATA_HOME:-$HOME/.local/share}/applications/chatgpt.desktop" ]]; then
    pass "ChatGPT desktop entry"
else
    fail "ChatGPT desktop entry  MISSING  (the app would not appear in the launcher)" \
         "bash ~/dotfiles-sway/scripts/setup-chatgpt.sh"
fi

# Without the manifest the app is invisible to the update module — it is in no
# distro repo and has no self-updater, so nothing else would ever notice a
# release.
if [[ -f "$CHATGPT_MANIFEST" ]]; then
    pass "ChatGPT update manifest"
else
    fail "ChatGPT update manifest  MISSING  (new releases would never be detected)" \
         "bash ~/dotfiles-sway/scripts/setup-chatgpt.sh"
fi

# The rpm-md repo is a leftover from when the app was layered, and it is not
# harmless: `rpm-ostree uninstall chatgpt` takes the GPG key with it but leaves
# the repo file pointing at it, so EVERY `rpm-ostree upgrade --check` then dies
# on "Failed to download gpg key for repo 'openai-chatgpt'" and the update
# indicator silently serves a cached result (observed 2026-09-02). The
# user-local install fetches from the vendor URL directly and needs no repo.
if host test -f /etc/yum.repos.d/chatgpt.repo; then
    fail "leftover /etc/yum.repos.d/chatgpt.repo  (breaks every OS update check)" \
         "sudo rm -f /etc/yum.repos.d/chatgpt.repo"
else
    pass "no leftover ChatGPT rpm-md repo"
fi

# A leftover layered copy is not cosmetic: while it is in the deployment, every
# `rpm-ostree upgrade` aborts on its %post and NO OS update can install.
if host rpm -q chatgpt >/dev/null 2>&1; then
    fail "chatgpt is STILL layered onto the OS  (this blocks every OS update)" \
         "sudo rpm-ostree uninstall chatgpt && systemctl reboot"
else
    pass "chatgpt is not layered onto the OS image"
fi

# ── 5b2. Claude Desktop ──────────────────────────────────────────────────
section "5b2. Claude Desktop"
CLAUDE_FIX="bash ~/dotfiles-sway/scripts/setup-claude-desktop.sh"
CLAUDE_WRAPPER="$HOME/.local/bin/claude-desktop"
# The launcher must be the generated wrapper: a plain symlink starts Electron
# without --password-store, which falls back to plaintext basic_text on Sway and
# drops the sign-in on every restart (measured 2026-10-29).
if [[ -x "$CLAUDE_WRAPPER" && ! -L "$CLAUDE_WRAPPER" ]] \
   && grep -q -- '--password-store=gnome-libsecret' "$CLAUDE_WRAPPER"; then
    pass "Claude Desktop wrapper with keyring flag"
else
    fail "Claude Desktop wrapper missing or without keyring flag" "$CLAUDE_FIX"
fi
CLAUDE_DESKTOP_FILE="${XDG_DATA_HOME:-$HOME/.local/share}/applications/com.anthropic.Claude.desktop"
# Collected first, matched second: `grep | grep -q` under pipefail can report a
# SIGPIPE failure despite a successful match (see AI_ERRORS.md).
CLAUDE_EXEC_LINES="$(grep '^Exec=' "$CLAUDE_DESKTOP_FILE" 2>/dev/null || true)"
if [[ -n "$CLAUDE_EXEC_LINES" ]] && ! grep -vqF "Exec=$CLAUDE_WRAPPER" <<< "$CLAUDE_EXEC_LINES"; then
    pass "Claude Desktop entry (every Exec goes through the wrapper)"
else
    fail "Claude Desktop entry missing or bypassing the wrapper" "$CLAUDE_FIX"
fi
if [[ -f "${XDG_DATA_HOME:-$HOME/.local/share}/dotfiles-updates/claude-desktop" ]]; then
    pass "Claude Desktop update manifest"
else
    fail "Claude Desktop update manifest MISSING (new releases would never be detected)" "$CLAUDE_FIX"
fi

# ── 5b3. Electron keyring (Flatpaks) ─────────────────────────────────────
section "5b3. Electron apps use the GNOME keyring"
KEYRING_FIX="bash ~/dotfiles-sway/scripts/setup-electron-keyring.sh"
if flatpak info md.obsidian.Obsidian >/dev/null 2>&1; then
    if grep -qx -- '--password-store=gnome-libsecret' \
        "$HOME/.var/app/md.obsidian.Obsidian/config/obsidian/user-flags.conf" 2>/dev/null; then
        pass "Obsidian keyring flag"
    else
        fail "Obsidian would store secrets as basic_text" "$KEYRING_FIX"
    fi
fi
if flatpak info com.visualstudio.code >/dev/null 2>&1; then
    if grep -q '"password-store"[[:space:]]*:[[:space:]]*"gnome-libsecret"' "$HOME/.vscode/argv.json" 2>/dev/null; then
        pass "VS Code password-store = gnome-libsecret"
    else
        fail "VS Code would store secrets as basic_text" "$KEYRING_FIX"
    fi
fi

# ── 5b. AdGuard for Linux ────────────────────────────────────────────────
section "5b. AdGuard for Linux"

if host which adguard-cli &>/dev/null 2>&1 || host test -x /opt/adguard-cli/adguard-cli; then
    pass "AdGuard CLI"
else
    fail "AdGuard CLI  MISSING" "bash ~/dotfiles-sway/scripts/setup-adguard.sh"
fi

if host which iptables &>/dev/null 2>&1; then
    pass "iptables present for AdGuard auto mode"
else
    fail "iptables  MISSING (required by AdGuard auto mode)" "sudo rpm-ostree install iptables-nft && systemctl reboot   # iptables-nft ships in the Fedora Sway Atomic base; layer it only if a stripped base lacks it"
fi

if host adguard-cli status >/dev/null 2>&1; then
    pass "AdGuard background service running"
elif host systemctl list-unit-files adguard-*.service 2>/dev/null | grep -q '^adguard-'; then
    if host systemctl is-active --quiet adguard-ctrl; then
        pass "AdGuard background service running"
    else
        warn "AdGuard service installed but not running yet — complete adguard-cli activate && adguard-cli configure && adguard-cli start"
    fi
else
    warn "AdGuard service unit not found — this CLI install may be using the root helper only; verify with adguard-cli status"
fi
proxmox_policy="${DOTFILES_PROXMOX_POLICY:-${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/proxmox-client.json}"
if [[ -f "$proxmox_policy" ]]; then
    if host python3 "$DOTFILES/scripts/proxmox-client.py" check "$proxmox_policy" >/dev/null 2>&1; then
        pass "Pinned Proxmox CA and hostname configured (network tested separately)"
    else
        fail "Private Proxmox client configuration invalid" "sudo -v && bash ~/dotfiles-sway/scripts/setup-proxmox-client.sh"
    fi
fi
route_policy="${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/tailscale-accept-routes"
if [[ -f "$route_policy" ]] && host which tailscale >/dev/null 2>&1; then
    expected_routes="$(cat "$route_policy")"
    current_routes="$(host tailscale debug prefs 2>/dev/null | python3 -c 'import json,sys; print(str(json.load(sys.stdin).get("RouteAll")).lower())' 2>/dev/null)"
    if [[ "$expected_routes" =~ ^(true|false)$ && "$current_routes" == "$expected_routes" ]]; then
        pass "Private Tailscale subnet-route preference applied (reachability tested separately)"
    else
        fail "Private Tailscale subnet-route preference missing/invalid" "bash ~/dotfiles-sway/scripts/setup-tailscale.sh"
    fi
fi
if host which tailscale >/dev/null 2>&1 && host which adguard-cli >/dev/null 2>&1; then
    if host systemctl is-enabled --quiet adguard-tailscale-dns.service &&
       host systemctl is-active --quiet adguard-tailscale-dns.service &&
       cmp -s "$DOTFILES/scripts/adguard-tailscale-dns.py" /etc/dotfiles/adguard-tailscale-dns.py &&
       cmp -s "$DOTFILES/systemd/adguard-tailscale-dns.service" /etc/systemd/system/adguard-tailscale-dns.service &&
       [[ "$(stat -c '%u:%a' /etc/dotfiles/adguard-tailscale-dns.py 2>/dev/null)" == '0:644' ]]; then
        pass "Root-owned AdGuard/Tailscale DNS compatibility service current and active"
    else
        fail "AdGuard/Tailscale DNS compatibility service missing/stale" \
             "sudo -v && bash ~/dotfiles-sway/scripts/setup-adguard-tailscale-dns.sh"
    fi
fi

if host which tailscale >/dev/null 2>&1 && host which nordvpn >/dev/null 2>&1; then
    if host systemctl is-enabled --quiet nordvpn-tailscale-transport.service &&
       host systemctl is-active --quiet nordvpn-tailscale-transport.service &&
       cmp -s "$DOTFILES/scripts/nordvpn-tailscale-transport.py" /etc/dotfiles/nordvpn-tailscale-transport.py &&
       cmp -s "$DOTFILES/systemd/nordvpn-tailscale-transport.service" /etc/systemd/system/nordvpn-tailscale-transport.service &&
       [[ "$(stat -c '%u:%a' /etc/dotfiles/nordvpn-tailscale-transport.py 2>/dev/null)" == '0:644' ]]; then
        pass "Root-owned NordVPN/Tailscale transport compatibility service current and active"
    else
        fail "NordVPN/Tailscale transport compatibility service missing/stale" \
             "sudo -v && bash ~/dotfiles-sway/scripts/setup-nordvpn-tailscale-transport.sh"
    fi
fi
fi  # end containers (Toolbox / Ubuntu distrobox / NordVPN / AdGuard)

# ── 5c. Neovim ───────────────────────────────────────────────────────────
section "5c. Neovim"

# Neovim now comes from the package manager (rpm-ostree/dnf/apt), so check for a
# packaged nvim on PATH — and warn if a stale user-local binary lingers, since it
# would shadow the packaged one.
NVIM_ON_PATH="$(command -v nvim || true)"
if [[ -n "$NVIM_ON_PATH" ]]; then
    # A broken nvim (missing shared lib, bad build) would exit non-zero here and,
    # with pipefail + set -e, take the remaining sections of this script with it.
    NVIM_LINE=$("$NVIM_ON_PATH" --version 2>/dev/null | head -n1 || true)
    [[ -n "$NVIM_LINE" ]] || NVIM_LINE="version unreadable"
    pass "Neovim from package manager ($NVIM_ON_PATH — $NVIM_LINE)"
    if echo "$NVIM_LINE" | grep -qvE "v0\.(1[2-9]|[2-9][0-9])"; then
        warn "Neovim < 0.12 — Chris Titus Tech config uses vim.pack (needs 0.12+): $NVIM_LINE"
    fi
else
    fail "Neovim not found on PATH" \
         "install it via the package manager (dnf/apt/rpm-ostree), then: bash ~/dotfiles-sway/scripts/setup-neovim-config.sh"
fi
if [[ -L "$HOME/.local/bin/nvim" || -e "$HOME/.local/bin/nvim" ]]; then
    warn "Stale user-local ~/.local/bin/nvim present — it shadows the packaged nvim; run setup-neovim-config.sh to remove it"
fi

if [[ -f "$HOME/dotfiles-sway/nvim/christitustech/titus-kickstart/init.lua" ]]; then
    pass "Chris Titus Tech Neovim submodule present"
else
    fail "Chris Titus Tech Neovim submodule missing" \
         "git -C ~/dotfiles-sway submodule update --init --recursive"
fi

if [[ -L "$HOME/.config/nvim" ]] && \
   [[ "$(readlink "$HOME/.config/nvim")" == "$HOME/dotfiles-sway/nvim/christitustech/titus-kickstart" ]]; then
    pass "~/.config/nvim points to Chris Titus Tech titus-kickstart"
else
    fail "~/.config/nvim does not point to Chris Titus Tech config" \
         "bash ~/dotfiles-sway/scripts/setup-neovim-config.sh"
fi

for tool in rg fd fzf wl-copy python3 shellcheck cwebp node npm make; do
    if host which "$tool" &>/dev/null 2>&1; then
        pass "Neovim dependency: $tool"
    else
        fail "Neovim dependency missing: $tool" \
             "bash ~/dotfiles-sway/packages.sh && systemctl reboot"
    fi
done

if host git -C "$DOTFILES" config --get core.hooksPath 2>/dev/null | grep -qx ".githooks" &&
   host test -x "$DOTFILES/.githooks/pre-push"; then
    pass "Git pre-push secret scan hook configured"
else
    warn "Git pre-push secret scan hook not configured — run: git -C ~/dotfiles-sway config core.hooksPath .githooks"
fi

if profile_includes "$PROFILE" containers; then
# ── 5c. Voice typing ─────────────────────────────────────────────────────
section "5c. Voice typing"

if host which wtype &>/dev/null 2>&1; then
    pass "wtype (Wayland text injection)"
else
    fail "wtype  MISSING" "bash ~/dotfiles-sway/packages.sh && systemctl reboot"
fi

if host which arecord &>/dev/null 2>&1; then
    pass "arecord (audio recording)"
else
    fail "arecord  MISSING (alsa-utils)" "bash ~/dotfiles-sway/packages.sh && systemctl reboot"
fi

if host toolbox list 2>/dev/null | grep -qw "$TOOLBOX_CONTAINER"; then
    if host toolbox run --container "$TOOLBOX_CONTAINER" python3 -c "import faster_whisper" &>/dev/null 2>&1; then
        pass "faster-whisper AI model (Whisper small) in $TOOLBOX_CONTAINER toolbox"
    else
        fail "faster-whisper  MISSING in $TOOLBOX_CONTAINER toolbox" \
             "bash ~/dotfiles-sway/scripts/setup-damian-container.sh"
    fi
fi

if [[ -f ~/dotfiles-sway/scripts/voice-type-start.sh ]] && \
   [[ -f ~/dotfiles-sway/scripts/voice-type-stop.sh ]]; then
    pass "voice-type scripts present"
else
    fail "voice-type scripts  MISSING" "cd ~/dotfiles-sway && git pull"
fi

# ── 6. Distrobox 'security' ───────────────────────────────────────────────
section "6. Distrobox 'security' (pentesting)"

if host podman container exists security 2>/dev/null; then
    pass "Distrobox 'security' exists"

    SECURITY_VERSION=$(host distrobox enter --name security -- bash -lc \
        '. /etc/os-release && printf "%s" "$VERSION_ID"' 2>/dev/null || echo "unknown")
    if [[ "$SECURITY_VERSION" == "26.04" ]]; then
        pass "Ubuntu 26.04 in security container"
    else
        fail "security container is Ubuntu $SECURITY_VERSION, expected 26.04" \
             "distrobox stop security --yes && distrobox rm security --force && bash ~/dotfiles-sway/scripts/setup-security-container.sh"
    fi

    check_security_tool() {
        if host distrobox enter --name security -- which "$1" &>/dev/null 2>&1; then
            pass "$1"
        else
            fail "$1  MISSING in security container" \
                 "bash ~/dotfiles-sway/scripts/setup-security-container.sh"
        fi
    }

    # Optional tools the setup installs best-effort (run_step_warn). A miss is a
    # warning, not a failure — this keeps verify consistent with the setup script,
    # which does not mark the container un-ready when these are absent.
    check_security_tool_optional() {
        if host distrobox enter --name security -- which "$1" &>/dev/null 2>&1; then
            pass "$1"
        else
            warn "$1  not installed (optional) — bash ~/dotfiles-sway/scripts/setup-security-container.sh"
        fi
    }

    check_security_tool "nmap"
    check_security_tool "gobuster"
    check_security_tool "hydra"
    check_security_tool "msfconsole"
    check_security_tool "sqlmap"
    check_security_tool "evil-winrm"
    check_security_tool_optional "enum4linux-ng"
    check_security_tool "ffuf"
    check_security_tool "wireshark"
    check_security_tool "cmake"

    if host distrobox enter --name security -- python3 -c "import impacket, pwn, unicorn" &>/dev/null 2>&1; then
        pass "Python security libraries (impacket, pwntools, unicorn)"
    else
        fail "Python security libraries  MISSING in security container" \
             "bash ~/dotfiles-sway/scripts/setup-security-container.sh"
    fi

    if host distrobox enter --name security -- test -d /opt/SecLists &>/dev/null 2>&1; then
        pass "SecLists (/opt/SecLists)"
    else
        warn "SecLists not installed (optional, ~1 GB) — bash ~/dotfiles-sway/scripts/setup-security-container.sh"
    fi
else
    fail "Distrobox 'security'  NOT FOUND" "bash ~/dotfiles-sway/scripts/setup-security-container.sh"
fi
fi  # end containers (Voice typing / security distrobox)

if profile_includes "$PROFILE" kvm; then
# ── 7. KVM / virtualisation ───────────────────────────────────────────────
section "7. KVM / virtualisation"

if host systemctl is-active libvirtd &>/dev/null 2>&1; then
    pass "libvirtd is running"
elif host systemctl is-enabled libvirtd &>/dev/null 2>&1; then
    # Enabled but not started: setup-kvm.sh has done its part and the service
    # comes up on the next boot. Calling that a failure makes a correct install
    # report failure until someone reboots.
    pending "libvirtd enabled but not started yet — starts on next boot" \
            "sudo systemctl start libvirtd  (or just reboot)"
else
    fail "libvirtd neither running nor enabled" "bash ~/dotfiles-sway/scripts/setup-kvm.sh"
fi

if host systemctl is-enabled libvirtd &>/dev/null 2>&1; then
    pass "libvirtd enabled on boot"
else
    fail "libvirtd not enabled on boot" "sudo systemctl enable libvirtd"
fi

if host systemctl is-enabled --quiet libvirt-guests.service &&
   host systemctl is-active --quiet libvirt-guests.service &&
   cmp -s "$DOTFILES/libvirt/libvirt-guests" /etc/sysconfig/libvirt-guests; then
    pass "VM state saved at host shutdown (kept; Windows not auto-started at boot)"
else
    fail "VM shutdown state-save policy missing or inactive" "bash ~/dotfiles-sway/scripts/setup-vm-state.sh"
fi

# Shutdown ordering, stop timeout and fallback (libvirt/libvirt-guests-dotfiles.conf).
# Without them the save raced libvirtd (2026-10-29: nothing saved) and a hung save
# blocked power-off indefinitely (2026-10-30).
VMSTOP_AFTER="$(host systemctl show libvirt-guests.service -p After --value 2>/dev/null)"
VMSTOP_TIMEOUT="$(host systemctl show libvirt-guests.service -p TimeoutStopUSec --value 2>/dev/null)"
if cmp -s "$DOTFILES/libvirt/libvirt-guests-dotfiles.conf" /etc/systemd/system/libvirt-guests.service.d/50-dotfiles.conf &&
   cmp -s "$DOTFILES/libvirt/libvirt-guests-fallback.sh" /usr/local/libexec/dotfiles-libvirt-guests-fallback &&
   [[ " $VMSTOP_AFTER " == *" libvirtd.service "* && "$VMSTOP_TIMEOUT" != "infinity" && -n "$VMSTOP_TIMEOUT" ]]; then
    pass "VM save waits for libvirtd, stop timeout ${VMSTOP_TIMEOUT}, fallback installed"
else
    fail "VM save shutdown ordering/timeout/fallback missing (timeout: ${VMSTOP_TIMEOUT:-?})" \
         "bash ~/dotfiles-sway/scripts/setup-vm-state.sh"
fi

if host ls /dev/kvm &>/dev/null 2>&1; then
    pass "/dev/kvm available (KVM works)"
else
    fail "/dev/kvm NOT available" "Check BIOS — enable AMD-V / Intel VT-x"
fi

if host virsh --connect qemu:///system net-list --all 2>/dev/null | grep -q "01-Host-Internet"; then
    NETSTATE=$(host virsh --connect qemu:///system net-list 2>/dev/null | \
        awk '/01-Host-Internet/ {print $2}' || echo "unknown")
    if [[ "$NETSTATE" == "active" ]]; then
        pass "NAT network '01-Host-Internet' active"
    else
        warn "NAT network '01-Host-Internet' exists but not active — run: virsh --connect qemu:///system net-start 01-Host-Internet"
    fi
elif ! host virsh --connect qemu:///system net-list --all >/dev/null 2>&1; then
    # libvirtd unreachable, so the network's absence was never established.
    # "I could not ask" is not "it is not there" — the same distinction the
    # container probes needed.
    warn "NAT network '01-Host-Internet' — could not check (libvirtd not reachable)"
else
    fail "NAT network '01-Host-Internet'  MISSING" "bash ~/dotfiles-sway/scripts/setup-kvm.sh"
fi

if host groups 2>/dev/null | grep -q libvirt; then
    pass "User in libvirt group"
elif host getent group libvirt 2>/dev/null | grep -q "\b$USER\b"; then
    # The install added the user; group membership only reaches a session at
    # login. The install cannot log you out, so this is waiting, not broken.
    pending "User added to libvirt group — takes effect after the next login" \
            "Log out and back in (or reboot)"
else
    fail "User NOT in libvirt group" "sudo usermod -aG libvirt \$USER  (then log out and back in)"
fi

section "7a. Virtual machines"
for vmname in win11 winserver kali fedora-sway-test; do
    VMSTATE=$(host virsh --connect qemu:///system domstate "$vmname" 2>/dev/null || echo "not found")
    if [[ "$VMSTATE" == "not found" ]]; then
        if [[ "$vmname" == "win11" ]]; then
            # A warning, not a failure. Nothing in this repo creates win11 — its
            # own remedy says "create manually" — yet this section gates the
            # orchestrator's phase P2, which ends in `verify.sh --profile
            # post-reboot`. A freshly installed machine cannot have Damian's
            # personal Windows VM, so an otherwise perfect unattended install
            # could never report success (observed 2026-08-19 in the test VM).
            # A check whose fix is a manual step must not fail an automated one.
            warn "VM '$vmname'  not present (personal VM, created manually — see CLAUDE.md)"
        elif [[ "$vmname" == "fedora-sway-test" ]]; then
            warn "VM '$vmname'  not created yet (validation VM)"
        else
            warn "VM '$vmname'  not created yet (planned)"
        fi
    else
        pass "VM '$vmname'  state: $VMSTATE"
    fi
done

# ── 8. Hardware ───────────────────────────────────────────────────────────
section "8. Hardware"

if host vainfo &>/dev/null 2>&1; then
    pass "VA-API working (hardware acceleration)"
else
    warn "VA-API unavailable — check: flatpak-spawn --host vainfo"
fi

if host ls /dev/dri/renderD128 &>/dev/null 2>&1; then
    pass "/dev/dri/renderD128 (GPU render node)"
else
    warn "/dev/dri/renderD128 not found"
fi
fi  # end kvm (KVM / VMs / Hardware)

# ── 9. Manual steps reminder ──────────────────────────────────────────────
section "9. Manual steps (require human interaction)"

echo -e "  ${YELLOW}⚠${NC}  Cannot be automated — verify manually:"
echo    "     • ANTHROPIC_API_KEY set in ~/.bashrc.d/ai-keys.bash"
echo    "     • claude login  (OAuth via browser)"
echo    "     • codex login  (OpenAI/ChatGPT account)"
echo    "     • gh auth login  (GitHub CLI)"
echo    "     • MCP: Gmail, Calendar, Drive, Slack — log in at claude.ai → Integrations"
echo    "     • Bluetooth — pair via bluetoothctl"
echo    "     • Tailscale — tray menu → Log in, or tailscale up"
echo    "     • NordVPN — run nordvpn login, or use nordvpn login --token <token> if browser callback fails"
echo    "       Daily use: nordvpn connect | nordvpn status | nordvpn disconnect"
echo    "     • AdGuard for Linux — adguard-cli activate && adguard-cli configure && adguard-cli start"
echo    "       Daily use: adguard-cli status | adguard-cli start | adguard-cli stop"

# ── Summary ───────────────────────────────────────────────────────────────
echo ""
echo -e "${BOLD}${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${BOLD} VERIFICATION RESULT${NC}"
echo -e "${BOLD}${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "  ${GREEN}✓${NC} Passed:   ${BOLD}$PASS${NC}"
echo -e "  ${RED}✗${NC} Failed:   ${BOLD}$FAIL${NC}"
echo -e "  ${CYAN}◔${NC} Pending:  ${BOLD}$PENDING${NC}"
echo -e "  ${YELLOW}⚠${NC} Warnings: ${BOLD}$WARN${NC}"

# Pending items are listed but never counted as failure: each one is something
# the install finished as far as it could, waiting on a login or a reboot.
if [[ $PENDING -gt 0 ]]; then
    echo ""
    echo -e "${CYAN}${BOLD}  $PENDING item(s) waiting on you — the install did its part:${NC}"
    for i in "${!PENDINGS[@]}"; do
        echo -e "    ${CYAN}◔${NC} ${PENDINGS[$i]}"
        [[ -n "${PENDING_FIXES[$i]}" ]] && echo -e "       ${PENDING_FIXES[$i]}"
    done
fi

if [[ $FAIL -eq 0 ]]; then
    echo ""
    if [[ $PENDING -gt 0 ]]; then
        echo -e "${GREEN}${BOLD}  Nothing is broken — $PENDING item(s) just need a login or reboot.${NC}"
    else
        echo -e "${GREEN}${BOLD}  All checks passed — system installed correctly!${NC}"
    fi
else
    echo ""
    echo -e "${RED}${BOLD}  $FAIL item(s) missing. Fix commands:${NC}"
    echo ""

    declare -a SEEN_FIXES=()
    for i in "${!FAILURES[@]}"; do
        fix="${FIXES[$i]:-}"
        label="${FAILURES[$i]}"
        if [[ -n "$fix" ]]; then
            already=false
            for seen in "${SEEN_FIXES[@]:-}"; do
                [[ "$seen" == "$fix" ]] && already=true && break
            done
            if ! $already; then
                SEEN_FIXES+=("$fix")
                echo -e "  ${RED}✗${NC} $label"
                echo -e "    ${CYAN}→${NC} $fix"
                echo ""
            fi
        else
            echo -e "  ${RED}✗${NC} $label"
        fi
    done
fi

echo ""

# Exit nonzero when any required check failed, so automation / a phase handoff /
# anyone checking $? sees a broken install as a failure instead of success.
# (Warnings do not fail the run.) NOTE: until install profiles land (BACKLOG #3/#11),
# optional/personal items still counted as FAIL will make this exit 1 too.
if [[ $FAIL -gt 0 ]]; then
    exit 1
fi
exit 0
