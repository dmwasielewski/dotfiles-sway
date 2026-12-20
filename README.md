# dotfiles-sway

Personal dotfiles for Fedora Atomic Sway setup.

## What's included

### Window manager & UI
- Sway window manager config (borders, keybindings, idle/lock, screenshots, touchpad)
- Waybar status bar (bottom, muted dark theme, colour thresholds for CPU/RAM/temp/battery, Claude Code status, NordVPN toggle, AdGuard toggle, power menu)
- Autostart layout: terminal on ws1, Firefox on ws2, Thunderbird on ws3, ChatGPT on ws4, Claude Desktop on ws5, personal Windows on ws6 (Obsidian is launched on demand, no workspace)
- Foot terminal config
- Shared Bash prompt/aliases: host prompt in green, `damianf` prompt in cyan, `damianu` Distrobox prompt in cyan with package icon, `security` Distrobox prompt in red, `damianf`/`damianu` entry shortcuts, plus coloured `ls`/`ll`/`la` aliases
- Mako notification daemon (11s auto-dismiss)
- Clipboard history manager (clipman + rofi)
- JetBrainsMono Nerd Font + Font Awesome (terminal + Waybar)
- Black solid wallpaper

### Browser
- Firefox — main browser (ships in the Fedora Sway Atomic base image; the system default), opens on ws2. WhatsApp is used as an ordinary Firefox tab/bookmark. ChatGPT and Claude have their own desktop apps (see below).

### Applications (Flatpak)
- VSCode — code editor
- Obsidian — notes (launched on demand with `Mod+D`; no autostart, no workspace)
- Bitwarden — password manager
- Spotify
- Telegram Desktop — messaging (`org.telegram.desktop`, user Flatpak); installed by `setup.sh`, launched from the application menu. First login is manual; see [Telegram setup and verification](docs/telegram.md).
- OBS Studio — screen recording
- Kdenlive — video editor
- GNOME Calculator — basic, scientific and programming calculations (`org.gnome.Calculator`); launch **Calculator** from the application menu or run `flatpak run org.gnome.Calculator`. Installed automatically by `setup.sh`; updated by the Flatpak updater.
- mpv — video player
- JDownloader — download manager
- Sticky — desktop sticky notes (com.vixalien.sticky)
- Simplenote — cloud notes (com.simplenote.Simplenote; launched on demand)

