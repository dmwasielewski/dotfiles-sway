# CLAUDE.md — AI Instructions for dotfiles-sway

For concurrent Waybar updater work, read and update the [Codex and Claude handoff](docs/handoffs/waybar-updater.md). From another branch, use `git fetch origin main` followed by `git show origin/main:docs/handoffs/waybar-updater.md`.

This file is for AI assistants (Claude, Gemini, Copilot, etc.). Read it fully before making any suggestions or changes.

**ALSO READ `AI_ERRORS.md`** — it records known mistakes, tool limitations, and verified workarounds. Do not repeat errors already documented there.

Before pushing, finish the full requested change set first: implementation, verification, required documentation updates, and any new `AI_ERRORS.md` entry. Do not push partial progress unless Damian explicitly asks for an intermediate push.

---

## Project goal

Fully automated, reproducible setup of **Fedora Atomic Sway** — from a fresh OS install to a complete working system with all applications, containers, virtual machines, and configuration. Running `bootstrap.sh` should reproduce the exact state of the system without any manual steps beyond network access to GitHub and the separate login steps listed below.

The system belongs to **Damian** (dmwasielewski). Communicate in **Polish** unless asked otherwise. The system UI, tooltips, menus, notifications and repository documentation must be **English**; the conversation language does not determine the UI language.

---

## Critical environment rules — read before touching anything

### Host OS: Fedora Atomic (immutable)

- The host uses **rpm-ostree**, NOT `dnf`. Never suggest `sudo dnf install` on the host.
- Package changes on the host require a **reboot** to take effect.
- Host is immutable — config files go in `~/.config/`, not `/etc/` unless absolutely necessary.
- Flatpak is the primary app delivery mechanism for GUI apps.

### AI coding CLIs run inside a Toolbox container

- Claude Code, OpenAI Codex CLI, DeepSeek TUI, and ShellGPT are installed **inside the dev toolbox container** (`damianf` by default), not as host rpm-ostree packages.
- The same CLI stack can also be installed in the Ubuntu 26.04 Distrobox `damianu` when Ubuntu userland is needed.
- Bash commands from these CLIs run **inside their container** (`damianf` toolbox or `damianu` distrobox), not on the host.
- To run a command **on the host** from inside the toolbox: `flatpak-spawn --host <command>`
- The home directory (`~`) is **shared** between host and toolbox — files written to `~` are visible on both sides.
- Fedora's Toolbox prompt is set by `/etc/profile.d/toolbox.sh`. If only the prompt colour should change, preserve the `⬢ [user@host dir]$` format and override the Toolbox `PS1` directly in `.bashrc`; do not use a generic `PROMPT_COMMAND` recolouring wrapper unless re-tested interactively.
- Dev container parity rule: any new user-facing CLI/dev tool added to Fedora toolbox `damianf` must also be added to Ubuntu distrobox `damianu` in the same change, with equivalent `verify.sh` checks and documentation. If package names differ, map them explicitly in both setup scripts.
- Entry shortcut rule: `damianf` enters Fedora Toolbox, and `damianu` enters Ubuntu Distrobox. Keep these `.bashrc` functions working so the user does not need to remember `toolbox enter` or `distrobox enter`.
- Prompt rule: Toolbox `damianf` intentionally displays as `⬢ [user@toolbx damianf]$`, `damianu` intentionally displays as `📦[user@distrobx damianu]$`, and `security` intentionally displays as `📦[user@distrobx security]$`; do not collapse them back to generic container prompts.

### Install diagnostics

- Every install script writes step state to `~/.dotfiles-install-state`.
- Every install script appends full terminal output to `~/.dotfiles-install.log`.
- Each log line is timestamped as `[YYYY-MM-DD HH:MM:SS] ...`.
- When debugging a failed fresh install, check in this order:
  1. `cat ~/.dotfiles-install-state`
  2. `tail -200 ~/.dotfiles-install.log`
  3. `bash ~/dotfiles-sway/scripts/verify.sh`
- If adding a new automated install step, update the state tracking, logging-aware script flow, `verify.sh`, and user-facing documentation.

### KVM / libvirt

- `virsh` and `virt-install` must always use: `--connect qemu:///system`
- `virt-manager` connects to host automatically if run from toolbox via `flatpak-spawn --host`.
- The `libvirtd` socket is on the host — accessible from toolbox because of the shared home and socket forwarding.

---

## Repository structure

```
dotfiles-sway/
├── CLAUDE.md                          ← this file
├── bootstrap.sh                       ← fresh install entry point (HTTPS clone by default)
├── packages.sh                        ← rpm-ostree system packages (host)
├── setup.sh                           ← symlinks, Flatpaks, toolbox creation, fonts
├── user-dirs.dirs                     ← XDG user directories config
├── nvim/
│   └── christitustech                 ← git submodule: ChrisTitusTech/neovim (`titus-kickstart` config)
├── sway/config                        ← Sway window manager config
├── waybar/config                      ← Waybar status bar config (JSON)
├── waybar/style.css                   ← Waybar CSS theme
├── foot/foot.ini                      ← Foot terminal config
├── mako/config                        ← Mako notification daemon config
├── applications/
│   └── whispering-open.desktop        ← Whispering Open launcher
└── scripts/
    ├── lib-install.sh                 ← Shared helpers: state tracking, run_step()
    ├── verify.sh                      ← Full post-install verification — checks every component
    ├── autostart.sh                   ← Sway autostart: opens apps on correct workspaces
    ├── check-hardware.sh              ← Verifies VA-API, GPU, KVM after reboot — writes state
    ├── setup-kvm.sh                   ← KVM/QEMU setup (libvirtd, user groups, NAT network) — writes state
    ├── setup-neovim-config.sh         ← Neovim Chris Titus Tech config + plugin sync (binary from the package manager)
    ├── setup-zed.sh                   ← Zed GUI editor: official upstream binary, user-local in ~/.local/opt (self-updates)
    ├── setup-nordvpn.sh               ← NordVPN CLI install + nordvpnd enable/start + group setup — writes state
    ├── setup-nordvpn-tailscale-transport.sh # protected Tailscale transport exception
    ├── setup-adguard-tailscale-dns.sh   # protected local DNS compatibility service
    ├── setup-tailscale.sh              # Tailscale repository, post-reboot daemon/operator/tray setup
    ├── setup-chatgpt.sh               ← ChatGPT desktop app (incl. Codex): official RPM unpacked user-local into ~/.local/opt
    ├── setup-claude-desktop.sh        ← Claude Desktop: official .deb unpacked user-local + keyring wrapper
    ├── setup-electron-keyring.sh      ← Points Flatpak Electron apps (Obsidian, VS Code) at the GNOME keyring
    ├── setup-battery-charge-limit.sh  ← udev rule + Waybar battery toggle 80/100 % + boot-time apply service
    ├── setup-adguard.sh               ← AdGuard for Linux CLI install — writes state
    ├── setup-whispering-open.sh       ← Whispering Open latest GitHub release download — non-blocking
    ├── setup-damian-container.sh      ← Toolbox damianf: node, npm, gh, Claude Code, Codex CLI, ShellGPT + plugins — writes state
    ├── setup-ubuntu-dev-container.sh  ← Distrobox damianu: Ubuntu 26.04 dev/AI CLI parity — writes state
    ├── configure-shellgpt.sh          ← Non-interactive ShellGPT config from private env/API files
    ├── adguard-waybar.sh              ← AdGuard Waybar status helper (AG + click toggle)
    ├── onedrive-waybar.py               # OneDrive mounted/account availability and launcher focus
    ├── nordvpn-waybar.sh              ← NordVPN Waybar status helper (VPN + click toggle)
    ├── nordvpn-whitelist-domain.sh    ← NordVPN: rofi prompt → allowlist a domain (right-click VPN icon)
    ├── lib-updates.sh                 ← Shared update-detection logic (Waybar indicator + menu)
    ├── updates-waybar.sh              ← Waybar update indicator (icon + severity colour + tooltip)
    ├── updates-do.sh                  ← Launcher: opens update menu in foot
    ├── updates-menu.sh                ← Interactive update menu (Flatpak/containers/OS/everything/list)
    ├── container-key-refresh.sh       ← Run inside dnf containers by updates-menu: refresh a rotated vendor signing subkey (trusted primaries only)
    ├── power-menu.sh                  ← Rofi power menu (shutdown/reboot/suspend/hibernate/logout)
    ├── setup-splunk.sh                ← OPTIONAL: Splunk Enterprise (free) via podman (SIEM lab)
    ├── setup-wazuh.sh                 ← OPTIONAL: Wazuh all-in-one via podman (SIEM/XDR lab)
    ├── backup-container.sh            ← Snapshot a distrobox container for restore
    ├── backup-win11.sh                ← Snapshot/restore Windows 11 VM (SOC lab)
    ├── setup-misp.sh                  ← OPTIONAL: MISP threat intel platform (podman)
    ├── setup-thehive-cortex.sh        ← OPTIONAL: TheHive + Cortex IR automation (podman, advanced)
    ├── setup-security-container.sh   ← Distrobox security: pentesting toolkit — writes state
    ├── voice-type-start.sh           ← Voice typing: start recording on Mod+T press
    ├── voice-type-stop.sh            ← Voice typing: stop, transcribe, inject text on Mod+T release
    └── voice-transcribe.py          ← Whisper AI transcription (runs inside damianf toolbox)
```

Runtime diagnostic files:

```
~/.dotfiles-install-state              ← latest status for each install phase
~/.dotfiles-install.log                ← timestamped output from bootstrap/setup scripts
```

---

## Fresh install — full sequence

### Recommended: unattended install from the vault USB

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/dmwasielewski/dotfiles-sway/main/scripts/install-from-usb.sh)
```

One LUKS passphrase + one sudo password, then P0 → P1 → reboot → P2 (user
service via linger, nobody logged in) → P3. Full description, monitoring,
resume and **proof status** in README → *Fresh install → Automated install from
the vault USB*. Clean-VM run passed (2026-09-02); real hardware has not run it.
The P0 drop-in `/etc/sudoers.d/10-dotfiles-provisioning` grants the installing
user `NOPASSWD: ALL` until P3 (Damian's decision, BACKLOG #16 option c — a
command list went stale and the VM, which also has NOPASSWD ALL, could not see
it). Do not narrow it back to a list without re-measuring every P1/P2 sudo call
in a container with the real drop-in. P3 must prove removal. Empty vault
secrets are skipped by `vault-apply-manifest.sh`, never planted.

The manual sequence below is what the orchestrator runs; it is the fallback.

### Before bootstrap

```bash
ssh-keygen -t ed25519 -C "your@email.com"
cat ~/.ssh/id_ed25519.pub
```

An SSH key is only needed if you want to use SSH remotes or private forks. `bootstrap.sh` clones this repo over HTTPS by default.

If ShellGPT should be ready immediately after the dev container setup, restore `~/.config/voice-type/gemini-api-key` before `setup-damian-container.sh` or `setup-ubuntu-dev-container.sh` runs. ShellGPT reuses that same Gemini key through LiteLLM by default. ShellGPT prefers `gemini-3.1-flash-lite` and the installed `sgpt` wrapper retries `gemini-2.5-flash-lite` when the primary model is temporarily unavailable. Other supported private sources are `GEMINI_API_KEY`, `GOOGLE_API_KEY`, `OPENAI_API_KEY`, `SHELLGPT_API_KEY`, `ANTHROPIC_API_KEY`, `~/.config/ai/api.env`, `~/.config/shell_gpt/credentials.env`, and `~/.bashrc.d/ai-keys.bash`. These files are private and must not be committed to this repo.

### Step 1 — Bootstrap

```bash
bash <(curl -s https://raw.githubusercontent.com/dmwasielewski/dotfiles-sway/main/bootstrap.sh)
```

Bootstrap does:
1. Clones this repo to `~/dotfiles-sway`
2. Initialises git submodules, including `ChrisTitusTech/neovim`
3. Runs `setup.sh` — symlinks, Flatpaks, toolbox creation, fonts, Neovim config (binary from the package manager)
4. Runs `packages.sh` — installs system packages via rpm-ostree

For a disposable end-to-end validation VM:

```bash
bash ~/dotfiles-sway/scripts/create-fedora-sway-vm.sh
```

That script provisions Fedora Sway Atomic in KVM using the official Fedora Everything installer ISO, injects the host SSH public key into the guest, and runs the Phase 1 bootstrap inside the VM. Fedora live media are not used for this path because Kickstart does not support live images as an installation source.

VM validation details:
- The installer ISO checksum is verified before use.
- Kickstart is injected into the installer initrd with `virt-install --initrd-inject`.
- The Fedora ostree content URL is resolved from `https://ostree.fedoraproject.org/mirrorlist`.
- The disposable VM kickstart uses `ostreesetup --nogpg` because the Fedora 44 netinst Anaconda environment can miss the current ostree signing key even when the installer ISO checksum is valid.
- Anaconda may shut off the VM after installation; the script starts it again from disk and then waits for SSH.
- `setup-kvm.sh` defines a dedicated libvirt NAT network named `01-Host-Internet` on the first available /24 from 101, 105, 106 and 107; it does not modify libvirt's upstream `default` network.

### Step 2 — Reboot (mandatory after rpm-ostree)

```bash
systemctl reboot
```

### Step 3 — Post-reboot scripts (run in this order)

```bash
bash ~/dotfiles-sway/scripts/setup-tailscale.sh      # daemon + tray after reboot
bash ~/dotfiles-sway/scripts/check-hardware.sh       # verify GPU/VA-API/KVM
bash ~/dotfiles-sway/scripts/setup-kvm.sh            # enable libvirtd, add user to groups
# Log out and back in for group changes to take effect
bash ~/dotfiles-sway/scripts/setup-damian-container.sh   # dev toolbox
bash ~/dotfiles-sway/scripts/setup-ubuntu-dev-container.sh # Ubuntu dev distrobox
bash ~/dotfiles-sway/scripts/setup-security-container.sh # security distrobox
bash ~/dotfiles-sway/scripts/setup-onedriver.sh          # native OneDrive + Waybar indicator
```

### Step 4 — Manual post-install steps (not automated yet)

- Set `ANTHROPIC_API_KEY` in private `~/.bashrc.d/ai-keys.bash` (the unattended install plants it from the vault when `ai/anthropic.key` is filled)
- Pair Bluetooth devices manually via `bluetoothctl`
- Set up virtual machines — see KVM section below
- Log in to: Bitwarden, Obsidian, Spotify, GitHub (gh auth login), ChatGPT desktop, Claude Desktop
- OneDrive: Onedriver → add ~/OneDrive → Microsoft login → Start drive on login

---

## System layers — what is installed where

### Layer 1: Host (rpm-ostree LayeredPackages)

Managed by `packages.sh`. Install with `rpm-ostree install`, requires reboot.

| Package | Purpose |
|---|---|
| `tailscale` | Official host VPN daemon and Linux tray |
| `mako` | Notification daemon |
| `libva-utils` | VA-API hardware acceleration tools |
| `clipman` | Clipboard history manager |
| `distrobox` | Ubuntu container support |
| `unzip` | Required for font installation |
| `qemu-kvm` | KVM virtualisation engine |
| `libvirt` | Virtualisation management |
| `libvirt-daemon-config-network` | Default NAT network for VMs |
| `virt-manager` | GUI VM manager |
| `virt-viewer` | VM display viewer |
| `virt-install` | CLI VM creation |
| `bridge-utils` | Network bridging for VMs |
| `intel-media-driver` | Intel GPU only (auto-detected) |
| `wtype` | Wayland keyboard injection (voice typing) |
| `alsa-utils` | `arecord` audio recording (voice typing) |
| `gitleaks` | Secret scanner, enforced by repo `pre-push` hook |
| `ripgrep` | Neovim search dependency |
| `fd-find` | Neovim file finder dependency |
| `fzf` | Neovim fuzzy finder dependency |
| `wl-clipboard` | Neovim Wayland clipboard integration |
| `python3-virtualenv` | Neovim Python tooling dependency |
| `ShellCheck` | Neovim shell linting dependency |
| `libwebp-tools` | Neovim Markdown image paste conversion (`cwebp`) |
| `nodejs` | Neovim Node-based tooling |
| `npm` | Neovim Node package tooling |
| `make` | Neovim build/tooling dependency |
| `ffmpegthumbnailer` | yazi video-thumbnail previews |
| `wl-mirror` | HDMI mirroring for the Waybar Displays menu (`scripts/display-menu.sh`) |
| `webkit2gtk4.1` | WebKitGTK runtime for Whispering Open (Tauri) |

AMD GPU: mesa-va-drivers is already in Fedora Atomic base — no extra package needed.

**yazi** (terminal file manager, primary FM on Sway; Thunar kept as the GUI
fallback) is **not** in Fedora's repos, so it is installed user-local from its
GitHub release by `scripts/setup-yazi.sh` (into `~/.local/opt/yazi-<ver>` with
`~/.local/bin/{yazi,ya}` symlinks) — no rpm-ostree layer, no reboot. PDF previews
use `poppler-utils`, already present in the Fedora base. yazi has no self-updater
and is in no repo, so it self-registers a manifest (`~/.local/share/dotfiles-updates/yazi`)
and is the one tool tracked by the **User-local apps** source of the update module
(see *Waybar → Updates indicator*); updating re-runs `setup-yazi.sh`.

**Zed** (GUI code editor) is installed the same user-local way by
`scripts/setup-zed.sh` (official upstream binary from `zed-industries/zed`,
into `~/.local/opt/zed-<ver>` with a `~/.local/bin/zed` symlink, `.desktop` and
icons). It is **not** a Flatpak: the Flathub `dev.zed.Zed` build is an unofficial
community wrapper. Zed is an *additional* GUI editor launched on demand — no
autostart, no workspace assignment, no keybinding; Neovim stays the terminal
editor and `$EDITOR`. The version is discovered (latest stable) at runtime. Zed
**self-updates** via its built-in updater (downloads from `zed.dev`, applies with
`rsync`), so it is deliberately *not* tracked by the update module.

### Layer 2: Flatpak (GUI apps)

Managed by `setup.sh`. Installed from Flathub as user Flatpaks (`--user`) to avoid host polkit prompts during unattended setup.

| App | Flatpak ID | Purpose |
|---|---|---|
| VSCode | `com.visualstudio.code` | Code editor |
| Obsidian | `md.obsidian.Obsidian` | Notes (on demand — no autostart, no workspace) |
| Bitwarden | `com.bitwarden.desktop` | Password manager |
| Spotify | `com.spotify.Client` | Music |
| Telegram Desktop | `org.telegram.desktop` | Messaging; launched on demand |
| OBS Studio | `com.obsproject.Studio` | Screen recording |
| Kdenlive | `org.kde.kdenlive` | Video editor |
| GNOME Calculator | `org.gnome.Calculator` | Basic, scientific and programming calculations; launched on demand |
| mpv | `io.mpv.Mpv` | Video player |
| JDownloader | `org.jdownloader.JDownloader` | Download manager |
| Sticky | `com.vixalien.sticky` | Desktop sticky notes |
| Simplenote | `com.simplenote.Simplenote` | Cloud notes (Automattic; launched on demand, no autostart/workspace) |

Notes:
- **Main browser is Firefox**, which ships in the Fedora Sway Atomic **base image** (RPM `firefox`, binary `/usr/bin/firefox`, Wayland `app_id="org.mozilla.firefox"`) — it is not a Flatpak and needs no install step. It is launched on Sway start (`exec firefox`), pinned to ws2, and set as the system default via `xdg-settings` in `setup.sh`. WhatsApp is used as an ordinary Firefox tab/bookmark; ChatGPT (ws4) and Claude (ws5) have native desktop apps. There are no PWA launchers.
- `pavucontrol` is in Fedora Atomic base — no separate install needed.
- Thunderbird is installed from Flathub. NOTE: the plain `org.mozilla.Thunderbird` ID is end-of-life and rebased to `org.mozilla.thunderbird_esr` — Flathub now ships only the ESR build (no separate "release/feature" channel; for that you'd need Mozilla's tarball or an RPM). Autostart uses `scripts/launch-thunderbird.sh`, which discovers whichever Thunderbird flatpak is installed at runtime (never hardcode the ID). Account setup is manual (OAuth).
- Thunderbird profile config (`user.js`, `userChrome.css`, `userContent.css`) is stored in `thunderbird/` and applied by `scripts/setup-thunderbird.sh` after first launch.
- LibreOffice is installed as the verified Flathub Flatpak `org.libreoffice.LibreOffice` (Writer, Calc, Impress).
- NordVPN: official Linux CLI install via `bash ~/dotfiles-sway/scripts/setup-nordvpn.sh` with automatic `nordvpnd` enable/start.
- AdGuard for Linux: official CLI install via `bash ~/dotfiles-sway/scripts/setup-adguard.sh`; first-time activation/configuration remains manual.
- Whispering Open: `setup.sh` runs `scripts/setup-whispering-open.sh` as a non-blocking step. It downloads the latest GitHub release from `dmwasielewski/whispering-open` into `~/.local/opt/whispering-open`, creates `~/.local/bin/whispering-open`, and uses `applications/whispering-open.desktop` for the launcher. If the release is not ready or the network fails, setup must continue and the failure should be visible in state/log output.

### Layer 3: toolbox `damianf` (Fedora dev environment, versioned with the host unless overridden)

Managed by `scripts/setup-damian-container.sh`. By default it targets the host Fedora release and the toolbox name `damianf`. Override with `TOOLBOX_VERSION=<ver>` and `TOOLBOX_CONTAINER=<name>` for side-by-side migrations.

For toolbox cutovers across Fedora releases, use a parallel container first, verify it, then replace the old default name only at the end:
1. `TOOLBOX_CONTAINER=damian44 TOOLBOX_VERSION=44 bash ~/dotfiles-sway/scripts/setup-damian-container.sh`
2. `TOOLBOX_CONTAINER=damian44 bash ~/dotfiles-sway/scripts/verify.sh`
3. compare old and new for anything ad-hoc outside this repo
4. `podman stop damianf damian44 >/dev/null 2>&1 || true && toolbox rm -f damianf && podman rename damian44 damianf`
5. `bash ~/dotfiles-sway/scripts/verify.sh`

Normal version drift is expected during those migrations. Fedora 44, for example, uses `nodejs22` / `nodejs22-npm` instead of the older generic package names, and `mesa-dri-drivers` satisfies the old `mesa-va-drivers` capability.

| Tool | Purpose |
|---|---|
| `node 22` | Node.js runtime |
| `npm` | Package manager |
| `gh` | GitHub CLI |
| `claude` (`@anthropic-ai/claude-code`) | Claude Code CLI |
| `codex` (`@openai/codex`) | OpenAI Codex CLI |
| `deepseek` (`codewhale`) | CodeWhale TUI — npm package renamed from `deepseek-tui`; `deepseek` kept as an alias |
| `sgpt` (`shell-gpt`) | ShellGPT terminal assistant |
| `ccstatusline` | Claude Code Waybar status (bundled with claude-code) |
| `faster-whisper` | Local Whisper AI speech recognition (voice typing) |
| `markdownlint-cli2` | Markdown linting used by Chris Titus Tech's Neovim config |
| `btop`, `duf`, `bat`, `ncdu`, `rg`, `fzf`, `fd` | Terminal inspection/search tools kept in parity with `damianu` |

npm prefix is set to `~/.npm-global` — global npm packages visible from host too.

ShellGPT config is generated non-interactively by `scripts/configure-shellgpt.sh` into `~/.config/shell_gpt/.sgptrc`. The preferred provider is Gemini via LiteLLM, using the same private key file as voice typing: `~/.config/voice-type/gemini-api-key`. It sets `gemini/gemini-3.1-flash-lite` as the primary ShellGPT model and installs `~/.local/bin/sgpt` as an executable wrapper around `~/.local/bin/sgpt-cli`; the wrapper retries `gemini/gemini-2.5-flash-lite` on temporary availability errors and prints a clear diagnostic if both models fail. If Damian already has a custom unmanaged `sgpt`, the script leaves it untouched instead of overwriting it. If no private API key source exists, the config uses the placeholder `OPENAI_API_KEY=missing-shellgpt-api-key` so `sgpt` never blocks setup with an interactive prompt. Do not commit API keys to this repo.

### Layer 4: distrobox `damianu` (Ubuntu 26.04 dev/CLI parity)

Managed by `scripts/setup-ubuntu-dev-container.sh`. Use `damianu` to enter.

This is the Ubuntu userland equivalent of the Fedora toolbox. It intentionally mirrors the main AI/dev CLI stack from `damianf`:

| Tool | Purpose |
|---|---|
| `node 22` | Node.js runtime |
| `npm` | Package manager |
| `gh` | GitHub CLI |
| `claude` (`@anthropic-ai/claude-code`) | Claude Code CLI |
| `codex` (`@openai/codex`) | OpenAI Codex CLI |
| `deepseek` (`codewhale`) | CodeWhale TUI — npm package renamed from `deepseek-tui`; `deepseek` kept as an alias |
| `sgpt` (`shell-gpt`) | ShellGPT terminal assistant |
| `faster-whisper` | Local Whisper AI speech recognition library |
| `markdownlint-cli2` | Markdown linting used by Chris Titus Tech's Neovim config |
| `btop`, `duf`, `bat`, `ncdu`, `rg`, `fzf`, `fd` | Terminal inspection/search tools kept in parity with `damianf` |

It also reuses the same shared private API-key sources and ShellGPT wrapper logic as the toolbox setup.

`bat`, `fd`, and `rg` are exposed through repo-managed wrappers in `~/.local/bin` so Fedora and Ubuntu use the same command names even when Ubuntu packages provide `batcat` or `fdfind`, and so `rg` prefers the distro package over vendored copies. fzf Bash key bindings are loaded in `.bashrc` only for interactive shells; there were no existing Bash key bindings for `Ctrl-R`, `Ctrl-T`, or `Alt-C` in this repo.

Voice typing still runs through toolbox `damianf` by default; do not assume `damianu` replaces that path unless the voice-typing scripts are explicitly updated too.

### Layer 5: distrobox `security` (Ubuntu 26.04 pentesting)

Managed by `scripts/setup-security-container.sh`. Use `distrobox enter security` to enter.

**Rootless — no raw sockets.** `sudo` inside is not host root, so nmap `-sS`/`-sU`/`-O`/`-A` and ICMP/ARP discovery fail with `Couldn't open a raw socket … Operation not permitted` (measured 2026-10-30). Inside it use `nmap --unprivileged -sT …`; for raw-socket scans use the `kali-lab` VM. Do not propose `--privileged`/rootful distrobox as a quick fix without Damian deciding — it gives the pentest toolkit real root on the host.

| Category | Tools |
|---|---|
| Network | `nmap`, `masscan`, `wireshark`, `tcpdump`, `netcat`, `socat` |
| Web | `nikto`, `sqlmap`, `gobuster`, `ffuf`, `dirb`, `wfuzz` |
| Passwords | `hydra`, `john`, `hashcat`, `medusa` |
| Exploitation | `metasploit`, `evil-winrm`, `impacket`, `pwntools` |
| Enumeration | `enum4linux-ng`, `dnsutils`, `whois`, `net-tools` |
| Forensics | `binwalk`, `foremost`, `steghide`, `exiftool`, `aircrack-ng` |
| Wordlists | SecLists at `/opt/SecLists` |
| Utilities | `tmux`, `vim`, `jq`, `htop`, `btop`, `curl`, `wget`, `python3`, `git` |

Current selectable laptop networks and restore details: [VM network modes](docs/vm-network-modes.md).

### Layer 6: KVM Virtual Machines

Host hardware: ASUS Vivobook 15X OLED **M1503QA**, **Ryzen 5 5600H** (6c/12t), **38 GB RAM**, **1.8 TB NVMe**, BIOS 312. All three VMs can run simultaneously. Full measured inventory, firmware/BIOS status (BIOS is not on fwupd — check the ASUS page) and battery health: [docs/hardware.md](docs/hardware.md).

| VM | vCPU | RAM | Disk | Status |
|---|---|---|---|---|
| Windows 11 Pro | 4 | 8 GB | 80 GB qcow2 | Installed |
| Windows Server 2022 | 2 | 4 GB | 60 GB | Planned |
| Kali Linux | 2 | 4 GB | 40 GB | Installed |

**Windows 11 specifics:**
- Requires TPM 2.0 + Secure Boot (OVMF secboot firmware)
- virtio drivers required during install — use `viostor\w11\amd64` (NOT vioscsi)
- Bypass Microsoft account: Shift+F10 → `OOBE\BYPASSNRO`
- After install: run `virtio-win-guest-tools.exe` from the virtio-win ISO
- Shared folder: `~/kvm-shared` via virtiofs (requires WinFSP + VirtioFsSvc in Windows)
- Disk: `/var/lib/libvirt/images/win11.qcow2`

**Virsh commands:**
```bash
virsh --connect qemu:///system list --all
virsh --connect qemu:///system start win11
virsh --connect qemu:///system shutdown win11
virt-viewer --connect qemu:///system win11
```

---

## Sway window manager

### Modifier key
`Super` (Windows key) — `$mod` in config.

### Keyboard layout
GB layout with PL variant. Polish characters via compose key — no layout switching needed.

### Wallpaper
Solid black (`#000000`) — no image.

### Window borders
- Style: `pixel 1` (1px, no title bar)
- Focused: dark amber `#5c3000`
- Floating: no border
- Gaps: none

### Idle / lock / suspend
| Timeout | Action |
|---|---|
| 600s | Display off |
| 1200s | Screen lock (swaylock, managed login wallpaper) |
| 1800s | System suspend |
| Before sleep | Auto-lock |

Config is in `sway/config.d/90-swayidle.conf` (overrides Fedora's system default `/usr/share/sway/config.d/90-swayidle.conf` added in F44).

### Workspace layout and startup
| Workspace | Content | Routed by |
|---|---|---|
| 1 | Foot terminal | `app_id="foot"` |
| 2 | Firefox browser | `app_id="org.mozilla.firefox"` |
| 3 | Thunderbird | `app_id="(?i)^org\.mozilla\.thunderbird.*"` |
| 4 | ChatGPT desktop | `class`/`app_id` `"(?i)^chatgpt$"` (both) |
| 5 | Claude Desktop | `app_id="^com\.anthropic\.Claude$"` (native Wayland, measured) |
| 6 | Personal Windows console | virt-manager app_id/class plus `^win11edu-damian on ` title |
| 7 | VM managers (manual launch only) | virt-manager app_id/class; VirtualBox app_id/class |

**Obsidian has no workspace and no autostart** (changed 2026-10-29 at Damian's
request — it was rarely used). It is launched on demand with `Mod+D` and opens on
the focused workspace. Do not re-add a `title=".*Obsidian.*"` rule: it would pull
Obsidian (and any window whose title mentions it) onto ChatGPT's workspace 4.
`verify.sh` fails if an Obsidian `exec`/`assign` line reappears.

`~/.config/sway/config` must be a **symlink** to the repo file. On 2026-10-29 it
was found to be a plain copy from 2026-10-16 (with a hand-edited `Mod+Shift+l`
lock binding), so repo changes never reached the running Sway. It was backed up to
`~/.config/sway/config.backup-2026-10-29` and replaced with the symlink `setup.sh`
creates.

`Mod+Shift+S` re-runs the autostart script. **Since 2026-11-01 Windows is not
started automatically** (battery: measured ~27 W with the VM vs 8.7 W without).
At login and from autostart the launcher runs with `--no-start`: it opens
`virt-manager --connect qemu:///system --show-domain-console win11edu-damian` on
workspace 6 but leaves a shut-off guest off — Damian starts it with the console's
Run button. Without `--no-start` the launcher still starts a shut-off VM. virt-manager reuses the same per-domain
window, avoiding a competing virt-viewer connection. Route this title-specific
console to workspace 6 before general manager rules, with for_window rules for
late title changes. The manager list and VirtualBox are manual on workspace 7;
only the personal console opens at login. Keep startup paths in sync and the
launcher executable. This does not enable libvirt domain autostart.
`setup-kvm.sh` invokes `setup-vm-state.sh`: install libvirt/libvirt-guests into
/etc/sysconfig and enable/start libvirt-guests.service. ON_SHUTDOWN=suspend saves
running persistent guests; ON_BOOT=ignore (since 2026-11-01) keeps that saved
state on disk without starting the guest at boot — the next manual start restores
it instead of cold-booting. The personal Windows launcher reuses an already running guest. Keep shared installer state/logs and
verify.sh policy checks. Do not restart an active service: stopping it saves VMs.
Managed-save RAM files are required resume state, not disposable backups.
The personal console now uses virt-manager. If using a separate virt-viewer
for diagnostics, --attach remains necessary for SPICE listen=none. Validate
actual QEMU SPICE display channels, not merely a process or window.

Windows saved-state failures: see [Windows black-screen diagnosis](docs/windows-vm-black-screen.md).
For nested Hyper-V/VBS with stimer enabled, preserve direct mode. On 2026-10-16,
the personal VM had an active display connection but a black QEMU framebuffer
and frozen guest time; enabling stimer direct and cold-starting restored service,
and one managedsave/start test passed. Exact failure thread and a full host
reboot remain unverified. Audit other templates separately; do not auto-edit
VM hardware, discard saved state or disable security from the login launcher.

**ChatGPT needs two `assign` rules, not one.** It runs under XWayland, where sway
sees an X11 `class` and **no** `app_id` — so an `app_id` rule like Firefox's
silently never matches and the window lands wherever it opens. Both rules are in
`sway/config` on purpose so routing keeps working if OpenAI ships a native
Wayland build, which would flip which of the two applies. Verified with
`swaymsg -t get_tree`: the live window reports `app_id=None, class='Chatgpt'`.

### Key bindings summary
| Shortcut | Action |
|---|---|
| `Mod+Return` | Terminal (foot) |
| `Mod+Y` | yazi (terminal file manager) in a new terminal |
| `Mod+D` | App launcher (rofi) |
| `Mod+C` | Clipboard history (clipman + rofi) |
| `Mod+Shift+Q` | Fully close focused app (SIGTERM to its process, not just the window — so Chromium/Electron apps don't linger in the background; `scripts/close-focused-app.sh`) |
| `Mod+Shift+C` | Reload Sway config |
| `Mod+Shift+E` | Exit Sway |
| `Ctrl+Alt+L` | Lock screen (same key as KDE, Xfce, Cinnamon, MATE) |
| `Mod+T` (hold) | Voice typing — hold to record, release to transcribe and type |
| `Print` | Full screenshot → `~/Pictures/` |
| `Mod+Print` | Region screenshot (slurp) |
| `Mod+H/J/K/L` | Focus (Vim-style) |
| `Mod+Shift+H/J/K/L` | Move window |
| `Mod+1–9` | Switch workspace |
| `Mod+Shift+1–9` | Move window to workspace |
| `Mod+F` | Fullscreen |
| `Mod+Shift+Space` | Toggle floating |
| `Mod+R` | Resize mode |
| `Mod+Shift+-` / `Mod+-` | Scratchpad send / show |

---

## Waybar

Clock tooltip shows the full current weekday and date above a monthly calendar.
Today is highlighted in amber, bold and underlined. The clock uses UK English
with Monday-first weeks; left click toggles time and the weekday/date display.


- Position: **bottom**, height 25px
- Dark muted blue-slate theme (low contrast, easy on the eyes)
- App icon group: tray (ChatGPT) → OneDrive → AdGuard → NordVPN; shared slate background and no internal gaps.
- Modules right → left: `power` · app group (`nordvpn`, `adguard`, `onedriver`, tray) · clock · `updates` · `battery` (charge-limit toggle) · backlight · temp · RAM · CPU · power profile · network · audio · idle inhibitor · `claude` status
- `custom/adguard`: calls `~/.local/bin/adguard-waybar` every 10s — shows `AG`; click toggles protection on/off
- `custom/claude`: calls `~/.npm-global/bin/ccstatusline waybar` every 5s — shows Claude Code state (idle/working/waiting/error) with colour coding
- `custom/nordvpn`: calls `~/.local/bin/nordvpn-waybar` every 15s — shows `VPN`; left click toggles connect/disconnect; right click opens rofi domain whitelist prompt (`nordvpn-whitelist-domain.sh`)
- `custom/updates` reads the current snapshot every minute and on signal 8. Grey means clean, amber shows the action count, red requests a staged reboot, purple reports errors and blue means busy. Left-click opens the cached menu, right-click forces a check and middle-click shows history. The menu and the badge share `scripts/lib-updates.sh` and `scripts/updates-display.py`. Use `updates-os-details.py` for cached RPM names and held-package matching. Keep the menu and operation locks separate. Read the README section on the updates indicator for counting, priority and retries.
  - **Desktop repairs** — `setup-whispering-autostart.sh` points directly to the wrapper. Keep temporary files and backups outside `autostart/`. Never put shell substitution in an autostart entry. P1 runs `repair-composefs.py` for the specific Fedora remount failure before layering. Preserve all filesystem guards, the backup and the reboot boundary. Test with `bash tests/setup/test-desktop-repairs.sh`.
  - **Last-known-good OS cache:** `rpm-ostree upgrade --check` is slow and can fail when the third-party NordVPN rpm repo is unreachable. `os_refresh_cache` retries 3×, persists the last SUCCESSFUL result to `~/.cache/os-check.cache` (+`.ts` timestamp), and when the check fails falls back to that cached result labelled "(as of DATE — the check is failing)" instead of falsely reporting "up to date" — the same pattern apt/dnf use for cached metadata. It also keeps the check's own error text in `~/.cache/os-check.error` and prints it under the OS section: on 2026-09-02 the fallback label said "repo offline" when the truth was that `rpm-ostree uninstall chatgpt` had taken the GPG key with it and left `/etc/yum.repos.d/chatgpt.repo` pointing at it, so every check died on "Failed to download gpg key for repo 'openai-chatgpt'" and the badge served a cached result for an update already installed. Guessing the cause is the same mistake as guessing the result. `verify.sh` now fails on that leftover repo file.
  - **Held local packages (2026-12-20):** `upgrade` never updates a `LocalPackages` rpm, but `--check` keeps counting it. `os_held_only` (lib-updates.sh) hides it only when the cached diff or fallback preview shows nothing but such packages; the list is kept in `~/.cache/os-held` and shown as `Held (local package)` by badge and menu. Never widen this to other pending items. A failing `version_probe` reports its own stderr line — do not replace that with a silent stale value.
  - **Staged-update (reboot pending) detection — `staged_from_json`:** `os_staged()` reads the local `rpm-ostree status --json` `staged` boolean (`staged and not booted`), NOT the human-readable status. The old code grepped `rpm-ostree status` for the literal `(staged)`, which current rpm-ostree (F44) does not print, so a genuinely staged update was never caught and showed amber instead of red "reboot to apply". Because this reads on-disk state, it is correct even while a repo is unreachable (it does not depend on the upgrade *check*). Unit-tested in `tests/updates/` (JSON fixtures, no rpm-ostree needed); the same `staged and not booted` rule is also used by `setup-nordvpn.sh`.
  - **NordVPN repo must not freeze the indicator:** `rpm-ostree` aborts its WHOLE metadata refresh if any one enabled repo is unreachable. `repo.nordvpn.com` is regularly unreachable (most reliably while the NordVPN tunnel is connected — it stops resolving), so `nordvpn.repo` sets `skip_if_unavailable = True` on both sections (libdnf/rpm-ostree honour it) → the check completes on the Fedora repos and the indicator self-heals instead of being frozen on a stale amber. Applied by `setup-nordvpn.sh` (heredoc for fresh installs + idempotent `ensure_repo_resilient` step that heals pre-existing repo files). VPN stays connected — nothing has to be turned off.
  - **Zero-byte rpm-ostree cache recovery:** an interrupted third-party RPM download can leave a zero-byte file under `/var/cache/rpm-ostree/repomd`; rpm-ostree then reuses it and reports `cannot be verified` forever. `do_os` self-heals only when the transaction reports a verification error **and** an empty cached RPM exists: run `rpm-ostree cleanup -m`, then retry exactly once. A second failure is recorded normally. Never set `gpgcheck=0`, never loop retries, and never classify a non-empty invalid signature as cache corruption. `RPMOSTREE_REPOMD_DIR` is overridable only to keep the regression test hermetic.
  - **Container signing-key rotation recovery (2026-11-08):** a container upgrade that fails with `OpenPGP check for package "…" (/path.rpm)` gets `scripts/container-key-refresh.sh` piped in as root (`sudo -n bash -s`) and ONE retry. It refreshes only certificates whose primary fingerprint is already in the container's rpm keyring, fetched by full fingerprint from `KEY_SOURCES` key servers, proven in a throwaway `--root` against the failed package, then merged with `rpmkeys --import` and written back to local `gpgkey=file://` copies. New primary keys are refused (needs a human); never `gpgcheck=0`, never a loop. apt containers are not covered. Use `rpmkeys -Kv` — plain `-K` prints no key ID. Tests: `tests/updates/test_container_key_rotation.sh`, `tests/updates/integration/key-rotation-podman.sh`.
  - **Dependency-resolution recovery:** after `Could not depsolve transaction`, `do_os` forces `rpm-ostree refresh-md --force` and retries once, keeping the shared OS lock across both commands. Persistent conflicts remain failures with an explanation; no layer removal, protected-package override or signature bypass is automatic. Never infer a stale cache was the cause merely because refresh succeeded. Match errors only after the latest operation marker, including repeated markers across sessions, so a silent refresh failure cannot inherit an old dependency error. Covered by `tests/updates/test_os_dependency_recovery.sh`.
  - **Language packages (npm/pip inside containers):** `distrobox upgrade` / toolbox `dnf` only ever update the container's DISTRO packages, so everything installed on top of them — `claude`, `codex`, `codewhale`, `markdownlint-cli2` (`npm install -g`) and `shell-gpt`, `faster-whisper` (`pip3 install --user`) — was updated by nobody and drifted silently (BACKLOG 12, fixed 2026-09-01). `langpkg_update_rows` asks each discovered container what package managers it has and what they report as outdated; no package name appears in the code. Two things it must keep doing: (a) **deduplicate by install root** — `$HOME` is shared with every container, so `~/.npm-global` and `~/.local/lib/pythonX.Y/site-packages` are literally the same directory seen three times, and without the root the badge count is multiplied by the number of containers; (b) **take the union across containers** — `npm -g outdated` returns `{}` in toolbox `damianf` but six packages in distrobox `damianu` for the SAME prefix, because the toolbox sees `$HOME` through `/home` → `/var/home` and npm then treats the tree as linked and skips it. The union means the container that CAN see the packages decides, instead of the empty answer reading as "clean". `pip3 list` uses `--not-required` so a single `pip install shell-gpt` does not report its whole dependency tree.
  - `updates-menu.sh` (interactive, runs in foot): opens the saved snapshot immediately, refreshes in the background and checks actionable rows before installation. Keys h and r show history and refresh. menu options remain 1) Flatpak 2) Containers 3) Language packages 4) User-local apps 5) Fedora OS 6) Everything 7) Show update list q) Cancel. **Everything executes OS first**, then Flatpak → containers → language → user-local, continuing on error and prompting for a reboot only after the independent work finishes. OS updates are atomic (rpm-ostree) so a failed upgrade is inherently safe.
  - **Update log:** every action is timestamped and tee'd to `~/.local/state/dotfiles-updates.log` (output survives after the terminal closes). On any failure the menu prints the log path. Review with `tail -50 ~/.local/state/dotfiles-updates.log`.