### System
- `damianf` toolbox container (Fedora dev environment, versioned with the host unless overridden)
- `damianu` Ubuntu 26.04 distrobox container — Ubuntu dev/CLI environment with the same AI tools as `damianf`
- `security` Ubuntu 26.04 distrobox container — full security/pentesting toolkit
- KVM/QEMU virtualisation — virt-manager, virt-install, Windows 11 / Windows Server capable
- distrobox — for Ubuntu containers
- Screenshot tool (grim + slurp)
- Hardware acceleration (VA-API via mesa/amdgpu)
- Firewall baseline (public zone, SSH + mDNS only)
- Gitleaks secret scanner with a repo `pre-push` hook
- Voice typing — push-to-talk (`Mod+T`) with local Whisper AI + Gemini UK English correction
- Neovim — terminal editor from the OS package manager (rpm-ostree/dnf/apt, updated by the normal flow) with Chris Titus Tech `titus-kickstart` config
- Zed — official upstream GUI code editor, installed user-local; self-updates via its built-in updater (additional editor, launched on demand; Neovim stays the terminal editor)
- yazi — keyboard-driven terminal file manager (primary FM on Sway; Thunar kept as GUI fallback), with image/video/PDF previews and a `<C-o>` binding that opens the current directory in Thunar (for drag-and-drop into apps yazi can't reach)
- AI terminal tools in `damianf` toolbox and `damianu` distrobox: Claude Code, OpenAI Codex CLI, DeepSeek TUI, ShellGPT (`sgpt`)
- Dev language toolchains in both dev containers: Go, Rust (`rustup` + `rust-analyzer`, into the shared `~/.cargo`), Python tooling (`pipx` + `uv`)
- DevOps stack in both dev containers: `podman`/`docker` CLI (per-OS) plus a home-local, OS-agnostic set — `kubectl`, `helm`, `kind`, `k9s`, `opentofu` (`tofu`), `ansible`, `yq` — installed by `scripts/install-devops-tools.sh` with runtime-discovered versions
- Tailscale host daemon with official Waybar tray and session autostart
- Narrow AdGuard DNS and NordVPN transport compatibility services; [current VPN/access limitations](docs/testing/tailscale-repair-plan.md)
- NordVPN CLI with Waybar status/toggle helper (click to connect/disconnect)
- AdGuard for Linux CLI with Waybar toggle helper (click to enable/disable)
- LibreOffice — open source office suite (Writer, Calc, Impress)
- Thunderbird email client (Flatpak)
- Kdenlive video editor (Flatpak)
- Whispering Open — downloaded from the latest GitHub release when available

---

## Fresh install

There are two ways to install. **The automated one is the goal of this repo**:
one command, two passwords, no further input until the logins at the end. The
manual step-by-step path below it stays documented because it is what the
automated one runs, and it is the fallback when a phase fails.

### Automated install from the vault USB (unattended)

**You need:** a freshly installed Fedora Sway Atomic (Anaconda, disk encryption
as you like), network access to GitHub, the **vault USB** plugged in, its LUKS
passphrase, and your sudo password.

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/dmwasielewski/dotfiles-sway/main/scripts/install-from-usb.sh)
```

**What you type:** the vault passphrase once and the sudo password once. Then
leave it: the machine reboots by itself and finishes after the reboot without
anyone logging in.

| Phase | Runs | What it does |
|---|---|---|
| launcher | `scripts/install-from-usb.sh` | clones the repo, `vault unlock`, one `sudo -v`, copies the vault to `~/.local/state/dotfiles-secrets` (mode 0700), refuses to continue if 0 files were copied, `vault lock` — the USB can be removed from here on |
| **P0** | `orchestrate.sh run` | restores private homelab config from the vault copy, seeds the protected network helpers into `/etc/dotfiles`, Proxmox HTTPS trust, login/lock wallpaper, writes the **temporary** drop-in `/etc/sudoers.d/10-dotfiles-provisioning` (passwordless sudo for this user until P3), records `REPO_COMMIT` |
| **P1** | same run | `setup.sh` (symlinks, Flatpaks, fonts, user-local apps) + `packages.sh` (rpm-ostree layer), enables the user service `dotfiles-phase2.service` with linger, records the deployment ID, **reboots** |
| **P2** | `dotfiles-phase2.service` → `orchestrate.sh resume` | after the reboot, with nobody logged in: hardware check, Stirling runtime, Tailscale, KVM (+ VM shutdown policy), NordVPN (tolerated if its repo is down), AdGuard/NordVPN–Tailscale helpers, home network, the three containers (`damianf`, `damianu`, `security`), OneDrive, **applies the vault manifest**, then `verify.sh --profile post-reboot` |
| **P3** | same service | removes the sudoers drop-in and proves it is gone, wipes the secret staging copy, records `INSTALL_COMPLETE`, disables the service |

Firefox comes with Fedora Sway Atomic and is the default browser. The automated
installer does not install Vivaldi.

**Secrets.** `install/manifest.toml` *inside the vault* says where each secret
goes: `env` (an `export` line in `~/.bashrc.d/ai-keys.bash`), `file` (e.g. the
Gemini key to `~/.config/voice-type/gemini-api-key`, mode 0600) or `command`
(e.g. `nordvpn login --token {value}`). An **empty** secret file is skipped with
a message (since 2026-11-08 — before that an empty placeholder exported an empty
key, overwrote a working key file and ran a login with an empty token). On
2026-11-08 only `accounts/accounts.env`, the manifest and the vault README are
filled; every API key and token file is still an empty placeholder, so an install
today would plant nothing for them. Fill them first (`vault unlock`, edit, take a
new backup, `vault lock`).

**Watching and resuming.**

```bash
journalctl --user -u dotfiles-phase2.service -f   # live phase-2 output
cat ~/.dotfiles-install-state                      # PHASE, PHASE_FAILED, INSTALL_COMPLETE
tail -200 ~/.dotfiles-install.log                  # full timestamped output
```

A failed phase is recorded in `PHASE_FAILED` and the state does not advance past
it; the service stays enabled and retries on the next boot. To retry by hand
after fixing the cause: `~/dotfiles-sway/orchestrate.sh resume`. Phase 2 took
15 min 49 s on 2026-09-02 (containers and their toolchains); the unit has no
start timeout on purpose.

**After it finishes** only the account logins remain — see
the [manual post-install steps table](CLAUDE.md#manual-post-install-steps-cannot-be-automated)
(Claude, Codex, GitHub CLI, ChatGPT/Claude Desktop, OneDrive, Tailscale,
NordVPN if no token was in the vault, AdGuard activation, Bluetooth pairing,
in-app logins).

**How far this is proven** (details in `BACKLOG.md` #1/#5 and
`tests/orchestrate/integration/README.md`):

- ✅ 2026-08-19 — linger resumes phase 2 after the reboot with nobody logged in
  (service started 7 s after boot, first ssh login five minutes later).
- ✅ 2026-09-02 — full run on a clean disposable VM, phase 2's own `verify.sh`:
  163 passed, 0 failed.
- ⚠ Not yet through a full run: the two fixes that run produced
  (`TimeoutStartSec=infinity`, P3 records completion before disabling itself),
  and everything added since — Claude Desktop, battery charge limit, the
  libvirt-guests shutdown policy and its drop-in, the empty-secret skip.
- ⚠ **Real hardware has never run it** — but the gap that would have stopped it
  is closed. Until 2026-11-08 the temporary sudoers drop-in allowed only eight
  commands; measured in a container with it, `sudo -n true`, `install`, `cp`,
  `cmp` and `rm` were refused, so phase 2 would have stopped at `setup-kvm.sh`.
  The VM never saw this because its kickstart grants `NOPASSWD: ALL`.
  **Now (Damian's choice, BACKLOG #16 option c)** the drop-in grants passwordless
  sudo to the installing user only, from P0 to P3. Measured: that user may run
  anything without a password, another `wheel` user still needs one, and after
  removal the password is required again. The VM now tests the same privilege
  the laptop gets. P3 proves the file is gone (`sudo test -e`) and fails — the
  service retries on the next boot — if it is not. If an install is abandoned
  before P3, the grant stays: `sudo rm /etc/sudoers.d/10-dotfiles-provisioning`
  (`verify.sh` warns when passwordless sudo is still active after
  `INSTALL_COMPLETE`).

To rerun the VM validation: `bash ~/dotfiles-sway/scripts/create-fedora-sway-vm.sh`
(orchestrator mode is the default).

### Manual install (step by step)

The same steps the orchestrator runs, by hand, with you answering sudo prompts.

### Prerequisites

For existing home access and trusted Proxmox HTTPS, restore the private files
listed in [Fedora homelab installation](docs/testing/fedora-homelab-install.md)
before bootstrap, or supply them through the encrypted USB installation path.

1. Optional: generate an SSH key if you want to use SSH remotes or clone private forks:
```bash
ssh-keygen -t ed25519 -C "your@email.com"
cat ~/.ssh/id_ed25519.pub
```

`bootstrap.sh` now clones this repo over HTTPS by default, so the fresh install path does not require GitHub SSH auth.

2. Private AI API key for voice typing and ShellGPT:
```bash
mkdir -p ~/.config/voice-type
chmod 700 ~/.config/voice-type
printf '%s\n' 'your-gemini-api-key-here' > ~/.config/voice-type/gemini-api-key
chmod 600 ~/.config/voice-type/gemini-api-key
```

This file is private, outside git, and is shared with the active dev containers through the home directory. Voice typing uses it directly, and `scripts/configure-shellgpt.sh` uses the same key by default through LiteLLM. ShellGPT prefers `gemini-3.1-flash-lite` and its installed `sgpt` wrapper retries `gemini-2.5-flash-lite` if the primary model is temporarily unavailable. On a fresh machine the key should be restored from your private backup or secret manager before `setup-damian-container.sh` or `setup-ubuntu-dev-container.sh` runs.

ShellGPT also accepts `GEMINI_API_KEY`, `GOOGLE_API_KEY`, `OPENAI_API_KEY`, `SHELLGPT_API_KEY`, `ANTHROPIC_API_KEY`, `~/.config/ai/api.env`, `~/.config/shell_gpt/credentials.env`, and `~/.bashrc.d/ai-keys.bash`. Use `SHELLGPT_PROVIDER=openai`, `gemini`, or `anthropic` only when you need to override the automatic choice.

3. Run bootstrap:
```bash
bash <(curl -s https://raw.githubusercontent.com/dmwasielewski/dotfiles-sway/main/bootstrap.sh)
```

Bootstrap will:
- Clone this repository
- Initialise git submodules, including `ChrisTitusTech/neovim`
- Run setup.sh (symlinks, Flatpaks, toolbox, fonts)
- Run packages.sh (system packages via rpm-ostree)

4. Reboot after bootstrap completes:
```bash
systemctl reboot
```

5. After reboot configure Tailscale and verify hardware:
```bash
sudo -v
bash ~/dotfiles-sway/scripts/setup-tailscale.sh      # daemon + tray after reboot
sudo -v                                          # authenticate manual helper deployment
bash ~/dotfiles-sway/scripts/setup-adguard-tailscale-dns.sh
bash ~/dotfiles-sway/scripts/setup-nordvpn-tailscale-transport.sh
bash ~/dotfiles-sway/scripts/check-hardware.sh
```

6. Set up KVM virtualisation:
```bash
bash ~/dotfiles-sway/scripts/setup-kvm.sh
```
> Then log out and back in for group changes to take effect.
> The script creates its own libvirt NAT network named `01-Host-Internet` on the first available /24 from 101, 105, 106 and 107, so it does not have to rewrite libvirt's `default` network.

7. Set up the dev toolbox (node, npm, gh, Claude Code, Codex CLI, DeepSeek TUI, ShellGPT):
```bash
bash ~/dotfiles-sway/scripts/setup-damian-container.sh
```
By default the script targets the host Fedora version and the toolbox name `damianf`. You can override both for migrations:
```bash
TOOLBOX_CONTAINER=damian44 TOOLBOX_VERSION=44 bash ~/dotfiles-sway/scripts/setup-damian-container.sh
```

8. Set up the Ubuntu dev distrobox (same AI/dev CLI stack as `damianf`, but on Ubuntu 26.04):
```bash
bash ~/dotfiles-sway/scripts/setup-ubuntu-dev-container.sh
```
Use this when you want an Ubuntu userland instead of Fedora Toolbox for terminal work:
```bash
damianu
```
Dev container parity is intentional: any user-facing CLI/dev tool added to Fedora toolbox `damianf` must also be added to Ubuntu distrobox `damianu` in the same change, then covered by `scripts/verify.sh`.
Voice typing still uses toolbox `damianf` by default.

9. Install NordVPN CLI and the Waybar helper:
```bash
bash ~/dotfiles-sway/scripts/setup-nordvpn.sh
```
This also enables and starts `nordvpnd` automatically when the service unit is available.
After that, log out or reboot so the `nordvpn` group membership takes effect, then log in manually:
```bash
nordvpn login
```
If browser callback flow fails on Linux/Flatpak browsers, use a Nord Account access token instead:
```bash
nordvpn login --token <token>
```
Generate the token in Nord Account → NordVPN → Advanced settings → Get access token.

Preferred post-login settings for this setup:
```bash
nordvpn settings
```
Expected baseline:
- `Technology: NORDLYNX`
- `Firewall: enabled`
- `Routing: enabled`
- `Notify: enabled`
- `Auto-connect: disabled`
- `Kill Switch: disabled`

After restoring an optional private homelab policy, rerun
`scripts/setup-nordvpn.sh` after login and before connecting. Without a policy,
the baseline settings above are unchanged.

Daily manual CLI usage:
```bash
nordvpn connect
nordvpn status
nordvpn disconnect
```
Use `nordvpn connect <country>` for a specific country, for example:
```bash
nordvpn connect Poland
```

10. Install AdGuard for Linux:
```bash
bash ~/dotfiles-sway/scripts/setup-adguard.sh
```
This installs the official AdGuard CLI. First-time activation and configuration remain manual:
```bash
adguard-cli activate
adguard-cli configure
adguard-cli start
```
Recommended first-time setup for this laptop:
- enable protection
- keep DNS filtering local to the laptop
- do not try to replace your NAS `AdGuard Home` or your network `NextDNS` design with this client

Daily manual CLI usage:
```bash
adguard-cli status
adguard-cli start
adguard-cli stop
```

11. Create the security container:
```bash
bash ~/dotfiles-sway/scripts/setup-security-container.sh
```

12. The ChatGPT desktop app (includes Codex) is installed by `packages.sh` in
step 3, so it needs no separate step. It is **user-local** — the official OpenAI
RPM unpacked into `~/.local/opt`, not layered onto the OS — so no reboot is
involved. Sign in on first launch with the same OpenAI account used by
`codex login`. To install, upgrade or repair it on its own:
```bash
bash ~/dotfiles-sway/scripts/setup-chatgpt.sh
```
Its step is deliberately non-blocking: a failed 435 MB download from OpenAI's CDN
is recorded in the install state and reported by `verify.sh` instead of aborting
the whole install.

Claude Desktop is installed the same non-blocking, user-local way by `setup.sh`
(the official `.deb` unpacked into `~/.local/opt`), together with
`setup-electron-keyring.sh` for the Flatpak Electron apps. Sign in to Claude on
first launch. To install, upgrade or repair them on their own:
```bash
bash ~/dotfiles-sway/scripts/setup-claude-desktop.sh
bash ~/dotfiles-sway/scripts/setup-electron-keyring.sh
```

13. Install OneDrive files on demand after the first reboot:
```bash
bash ~/dotfiles-sway/scripts/setup-onedriver.sh
```
The unattended `orchestrate.sh` flow installs it automatically in phase P2;
`bootstrap.sh` prints this step for the manual installation path. The installer
also installs the Waybar cloud indicator and creates ~/OneDrive.

### Manual post-install steps — OneDrive

Open **Onedriver** (Super+D), add **~/OneDrive**, sign in to Microsoft and enable
**Start drive on login** in the drive settings. Authentication and this account
choice require user interaction. Tokens/cache stay outside GitHub; reinstalling
from the repo installs the application, not your Microsoft session or cached files.
See [OneDrive files on demand](#onedrive-files-on-demand-onedriver) for offline
behaviour, status colours, updates and troubleshooting.

14. Run full verification:
```bash
bash ~/dotfiles-sway/scripts/verify.sh
```

15. Optional: validate the fresh-install flow in a disposable Fedora Sway Atomic VM:
```bash
bash ~/dotfiles-sway/scripts/create-fedora-sway-vm.sh
```
This downloads the official Fedora Everything installer ISO, installs Fedora Sway Atomic with kickstart, injects your host SSH key for access, and runs the bootstrap phase inside the VM.
Live images are not used for this test because Fedora Kickstart does not support live media as an installation source.
The script verifies the installer ISO checksum, injects kickstart into the installer initrd, resolves the Fedora ostree content URL from the official mirrorlist, and starts the VM again if Anaconda shuts it off after installation.
For this disposable validation VM, the kickstart uses `ostreesetup --nogpg` because the Fedora 44 netinst Anaconda environment can miss the current ostree signing key even when the ISO checksum is valid.

`verify.sh` checks every component of the installation and shows a summary:
- ✓ passed / ✗ failed / ⚠ warnings
- For each failure: exact command to fix it
- Install state from `~/.dotfiles-install-state` (written by each script)
- Install log from `~/.dotfiles-install.log` with date/time on every line

If anything failed during installation, re-run the relevant script. Re-running is supported: many steps detect existing resources and skip (toolbox, Flatpaks, fonts, cloned repos), but the framework does **not** resume from saved state — most steps simply execute again and overwrite their state entry, and a few are deliberately destructive on rerun (e.g. `setup.sh` replaces `~/.bashrc` with the repo symlink). Expect repeated work rather than a pure resume. (A real state-driven resume is tracked in `BACKLOG.md`, items 1 and 7.)

### Troubleshooting install failures

Every install script writes progress to:

```bash
~/.dotfiles-install-state
```

Every install script also appends full terminal output to:

```bash
~/.dotfiles-install.log
```

Each log line starts with a timestamp, for example:

```text
[2026-04-29 20:45:12] ==> Installing Flatpaks...
```

If a fresh install fails, check the state file first to find the failed phase, then inspect the log around the same time:

```bash
cat ~/.dotfiles-install-state
tail -200 ~/.dotfiles-install.log
bash ~/dotfiles-sway/scripts/verify.sh
```

---

## Sway configuration

### Modifier key
`Super` (Windows key) — referred to as `$mod` throughout the config.

### Keyboard layout
GB layout with Polish characters via PL variant. No switching needed — Polish characters accessible via compose key combinations.

### Wallpaper
Solid black (`#000000`) — no image, no distractions.

### Window borders
- Border style: `pixel 1` (1px border, no title bar)
- Focused window border colour: dark amber `#5c3000`
- Floating windows: no border (`default_floating_border none`)
- Gaps: none (inner 0, outer 0)

### Idle & lock
| Timeout | Action |
|---|---|
| 600s (10 min) | Display off (`output * power off`) |
| 900s (15 min) | Screen locks (`swaylock`, managed login wallpaper) |
| 1200s (20 min) | System suspends (`systemctl suspend`) |
| Before sleep | Screen locks automatically |

### Touchpad
- Tap to click: enabled
- Tap button map: left / right / middle
- Natural scroll: enabled
- Disable while typing: enabled
- Middle emulation: enabled

### Workspace layout
| Workspace | Content |
|---|---|
| 1 | Foot terminal |
| 2 | Firefox browser |
| 3 | Thunderbird |
| 4 | ChatGPT desktop (ChatGPT + Work + Codex) |
| 5 | Claude Desktop |
| 6 | Personal Windows console (win11edu-damian; opens at login, Windows itself starts only when you press Run) |
| 7 | virt-manager and VirtualBox (manual launch only) |

Apps are launched by `exec` lines in `sway/config` and pinned to workspaces by
`assign` rules. ChatGPT has **two** assign rules: it runs under XWayland, where
sway sees an X11 `class` and no `app_id`, so an `app_id` rule alone would never
match — and the second rule keeps the routing correct if OpenAI later ships a
native Wayland build. Thunderbird is started via
`scripts/launch-thunderbird.sh`, which discovers the installed Thunderbird
flatpak at runtime (regular or `_esr` variant) instead of hardcoding an app ID —
Flathub deprecated the plain `org.mozilla.Thunderbird` ID in favour of
`org.mozilla.thunderbird_esr`, which silently broke the old hardcoded `exec`. The
`assign` rule matches any variant via a case-insensitive regex.

At Sway login, `scripts/launch-win11edu-damian.sh` starts `win11edu-damian`
if it is shut off, then opens only its virt-manager console on workspace 6.
An already running VM is reused. Reopening this VM from the manager reuses the
same console; no separate virt-viewer competes for its SPICE connection.
The manager list and other VM windows open manually on workspace 7, as does
VirtualBox. Title-specific Wayland/XWayland rules keep the personal console on
6 even when its title is populated after the window opens. Neither manager list
nor VirtualBox is started at login. The existing setup.sh Sway symlink and launcher
permissions reproduce this behavior. Press Super+6 for personal Windows and
Super+7 for managers. Closing a console leaves Windows running.
Logs: `~/.local/state/dotfiles-vm/win11edu-damian.log`.

`setup-kvm.sh` also configures `libvirt-guests.service` to save the RAM/device
state of running persistent VMs before host shutdown. They are **not** started again
at boot, to save battery (Windows costs ~18 W: 27 W with it vs 8.7 W without);
the saved state stays on disk and is restored when you press Run in the console
on workspace 6, so Windows continues where it left off instead of booting. Manual enablement on an existing installation:
`bash ~/dotfiles-sway/scripts/setup-vm-state.sh`. See
[VM state save and restore](docs/vm-network-modes.md#host-shutdown-and-managed-guest-save).
Allow disk space for saved RAM and let normal host shutdown finish.
This is included in every fresh automated installation: orchestrator phase P2
runs `setup-kvm.sh`, which runs `setup-vm-state.sh`. No per-VM setup is needed
for persistent guests on `qemu:///system`. Both normal reboot and poweroff are
covered, including the updater and terminal commands. `verify.sh` checks that
the installed policy matches the repository and the service is enabled/active.
The same script orders the save before `libvirtd`/`virtlogd` stop and gives it a
180 s limit: if a save ever hangs, the guest is shut down cleanly (or, after 90 s,
powered off) and the laptop still powers off instead of waiting forever.
A save failure does not automatically cancel shutdown; forced reboot or loss of
power is not protected. A full host reboot test is still pending.


For the Windows black-screen/frozen-clock incident after state restoration, see
[Windows saved-state troubleshooting](docs/windows-vm-black-screen.md). The personal
VM now has Hyper-V synthetic-timer direct mode enabled; one save/restore cycle
passed, while a complete Fedora reboot remains to be checked.

### Key bindings

#### Basics
| Shortcut | Action |
|---|---|
| `Mod+Return` | Open terminal (foot) |
| `Mod+Y` | Open yazi (terminal file manager) in a new terminal |
| `Mod+D` | Application launcher (rofi) |
| `Mod+Q` | Close focused **window** only (e.g. one browser Settings window — the rest of the app keeps running) |
| `Mod+Shift+Q` | Close the whole **app** (terminates the process, so Chromium/Electron apps don't linger) |
| `Mod+Shift+C` | Reload Sway config |
| `Mod+Shift+E` | Exit Sway session |
| `Mod+C` | Clipboard history picker (clipman + rofi) |
| `Ctrl+Alt+L` | Lock screen immediately (loginctl) — the lock key of KDE, Xfce, Cinnamon, MATE |
| `Mod+T` (hold) | Voice typing — record speech, release to transcribe and type |
| `Print` | Full screenshot → `~/Pictures/` |
| `Mod+Print` | Region screenshot (slurp) → `~/Pictures/` |

#### Focus & movement
| Shortcut | Action |
|---|---|
| `Mod+H/J/K/L` | Focus left/down/up/right (Vim-style) |
| `Mod+Arrow` | Focus with arrow keys |
| `Mod+Shift+H/J/K/L` | Move window left/down/up/right |
| `Mod+Shift+Arrow` | Move window with arrow keys |

#### Workspaces
| Shortcut | Action |
|---|---|
| `Mod+1–9` | Switch to workspace |
| `Mod+Shift+1–9` | Move window to workspace |

#### Layout
| Shortcut | Action |
|---|---|
| `Mod+B` | Split horizontal |
| `Mod+V` | Split vertical |
| `Mod+E` | Toggle split direction |
| `Mod+S` | Stacking layout |
| `Mod+W` | Tabbed layout |
| `Mod+F` | Toggle fullscreen |
| `Mod+Shift+Space` | Toggle floating |
| `Mod+Space` | Toggle focus tiling/floating |
| `Mod+A` | Focus parent container |
| `Mod+R` | Enter resize mode |

#### Scratchpad
| Shortcut | Action |
|---|---|
| `Mod+Shift+-` | Send window to scratchpad |
| `Mod+Shift+W` | Hide focused window to background ("close but not fully") — same as send-to-scratchpad, on a memorable key. Apps keep running (tray apps like Whispering Open keep their tray icon). |
| `Mod+-` | Show/cycle scratchpad (bring a hidden window back) |

#### Autostart trigger
| Shortcut | Action |
|---|---|
| `Mod+Shift+S` | Re-run autostart script (Firefox + ChatGPT + Claude Desktop + personal Windows) |

#### File manager (yazi — in-app, not Sway)
| Shortcut | Action |
|---|---|
| `Ctrl+O` | Open the current directory in Thunar (GUI) — for drag-and-drop into apps a terminal FM can't reach (e.g. WhatsApp web). Added via `prepend_keymap`, so no default yazi binding is changed. |

---

## Waybar configuration

Clock tooltip shows the full current weekday and date above a monthly calendar.
Today is highlighted in amber, bold and underlined. The clock uses UK English
with Monday-first weeks; left click toggles time and the weekday/date display.


### Position & size
- Position: **bottom**
- Height: **25px**
- Module spacing: 0px; app icons share the existing group background

### Colour theme
Dark muted blue-slate palette — low contrast, easy on the eyes.

| Element | Colour |
|---|---|
| Bar background | `rgba(20, 22, 28, 0.92)` — near-black, slightly transparent |
| Bar border (top) | `rgba(60, 65, 80, 0.6)` — subtle separator |
| Default text | `#c0c8d8` — light blue-grey |
| Module background | `#1e2230` — dark navy |
| Module text | `#8a9bb5` — muted steel blue |
| Inactive workspaces | `#7a8499` |
| Focused workspace bg | `#2a2f3d` with `#6a8caf` underline |
| Warning state | bg `#2a2010`, text `#c8a060` — amber |
| Critical state | bg `#2a0000`, text `#ff0000` — red, blinking |
| Battery charging | bg `#1a2a1a`, text `#6ab56a` — green |
| Power-saver mode | bg `#1a2a1a`, text `#5a9955` — green |
| Performance mode | bg `#2a0000`, text `#ff3333` — red warning |

### Modules

**Left:** `workspaces` · `mode` · `scratchpad`

**Centre:** `window` (focused window title)

**Right:** `claude` · `idle_inhibitor` · `pulseaudio` · `network` · `power-profiles-daemon` · `cpu` · `memory` · `temperature` · `backlight` · `adguard` · `updates` · `battery` (click: charge limit 80/100 %) · `clock` · `tray` · `nordvpn`

### Alert thresholds

| Module | Warning | Critical |
|---|---|---|
| CPU | 70% | 80% (blinking) |
| Memory | 70% | 80% (blinking) |
| Temperature | 85°C | 95°C (blinking) |
| Battery | 40% | 20% (blinking) |

**Battery charge limit (like MyASUS Battery Care).** Click the battery icon to
switch between **80 %** (battery care, default — for a laptop that lives on the
charger) and **100 %** (full charge, e.g. before a day at university). The bar shows
`level/limit`, e.g. `93%/80%` or `94%/100%`, with a bolt while charging. The tooltip also shows the live power in watts. On the charger the icon is
green while charging, warning-amber whenever it is not charging but above 80 %
(e.g. full after 100 % mode), and the normal bar colour at 80 % or below; hover shows the mode, time left
and battery health. The choice is saved and re-applied after a reboot
(verified 2026-11-01). ASUS firmware resets the limit to 100 % at every
power-on, so a small system service re-applies your choice right after the disk
is unlocked, before you log in. The only time the battery can still charge past
80 % is while the laptop waits at the disk passphrase prompt (the setting lives
on the encrypted disk); on the charger while powered off, the limit holds. One-time install (asks for the
sudo password once, run it in a terminal):

```bash
bash ~/dotfiles-sway/scripts/setup-battery-charge-limit.sh
```

Above 80 % in 80 % mode the battery is not charged: depending on the firmware's
state it either holds its level or runs the laptop from the battery down to 80 %
while the charger is plugged in (the tooltip says which). Either way the icon is
amber until 80 %, then neutral. See `docs/hardware.md` for the measurements.

### Updates indicator

The arrow next to the clock opens **System Updates** in foot. Left-click to
see the saved result immediately while a background check runs. Right-click
to check now, including release tags and version probes. Middle-click opens
the update log at the newest entry. In the menu use **1–5** for a source,
**6** for everything, **7** for details, **r** to refresh, **h** for history
and **q** to close. In history type `?FAIL` to search backwards or `q` to leave.
Opening the menu or refreshing never installs packages.

| Indicator | Meaning |
| --- | --- |
| Grey ↑ | The last complete check found no actions |
| Amber ↑ with count | Available updates and containers due for maintenance |
| Red ↑ | A deployment is staged. Reboot when ready |
| Purple ↑ | A check or installation failed. Known items remain visible |
| Blue ⟳ | Checking or applying updates |

The count adds Flatpak references, containers due after seven days, distinct
npm/pip updates, user-local apps and Fedora packages. A deployment with no
package count counts as one action. The tooltip shows the time of the last
successful check, the latest attempt, container dates and up to eight RPM
changes. Menu item 7 lists the full RPM diff when available. Security figures
come from rpm-ostree advisories. Regular is the remaining package count,
clamped to zero. These are estimates when several advisories affect one RPM.

A staged deployment takes precedence over errors in a completed check.
Incomplete results retry after 1, 5, 15 and then 30 minutes. Waybar reads the
cache every minute, refreshes on signal 8 and schedules a complete check at
login and after three hours. A missed signal gets a full heartbeat before
the watchdog considers reloading Sway. An operation lock serializes checks
and installations. A separate lock prevents duplicate menus. Failures are
recorded in `~/.local/state/dotfiles-updates.log` and shown until the affected
source succeeds. The menu rechecks package rows before installing them.

A local RPM such as `rpmfusion-free-release` can appear in `upgrade --check`
even though ordinary upgrades leave it pinned. When every changed package
matches a locally requested RPM and the base is unchanged, the tooltip
lists it as **Held (local package)**. Mixed or inconclusive results remain
visible. The detector uses the cached JSON diff first and falls back to a
locked preview on older versions. No layer is removed. ChatGPT reads gzip
or zstd primary metadata. Failed version checks remain visible.

**Update everything** runs Fedora first, continues through independent
sources after a failure and asks before rebooting. The installer links
`updates-waybar`, `updates-do` and `updates-menu` into `~/.local/bin`. They
load `lib-updates.sh`, `updates-display.py` and `updates-os-details.py` from
the same repository. `packages.sh` covers zstd, less and util-linux.
Run `bash tests/updates/run.sh` to test with isolated services and caches.

### Fedora desktop repairs

Whispering Open setup repairs its legacy XDG autostart command on existing
installations and installs a direct launcher entry on new installations.
It preserves disabled entries and custom launchers. The launcher supplies
the WebKit environment. The desktop entry never evaluates shell substitutions.

The backup lives at `~/.config/dotfiles/Whispering Open.desktop.before-dotfiles`.
Setup also moves older backups out of `autostart/`, where systemd can treat
them as additional applications. Existing backups get numbered suffixes.
To repair an existing installation without downloading the app again, run

```bash
bash scripts/setup-whispering-autostart.sh
systemctl --user daemon-reload
systemctl --user --failed
```

With autostart enabled, the next login should start one Whispering Open
service. The repair leaves the running application alone.

The unattended P1 phase checks for the [Fedora composefs remount issue](https://gitlab.com/fedora/ostree/sig/-/work_items/72)
before package layering. The repair only applies to the matching overlay
error, booted default deployment, matching filesystem UUID and stock Btrfs
root layout. It backs up `/etc/fstab` to `/etc/fstab.before-dotfiles-composefs`,
stages `rootflags=subvol=root,compress=zstd:1` and comments only the old `/`
entry. It does not mask services or reboot. Run `scripts/repair-composefs.py --check`
to inspect a candidate. After booting, check `/proc/cmdline`, `findmnt /sysroot`
and `systemctl is-active systemd-remount-fs.service`. To undo after boot,
run `sudo scripts/repair-composefs.py --undo` and reboot. Undo refuses a
changed fstab or a pending deployment. Run `bash tests/setup/test-desktop-repairs.sh`
for the fixture checks. See the [post-reboot checks](docs/handoffs/waybar-updater.md#post-reboot-result)
for the expected result on Fedora Sway Atomic 44.

### User-local manifest identity (2026-10-16)

Update rows contain display labels, not manifest filenames: `name=Stirling PDF`
is stored in `dotfiles-updates/stirling-pdf`, and `name=Onedriver` in `onedriver`.
The menu resolves the label through the manifests, refuses missing or duplicate
matches, and accepts only existing updater scripts resolving inside the dotfiles
repository. Do not construct a manifest path from a display name or rename only
one installed manifest as a workaround. Read update rows on FD 3 so an updater
reading stdin cannot consume subsequent apps. Every missing/invalid updater and
execution failure is logged as `FAIL user-local ...`; independent apps continue
and the final results report failure. Regression coverage lives in
`tests/updates/test_userlocal_identity.sh` (included by `tests/updates/run.sh`).


### Fedora dependency conflicts and repository metadata (2026-10-20)

A newer Atomic base can need exact RPM versions absent from cached or temporarily
lagging repositories. Layered build/module packages can then block the whole OS
upgrade (`Could not depsolve transaction`, sometimes mentioning protected
`systemd`). The update menu now forces `rpm-ostree refresh-md --force` and retries
the upgrade **once**, under the same lock used by the badge. This runs only after
a dependency-resolution failure, not on every badge refresh. If fresh repository
metadata still cannot satisfy dependencies, it reports a dependency conflict,
keeps the failure visible, and continues independent application updates.

Do not loop retries, remove protected packages, disable signature checks, or
automatically remove layers. Repository lag may require waiting; a conflicting
optional host layer may require an explicitly approved removal. Keep compilers
and build tooling in containers where possible. The updater cannot guarantee
that third-party packages will always match a newly published Atomic image.
The menu never reboots automatically. See `tests/updates/test_os_dependency_recovery.sh`.

### Keeping an optional VM application during a dependency conflict

Removing the application is not the only possible response. First force-refresh
repository metadata and retry once; this preserves all installed layers and was
actually tried on 2026-10-20, but the same dependency conflict remained. Keeping
VirtualBox and waiting for matching Fedora/RPM Fusion packages was the
non-removal alternative; it would postpone the blocked OS upgrade, not complete
it immediately. No synchronization date or immediate repair retaining VirtualBox
was established. Carefully sourcing matching signed dependencies or rebuilding
packages would require a separate investigation and was not tested or promised.

Damian explicitly chose removal of the temporary `VirtualBox` and
`akmod-VirtualBox` host layers so the OS update could proceed immediately. This
succeeded in staging 44.20261020.0; it does not prove that removal was the only
possible technical solution. KVM was retained and VM files were not deleted.
Removing VirtualBox from the staged deployment takes effect after reboot.
Reinstallation can be considered later when a compatible dependency set is
available; do not silently reinstall it or add it to the default bootstrap.
Never bypass package signatures or remove protected system components to retain
an optional application. See the upstream explanation of
[base/layer package matching and updates-archive](https://coreos.github.io/rpm-ostree/architecture-core/).

### Third-party repo signing key rotation — handled automatically (2026-11-08)

**What happened.** `FAIL toolbox damianf` with `Signature verification failed …
Import of the key didn't help, wrong key?` came from the manually added
`warpdotdev` repo, not from the container. Warp added a new signing subkey
(`…5AC01A19A09FA9A6`, 2026-10-30) to its existing primary key (`…D60F803F`) and
revoked the old signing subkey on 2026-11-03. The container's rpm keyring and its
local `/etc/pki/rpm-gpg/RPM-GPG-KEY-warpdotdev` held the old certificate, and dnf
re-imported that same stale file, so every new Warp package was rejected.

**What the update menu does now.** When a container upgrade (toolbox or
dnf-based distrobox) fails and the log of that run contains
`OpenPGP check for package "…" (/path/to.rpm)`, the menu pipes
`scripts/container-key-refresh.sh` into the container as root and then retries
the upgrade **once**:

1. `rpmkeys -Kv <rpm>` names the missing signing key ID (`NOKEY`).
2. For each certificate the container **already trusts** (`rpmkeys --list`), the
   updated certificate is fetched **by its full primary fingerprint** from the key
   servers in `KEY_SOURCES` (default `keys.openpgp.org`, `keyserver.ubuntu.com`).
3. gpg must parse the download as exactly that primary key, carrying a
   non-revoked signing subkey with the missing ID. A key server cannot forge that
   subkey binding without the vendor's private primary key.
4. The fix is proven in a throwaway rpm root (current certificate + download must
   verify the failed package) before the live keyring is touched.
5. `rpmkeys --import` merges the new subkey into the existing certificate (rpm 6
   merges; measured). Local `gpgkey=file://` copies of that certificate are
   rewritten, the old file kept as `.bak-YYYYMMDD`, so dnf cannot fall back to
   the stale copy again.

**What it refuses.** A signing key that belongs to **no** already-trusted
certificate — a new or replaced primary key — is never trusted automatically:
the upgrade stays failed with that reason in the log, for a human to check the
vendor's announcement. `gpgcheck` is never disabled, there is exactly one retry,
and any other error (network, dependency) never triggers a key refresh.

**Depends on:** the vendor publishing its updated certificate to a public key
server (Warp's was on both default servers within days; both default URLs are
checked against Warp's real certificate and by `test_key_sources_default.sh`).
If it is not published there, the menu reports the refusal and the manual route
remains: fetch the vendor's key file, compare the primary fingerprint, import.

**Not covered:** apt-based containers (`security`, `damianu`) use per-repo
`signed-by` keyrings; a key rotation there still needs a manual key update.

Tests: `tests/updates/test_container_key_rotation.sh` (menu wiring, stubs: one
retry, refusal, unrelated error, failing retry) and
`tests/updates/integration/key-rotation-podman.sh` (real gpg/rpm/rpmsign in a
throwaway podman container: rotation reproduced, stranger's certificate refused,
genuine one imported, package verifies, key file updated, a multi-certificate
key bundle left untouched) and `tests/updates/test_key_sources_default.sh`.
`verify.sh` checks the helper is present.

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

### Fonts
- **Primary:** JetBrainsMono Nerd Font — monospace, icons in terminal and Waybar
- **Secondary:** Font Awesome 6 Free + Font Awesome 6 Brands — additional icons

Both fonts are installed automatically by `setup.sh`.

---

### Displays menu

The monitor icon next to the power button runs `scripts/display-menu.sh`. With an
HDMI display connected it offers **Mirror laptop** (uses `wl-mirror`, layered by
`packages.sh`) or **Project workspace…**, which moves one workspace to the
projector. A watcher started by Sway mirrors the screen when HDMI is plugged in
and restores the laptop panel when it is removed. `Mod+Shift+P` returns to the
laptop panel only. The output names `eDP-1` and `HDMI-A-1` are set in the script.

## Keyboard layout

GB layout with Polish characters via PL variant. No switching needed, so the Waybar language indicator is intentionally removed.

## Bluetooth devices

Pair devices manually using bluetoothctl — the GUI applet may have connection issues:
```bash
bluetoothctl
power on
scan on
pair <MAC_ADDRESS>
```

## Notes

- `pavucontrol` is already included in Fedora Atomic base — no separate install needed
- Thunderbird is installed from Flathub as `org.mozilla.thunderbird_esr` (the plain `org.mozilla.Thunderbird` ID is end-of-life and rebased to the ESR build; Flathub ships only ESR). Autostart discovers the installed variant at runtime via `scripts/launch-thunderbird.sh`
- 24-hour time format: `LC_TIME=en_GB.UTF-8` via `~/.config/environment.d/locale.conf`, imported into the Sway session. Setup applies the same setting to the installed Thunderbird Flatpak identified by `scripts/thunderbird-id.sh`. After a change of app ID, the old override stays with the old ID. The new setting takes effect at the next Thunderbird launch.
- Thunderbird custom CSS lives in `thunderbird/userChrome.css` and `thunderbird/userContent.css`; `scripts/setup-thunderbird.sh` creates one-time `_old` backups in the active profile before applying repo-managed files
- Thunderbird message list (`#threadTree`, Thread Pane) uses a Tokyo Night-inspired style: `Noto Sans` at `1rem`, `#1a1b26` background, `#c0caf5` text, cyan unread indicator/subject (`#7dcfff`), and `font-weight: 400` for read mail vs `600` for unread mail. Folder list (`#folderTree`, Folder Pane) uses the same base font and size.
- Thunderbird message reader dark mode keeps the built-in Light/Dark toggle, but overrides the dark message background to match the Thread Pane (`#1a1b26`). This needs both `userContent.css` (`--color-gray-90`) and `userChrome.css` (`#messagepanebox`, `#singleMessage`, `#messagepane`).
- Mako displays notifications but does not play notification sounds itself. Mail sounds should be handled by Thunderbird/PipeWire; if Thunderbird's default system sound stays silent, set a concrete custom sound in Thunderbird rather than debugging Mako first.
- Kdenlive is installed as the Flathub Flatpak `org.kde.kdenlive`. Its effects/filters come from the Kdenlive/MLT stack, including bundled `frei0r`/`avfilter` support and Flatpak audio plugin extensions pulled in by Flathub; do not layer host video-effect packages unless a specific missing effect is verified.
- TODO: after Thunderbird filters are recreated manually and tested, add `msgFilterRules.dat` files to repo automation as symlinked profile files with backups.
- NordVPN: official Linux CLI install via `bash ~/dotfiles-sway/scripts/setup-nordvpn.sh` with automatic `nordvpnd` enable/start. The generated `/etc/yum.repos.d/nordvpn.repo` sets `skip_if_unavailable = True` on both sections: `repo.nordvpn.com` is regularly unreachable (most reliably while the NordVPN tunnel is connected, when it stops resolving), and without this `rpm-ostree` would abort its **entire** metadata refresh on that one third-party repo — freezing the Waybar update indicator on a stale "updates pending" amber. The setup script also heals existing repo files that predate the directive (idempotent `ensure_repo_resilient` step).
- AdGuard for Linux: official CLI install via `bash ~/dotfiles-sway/scripts/setup-adguard.sh`; first-time `activate/configure/start` stays manual
- Ubuntu dev container must be created after first reboot (distrobox installed via packages.sh)
- Rebuild Ubuntu dev container manually: `bash ~/dotfiles-sway/scripts/setup-ubuntu-dev-container.sh`
- Enter Ubuntu dev container: `damianu`
- Security container must be created after first reboot (distrobox installed via packages.sh)
- Rebuild security container manually: `bash ~/dotfiles-sway/scripts/setup-security-container.sh`
- Enter security container: `distrobox enter security`
- Default browser set to Firefox via xdg-settings

---

## Structure
```
dotfiles-sway/
├── CLAUDE.md                # AI assistant instructions (read this first)
├── sway/                    # Sway window manager config
├── waybar/                  # Waybar status bar config + style
├── foot/                    # Foot terminal config
├── mako/                    # Mako notification config
├── claude/
│   └── settings.json        # Claude Code settings (plugins, statusline) → symlinked to ~/.claude/settings.json
├── applications/            # Desktop shortcuts (Whispering Open)
├── nvim/
│   └── christitustech       # Git submodule: ChrisTitusTech/neovim, config lives in titus-kickstart/
├── .githooks/
│   └── pre-push             # Runs gitleaks before git push
├── scripts/
│   ├── lib-install.sh                 # Shared helpers: state tracking, run_step()
│   ├── verify.sh                      # Post-install verification — checks all components
│   ├── autostart.sh                   # Sway autostart: Firefox, ChatGPT, Claude Desktop, personal Windows
│   ├── check-hardware.sh              # Hardware check (GPU, VA-API, audio, ...) — writes state
│   ├── setup-kvm.sh                   # KVM/QEMU setup (libvirtd, groups, network) — writes state
│   ├── setup-neovim-config.sh         # Neovim 0.12.1 + Chris Titus Tech config symlink
│   ├── setup-nordvpn.sh               # NordVPN CLI install + nordvpnd enable/start + group setup — writes state
│   ├── setup-tailscale.sh              # Tailscale repository, post-reboot daemon/operator/tray setup
│   ├── setup-chatgpt.sh                # ChatGPT desktop app (incl. Codex): official RPM unpacked user-local into ~/.local/opt
│   ├── setup-claude-desktop.sh         # Claude Desktop: official .deb unpacked user-local + keyring wrapper
│   ├── setup-electron-keyring.sh       # Points Flatpak Electron apps (Obsidian, VS Code) at the GNOME keyring
│   ├── setup-battery-charge-limit.sh   # udev rule + Waybar battery toggle 80/100 % (battery-charge-limit.sh)
│   ├── setup-adguard.sh               # AdGuard for Linux CLI install — writes state
│   ├── setup-whispering-open.sh       # Whispering Open GitHub release download — non-blocking
│   ├── setup-damian-container.sh      # Toolbox damianf: node, npm, gh, Claude Code, Codex CLI, ShellGPT + plugins — writes state
│   ├── setup-ubuntu-dev-container.sh  # Distrobox damianu: Ubuntu 26.04 dev/AI CLI parity — writes state
│   ├── configure-shellgpt.sh          # Non-interactive ShellGPT config from private env/API files
│   ├── install-devops-tools.sh        # Home-local DevOps CLIs (kubectl/helm/kind/k9s/tofu/ansible/yq), shared across containers
│   ├── adguard-waybar.sh              # AdGuard Waybar toggle helper (AG — click to start/stop)
│   ├── onedrive-waybar.py               # OneDrive mounted/account availability and launcher focus
│   ├── nordvpn-waybar.sh              # NordVPN Waybar toggle helper (VPN — click to connect/disconnect)
│   ├── power-menu.sh                  # Rofi power menu (shutdown/reboot/suspend/hibernate/logout)
│   ├── setup-splunk.sh                # OPTIONAL — Splunk Enterprise (free) via podman (SIEM lab)
│   ├── setup-wazuh.sh                 # OPTIONAL — Wazuh all-in-one via podman (SIEM/XDR lab)
│   ├── backup-container.sh            # Snapshot a distrobox container for restore
│   ├── backup-win11.sh                # Snapshot/restore Windows 11 VM (SOC lab)
│   ├── setup-misp.sh                  # OPTIONAL — MISP threat intel platform (podman)
│   ├── setup-thehive-cortex.sh        # OPTIONAL — TheHive + Cortex IR automation (podman)
│   ├── setup-security-container.sh   # Distrobox security: pentesting toolkit — writes state
│   ├── voice-type-start.sh           # Voice typing: start recording (Mod+T press)
│   ├── voice-type-stop.sh            # Voice typing: stop recording, transcribe, inject text (Mod+T release)
│   └── voice-transcribe.py          # Whisper AI transcription (runs inside damianf toolbox)
├── setup.sh                 # Symlinks, Flatpaks, toolbox, fonts, Claude settings
├── packages.sh              # rpm-ostree system packages
└── bootstrap.sh             # Fresh install entry point
```

### Git Secret Scanning

`gitleaks` is installed as a required host package by `packages.sh`. `setup.sh` configures this repo to use `.githooks`:

```bash
git -C ~/dotfiles-sway config core.hooksPath .githooks
```

Before every `git push`, `.githooks/pre-push` runs:

```bash
gitleaks detect --source . --redact --verbose
```

If `gitleaks` is missing or detects a secret, the push is blocked. You can run the same check manually before committing:

```bash
gitleaks detect --source ~/dotfiles-sway --redact --verbose
```

---

## Whispering Open

`setup.sh` attempts to install Whispering Open from the latest GitHub release:

```bash
bash ~/dotfiles-sway/scripts/setup-whispering-open.sh
```

By default it downloads from:

```text
dmwasielewski/whispering-open
```

The installer writes the app under `~/.local/opt/whispering-open`, creates
`~/.local/bin/whispering-open`, and symlinks `applications/whispering-open.desktop` into
`~/.local/share/applications/` so it appears in `Mod+D`.

This step is intentionally non-blocking during `setup.sh`: if the GitHub release is missing,
the network is unavailable, or the asset format is unsupported, the failure is recorded in
`~/.dotfiles-install-state` and `~/.dotfiles-install.log`, then the rest of setup continues.

Supported release asset formats are AppImage, tar archives, zip archives, and RPMs that can
be unpacked locally. Override the source with:

```bash
WHISPERING_OPEN_REPO=owner/repo bash ~/dotfiles-sway/scripts/setup-whispering-open.sh
WHISPERING_OPEN_ASSET_REGEX='linux|x86_64|appimage' bash ~/dotfiles-sway/scripts/setup-whispering-open.sh
```

---

## Voice typing

For simple cross-platform notes, shortcuts and command assistance, see
[Simple notes, English dictation and terminal help](docs/notes-and-dictation.md).

Push-to-talk voice typing with local Whisper AI transcription and Gemini AI English correction.

**How to use:**
1. Hold `Mod+T` — recording starts (notification appears)
2. Speak in Polish or English
3. Release `Mod+T` — text is transcribed and typed into the active window

**Language behaviour:**
- **Polish** — transcribed locally by Whisper, typed as-is. No internet required.
- **English** — transcribed by Whisper, then sent to Gemini (UK English) for grammar and naturalness correction. Corrected text is typed.

**Setup (runs automatically during `setup-damian-container.sh`):**
- `faster-whisper` (Whisper model `small`, ~470 MB) — local speech recognition
- `google-genai` — Gemini API client for English correction
- `wtype` and `alsa-utils` (`arecord`) on the host via `packages.sh`

**Gemini API key (required for English correction):**
```bash
mkdir -p ~/.config/voice-type
echo "YOUR_GEMINI_API_KEY" > ~/.config/voice-type/gemini-api-key
chmod 600 ~/.config/voice-type/gemini-api-key
```

Voice correction tries Gemini models in this order:

1. `gemini-3.1-flash-lite`
2. `gemini-2.5-flash-lite`

Override with `VOICE_TYPE_GEMINI_MODELS` as a comma-separated list if needed.
Get a free key at: https://aistudio.google.com

**Performance (Ryzen 5 5600H, CPU only):**
- First run after boot: ~15–20 s (Whisper model loads from disk)
- Subsequent runs: ~10–15 s per utterance (+ ~1 s Gemini API for English)

**To increase accuracy (slower):** edit `scripts/voice-transcribe.py` and change `"small"` to `"medium"`.

**Audio file:** recorded to `~/.cache/voice-type/voice-input.wav`, deleted after transcription.

---

## Neovim

Modern text editor — Vim fork with Lua config, built-in LSP, and a large plugin ecosystem.

This setup uses:
- **Neovim from the OS package manager** — the host `neovim` rpm (`packages.sh`, via rpm-ostree), `dnf` inside the Fedora toolbox `damianf`, and `apt` inside the Ubuntu container `damianu`. The binary is therefore kept up to date by the normal system/container update flow — no user-local pinned tarball any more.
- Chris Titus Tech's Neovim config as a git submodule: `nvim/christitustech`
- `~/.config/nvim` symlinked to `~/dotfiles-sway/nvim/christitustech/titus-kickstart`
- Plugins synced headlessly to Chris's `nvim-pack-lock.json` during `scripts/setup-neovim-config.sh`

**Version note:** Chris Titus Tech's config uses `vim.pack`, a Neovim **0.12+** feature. Fedora (`dnf`/rpm-ostree) currently ships 0.12.2; Ubuntu's `apt` may be older (e.g. 0.11.6), where the config and plugin sync can be limited. Most dev work happens in the Fedora toolbox, so this is acceptable; the Ubuntu config is reconciled separately if needed.

**Install or repair the config:**
```bash
bash ~/dotfiles-sway/scripts/setup-neovim-config.sh
```
This script no longer installs the binary. It initialises the config submodule, symlinks `~/.config/nvim`, removes any leftover user-local Neovim from the old setup (a stray `~/.local/bin/nvim` would shadow the packaged one), and headlessly syncs plugins to the lockfile (best-effort — skipped with a note if no `nvim` is on `PATH` yet, e.g. during a pre-reboot host setup).

The plugin-sync CLI dependencies are layered by `packages.sh`: `ripgrep`, `fd-find`, `fzf`, `wl-clipboard`, `python3-virtualenv`, `ShellCheck`, `libwebp-tools`, `nodejs`, `npm`, and `make`. `markdownlint-cli2` is installed into the shared `~/.npm-global` prefix by both dev container setup scripts.

Because `~` is shared into both dev containers, the same `~/.config/nvim` is available everywhere; the `nvim` binary is each environment's own packaged build.

**Open a file:**
```bash
nvim filename.txt
```

**Basic usage:**
| Key | Action |
|---|---|
| `i` | Enter insert mode (start typing) |
| `Esc` | Return to normal mode |
| `:w` | Save file |
| `:q` | Quit |
| `:wq` | Save and quit |
| `:q!` | Quit without saving |
| `h/j/k/l` | Move left/down/up/right |
| `dd` | Delete current line |
| `u` | Undo |
| `Ctrl+r` | Redo |
| `/text` | Search for "text" |
| `n` | Next search result |

**Modes:**
- **Normal mode** — default, for navigation and commands (press `Esc` to get here)
- **Insert mode** — for typing text (press `i`)
- **Visual mode** — for selecting text (press `v`)
- **Command mode** — for `:w`, `:q` etc. (press `:`)

**Config file:** `~/.config/nvim/init.lua` from Chris Titus Tech's `titus-kickstart`.

**Important:** Chris's config includes WakaTime and an image-paste plugin with Chris's own default website image path. If you do not use WakaTime, ignore its prompt or disable that plugin later in the submodule/fork workflow.

---

## Zed

A high-performance, GPU-accelerated **GUI** code editor (Wayland/Vulkan). Zed is an *additional* editor, not a replacement for Neovim:

- **Neovim** stays the terminal editor — used inside `foot` and inside the dev containers, over SSH, and as `$EDITOR` for `git commit` etc.
- **Zed** is a graphical app launched on demand (like Obsidian/Firefox), for larger editing sessions where a GUI is nicer.

This setup uses:
- The **official upstream** Zed binary from `zed-industries/zed` GitHub releases, installed to a versioned directory under `~/.local/opt/zed-<version>/` (mirrors how nvim and yazi are installed). The version is discovered (latest stable) at runtime — nothing is hardcoded.
- `~/.local/bin/zed` symlink → the versioned launcher, so `zed` is on `$PATH`.
- A `dev.zed.Zed.desktop` entry plus the bundled icons in `~/.local/share`, so app launchers (`$mod+d`) can start it.

**Why not Flatpak or rpm-ostree:** the Flathub build (`dev.zed.Zed`) is an *unofficial community wrapper* not supported by Zed Industries, and Zed is not in Fedora's repos. A user-local install of the official binary avoids both the unofficial wrapper and an rpm-ostree layer (no root, no reboot).

**No autostart / no keybinding / no workspace assignment** — by design. Zed is opened manually when needed; `$EDITOR` is left as Neovim.

**Updates: Zed updates itself.** Zed has a built-in auto-updater that checks `zed.dev`, downloads the new release and applies it in place (it uses `rsync`, which is in the Fedora base). So unlike yazi, Zed is *not* tracked by the dotfiles update app — there is nothing to wire in. `setup-zed.sh` is only needed for the first install (or to reinstall).

**Install or reinstall:**
```bash
bash ~/dotfiles-sway/scripts/setup-zed.sh
```
The asset is ~140 MB. Pin a specific version with `ZED_VERSION=v1.5.3`, or reuse an already-downloaded tarball with `ZED_TARBALL=/path/to/zed-linux-x86_64.tar.gz` to skip the download.

**Open a file or folder:**
```bash
zed .              # open current directory
zed filename.txt   # open a file
```

---

## Developer ecosystem

### Architecture
```
Host (rpm-ostree immutable)
│
├─ Flatpak apps
│   └─ User Flatpaks from Flathub: Obsidian, Thunderbird, VSCode, Bitwarden, Spotify, OBS, Kdenlive, mpv, JDownloader
│
├─ toolbox: damianf (Fedora version follows the host by default) — dev/DevOps
│   ├─ node 22
│   ├─ npm
│   ├─ git
│   ├─ gh (GitHub CLI)
│   ├─ claude (Claude Code)
│   ├─ codex (OpenAI Codex CLI)
│   ├─ deepseek (CodeWhale TUI, formerly deepseek-tui)
│   ├─ sgpt (ShellGPT terminal assistant)
│   ├─ ccstatusline (Claude Code Waybar integration)
│   ├─ faster-whisper (local Whisper AI for voice typing)
│   ├─ terminal tools: btop, duf, bat, ncdu, rg, fzf, fd
│   ├─ languages: go, rust (rustup + rust-analyzer), python (pipx + uv)
│   ├─ DevOps: podman/docker CLI, kubectl, helm, kind, k9s, tofu, ansible, yq
│   └─ nvim (shared user-local Neovim + Chris Titus Tech config)
│
├─ distrobox: damianu (Ubuntu 26.04) — Ubuntu userland with AI/dev CLI parity
│   ├─ node 22
│   ├─ npm
│   ├─ git
│   ├─ gh (GitHub CLI)
│   ├─ claude (Claude Code)
│   ├─ codex (OpenAI Codex CLI)
│   ├─ deepseek (CodeWhale TUI, formerly deepseek-tui)
│   ├─ sgpt (ShellGPT terminal assistant)
│   ├─ markdownlint-cli2
│   ├─ faster-whisper
│   ├─ terminal tools: btop, duf, bat, ncdu, rg, fzf, fd
│   ├─ languages: go, rust (rustup + rust-analyzer), python (pipx + uv)
│   ├─ DevOps: podman/docker CLI, kubectl, helm, kind, k9s, tofu, ansible, yq
│   └─ nvim (shared user-local Neovim + Chris Titus Tech config)
│
└─ distrobox: security (Ubuntu 26.04) — pentesting & security research
    ├─ Network:    nmap, masscan, wireshark, tcpdump, netcat, socat
    ├─ Web:        nikto, sqlmap, gobuster, ffuf, dirb, wfuzz, burpsuite
    ├─ Passwords:  hydra, john, hashcat, medusa
    ├─ Exploit:    metasploit, evil-winrm, impacket, pwntools
    ├─ Recon:      enum4linux-ng, dnsutils, whois, net-tools
    ├─ Forensics:  binwalk, foremost, steghide, exiftool, aircrack-ng
    ├─ Wordlists:  SecLists at /opt/SecLists
    └─ Utils:      tmux, vim, jq, htop, btop, curl, wget, git, python3
```

### Container engine (Podman) — host engine, not nested

The dev containers (`damianf`, `damianu`) are themselves **rootless Podman containers**. Running Podman *again* inside them (nested rootless) **does not work** — it fails with `cannot re-exec process to join the existing user namespace`. So `kind`, `docker run`, etc. cannot use a nested engine.

Instead, the containers act as **remote clients of the host's Podman engine**:

1. The host runs the user Podman socket — `systemctl --user enable --now podman.socket` (done by `setup.sh`).
2. Each container ships `/etc/containers/containers.conf.d/99-host-engine.conf` with `remote = true` pointing at `unix:///run/user/<uid>/podman/podman.sock` (written by the container setup scripts). This makes plain `podman`/`docker` talk to the host engine transparently — no flags needed.
3. `KIND_EXPERIMENTAL_PROVIDER=podman` is exported in `.bashrc` (the host engine is rootless Podman, there is no Docker daemon).
4. Rootless `kind` needs cgroup delegation — `setup.sh` writes `/etc/systemd/system/user@.service.d/delegate.conf` with `Delegate=cpu cpuset io memory pids` (takes effect after the next login).

Consequence: containers (and clusters) created by either dev container run on the **one shared host engine**, so they are visible from `damianf`, `damianu`, and the host alike. The config file lives in each container's `/etc` (not the shared `$HOME`) so it never forces the host's own Podman into remote mode.

### Setup dev toolbox
```bash
bash ~/dotfiles-sway/scripts/setup-damian-container.sh
```

### Setup Ubuntu dev distrobox
```bash
bash ~/dotfiles-sway/scripts/setup-ubuntu-dev-container.sh
```

### Enter current toolbox
```bash
damianf
```

### Enter Ubuntu dev distrobox
```bash
damianu
```

### Run Claude Code
```bash
# Inside damianf container
claude
```

### Run OpenAI Codex CLI
```bash
# Inside damianf container
codex
```

### Run the ChatGPT desktop app (includes Codex)
```bash
# On the host — no container
chatgpt
```

Installed by `scripts/setup-chatgpt.sh` into `~/.local/opt/chatgpt-<version>`.
It is deliberately **not** layered with rpm-ostree: from version 26.831 upstream's
`%post` writes under `/var`, which is read-only in rpm-ostree's scriptlet sandbox,
and because an rpm-ostree transaction is atomic that one failure blocked *every*
OS update — Fedora security updates included. `verify.sh` fails if a layered copy
reappears. ChatGPT, ChatGPT Work and Codex are three
workspaces inside one window — switch with the menu in the top-left corner. **There
is no separate Codex application for Linux**; OpenAI merged the standalone Codex app
into the ChatGPT client in July 2026. The `codex` CLI above is unaffected and both
use the same OpenAI account.

### Run Claude Desktop
```bash
# On the host — no container (`claude` is the Claude Code CLI, a different program)
claude-desktop
```

Installed by `scripts/setup-claude-desktop.sh` (run from `setup.sh`) into
`~/.local/opt/claude-desktop-<version>`: Anthropic ships only a `.deb`, which is
unpacked user-local — no rpm-ostree layer, no container. It autostarts on
workspace 5 (`app_id="com.anthropic.Claude"`); updates come through the Waybar
update menu, *User-local apps*. First start: sign in in the app.

### Electron apps and the keyring (Sway)

`gnome-keyring` ships in the base image and is unlocked at login, but Electron
does not recognise Sway as a desktop with a keyring and silently falls back to
`basic_text` (plaintext) secret storage. Claude Desktop then shows *"No system
keyring is available"* and forgets the sign-in on every restart. The fix is the
per-app switch `--password-store=gnome-libsecret` — never a global
`XDG_CURRENT_DESKTOP` change, which would also re-route xdg-desktop-portal:

- **Claude Desktop** — `~/.local/bin/claude-desktop` is a wrapper adding the flag;
  the `.desktop` entry and Sway autostart both use it.
- **Obsidian, VS Code** (Flatpak) — `scripts/setup-electron-keyring.sh` writes the
  flag to Obsidian's `user-flags.conf` and `"password-store": "gnome-libsecret"` to
  `~/.vscode/argv.json`.
- **ChatGPT, Bitwarden** — measured as already using the keyring; left alone.

After the change an app may ask you to sign in once more. `verify.sh` checks all of
it. To test the keyring itself: `secret-tool store --label=t t x <<< ok &&
secret-tool lookup t x; secret-tool clear t x` should print `ok` without a prompt.

### Run the DeepSeek/CodeWhale TUI
```bash
# Inside damianf container
deepseek        # alias — the npm package was renamed deepseek-tui → codewhale
# codewhale     # the new command name also works directly
```

The npm package `deepseek-tui` was **renamed to `codewhale`** at v0.8.x. Setup installs `codewhale`; `~/.local/bin/deepseek`, `~/.local/bin/deepseek-tui` and the matching `~/.npm-global/bin/*` entries are aliases that wrap it with `NO_ANIMATIONS=1` and `--no-mouse-capture` to avoid foot/Sway repaint flicker.

`foot/foot.ini` also enables `damage-whole-window=yes`, which reduces rare full-window TUI repaint flicker when the terminal is maximized.

### Terminal utility tools

Both dev containers install the same terminal inspection/search tools:

| Tool | Purpose |
|---|---|
| `btop` | interactive process/resource monitor |
| `duf` | readable disk/filesystem usage overview |
| `bat` | syntax-highlighted pager; wrapper handles Ubuntu `batcat` |
| `ncdu` | interactive disk usage browser |
| `rg` | ripgrep text search; wrapper prefers distro `/usr/bin/rg` |
| `fzf` | fuzzy finder with Bash key bindings loaded from `.bashrc` |
| `fd` | fast file finder; wrapper handles Ubuntu `fdfind` |

The fzf Bash integration is loaded only for interactive shells and uses the upstream default bindings: `Ctrl-R`, `Ctrl-T`, and `Alt-C`. This repo does not bind those key sequences elsewhere in Bash.

### Toolbox migration

When the host Fedora version moves forward, migrate the dev toolbox in parallel instead of replacing it in place.

1. Create a new versioned toolbox alongside the old one:
```bash
TOOLBOX_CONTAINER=damian44 TOOLBOX_VERSION=44 bash ~/dotfiles-sway/scripts/setup-damian-container.sh
```
2. Verify the new toolbox:
```bash
TOOLBOX_CONTAINER=damian44 bash ~/dotfiles-sway/scripts/verify.sh
```
3. Compare old and new manually for anything ad-hoc you installed outside the script.
4. Point any custom helpers that depend on a toolbox name at the new container. `scripts/voice-type-stop.sh` and `scripts/verify.sh` both respect `TOOLBOX_CONTAINER`.
5. Keep the old toolbox until you have finished a full work session inside the new one.
6. When you are satisfied, remove the old toolbox and rename the validated replacement back to `damianf` so the default automation keeps working:
```bash
podman stop damianf damian44 >/dev/null 2>&1 || true
toolbox rm -f damianf
podman rename damian44 damianf
```
7. Re-run verification against the restored default name:
```bash
bash ~/dotfiles-sway/scripts/verify.sh
```
8. Expect a few Fedora-version package name changes during this cutover. For example:
   - `nodejs` / `nodejs-npm` on Fedora 43 become `nodejs22` / `nodejs22-npm` on Fedora 44.
   - `mesa-va-drivers` can be satisfied by `mesa-dri-drivers` on Fedora 44.
   - If Fedora no longer ships a specific Java major version, install the nearest supported runtime and verify that your own scripts do not pin the removed version.

### Run ShellGPT
```bash
# Inside damianf container
sgpt "explain rpm-ostree status"
sgpt --shell "show listening ports"
```

ShellGPT is installed automatically by `scripts/setup-damian-container.sh` via `pip3 install --user "shell-gpt[litellm]"`.

ShellGPT is configured non-interactively by `scripts/configure-shellgpt.sh`. The script always writes `~/.config/shell_gpt/.sgptrc` so `sgpt` never blocks setup with an API-key prompt.

By default ShellGPT reuses the same private Gemini API key as voice typing:

- `~/.config/voice-type/gemini-api-key`
- `GEMINI_API_KEY`
- `GOOGLE_API_KEY`

When that key exists, the script configures:

- `USE_LITELLM=true`
- `DEFAULT_MODEL=gemini/gemini-3.1-flash-lite`
- `~/.bashrc.d/shellgpt-gemini.bash` to export `GEMINI_API_KEY` inside the toolbox shell
- `~/.local/bin/sgpt` wrapper around `~/.local/bin/sgpt-cli`; it retries `gemini/gemini-2.5-flash-lite` when the primary model fails with temporary availability errors such as `503`, `UNAVAILABLE`, high demand, overload, or rate limits

If both the primary model and fallback fail, `sgpt` prints a short diagnostic:

```text
sgpt: could not connect to the AI service.
Check your network, API key, and model availability.
```

For the current `shell-gpt` + LiteLLM + Gemini stack in this setup, streaming is disabled by default in `~/.config/shell_gpt/.sgptrc`. This avoids duplicated partial output and a known `CustomStreamWrapper` / `KeyboardInterrupt` traceback path seen during streamed responses.

Other supported private sources:

- `OPENAI_API_KEY`
- `SHELLGPT_API_KEY`
- `ANTHROPIC_API_KEY`
- `~/.config/ai/api.env`
- `~/.config/shell_gpt/credentials.env`
- `~/.bashrc.d/ai-keys.bash`

If no private key exists, the config contains `OPENAI_API_KEY=missing-shellgpt-api-key` and `verify.sh` reports a warning. Optional settings are `SHELLGPT_PROVIDER`, `SHELLGPT_API_BASE_URL`, `SHELLGPT_DEFAULT_MODEL`, `SHELLGPT_USE_LITELLM`, `SHELLGPT_GEMINI_PRIMARY_MODEL` defaulting to `gemini/gemini-3.1-flash-lite`, and `SHELLGPT_GEMINI_FALLBACK_MODEL` defaulting to `gemini/gemini-2.5-flash-lite`.

### ccstatusline — Claude Code status in Waybar

`ccstatusline` is bundled with `@anthropic-ai/claude-code` — no separate install needed.

Waybar calls it every 5 seconds from the host via the shared home directory:
```
~/.npm-global/bin/ccstatusline waybar
```

The `custom/claude` Waybar module changes colour based on Claude Code state:

| State | Colour |
|---|---|
| `idle` | Muted blue (default) |
| `in_progress` | Green — Claude is working |
| `waiting_for_user` | Amber — waiting for your input |
| `error` | Red |

---

## Secrets vault (encrypted USB)

A permanent, LUKS2-encrypted USB drive holds all API keys and tokens (AI services,
GitHub, VPN, SSH …) — one file per secret. It is the day-to-day source of truth for
keys **and** the single source the install consumes. Tooling lives in
`scripts/vault/`; the secrets themselves never enter any repo.

Day-to-day:

```bash
scripts/vault/vault unlock          # cryptsetup open + mount (asks the passphrase once)
scripts/vault/vault get ai/anthropic.key
scripts/vault/vault list
eval "$(scripts/vault/vault env ai)" # load a group into the current shell, on demand
scripts/vault/vault lock
```

- **Layout:** `ai/`, `dev/` (github-token, `ssh/`), `vpn/`, `accounts/`, `install/manifest.toml`. One file = one secret; add a file to add a secret.
- **Device discovery:** by GPT `PARTLABEL=vault`, never a hardcoded `/dev/sdX`.
- **Install use:** the orchestrator unlocks once, plants every secret named in `install/manifest.toml` (`env` / `file` / `command` actions), copies post-reboot secrets to a `0600` on-disk staging dir, and frees the USB — reboots no longer need it.
- **Backup (B2):** `clone-vault.sh` to a second LUKS USB, plus `backup-vault.sh` → `vault.age` (age ciphertext) committed to a **private** `dotfiles-secrets` repo guarded by `vault-precommit-guard.sh` (only `vault.age` may be committed).
  - **State on 2026-11-08:** the vault has one LUKS keyslot and no second USB. One `age` backup exists: `~/vault-backup-2026-11-01.age` (made with `backup-vault.sh`, decryption tested with `age -d … | tar -tvf -`); it is meant to be moved off the laptop. The private `dotfiles-secrets` repo has not been created. Take a new backup whenever secrets change.
  - **Restore onto a new USB:** `sudo scripts/vault/setup-vault-usb.sh /dev/sdX`, `vault unlock`, then `age -d vault-backup-….age | tar -C ~/.vault -xf -`, `vault lock`.
- **Setup:** `sudo scripts/vault/setup-vault-usb.sh /dev/sdX` (destructive; re-confirms the device and requires typing its path). `cryptsetup`/`parted` ship in the Fedora base; `age` is layered via `packages.sh`.
- **Unattended install:** on a fresh Fedora Sway Atomic, plug the vault USB and run `bash <(curl -fsSL https://raw.githubusercontent.com/dmwasielewski/dotfiles-sway/main/scripts/install-from-usb.sh)` — it clones the repo, unlocks the vault, and runs the orchestrator (one LUKS passphrase + one sudo password, then unattended through the reboot).

Design + plan: `docs/superpowers/specs/2026-06-12-secrets-vault-design.md`,
`docs/superpowers/plans/2026-06-12-secrets-vault.md`.

---

## KVM Virtualisation

QEMU/KVM installed via rpm-ostree — hardware-accelerated virtualisation using AMD-V.

### Hardware (ASUS Vivobook 15X OLED M1503QA — Ryzen 5 5600H 6c/12t, 38 GB RAM, 1.8 TB NVMe)

Full measured inventory, BIOS/firmware status and battery health: [docs/hardware.md](docs/hardware.md).
| VM | vCPU | RAM | Disk |
|---|---|---|---|
| Windows 11 | 4 | 8 GB | 80 GB |
| Windows Server 2022 | 2 | 4 GB | 60 GB |
| Kali Linux | 2 | 4 GB | 40 GB |
| All three simultaneously | 8 | 16 GB | 180 GB |

All three can run at the same time — laptop has plenty of headroom.

### Setup (run after reboot post bootstrap)
```bash
bash ~/dotfiles-sway/scripts/setup-kvm.sh
```
Then log out and back in for group membership to take effect.

For the four laptop network modes, DHCP/DNS ranges and switching instructions,
see [Selectable VM network modes](docs/vm-network-modes.md).

### Launch virt-manager
```bash
virt-manager
```

### Default network
NAT network (`01-Host-Internet`) is enabled and set to autostart. VMs get IPs from the first available /24 from 101, 105, 106 and 107.
`setup-kvm.sh` does not modify libvirt's upstream `default` network. This keeps local or nested-libvirt setups safer when `default` is already in use elsewhere.

### Windows 11 — TPM & Secure Boot
Windows 11 requires TPM 2.0 and Secure Boot. In virt-manager:
1. **Firmware:** UEFI with Secure Boot (`/usr/share/edk2/ovmf/OVMF_CODE.secboot.fd`)
2. **TPM:** Add hardware → TPM → Model: TIS, Version: 2.0
3. **CPU:** Copy host CPU configuration (enables nested virt features)

### Windows Server / Active Directory lab
Recommended for AD practice:
- OS: Windows Server 2022 Evaluation (free 180-day ISO from Microsoft)
- After install: `Install-WindowsFeature AD-Domain-Services` → `Install-ADDSForest`
- Connect from Fedora: `remmina` or `xfreerdp`

### Useful commands
```bash
# List VMs
virsh list --all

# Start/stop VM
virsh start <vm-name>
virsh shutdown <vm-name>

# VM console
virt-viewer <vm-name>

# Check KVM
ls /dev/kvm && kvm-ok 2>/dev/null || echo "check: lscpu | grep Virtualization"
```

---

## Security container

Ubuntu 26.04 distrobox container with a full pentesting toolkit.

The local image `localhost/ubuntu-security:26.04` is built from the official Docker Hub `ubuntu:26.04` image and disables apt HTTP pipelining to avoid archive `400 Bad Request` errors seen during fresh Distrobox setup.

### Setup
```bash
bash ~/dotfiles-sway/scripts/setup-security-container.sh
```

### Enter
```bash
distrobox enter security
```

### Limitation: no raw sockets (nmap SYN/UDP/OS scans)

The container is **rootless** Podman: `sudo` inside is root only in the
container's user namespace, not on the host. Raw sockets on the real NIC need
`CAP_NET_RAW` in the host's namespace, so these fail with
`Couldn't open a raw socket. Error: (1) Operation not permitted`:
`sudo nmap` default/`-sS`, `-sU`, `-O`, `-A`, and ARP/ICMP host discovery.

Use the unprivileged connect scan here (no sudo):

```bash
nmap --unprivileged -sn 192.168.122.0/24       # host discovery via TCP
nmap --unprivileged -sT -sV -sC TARGET          # ports, versions, default scripts
nmap --unprivileged -sT -p- -T4 -oA scan TARGET # all ports, saved output
```

For SYN, UDP and OS-detection scans use the `kali-lab` VM (real root, same lab
network as the targets). Scan only machines you own or are authorised to test.

### Tools installed

| Category | Tools |
|---|---|
| Network scanning | `nmap`, `masscan`, `wireshark`, `tcpdump`, `netcat`, `socat` |
| Web | `nikto`, `sqlmap`, `gobuster`, `ffuf`, `dirb`, `wfuzz` |
| Password attacks | `hydra`, `john`, `hashcat`, `medusa` |
| Exploitation | `msfconsole` / `msfvenom`, `evil-winrm`, `impacket`, `pwntools` |
| Enumeration | `enum4linux-ng`, `dnsutils`, `whois`, `net-tools` |
| Forensics & stego | `binwalk`, `foremost`, `steghide`, `exiftool` |
| Wireless | `aircrack-ng` |
| Wordlists | SecLists at `/opt/SecLists` |
| Utilities | `tmux`, `vim`, `jq`, `htop`, `btop`, `python3`, `git` |

### Key paths
```
/opt/SecLists      — SecLists wordlists (passwords, web, fuzzing, etc.)
/opt/enum4linux-ng — enum4linux-ng source
/opt/metasploit-framework — Metasploit installation
```

### Common usage
```bash
# Port scan
nmap -sV -sC -oN scan.txt <target>

# Fast port scan
masscan -p1-65535 <target> --rate=1000

# Web directory brute force
gobuster dir -u http://<target> -w /opt/SecLists/Discovery/Web-Content/common.txt

# Password attack (SSH)
hydra -l admin -P /opt/SecLists/Passwords/rockyou.txt ssh://<target>

# SQL injection
sqlmap -u "http://<target>/page?id=1" --dbs

# Metasploit
msfconsole

# WinRM shell
evil-winrm -i <target> -u <user> -p <password>

# SMB enumeration
enum4linux-ng <target>
```

## OneDrive files on demand (onedriver)

OneDrive is provided by **onedriver**, a native network filesystem: cloud files
are listed in a local folder and their contents are downloaded when an app reads
them. This matches the laptop requirement to avoid downloading the whole drive.

```bash
bash ~/dotfiles-sway/scripts/setup-onedriver.sh
```

The unattended orchestrator runs this in phase P2 after Distrobox is available.
Manual bootstrap users run it after `packages.sh` and the first reboot.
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
4. external-network access to the entire NAS. Repair 1 now passes the tested
IPv4 peer/local panel-port checks using an optional private NordVPN policy.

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
CGNAT exception or custom nftables rule is installed. DNS and TLS remain pending.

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

Stirling PDF provides local PDF editing, merging, splitting and conversion. The
official Linux desktop RPM is unpacked into `~/.local/opt/stirling-pdf-<version>`
without root, RPM scriptlets or an OS layer. Its bundled Java runtime and backend
remain alongside the desktop executable. GTK3 and WebKitGTK 4.1 run on the host;
`packages.sh` already ensures WebKitGTK is available after the normal OS reboot.

`setup.sh` installs the app automatically, including orchestrator phase P1. To
install, update or retry individually:

```bash
bash ~/dotfiles-sway/scripts/setup-stirling-pdf.sh
```

Open **Stirling PDF** from the application menu (`Super+D`). On first launch,
choose **Continue without signing in** for **Local Only** mode. Account login is
optional; allow the bundled backend a moment to start before using PDF tools.
No autostart or new keyboard shortcut is added.

The installer discovers the latest stable x86_64 GitHub release, checks its
upstream SHA256 digest before extraction, writes timestamped logs and the
`STIRLING_PDF_INSTALLED` state, and registers the existing **User-local apps**
update menu. Run `scripts/verify.sh` to check the binary, shared libraries, bundled
backend, menu entry, icon and update manifest. These checks do not replace a
visual launch and a PDF operation test.

For an offline install, provide both `STIRLING_RELEASE_JSON` (the official GitHub
release JSON including the asset digest) and `STIRLING_RPM` (the downloaded RPM).
Unsupported CPU architectures and releases without a SHA256 digest fail clearly.

Upstream: [desktop installation](https://docs.stirlingpdf.com/Installation/Unix%20Installation/)
and [official releases](https://github.com/Stirling-Tools/Stirling-PDF/releases).

Desktop feature limits: the bundled Java backend supports core PDF operations.
OCR and several Office/HTML conversions require additional external dependencies
(e.g. Tesseract, OCRmyPDF, LibreOffice). They are not installed by this desktop
setup; a running window does not imply every tool is available.

Validated on Fedora Sway Atomic on 2026-10-14: desktop v3.1.0 rendered in Sway
(`app_id=stirling-pdf`), bundled backend started, and the local merge endpoint
combined two one-page test PDFs into a two-page PDF. Re-running the installer
kept the existing version. The integrity test rejects a corrupt RPM and records
a failed install state. Fresh-machine bootstrap has not been run for this change.

### Stirling PDF on Sway: clipboard, private HTTPS and server CORS

See [Stirling PDF troubleshooting](docs/stirling-pdf-troubleshooting.md) for the
verified GTK clipboard workaround, private CA installation, and the distinct
server CORS rejection that the desktop reports as “server unreachable”. The
installer builds an application-scoped compatibility library and the launcher
loads it only for Stirling PDF. `packages.sh` provides gcc/glibc-devel;
orchestrator P2 completes the build after the package-layering reboot.

### Login and lock appearance

Both SDDM and swaylock use the bundled `assets/login.jpg` (Fedora Workstation
`glasscurtains_dark`, converted to JPEG). The desktop wallpaper remains separate.
`setup.sh` installs this configuration; orchestrator P0 installs system files
while authenticated sudo is available, before unattended provisioning.

To apply or repair on the Fedora host, run:

```bash
bash ~/dotfiles-sway/scripts/setup-login-appearance.sh
bash ~/dotfiles-sway/scripts/setup-login-appearance.sh --check
```

The installer copies the SDDM theme to `/etc/sddm/themes/03-sway-fedora`, sets
`/etc/sddm.conf.d/10-login-wallpaper.conf`, installs the image in
`/usr/local/share/backgrounds/login.jpg` and links `~/.config/swaylock/config`.
These overrides survive normal Atomic upgrades. Re-run the installer to refresh
the copied theme after upstream theme changes. No SDDM restart is performed.
Check both the next screen lock and the next login visually; verification checks
files, not rendering. A first existing regular swaylock config is backed up as
`config.before-dotfiles`. Remove the swaylock config link and SDDM drop-in to
restore defaults (restore the lock backup if present).

### Home network app automation

AdGuard, NordVPN and Tailscale can be paused automatically at home, with manual
overrides retained until departure and previous enabled states restored outside.
Opt-in `~/.config/dotfiles/home-network.json` identifies Wi-Fi by SSID/security,
so a newly generated profile UUID does not break the rule on another laptop.
The encrypted USB needs a copy at `config/dotfiles/home-network.json`; P0 restores
it, setup.sh installs the user unit and P2 activates it after VPN setup.
See [Home network policy](docs/home-network.md) for enrollment, wired-profile
limits, USB backup, diagnostics, rollback and live-test limitations.