- `custom/power`: shows ⏻ icon; click opens rofi power menu (shutdown/reboot/suspend/hibernate/logout)
- `custom/battery`: `~/.local/bin/battery-charge-limit status` every 5s (signal 9 redraws at once). It **replaces the built-in `battery` module**, which cannot colour itself by the charge limit; it keeps the same glyphs, amber below 40 % and blinking red below 20 % off AC. **Left click toggles the charge limit 80 % (battery care) ↔ 100 % (full charge)**, like MyASUS Battery Care on Windows. Colours on AC (Damian's spec, 2026-10-29): **green only while actually charging** (to 80 or 100); not charging and **above 80 %** → warning amber (`#c8a060` on `#2a2010`, class `above-care`) in either mode — full after 100 % mode, or still above 80 % in 80 % mode; not charging at/below 80 % → neutral bar colour. Plugged-in alone is not green. Off AC: no amber from this rule, only the usual 40 %/20 % warnings. The icon colour follows the battery level. Text is `level%/limit%` (e.g. `93%/80%`, `94%/100%`; plain `NN%` when the battery has no limit attribute), so the mode is visible without hovering. Charging glyph is the bolt U+F0E7 — Waybar's sample U+F2D2 is Font Awesome "window-restore" and looked like an app icon. Tooltip: limit mode, state, live power (`Power draw: N W` on battery = whole-system draw; `Charging at: N W` while charging = charge rate), time left/to limit, health (Wh vs design). The choice is saved in `~/.config/dotfiles/battery-charge-limit` (default 80) and re-applied by `status` whenever the firmware value drifts (boot/resume resets); toggle and self-heal share a `flock` (see AI_ERRORS). Verified live 2026-10-29: four toggles across poll intervals, sysfs read back each time, bar screenshot amber/green. Verified after a real reboot on 2026-11-01: attribute `root wheel rw-rw-r--`, value 80 = saved choice (ASUS reset to 100 at boot was re-applied after login). **Boot-time apply:** ASUS resets the limit to 100 % at every power-on, and the Waybar self-heal only runs after login, so the battery charged between power-on and login (measured: 80 → 87 % across a reboot that sat 10 min at the LUKS prompt). While powered off the limit held (8 % → 79/80 % over 46 h on the charger). `systemd/dotfiles-battery-charge-limit.service` (root oneshot, `After=local-fs.target`, WantedBy multi-user) runs `scripts/battery-charge-limit-boot.sh` (installed as `/usr/local/libexec/dotfiles-battery-charge-limit-boot`), which finds the newest saved choice among UID ≥ 1000 homes via `getent passwd` and calls a root copy of the tool (`/usr/local/libexec/dotfiles-battery-charge-limit apply`). Remaining uncovered window: the LUKS passphrase prompt — the choice lives on the encrypted disk; covering it would need an initramfs hook, judged not worth it on Atomic. `setup-battery-charge-limit.sh --check` (used by verify.sh) fails if the root copy is stale versus the repo tool. Writing `charge_control_end_threshold` needs no sudo because `udev/90-dotfiles-battery-charge-limit.rules` (installed once by `scripts/setup-battery-charge-limit.sh`, run from `setup.sh`) makes that one attribute group-writable for `wheel`; it fires on the battery and on the `asus-nb-wmi` driver bind, because the vendor hook may add the attribute after the battery appears. Every write is read back; a refused write is reported, never shown as the new mode. Battery discovered by sysfs `type`, never `BAT0`. Hardware without the attribute: plain battery, toggle refuses, `verify.sh` skips. Tests: `bash tests/battery/run.sh`.

**Alert thresholds:**
| Module | Warning | Critical |
|---|---|---|
| CPU | 70% | 80% |
| RAM | 70% | 80% |
| Temperature | 85°C | 95°C |
| Battery | 40% | 20% |

---

### Update regression tests

Run `bash tests/updates/run.sh`. The runner isolates HOME and all XDG paths and
provides guard stubs so fixture tests cannot call the host container runtime or
update services. HOME isolation without XDG_RUNTIME_DIR isolation is insufficient
for rootless Podman. If runtime namespace state is lost, save work and restart the
system; do not recreate containers just because passwd lookup temporarily fails.

### Container ownership and failed npm/pip checks

Container discovery assigns one runtime owner to each name. A Distrobox created
from a Fedora Toolbox image can appear in both CLI lists; Distrobox takes
precedence and that name is excluded from Toolbox updates and language queries.
The menu and Waybar indicator share this logic through scripts/lib-updates.sh.
A duplicate Toolbox entry must not trigger a sudo workaround or recreation of an
otherwise working Distrobox.

If the initial npm/pip check failed, selecting language updates (also through
Update everything) retries it once after container updates. Persistent failures
name the container and manager in the menu and indicator. The XDG cache file
update-langpkg-errors holds these names, without tokens or raw registry stderr.
An npm JSON error object or nonzero pip result is a failure, not an empty update
set. Updates are skipped until the query succeeds; no package list is guessed.

## Fonts

- **JetBrainsMono Nerd Font** — terminal + Waybar icons
- **Font Awesome 6 Free + Brands** — additional Waybar icons

Both installed to `~/.local/share/fonts/` by `setup.sh`.

---

## Neovim

Neovim is installed in two layers:

- Neovim comes from the OS package manager: `neovim` rpm on the host (`packages.sh` → rpm-ostree), `dnf` in toolbox `damianf`, `apt` in container `damianu`. It is updated by the normal system/container update flow (no user-local pinned tarball).
- `scripts/setup-neovim-config.sh` manages only the *config*: it initialises the submodule, symlinks `~/.config/nvim`, removes any leftover user-local Neovim from the old setup (a stray `~/.local/bin/nvim` would shadow the packaged one), and best-effort syncs plugins to Chris Titus Tech's `nvim-pack-lock.json` (the config's `vim.pack` needs Neovim 0.12+).

The active config is Chris Titus Tech's `titus-kickstart`, pinned as a git submodule at `nvim/christitustech`:

```bash
~/.config/nvim -> ~/dotfiles-sway/nvim/christitustech/titus-kickstart
```

Do not run Chris's `lin-depend.sh` on the Fedora Atomic host because it uses mutable-distro package managers such as `dnf` directly. Instead, keep its dependency list represented in this repo:

- host dependencies in `packages.sh`
- config symlink and plugin lockfile sync in `scripts/setup-neovim-config.sh` (the binary itself comes from the package manager)
- `markdownlint-cli2` in both dev container setup scripts via the shared `~/.npm-global` prefix
- checks in `scripts/verify.sh`

Known caveat: Chris's config includes WakaTime and an `img-clip.nvim` default path under `/home/titus/...`. Keep this documented; patch only if Damian asks to customise the upstream config.

Do not add `golang` or `luarocks` to the host layer just because Chris's `lin-depend.sh` lists them. On 2026-05-05 they caused `rpm-ostree` depsolve failures by pulling `gcc/glibc-devel` versions that did not match the active Fedora Atomic deployment. Add language-specific tooling later in toolbox or after a deployment update if Damian actually needs it.

---

## Application launchers (applications/)

WhatsApp is an ordinary Firefox tab/bookmark (no PWA). ChatGPT and Claude have
native desktop apps whose `.desktop` entries are generated at install time by
`setup-chatgpt.sh` / `setup-claude-desktop.sh` into `~/.local/share/applications`
— they are not stored in this directory.

### Whispering Open launcher

`applications/whispering-open.desktop` launches the locally installed `~/.local/bin/whispering-open`
with the WebKit/Mesa environment workarounds documented in `AI_ERRORS.md`.

Do not automate upstream Whispering AppImage/RPM downloads here. The documented stable path is
Damian's own `whispering-open` GitHub release. Keep the install step non-blocking so a missing
release does not break a fresh system install.

---

## Known issues and workarounds

| Issue | Fix |
|---|---|
| virtiofs not working in Windows 11 | Check VirtioFsSvc service is running in Windows; requires WinFSP |
| Security container missing after OS reinstall | Run `setup-security-container.sh` — distrobox must be installed first (packages.sh + reboot) |
| Bluetooth GUI applet has connection issues | Use `bluetoothctl` CLI instead |

---

## AI workflow rules

These rules apply whenever an AI assists with this project:

1. **Never use `dnf` on the host.** Host is immutable. Use `rpm-ostree install` + reboot.
2. **Never use `apt` or `dnf` directly from toolbox for host changes.** Use `flatpak-spawn --host rpm-ostree install ...`.
3. **Always use `--connect qemu:///system`** with virsh/virt-install.
4. **When the user installs or changes anything system-related**, update the relevant file:
   - New rpm-ostree package → `packages.sh`
   - New Flatpak → `setup.sh`
   - New config file → copy/symlink it into the repo + add symlink to `setup.sh`
   - New script → add to `scripts/`, make executable, document in README
   - Any change → commit + push to GitHub
5. **Config files are symlinked, not copied** — the repo is the source of truth. Edit files in `~/dotfiles-sway/`, not in `~/.config/` directly.
6. **Before pushing**, run or rely on the configured `.githooks/pre-push` hook. It executes `gitleaks detect --source . --redact --verbose` and must block pushes that contain secrets.
7. **Goal is zero manual steps** after `bootstrap.sh` + reboot + 4 post-reboot scripts. If something requires a manual step, automate it or document it clearly in README under "Manual post-install steps".
8. **Keep README.md and CLAUDE.md in sync** when adding new apps, packages, VMs, or scripts.
9. **Communicate in Polish** with the user.

---

## Claude Code configuration

Claude Code is installed inside the `damianf` toolbox container. Its configuration is stored in `~/.claude/` which is shared with the host.

### settings.json

Location: `~/.claude/settings.json` — symlinked from `dotfiles-sway/claude/settings.json` by `setup.sh`.

```json
{
  "statusLine": {
    "type": "command",
    "command": "ccstatusline",
    "padding": 0
  },
  "enabledPlugins": {
    "superpowers@claude-plugins-official": true,
    "code-simplifier@claude-plugins-official": true,
    "context7@claude-plugins-official": true
  }
}
```

- `ccstatusline` — displays Claude Code state in Waybar (idle/working/waiting/error)
- Plugins are enabled globally for all projects

### Plugins installed

All three plugins are installed automatically by `setup-damian-container.sh`:

| Plugin ID | Version | Purpose |
|---|---|---|
| `superpowers@claude-plugins-official` | 5.0.7 | Skills system — brainstorming, debugging, TDD, code review, plans, git worktrees, etc. |
| `code-simplifier@claude-plugins-official` | 1.0.0 | Code review and simplification skill |
| `context7@claude-plugins-official` | latest | Fetches live library/framework documentation on demand |

Plugins are installed from the official marketplace: `anthropics/claude-plugins-official` on GitHub.

Install command (run inside the `damianf` container):
```bash
claude plugin install superpowers@claude-plugins-official --yes
claude plugin install code-simplifier@claude-plugins-official --yes
claude plugin install context7@claude-plugins-official --yes
```

### MCP servers (cloud — require OAuth login)

These connect via the Claude.ai account and **cannot be automated** — they require browser-based OAuth login on first use. They work automatically after login is done once.

| MCP | Purpose |
|---|---|
| Gmail | Read/send email, manage labels |
| Google Calendar | List/create/update events |
| Google Drive | Read/create files |
| Slack | Read channels, send messages (requires re-auth) |
| context7 | Library docs (via plugin — no auth needed) |
| sequential-thinking | Structured reasoning tool |

To connect MCPs: open `claude.ai` → Settings → Integrations → connect each service.

### OpenAI Codex CLI

Codex CLI is installed automatically by `scripts/setup-damian-container.sh` via npm as `@openai/codex`.

Run it inside the `damianf` toolbox:
```bash
damianf
codex
```

First use requires interactive login:
```bash
codex login
```

### DeepSeek TUI → CodeWhale

The terminal AI formerly published on npm as `deepseek-tui` was **renamed to
`codewhale`** at v0.8.x. The old `deepseek-tui` package is now an empty
deprecation stub with no binary, so a wrapper that pointed at its internal path
silently broke. Setup now installs `codewhale`; the `deepseek` / `deepseek-tui`
command names are kept as aliases through `scripts/deepseek-wrapper.sh`.

The wrapper resolves its target (`codewhale` / `codewhale-tui`) on PATH — never a
hardcoded internal path — sets `NO_ANIMATIONS=1`, and passes `--no-mouse-capture`
to reduce foot/Sway repaint flicker. It is symlinked into `~/.local/bin` and
`~/.npm-global/bin`. The plain `codewhale` command (from npm's own bin) also
works directly, just without the flicker flags.

`foot/foot.ini` also sets `damage-whole-window=yes` to reduce rare full-window
TUI repaint flicker when the terminal is maximized.

## Secrets vault (encrypted USB)

All API keys/tokens live on a LUKS2-encrypted USB, one file per secret, under
`scripts/vault/` tooling. It is both the day-to-day key store and the single
source the install consumes. **Secrets never enter any repo.**

- `scripts/vault/vault` — `unlock|lock|status|get|list|env`. Device commands use
  `sudo cryptsetup`; data commands (`get`/`list`/`env`) operate on `$VAULT_MOUNT`
  and are unit-tested with plain files in `tests/vault/`.
- `scripts/vault/lib-vault.sh` — shared config + device discovery **by GPT
  `PARTLABEL=vault`** (never a hardcoded `/dev/sdX`) + the data layer.
- `scripts/vault/setup-vault-usb.sh` — DESTRUCTIVE LUKS2 setup (parted + cryptsetup,
  both in the Fedora base); re-confirms the device and requires typing its path.
- `install/manifest.toml` (`env`/`file`/`command` actions) maps install-consumed
  secrets to destinations — config, not logic; the orchestrator applies it via
  `scripts/vault/vault-apply-manifest.sh` (parsed by `vault-parse-manifest.py`,
  python3 `tomllib`).
- Backup B2: `clone-vault.sh` (second LUKS USB) + `backup-vault.sh` → `vault.age`
  (`age` ciphertext, layered via `packages.sh`) into a **private** `dotfiles-secrets`
  repo guarded by `vault-precommit-guard.sh` (only `vault.age` may be committed).
  State 2026-11-08: one keyslot, no second USB, one tested age backup
  (`~/vault-backup-2026-11-01.age`, to be moved off the laptop); the private repo
  does not exist yet. All API key/token files are still empty placeholders.
- `vault-apply-manifest.sh` skips an empty secret file (reports it, plants
  nothing); it used to export empty keys, blank the Gemini key file and run
  `nordvpn login --token ''` (`tests/vault/test_manifest_apply.sh`).
- Tests: `bash tests/vault/run.sh` (data layer, toolbox); `tests/vault/integration/`
  is host-run against a loopback LUKS image (no real hardware).
- Spec/plan: `docs/superpowers/specs/2026-06-12-secrets-vault-design.md`,
  `docs/superpowers/plans/2026-06-12-secrets-vault.md`.

### ShellGPT

User workflow: [Simple notes, English dictation and terminal help](docs/notes-and-dictation.md).
Simplenote, ShellGPT and Super+T dictation already have install integration.
Distinguish local Whisper transcription from optional cloud Gemini correction;
this shortcut outputs corrections without teaching explanations. AudioPen is
an evaluated alternative, not a selected or installed replacement.

ShellGPT is installed automatically by `scripts/setup-damian-container.sh` via `pip3 install --user "shell-gpt[litellm]"`.

Run it inside the `damianf` toolbox:
```bash
damianf
sgpt "summarise rpm-ostree status"
sgpt --shell "find large files in the current directory"
```

ShellGPT is configured non-interactively by `scripts/configure-shellgpt.sh`. The script always writes `~/.config/shell_gpt/.sgptrc` so `sgpt` never blocks setup with an API-key prompt.

Preferred source, shared with voice typing:

- `~/.config/voice-type/gemini-api-key`
- `GEMINI_API_KEY`
- `GOOGLE_API_KEY`

With that key, the generated config uses `USE_LITELLM=true` and `DEFAULT_MODEL=gemini/gemini-3.1-flash-lite`, writes `~/.bashrc.d/shellgpt-gemini.bash` to export `GEMINI_API_KEY` in toolbox shells, and installs `~/.local/bin/sgpt` as a fallback wrapper. The original ShellGPT launcher is preserved as `~/.local/bin/sgpt-cli` when the existing launcher is already repo-managed; if Damian already has a custom unmanaged `sgpt`, the script leaves it untouched and prints a warning instead of overwriting it. The wrapper retries `gemini/gemini-2.5-flash-lite` if the primary model fails with temporary availability errors such as `503`, `UNAVAILABLE`, high demand, overload, or rate limits. If both models fail, it prints a short "could not connect to the AI service" diagnostic.

For this environment, `scripts/configure-shellgpt.sh` also writes `DISABLE_STREAMING=true` into the private ShellGPT config by default. This is intentional: the current `shell-gpt` + LiteLLM + Gemini combination can produce duplicated partial output and a `CustomStreamWrapper` / `KeyboardInterrupt` traceback during streamed responses.

Other supported private sources:

- `OPENAI_API_KEY`
- `SHELLGPT_API_KEY`
- `ANTHROPIC_API_KEY`
- `~/.config/ai/api.env`
- `~/.config/shell_gpt/credentials.env`
- `~/.bashrc.d/ai-keys.bash`

Optional ShellGPT settings:

- `SHELLGPT_PROVIDER` — `auto`, `gemini`, `openai`, or `anthropic`
- `SHELLGPT_API_BASE_URL` or `API_BASE_URL` — defaults to `default`
- `SHELLGPT_DEFAULT_MODEL` or `DEFAULT_MODEL` — defaults to Gemini 3.1 Flash Lite Preview when the voice key exists, otherwise `gpt-4o`
- `SHELLGPT_USE_LITELLM` or `USE_LITELLM` — defaults to `true` for Gemini/Anthropic, otherwise `false`
- `SHELLGPT_GEMINI_PRIMARY_MODEL` and `SHELLGPT_GEMINI_FALLBACK_MODEL` — default to `gemini/gemini-3.1-flash-lite` and `gemini/gemini-2.5-flash-lite`

If no private key exists, the config contains `OPENAI_API_KEY=missing-shellgpt-api-key` and `verify.sh` reports a warning. Do not store ShellGPT API keys in this repo. The home directory is shared with the toolbox, so private files under `~/.config/` are visible where `sgpt` runs.

### Post-install login steps for AI coding CLIs

ShellGPT API configuration is automated by `scripts/configure-shellgpt.sh` from private secret sources. The following login steps still require browser or service interaction after first boot:

1. **Claude API key** — add to private `~/.bashrc.d/ai-keys.bash`:
   ```bash
   mkdir -p ~/.bashrc.d
   chmod 700 ~/.bashrc.d
   echo 'export ANTHROPIC_API_KEY="your-key-here"' > ~/.bashrc.d/ai-keys.bash
   chmod 600 ~/.bashrc.d/ai-keys.bash
   ```
   Get key at: `https://console.anthropic.com/settings/keys`

2. **Claude login** (OAuth):
   ```bash
   damianf
   claude login
   ```

3. **Codex login**:
   ```bash
   damianf
   codex login
   ```

4. **MCP integrations** — log in to each at `claude.ai` → Settings → Integrations

---

## ChatGPT desktop app (includes Codex)

OpenAI shipped an official Linux desktop app on 2026-08-11 (preview). It is
installed **user-local** by `scripts/setup-chatgpt.sh` — the official OpenAI RPM,
unpacked into `~/.local/opt/chatgpt-<version>` with a `~/.local/bin/chatgpt`
symlink and a `.desktop` entry. No rpm-ostree layer, no root, no reboot.
`packages.sh` runs it via `run_step_warn`, so a failed 435 MB third-party
download never abandons a fresh unattended install.

**There is no separate Codex application for Linux.** OpenAI merged the standalone
Codex app into the ChatGPT client in July 2026, so ChatGPT, ChatGPT Work and Codex
are three workspaces in one window — switch with the menu in the top-left corner.
The `codex` CLI in toolbox `damianf` is unaffected and stays; both use the same
OpenAI account.

### Why it must NOT be layered with rpm-ostree (2026-09-01)

It used to be layered by name from OpenAI's repo. On 2026-09-01 version
26.831.20005 changed its `%post` to write under `/var`:

```
error: Running %post for chatgpt: bwrap(/bin/sh): Child process exited with code 1
rpm-ostree(chatgpt.post): mkdir: cannot create directory '/var/lib/chatgpt':
Read-only file system
```

`/var` is read-only inside rpm-ostree's scriptlet sandbox — packages targeting
ostree systems must create their state via `systemd-tmpfiles` — and the scriptlet
runs under `set -e`. An rpm-ostree transaction is **atomic and covers the base
tree together with every layered package**, so this one third-party scriptlet
aborted `rpm-ostree upgrade` entirely: no Fedora update, security updates
included, could install while it stayed layered.

The app is a self-contained Electron tree under `usr/lib/chatgpt` with a
relocatable launcher (`dirname $(readlink -f $0)`) and no absolute paths in its
payload (checked across all 7345 files), so it never needed to be part of the OS
image. Do not propose putting it back into the OS layer unless upstream fixes the
scriptlet — `verify.sh` fails if a layered copy reappears.

Three things about the install are deliberate:

1. **Nothing is pinned or hardcoded.** The version, the package filename and its
   sha256 all come from the repository metadata (`repodata/primary.xml`) at
   runtime. `setup-chatgpt.sh --print-latest-version` reads the same metadata and
   is the version probe the update module uses.
2. **Integrity is checked, provenance is honestly not.** The sha256 from repodata
   is verified, and rpm's own header/payload digests with it; the signing key ID
   is printed so a rotation is visible. A full OpenPGP check is deliberately not
   attempted: rpm 6 cannot create its transaction lock outside the system dbpath
   (read-only on ostree, so no user-local key import), and upstream ships the key
   ONLY inside the package's own `%post` — there is no public key URL (`/gpg`,
   `/gpg.key`, `/RPM-GPG-KEY-chatgpt` all 404). A signature verified against a key
   that travelled inside the signed artefact proves consistency, not provenance.
   TLS to the vendor host is the real anchor — as it was for the layered install,
   whose `gpgcheck` used that same embedded key.
3. **Only one release directory is kept.** Each unpacked tree is ~1.4 GB, so the
   `setup-yazi.sh` habit of leaving old versions behind is not affordable; the
   script prunes superseded directories.

WhatsApp remains an ordinary Firefox tab/bookmark — no PWA launchers. Claude has
its own desktop app (next section).

## Claude Desktop

Installed user-local by `scripts/setup-claude-desktop.sh` (run from `setup.sh`,
non-blocking): Anthropic ships only a `.deb`, which is an `ar` archive holding a
tar, so it is unpacked into `~/.local/opt/claude-desktop-<version>` — no
rpm-ostree layer, no container. Version, filename and sha256 come from the apt
repository metadata at runtime; the update module tracks it via a manifest.
Autostarts on **workspace 5**; `app_id="com.anthropic.Claude"` was measured with
`swaymsg -t get_tree`. The launcher is `~/.local/bin/claude-desktop` (never
`claude` — that is the Claude Code CLI).

### Electron apps and the keyring on Sway

`gnome-keyring` is in the Fedora Sway Atomic base image and PAM unlocks it at
login (`org.freedesktop.secrets` owned by `gnome-keyring-daemon --login`). A
store/lookup round trip with `secret-tool` works without a prompt. Even so,
Chromium picks its secret-storage backend from the desktop environment and does
not recognise Sway, so Electron falls back to **`basic_text`** — a key hardcoded
into Chromium, i.e. effectively plaintext. Claude Desktop logged
`isEncryptionAvailable=false … (backend=basic_text)` and showed "No system keyring
is available", dropping its sign-in on every restart.

Fix, per app — never a global `XDG_CURRENT_DESKTOP` override (it also routes
xdg-desktop-portal backends):

| App | Measured 2026-10-29 | Fix |
|---|---|---|
| Claude Desktop | safeStorage `basic_text` (log) | wrapper `~/.local/bin/claude-desktop` adds `--password-store=gnome-libsecret`; all three `.desktop` Exec lines and Sway `exec` use it |
| Obsidian (Flatpak) | cookies `v10` (= basic_text) | `--password-store=gnome-libsecret` in `~/.var/app/md.obsidian.Obsidian/config/obsidian/user-flags.conf` (read by the Flathub launcher) |
| VS Code (Flatpak) | no data to measure; same Electron safeStorage | `"password-store": "gnome-libsecret"` in `~/.vscode/argv.json` (JSONC, edited in place) |
| ChatGPT | cookies `v11` (keyring) | none — already uses the keyring |
| Bitwarden | cookies `v11` (keyring) | none |
| Simplenote | no data to measure | none until a problem is observed |

The Flatpak part is `scripts/setup-electron-keyring.sh` (idempotent, run from
`setup.sh`); `verify.sh` sections 5b2/5b3 check all of it. How it was measured:
cookie databases store `v10`-prefixed values under basic_text and `v11` under the
keyring. A "… Safe Storage" item existing in the keyring is **not** proof — Claude
created one three seconds before logging `basic_text`.

### Rule: GUI applications belong to the Fedora layer, never a container

Damian uses Fedora as his daily desktop. A GUI application he uses every day must
be installed on the host — rpm-ostree, Flatpak, or a user-local binary — and never
inside a toolbox/distrobox exported with `distrobox-export`. Containers are
development environments here, not an app delivery mechanism.

This decides a real case: **Claude Desktop**. Anthropic released it for Linux on
2026-06-30 (beta) as **.deb only**, Ubuntu 22.04+ / Debian 12+, no RPM and no
Fedora support. Installing it into `damianu` and exporting it would work — it was
investigated and the pieces verified — but Damian rejected that route on
2026-08-14. Do not propose it again. It is now installed natively instead — the
`.deb` unpacked user-local, see *Claude Desktop* above and backlog item 13.

---

## What is complete

- [x] Sway config (borders, keybindings, idle/lock, touchpad, autostart)
- [x] Waybar (dark theme, CPU/RAM/temp/battery thresholds, Claude Code status, NordVPN/AdGuard toggles, power menu)
- [x] Foot terminal config
- [x] Mako notifications (11s auto-dismiss)
- [x] Clipboard manager (clipman + rofi)
- [x] Fonts (JetBrainsMono Nerd Font, Font Awesome)
- [x] All Flatpak apps installed via setup.sh (mpv, VSCode, Obsidian, Bitwarden, Thunderbird, LibreOffice, Spotify, OBS, Kdenlive, JDownloader, Sticky, Simplenote)
- [x] All system packages via packages.sh (rpm-ostree)
- [x] Neovim from the OS package manager (rpm-ostree/dnf/apt) with Chris Titus Tech `titus-kickstart` config
- [x] toolbox `damianf` with node, npm, gh, Claude Code, OpenAI Codex CLI, DeepSeek TUI, ShellGPT
- [x] Claude Code settings.json symlinked from dotfiles
- [x] Claude Code plugins auto-installed (superpowers, code-simplifier, context7)
- [x] distrobox `security` with full pentesting toolkit
- [x] KVM/QEMU setup script
- [x] Windows 11 Pro VM installed and running
- [x] Hardware check script (VA-API, GPU, KVM)
- [x] Firewall baseline (public zone, SSH + mDNS only)
- [x] Gitleaks installed as a required host package with repo pre-push secret scanning
- [x] bootstrap.sh — single entry point for fresh install, with step-by-step error tracking
- [x] verify.sh — full post-install verification with checklist, failure summary, and fix commands
- [x] lib-install.sh — shared state tracking (`~/.dotfiles-install-state`) used by all scripts
- [x] All install scripts write state — on error, shows exactly what failed and how to resume
- [x] NordVPN — CLI install, `nordvpnd` enable/start, and Waybar toggle helper
- [x] AdGuard for Linux — CLI install, and Waybar toggle helper
- [x] Power button — rofi power menu (shutdown/reboot/suspend/hibernate/logout)
- [x] Voice typing — push-to-talk `Mod+T` with local Whisper AI (faster-whisper, no cloud)
- [x] Whispering Open release installer — non-blocking GitHub download with desktop launcher
- [x] ChatGPT desktop app (incl. Codex) — official OpenAI RPM, unpacked user-local (never layered: its %post breaks rpm-ostree)
- [x] Claude Desktop — official .deb unpacked user-local, ws5, keyring wrapper; Electron Flatpaks pointed at the GNOME keyring

## What is planned / in progress

**The single backlog lives in [`BACKLOG.md`](BACKLOG.md)** — all open work (install-pipeline
fixes, planned VMs/features, small items) is tracked there. Do not start a parallel
TODO list here; add new items to `BACKLOG.md`.

## Optional lab tools (run manually — not part of bootstrap)

### Container backup (snapshot before experimenting)
```bash
bash ~/dotfiles-sway/scripts/backup-container.sh security
```
Creates a podman image snapshot. After breaking something:
```bash
distrobox create -i localhost/security-backup:YYYYMMDD -n security-fresh
distrobox enter security-fresh
```

### Splunk Enterprise (free, podman container)
```bash
bash ~/dotfiles-sway/scripts/setup-splunk.sh
```
Runs official `splunk/splunk:latest` image with free license (500 MB/day).
- Web UI: `http://localhost:8000`  |  Login: `admin / SplunkLab123!`
- Stop: `podman stop splunk`  |  Clean up: `podman rm -f splunk`

### Wazuh (all-in-one, podman pod)
```bash
bash ~/dotfiles-sway/scripts/setup-wazuh.sh
```
Deploys Wazuh indexer + manager + dashboard in a podman pod.
- Dashboard: `https://localhost` (accept self-signed cert)
- Login: `admin / WazuhLab123!`
- Clean up: `podman pod rm -f wazuh-pod`

### SOC learning path (beginner)

1. **Splunk Fundamentals 1** (free, splunk.com) — SPL basics, searching, reporting
2. **Wazuh documentation** (wazuh.com) — agent install, FIM, alerts
3. **Practice flow:**
   - Ingest your own logs: `podman logs splunk` → Splunk HTTP Event Collector
   - Deploy Wazuh agent on Windows 11 VM
   - Compare how Splunk and Wazuh handle the same data
4. **SC-200 specific:** Microsoft Learn path + Azure free trial for Sentinel

### MISP — Threat Intelligence Platform
```bash
bash ~/dotfiles-sway/scripts/setup-misp.sh
```
- Web UI: `https://localhost:8443`  |  Login: `admin@lab.local / MispLab123!`
- Clean up: `podman pod rm -f misp-pod`

### TheHive + Cortex — Incident Response automation (advanced)
```bash
bash ~/dotfiles-sway/scripts/setup-thehive-cortex.sh
```
- TheHive: `http://localhost:9000`  |  Cortex: `http://localhost:9001`
- First visit creates admin account; then link Cortex to TheHive via API key
- Clean up: `podman pod rm -f soc-pod`

### Windows 11 VM backup (for destructive testing)
```bash
bash ~/dotfiles-sway/scripts/backup-win11.sh            # snapshot
bash ~/dotfiles-sway/scripts/backup-win11.sh restore    # restore clean VM
```
Snapshot before running malware/attacks — restore in seconds.

### Complete SOC lab architecture
```
┌────────────────────────────────────────────────────────┐
│ Splunk :8000    Wazuh :443     MISP :8443              │  ← SIEM + Threat Intel
│ TheHive :9000   Cortex :9001                           │  ← IR Automation
│ Windows 11 VM  (Wazuh agent + Defender)                │  ← Monitored endpoint
│ Kali VM        (attack simulation)                     │  ← Red team
│ Security container (nmap, Metasploit, Wireshark)       │  ← Tools
└────────────────────────────────────────────────────────┘
```

## Thunderbird configuration

Thunderbird is installed as Flatpak. Account setup is manual (OAuth to Gmail).
Profile: `~/.var/app/<thunderbird-flatpak-id>/.thunderbird/<profile>.default-esr/`
(currently `<thunderbird-flatpak-id>` = `org.mozilla.thunderbird_esr`; each flatpak
variant has its OWN data dir, so the ID is part of the path — never assume the old
`org.mozilla.Thunderbird`).

Mako only displays notifications and does not provide notification sounds. If Thunderbird
new-mail sound is enabled but silent, check PipeWire/PulseAudio and Thunderbird sound prefs
first. The Flatpak has `pulseaudio` socket access; a practical workaround is to configure a
specific custom sound in Thunderbird instead of relying on the default system event sound.

### user.js preferences (apply automatically on start)
```
mail.mdn.receipt.request_policy = 4     → Always request read receipt
mail.dark-reader.enabled = false        → Disable Dark Reader (use light mode)
layout.css.prefers-color-scheme.content-override = 1 → Force light scheme
intl.regional_prefs.use_os_locales = true        → Use OS locale for time/date format
mail.ui.display.dateformat.today = 2             → 24-hour time in message list
mail.inappnotifications.enabled = false          → Suppress in-app notifications (TB 134+)
mailnews.start_page_override.mstone = "ignore"   → Permanently suppress start page
mailnews.start_page.enabled = false              → Disable start page (empty pane)
messenger.startup.action = 1                     → Open Inbox directly on startup

### Donation page — lessons learned
- `app.donation.eoy.version.viewed` and `mail.provider.donation_url` do NOT work in TB 134+
- `mail.inappnotifications.enabled = false` blocks the notification system that fires donation popups
- `mailnews.start_page_override.mstone = "ignore"` permanently suppresses the version-triggered start page
- `mailnews.start_page.enabled = false` disables the start page entirely (message pane stays empty until a message is clicked)
- `mailnews.start_page.url` only accepts web URLs (http/https), NOT `about:` pages
- Auto-selecting the first email requires a Thunderbird extension — not possible via prefs or userChrome.js (Flatpak install dir is read-only)
messenger.startup.action = 1                   → Skip start page, open Inbox
```

### Appearance CSS

`thunderbird/userChrome.css` is intentionally focused on the message list and folder list:

- Left folder list: `#folderTree` / **Folder Pane**.
- Middle message list: `#threadTree` / **Thread Pane**.
- Message reading area: `#messagePane` / **Message Pane**.
- `#folderTree` and `#threadTree` share `Noto Sans` at `1rem`.
- `#threadTree` uses Tokyo Night-inspired colors: background `#1a1b26`, hover `#24283b`, selected row `#283457`, normal text `#c0caf5`.
- Read messages use `font-weight: 400`; unread messages use `font-weight: 600`.
- Unread subject and unread dot use cyan `#7dcfff`; the Thunderbird "new mail" sparkle is deliberately preserved.
- Thunderbird's built-in dark message reader is still used. Its black message background is overridden to `#1a1b26` by changing `--color-gray-90` in `userContent.css` and setting the Message Pane containers (`#messagepanebox`, `#singleMessage`, `#messagepane`) in `userChrome.css`.
- The dark reader override blocks are intentionally labelled `Message body dark reader override` and `Message pane dark reader background`; remove only those blocks to restore Thunderbird defaults.
- `userContent.css` keeps old terminal-inspired rules disabled inside `@media not all` while testing Thunderbird themes.
- Before changing Thunderbird appearance again, keep a rollback copy. Current font-test snapshots are `thunderbird/userChrome.css_before_font_test` and `thunderbird/userContent.css_before_font_test`.

### Message filters TODO

After Damian recreates and tests Thunderbird message filters manually, add the relevant
`msgFilterRules.dat` files to repo automation. They should be symlinked from profile account
directories to repo-managed files so manual Thunderbird edits update the repo target, with
one-time backups before replacing any existing profile files.

## Kdenlive configuration

Kdenlive is installed as the Flathub Flatpak `org.kde.kdenlive`. Keep it in the Flatpak layer,
not rpm-ostree, because it is a GUI application and Flathub pulls matching runtime/plugin
extensions. Kdenlive effects come from MLT/frei0r/avfilter and Flatpak-provided audio plugin
extensions such as TAP/SWH when required. Do not add host-level video-effect plugin packages
unless a specific missing effect is verified inside the Flatpak build.

### Extensions (install manually from Thunderbird Add-ons)
| Extension | ID | Purpose |
|---|---|---|
| Modern Theme Green | `all4you.modernthemegreen@...` | Green UI theme (active) |
| Dark Reader | `addon@darkreader.org` | Dark mode (disabled via pref) |
| Darko | `admin@fastaddons.com_Darko` | Alternative dark mode |
| Owl | `owl@beonex.com` | Exchange/Outlook support |
| ThunderAI | `thunderai@micz.it` | AI integration |
| Send Later 3 | `sendlater3@kamens.us` | Scheduled sending |
| Quote Colors | `quotecolors@thunderbird-mail.de` | Colored quote levels |
| ImportExportTools NG | `ImportExportToolsNG@...` | Import/export |
| Thunderbird Pro | `tbpro-add-on@thunderbird.net` | Premium features |

Language packs: EN-GB, EN-US, PL (installed as Flatpak distro addons).
### 24-hour time format

Thunderbird is a Flatpak and does not inherit the system `LC_TIME` locale automatically.
`setup.sh` uses `scripts/thunderbird-id.sh` to apply `LC_TIME=en_GB.UTF-8` to
the installed variant. Check the exact value with `flatpak override --user --show "$(scripts/thunderbird-id.sh)"`
when switching to ESR. The old app ID keeps its own overrides. Additionally, `~/.config/environment.d/locale.conf` sets
`LC_TIME=en_GB.UTF-8` globally, and `sway/config` imports it into the systemd user
environment with `exec_always systemctl --user import-environment LC_TIME`.

### Replicate after fresh install
```bash
bash ~/dotfiles-sway/scripts/setup-thunderbird.sh  # auto-copies user.js + CSS to active profile
```
1. Launch Thunderbird → add accounts (OAuth)
2. Install extensions from Add-ons Manager
3. Copy `user.js` to the new profile directory

## Manual post-install steps (cannot be automated)

These require human interaction — document them so nothing is forgotten after a fresh install:

| Step | Command / Where |
|---|---|
| Set ANTHROPIC_API_KEY | `~/.bashrc.d/ai-keys.bash` with `export ANTHROPIC_API_KEY="key"` |
| Claude login (OAuth) | `damianf` → `claude login` |
| Codex login | `damianf` → `codex login` |
| OneDrive login and auto-mount | Onedriver → add ~/OneDrive → Microsoft login → drive settings → Start drive on login; tokens/cache are not restored from GitHub |
| ChatGPT desktop login | Launch `chatgpt` → sign in with the OpenAI account (same one as the `codex` CLI) |
| Claude Desktop login | Launch `claude-desktop` (ws5) → sign in with the Anthropic account; the session persists only because the wrapper selects the GNOME keyring |
| GitHub CLI login | `damianf` → `gh auth login` |
| MCP integrations (Gmail, Calendar, Drive, Slack) | `claude.ai` → Settings → Integrations |
| Bluetooth pairing | `bluetoothctl` → `power on` → `scan on` → `pair <MAC>` |
| Tailscale login | Tray menu → Log in, or `tailscale up` after post-reboot setup |
| NordVPN login | `nordvpn login` or, if browser callback fails, `nordvpn login --token <token>` |
| AdGuard first-time setup | `adguard-cli activate` → `adguard-cli configure` → `adguard-cli start` |
| Telegram Desktop login | Launch `flatpak run org.telegram.desktop`; sign in in-app; never commit session data |
| Thunderbird account setup | In-app after Flatpak install |
| Thunderbird extensions | In-app → Add-ons Manager → search by name (see thunderbird-section) |
| Thunderbird profile config | Run `bash ~/dotfiles-sway/scripts/setup-thunderbird.sh` after first Thunderbird launch |
| Bitwarden / Obsidian / Spotify login | In-app after Flatpak install |

NordVPN notes:
- `scripts/setup-nordvpn.sh` installs the CLI, enables `nordvpnd`, and symlinks the Waybar toggle helper.
- Login cannot be automated. On this setup, browser callback can fail with Flatpak browsers, so token login is the most reliable fallback.
- Generate the token in Nord Account → NordVPN → Advanced settings → Get access token.
- Preferred baseline after login: `Technology: NORDLYNX`, `Firewall: enabled`, `Routing: enabled`, `Notify: enabled`, `Auto-connect: disabled`, `Kill Switch: disabled`.
- Daily manual CLI usage: `nordvpn connect`, `nordvpn status`, `nordvpn disconnect`. Optional country selection: `nordvpn connect Poland`.
- `scripts/setup-adguard.sh` installs the official AdGuard CLI, but activation/configuration remains manual because it requires the interactive first-run wizard and license/trial choice.
- Daily AdGuard CLI usage: `adguard-cli status`, `adguard-cli start`, `adguard-cli stop`. The Waybar `AG` icon also toggles protection on click.
- `scripts/adguard-waybar.sh` is symlinked to `~/.local/bin/adguard-waybar` and shows `AG` on the Waybar (colour indicates state: green enabled, red disabled, amber needs-setup).

## OneDrive files on demand (onedriver)

OneDrive is provided by **onedriver**, a native network filesystem: cloud files
are listed in a local folder and their contents are downloaded when an app reads
them. This matches the laptop requirement to avoid downloading the whole drive.

```bash
bash ~/dotfiles-sway/scripts/setup-onedriver.sh
```

The unattended orchestrator runs this in phase P2 after Distrobox is available.
Manual bootstrap users run it after `packages.sh` and the first reboot; this
step is included in bootstrap/setup next-step output and the main install guide.
`setup-onedrive.sh` remains a compatibility alias to the new installer.
Both `onedriver` and `onedriver-launcher` run **on the Fedora host**, installed
user-local under `~/.local/opt/onedriver` and linked into `~/.local/bin`.
A rootless Distrobox named `onedrive` is used only to retrieve the RPM from
upstream's `jstaf/onedriver` COPR with package signature checking enabled.
No third-party repository or RPM is added to the Atomic host; no extra reboot or
host sudo is needed. Host FUSE and binary library compatibility are checked.
The helper is separate from `damianf`/`damianu` dev-container parity.

### First login (manual post-install step)

1. **Super+D → Onedriver**, click **+**, and select the empty **~/OneDrive** folder.
2. Sign in with the existing Microsoft account in the login window.
3. The drive appears at **~/OneDrive**. Use it from Thunar, yazi or other apps.
4. Use the gear beside the drive → **Start drive on login** for automatic mounting.

The repo installs a user-local `onedriver@.service` template. The GUI enables its
instance for the selected folder; a fresh install does not enable a mount or
open an authentication prompt before the user chooses the account.
Account tokens and cache stay private under `~/.cache/onedriver`; optional config
is `~/.config/onedriver/config.yml`. They are never committed to this repo.
Fresh systems recreate the application and service, then need Microsoft login
and the mount/autostart choice once. Closing the launcher does not stop an active
systemd mount. The GUI switch controls whether the drive is mounted.

Downloaded files occupy cache space. Already cached files can be read offline;
the filesystem is read-only offline. Programs generating previews/thumbnails can
also read files and trigger downloads. Avoid indexing or thumbnailing the entire
mount if conserving space is the goal. Upstream also notes limitations with
multi-gigabyte files because data is loaded into memory; this is not full parity
with the official Windows client.

### Updates and verification

The existing Waybar **User-local apps** updater discovers the onedriver manifest.
Its version probe queries COPR through the package container; the installer
updates that package and validates the native binaries before switching releases.
Restart the drive from the GUI after an update to load the new version.
Keep the package helper on the host's Fedora major release when migrating the OS.
`verify.sh` checks binaries, links, service, FUSE and update metadata. An unmounted
`~/OneDrive` is **pending** user login/mounting, not an installation failure.

### OneDrive icon beside the clock

All OneDrive tooltip/status messages are English. Left click opens/focuses the
Onedriver settings window; it does **not** toggle the mount. Use the drive switch
in that window to mount/unmount. AdGuard and NordVPN retain their click toggles.

Waybar uses `spacing: 0` across the whole bar: no vertical gaps between modules.
Keep the existing internal icon padding for readability.

The Waybar cloud icon, in the app group beside the tray (including ChatGPT), AdGuard and NordVPN, in one horizontal `group/apps` with the shared slate background (#1e2230) and no internal spacing or separators, checks **~/OneDrive** every 30 seconds. Green means the
folder is mounted and an authenticated Microsoft Graph root-metadata request
succeeded; red means Microsoft cannot be reached; amber means a login, permission,
service or status-check problem; grey means the folder is not mounted. Hover for
the reason and click to open/focus **Onedriver**. Start drive on login is still
configured in Onedriver, not through the indicator.

This is an availability check, **not confirmation that a file upload finished**.
It requests only metadata, never downloads the whole drive, changes cloud files,
or refreshes tokens. Tokens remain private and are never printed. Offline files
must already be cached; a cloud-only file requires a working connection. Cache
is not a permanent offline backup. Red does not prove the entire Internet is down:
DNS, a VPN, Microsoft or the local connection can also prevent access.

`scripts/onedrive-waybar.py` uses host Python 3 standard libraries and the existing
onedriver token. Both `setup.sh` and `scripts/setup-onedriver.sh` install the helper
symlink; `scripts/verify.sh` checks it. Default XDG paths and `cacheDir` in
`~/.config/onedriver/config.yml` are supported. The indicator monitors ~/OneDrive;
other mount folders require adapting the helper. After changing Waybar config,
reload its single process with `pkill -SIGUSR2 -x waybar`.

Troubleshooting: open Onedriver, check the mount switch, then verify login and
network access. User-service logs: `journalctl --user -u 'onedriver@*' -n 50`.
Do not publish `auth_tokens.json` or its contents.

### Migration from OneDriveGUI

The installer retires the old repo-managed OneDriveGUI launchers, update manifests
and GUI autostart entry. Sway no longer starts that full-sync GUI. Old application
payloads, account configuration/tokens and the previous local sync directory
(e.g. `~/OneDrive_damianw@hotmail.com`) are preserved. Stop the old synchronization
before migration and use a separate empty folder for the new mount.

Upstream documentation: [onedriver](https://github.com/jstaf/onedriver).

### Default folder opener

`setup.sh` explicitly sets `thunar.desktop` as the `inode/directory` default after
installing Zed. Onedriver and other GUI apps using GIO/xdg-open then open folders
in Thunar. Without an explicit default, Zed's desktop entry (which advertises
`inode/directory` for project folders) can be chosen instead. Yazi remains the
terminal file manager via its existing shortcut. `verify.sh` checks this handler.


## Tailscale — host daemon and Waybar tray

`packages.sh` runs `scripts/setup-tailscale.sh --repo-only` before layering
`tailscale` from the official stable Fedora repository with rpm-ostree. Package
and repository signature checks stay enabled. Updates use the existing Fedora
OS updater; do not use `tailscale update` on the Atomic host.

After reboot, unattended `orchestrate.sh` phase P2 runs
`scripts/setup-tailscale.sh`: enable/start `tailscaled`, set the current user as
operator, symlink `systemd/tailscale-systray.service` into the user manager and
enable it for `graphical-session.target`. The official Linux tray is beta and
uses the existing Waybar `tray` inside `group/apps`, beside the clock, with a
transparent dark icon. It starts/stops with the Sway graphical session and
systemd prevents duplicate instances. No extra tray app or Flatpak is needed.
All installer steps use the shared timestamped log and install-state tracking.

Manual bootstrap users must run this after the first reboot:

```bash
sudo -v
bash ~/dotfiles-sway/scripts/setup-tailscale.sh
```

**Manual post-install login:** click the Tailscale tray → Log in, or run
`tailscale up` and follow the browser link. Account authentication is deliberately
not part of unattended setup. Never commit auth keys or `/var/lib/tailscale`.
The menu manages connection and exit-node selection. Do not automatically select
an exit node, enable subnet routing, or change NordVPN/AdGuard settings.

`verify.sh` checks the host package, daemon, operator and enabled session service;
when a graphical session is active it also checks the running tray. Account
login/disconnection is pending user action, not a failed installation.
Diagnostics: `systemctl --user status tailscale-systray` and
`journalctl --user -u tailscale-systray -n 50`. The tray order is chosen by Waybar.
Official reference: https://tailscale.com/docs/features/client/linux-systray


### Tailscale coexistence validation

Follow the [four sequential repairs](docs/testing/tailscale-repair-plan.md):
1. NordVPN reachability, 2. AdGuard MagicDNS, 3. Proxmox HTTPS trust,
4. external-network access to the entire NAS. Repairs 1–2 passed the 2026-10-09 enabled-service matrix for IPv4 peer/Proxmox
ports, DNS and filtering. Full guest/remote coverage remains pending. See the repair plan.

The planned four-case AdGuard/NordVPN access matrix is documented in
[the interoperability test plan](docs/testing/tailscale-adguard-nordvpn.md).
[Measured results](docs/testing/tailscale-adguard-nordvpn-results.md) show
working Internet in all four cases, a MagicDNS timeout with AdGuard alone, and
peer/local-Proxmox connectivity timeouts while NordVPN is connected. Full
NAS/VM/LXC application coverage remains pending authenticated inventory access.
Running/tray state alone does not prove usable homelab access. Repair 1 uses
`scripts/nordvpn-homelab.py apply|check` and the mode-600 private policy
`~/.config/dotfiles/nordvpn-homelab.json`. Restore it from private backup before
setup; `setup-nordvpn.sh` applies it and `verify.sh` checks it. Missing policy
leaves existing exceptions unchanged. Only explicit RFC1918 LAN networks and
individual Tailscale IPv4 hosts (/32) are supported, with rollback of newly
added entries on failure. Apply while disconnected, then connect. No broad
CGNAT exception is installed by the NordVPN policy helper. Repair 2 adds a
root-owned DNS compatibility service for only Quad100 UDP/TCP port 53; a prepared
NordVPN transport service preserves the reserved Tailscale packet mark and
applies the NordVPN connection mark (enabled after explicit approval); setup,
verification, restart limitations and current traffic results are in the repair
plan. Proxmox TLS and full guest/external service coverage remain pending.

## Opt-in Proxmox HTTPS client trust

See [Proxmox HTTPS setup](docs/testing/proxmox-https.md). The authenticated P0
phase and manual setup apply the private pinned-CA policy; verification checks
the local trust anchor and hostname mapping. Restore private files before
automatic installation; never commit cluster certificates or real addresses.

## Fresh-install homelab configuration

See [Fedora homelab installation](docs/testing/fedora-homelab-install.md) for
all implemented connectivity changes, private backup files, encrypted-USB P0
restore order, manual bootstrap steps, login requirements and measured limits.

## Stirling PDF desktop

`scripts/setup-stirling-pdf.sh` installs the official Linux x86_64 desktop RPM
user-local, with SHA256 verified against GitHub release metadata. Preserve its
`usr/bin` and `usr/lib/Stirling PDF` layout: Tauri locates the bundled Java/backend
relative to the executable. `setup.sh` runs it in P1; `verify.sh` checks runtime
files/libraries, desktop entry, icon and update manifest. Updates use the existing
User-local apps flow. Prefer Local Only mode; cloud login is optional and manual.

Stirling desktop now uses `scripts/stirling-pdf-launcher.sh`, copied into
`~/.local/bin/stirling-pdf`, and a stable payload link at
`~/.local/opt/stirling-pdf/current`. Preserve the launcher instead of replacing
it with a direct binary symlink: it loads the application-scoped GTK target-count
compatibility shim. XWayland alone was insufficient to prevent the paste SIGSEGV.
TLS uses Fedora's complete CA bundle and remains verified. See the README's
clipboard/private HTTPS troubleshooting; desktop connectivity needs its own test.

### Managed login/lock wallpaper

`scripts/setup-login-appearance.sh` manages both SDDM and swaylock from
`assets/login.jpg` and `swaylock/config`. Called by orchestrator P0 during the
initial sudo session and by setup.sh (read-only check first). `--check` supports
host and toolbox; installation of system files must run on the host. Keep the
README appearance instructions and verify.sh check consistent. Do not restart
SDDM during a live session. File verification is not visual verification.

### Home network transitions

`home-network.py` implements an opt-in, user-level home/away state machine.
`setup-home-network.sh` installs/enables it; setup.sh uses --install-only and P2
starts it after VPN dependencies. `restore-homelab-config.py` validates and
restores private home-network.json in P0. Never commit personal network policy.
Wi-Fi SSID/key-mgmt matching survives new profile UUIDs; wired UUIDs do not.
Offline/suspend must not count as departure; manual overrides survive same-home
polls and service restarts. Check docs/home-network.md before changing transition,
recovery or DNS behavior. Run tests/home-network and restore-homelab tests.

## Update menu manifest contract

Display names in user-local rows are labels, never manifest filenames. Resolve
them with `userlocal_manifest_for_name`; fail on duplicate/missing matches.
Keep updater paths inside the repository, iterate rows on a separate FD, and
log all failures before continuing. Run `bash tests/updates/run.sh` after changes.


### VM host shutdown policy

`libvirt/libvirt-guests` is installed by `scripts/setup-vm-state.sh`:
`ON_SHUTDOWN=suspend`, `ON_BOOT=ignore`, `PERSISTENT_ONLY=true`, system QEMU URI.
Ordinary host reboot/poweroff waits for the libvirt-guests stop action; guests are
not restarted at boot (battery, Damian 2026-11-01) — their saved state is restored
when started by hand. Never restart/stop this unit just to apply
configuration: doing so saves live guests. Never claim that ExecStop failure
cancels shutdown; this hook is not a fail-closed interlock.

**Shutdown ordering, timeout and fallback** (`libvirt/libvirt-guests-dotfiles.conf`
→ `/etc/systemd/system/libvirt-guests.service.d/50-dotfiles.conf`, plus
`libvirt/libvirt-guests-fallback.sh` → `/usr/local/libexec/dotfiles-libvirt-guests-fallback`,
both installed by `setup-vm-state.sh`, followed by `daemon-reload` only):
- The vendor unit orders itself after the libvirt *sockets* only, so systemd
  stopped `libvirtd`/`virtlogd` in parallel with the save. Measured: 2026-10-29
  "Can't connect to qemu:///system. Skipping." (nothing saved); 2026-10-30 14:34
  libvirtd stopped mid-save (succeeded by luck). Fix: `After=libvirtd.service
  virtqemud.service virtlogd.service virtlockd.service` — stopped after the save.
- The vendor unit has `TimeoutStopSec=0` (infinite). 2026-10-30 14:20 a
  managedsave of win11edu-damian hung for 8+ min and the laptop had to be powered
  off by hand. Now `TimeoutStopSec=180` (normal save measured 4–7 s).
- On timeout/failure the ExecStopPost fallback aborts the save job, sends an ACPI
  shutdown (90 s), and only then `virsh destroy`s. The guest's RAM state is lost
  in that path; the host shutdown no longer hangs.
- Validated by a real reboot 2026-11-01: save 5 s, libvirt-guests stopped before
  libvirtd/virtlogd, fallback not triggered, guest resumed at boot.
- **Root cause of the 8-minute hang is not proven** (virtlogd was also stopped in
  a successful save). Do not describe it as fixed — the timeout and fallback are
  a safety net. `verify.sh` checks drop-in, fallback, merged `After=` and timeout.
  Tests: `bash tests/vm-state/run.sh` (stub virsh).
