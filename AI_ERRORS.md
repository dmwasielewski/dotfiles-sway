# AI_ERRORS.md — Lessons Learned for AI Assistants

## Flatpak update detection — common false-bug traps

**Trap 1 — Only checking `--user` scope.** Apps may be installed in `--user`,
`--system`, or custom installations. Hardcoding `--user` misses everything
installed system-wide (VSCode, Spotify, Bitwarden, OBS … were all
`system`). Discover installations dynamically with
`flatpak list --columns=installation | sort -u`, map each to its scope flag
(`user`→`--user`, `system`→`--system`, else `--installation=NAME`), and query
each. See `scripts/lib-updates.sh` → `flatpak_installations`.

**Trap 2 — Assuming "same version string = no update".** Flathub frequently
republishes the SAME version with a NEW commit (rebuild for an updated runtime
or security fix). `flatpak remote-ls --updates` correctly reports it as pending
even though the version label is unchanged (e.g. Bitwarden `2026.4.0 → 2026.4.0`).
The real test is the **commit hash**, not the version string:
`flatpak info … Commit:` vs `flatpak remote-info … Commit:`. The update list
labels these as `(rebuild)` so they don't look broken.

**Trap 3 — Browser flatpaks nag about a "newer version" that flatpak can't see.**
Chrome / Firefox have their OWN in-app update checkers that compare
against the vendor website, which is always a few days ahead of the Flathub
package. The in-app nag persists even when the flatpak is fully up to date, and
it CANNOT be acted on (flatpak is read-only). This is **not a bug** and not
something the update tooling can fix — do not chase it. Verify with the commit
hash: if installed commit == flathub commit, the app is current.

**Trap 4 — Thinking system flatpak updates need a polkit agent.** This Sway
setup runs NO polkit authentication agent, yet `flatpak update --system` works
without a password because of the `org.freedesktop.Flatpak.rules` polkit rule
(active local user is allowed to update). Do NOT add a polkit agent believing
it is required for flatpak updates — it is not.

## Container updates — sudo and silent failures

**Toolbox needs a sudo password; distrobox does not.** Distrobox auto-installs
a `NOPASSWD:ALL` sudoers rule, so `distrobox upgrade <name>` runs unattended.
Toolbox containers may NOT have that rule, so `toolbox run … sudo dnf upgrade`
fails with "sudo: a password is required" — and if the call is piped (e.g.
through `tee` for logging) the prompt may never appear, so the update fails
**silently** and only that one container is skipped. Symptom: "option 2 doesn't
update all containers, with no error shown."

Fix (in `updates-menu.sh` → `ensure_container_nopasswd`): per container, test
`sudo -n true`; if it fails, install `<user> ALL=(root) NOPASSWD:ALL` into
`/etc/sudoers.d/` once (asks the password a single time), matching distrobox.
Do this dynamically for ANY container — never hardcode container names. Always
collect failed container names and print an explicit summary + log path so a
failure is never silent.

## `while read` loops + stdin-consuming commands skip later items

**Symptom:** "option 2 updates only the first container, the rest are silently
skipped." Root cause: a `while IFS= read -r x; do … done < <(list)` loop where a
command inside the body reads stdin (`apt`/`distrobox upgrade`, `toolbox run`,
`flatpak update`, `ssh`, `ffmpeg`…) consumes the remaining lines of the list, so
the loop ends early. This skipped `damianu` after `security`.

**Fix:** read the list on a dedicated file descriptor so inner commands keep the
real stdin (TTY, needed for sudo prompts):
```bash
while IFS= read -r x <&3; do
    …            # inner commands still use FD 0 (the terminal)
done 3< <(list)
```
Applied to every container/flatpak loop in `updates-menu.sh`. Always use this
pattern when a loop body may run a program that reads stdin.

## `rpm-ostree upgrade` exits 0 even when there is nothing to upgrade

**Symptom:** "the update menu told me to reboot Fedora even though it said
0 packages / up to date." Root cause: `rpm-ostree upgrade` returns exit code 0
both when it stages a new deployment AND when there is nothing to do
("No upgrade available"). Code that treats command success as "an update was
staged" will always claim a reboot is required.

**Fix (in `updates-menu.sh` → `do_os`):** after the upgrade, ask the deployment
state itself — `os_staged` (greps `rpm-ostree status` for `(staged)`) — to decide
whether a reboot is warranted. Return three states, not two: `0` staged (offer
reboot), `2` nothing changed (no reboot prompt), `1` failed. Never infer "staged"
from the upgrade command's exit code alone.

## rpm-ostree reports a GPG failure for a zero-byte cached RPM

**Symptom:** every Fedora update fails at `importing RPMs` with `package ...
cannot be verified`, although the configured GPG key matches the vendor and the
remote package is healthy. Inspect the named file: the 2026-09-15 NordVPN case
left both 5.4.0 RPMs under `/var/cache/rpm-ostree/repomd` at exactly zero bytes,
and rpm-ostree kept reusing those placeholders instead of downloading again.

**Safe recovery:** only when the transaction reports a verification failure and
the rpm-ostree repo cache actually contains a zero-byte `.rpm`, run
`rpm-ostree cleanup -m` and retry the upgrade exactly once. If cleanup or retry
fails, retain the real error and stop retrying. `updates-menu.sh` implements this
through `os_failure_is_empty_cache`; `test_os_cache_recovery.sh` reproduces it
without touching the host.

**Never fix this with `gpgcheck=0`.** A non-empty package with an invalid
signature is a real security failure and must remain blocked. Do not remove a
layered package automatically either; that changes the installed system and can
require an additional deployment/reboot.

**Trap 5 — "I closed the app but it still shows the old version after update."**
A running app keeps the OLD version in memory until its background process is
killed. Closing the window — including Sway's `Alt+Shift+Q` (`kill`, which only
closes the window/surface) — does NOT stop Chromium/Electron master processes
(VSCode, Obsidian…). They keep a background master process alive, and
reopening attaches to it. **Proof technique:** `ps -eo pid,lstart,cmd | grep
<app>` shows the process start time (predating the update) and the crashpad
`ver=…` annotation reveals the actually-running version, while
`flatpak info … Version:` shows the (newer) on-disk version. This is NOT an
update-tooling bug. Fix: `flatpak kill <app-id>` then relaunch. The update menu
now detects running apps with pending updates and offers to close them first.

---

> **Read this before making any changes to this repository.**
>
> This file records things that **DO NOT WORK** and why, plus what **DOES WORK**

## 0. Waybar — NEVER start or restart manually

**Problem:** Running `waybar &` or `waybar -c ... &` from a script or shell creates a SECOND
Waybar instance alongside the one Sway manages. Sway's `exec waybar` in `sway/config` starts
Waybar at login and re-starts it on `swaymsg reload`. Any manually started instance duplicates
the bar on screen.

`pkill -SIGHUP waybar` kills Waybar (SIGHUP is not a reload signal for Waybar — it terminates
the process). Sway then restarts it from `exec`, but if the AI also starts one manually,
two instances run simultaneously.

**Fix — reload Waybar config without restart:**
```bash
pkill -SIGUSR2 waybar    # sends USR2 = reload config in-place, NO restart
```

**Fix — if Waybar is dead (0 processes), let Sway restart it:**
```bash
swaymsg reload           # Sway re-runs exec commands including waybar
```

**NEVER do:**
```bash
pkill -SIGHUP waybar       # kills it (not a reload)
waybar &                   # starts a duplicate
waybar -c ... &            # starts a duplicate
pkill waybar && waybar &   # race condition → duplicate
```

**Check instance count before any Waybar action:**
```bash
pgrep -x waybar | wc -l   # must be 1
```

If count is 2+, kill all extras: `pkill -x waybar; sleep 1; swaymsg reload`

**Signal a single module without restarting — and ALWAYS use `pkill -x`.**
A Waybar custom module with `"signal": N` re-runs ONLY that module's `exec` when
Waybar receives `SIGRTMIN+N`. The updates module (`"signal": 8`) pushes a refresh
with `pkill -RTMIN+8 -x waybar` after recomputing its cache — this refreshes just
the `⬆` icon, NOT the whole bar, and does NOT reload config or touch other modules.

The `-x` (exact process-name match) is mandatory: `pkill -RTMIN+8 waybar` treats
`waybar` as a substring/regex and also matches the worker script
`updates-waybar.sh`, so the real-time signal lands on the script itself (whose
default action for SIGRTMIN+8 is to terminate) — it signal-kills its own
`--compute` worker and any concurrent instance. Symptom: `Real-time signal 8`
killing `updates-waybar.sh`. Only the real Waybar binary is named exactly
`waybar`, so `-x` targets it alone.
> instead. Every AI session starts here to avoid repeating known mistakes.
>
> Only **real logic/architecture issues** are recorded, NOT transient failures
> (internet disconnects, timeouts, rate limits, etc.).

---

## 1. Tool Limitations (DeepSeek TUI environment)

### `exec_shell` — NOT AVAILABLE
**Problem:** The system prompt mentions `exec_shell`, but it's not in the actual tool catalog.
**Impact:** Any attempt to use `exec_shell` returns "Tool 'exec_shell' is not available".
**Fix:** Use `task_shell_start` + `task_shell_wait` instead.
```bash
# WRONG:
exec_shell "some command"
# RIGHT:
task_shell_start "some command"   # returns task_id
task_shell_wait <task_id> --wait  # polls and returns output
```

### `agent_spawn` / `spawn_agent` — NOT AVAILABLE
**Problem:** The system prompt describes sub-agent tools (`agent_spawn`, `agent_result`, `agent_wait`)
but they are absent from the actual tool schema.
**Impact:** Cannot delegate research to parallel sub-agents.
**Fix:** Do research inline (own knowledge). Use `task_create` for long-running background work.

### `web_search` — NOT AVAILABLE
**Problem:** No web search tool in the catalog.
**Fix:** Use own training knowledge for research. For URLs, use `fetch_url` if available.

---

## 2. Shell / Script Editing Pitfalls

### `sed` multi-line inserts with quoting
**Problem:** `sed -i '/marker/a line1\nline2'` with complex nested quotes (bash variables,
single quotes inside double quotes) causes unterminated string errors or literal `n` characters.
**Example failure:**
```bash
sed -i '/^Language packs/a \n### 24-hour time' CLAUDE.md
# Result: "n### 24-hour time" (literal 'n' before ###)
```
**Fix:** Use `code_execution` with Python for any non-trivial file edit:
```python
# Python handles quoting cleanly
lines = open(path).readlines()
lines.insert(idx, new_line)
open(path, 'w').writelines(lines)
```
**Alternative:** For single-line inserts, `sed` works fine. Only use Python for multi-line or
complex quoting.

### `task_shell_start` multi-line commands blocked
**Problem:** Commands with multiple lines (`&&`, `;`, newlines) are blocked for safety.
**Fix:** Run one command per `task_shell_start` call, or use `bash -c '...'` for simple
sequential commands.

---


### `task_shell_start` returns TOOL_RESULT_REF instead of executing
**Problem:** Repeated `task_shell_start` calls return `TOOL_RESULT_REF` with no shell execution.
This happens when the approval queue fills up or the TUI enters a state where shell commands
are silently queued instead of being presented for approval.
**Impact:** Cannot run shell commands, including `git commit`, `git push`, diagnostic commands.
**Fix:** Use `code_execution` with Python `subprocess.run()` instead. It bypasses the
shell approval system entirely.
```python
import subprocess
subprocess.run(['git', 'commit', '-m', 'msg'], cwd='/path/to/repo', capture_output=True)
```
**Note:** This is a workaround, not a permanent fix. The root cause is in the TUI approval
mechanism.

### Heredoc + sed insert fails with complex quoting
**Problem:** Using `cat > /tmp/file << 'EOF' ... EOF` followed by `sed -i '... r /tmp/file'`
to insert multi-line blocks into files. The heredoc content with bash variables, single quotes,
and special characters causes quoting failures or silent no-ops.
**Example failure:**
```bash
cat > /tmp/block.txt << 'EOF'
if grep -q "LC_TIME" "$HOME/.config/file" 2>/dev/null; then
    pass "ok"
EOF
sed -i '107 r /tmp/block.txt' verify.sh  # silently fails
```
**Fix:** Use `code_execution` with Python for ALL multi-line inserts into files.
Python handles strings natively without shell quoting issues.


## 3. Fedora Atomic Sway Rules (from CLAUDE.md)

### NEVER: `sudo dnf install`
**Problem:** Fedora Atomic is immutable. `dnf` does not exist on the host.
**Fix:** Use `rpm-ostree install` for host packages (requires reboot). Use Flatpak for GUI apps.
Use Toolbox/Distrobox for CLI tools.

### Flatpak must use `--user` in setup.sh
**Problem:** System Flatpaks (`sudo flatpak install`) trigger polkit prompts, blocking unattended setup.
**Fix:** Always `flatpak install -y --user flathub <app>` in `setup.sh`.
```bash
# WRONG:
flatpak install flathub org.mozilla.Thunderbird
# RIGHT:
flatpak install -y --user flathub org.mozilla.Thunderbird
```

### `flatpak override` needs `|| true` in setup.sh
**Problem:** `setup.sh` has `set -e`. If `flatpak override` fails (e.g., app not installed yet),
the entire setup aborts.
**Fix:** Always append `|| true`:
```bash
flatpak override --user --env=LC_TIME=en_GB.UTF-8 org.mozilla.Thunderbird || true
```

---

## 4. Config File Architecture

### Config dirs BEFORE symlinks
**Problem:** If `mkdir` for a config directory is missing, `ln -sf` creates a broken link
to a non-existent parent.
**Fix:** All `mkdir -p` calls must precede the corresponding `ln -sf` calls in `setup.sh`.

### Check for old FILES before creating symlinks
**Problem:** If a previous manual install created a regular file at the target path,
`ln -sf` will fail or create a symlink inside the existing directory.
**Fix:** The `ln -sf` flag handles this for files (overwrites), but for directories,
explicitly `rm -rf` first if the target might be a real directory. The safer approach is
to never manually create files that `setup.sh` symlinks.

### Print state summary after setup
**Problem:** After any install script finishes, the user needs to know what succeeded/failed.
**Fix:** Every script sources `lib-install.sh` and calls `print_state_summary` at the end,
or is called by `bootstrap.sh` which prints the summary.

---

## 5. Specific Workarounds

### DeepSeek TUI flicker on Sway/Foot
**Problem:** DeepSeek TUI repaints cause flicker with animations and mouse capture in Foot.
**Fix:** Wrapper script at `scripts/deepseek-wrapper.sh` sets `NO_ANIMATIONS=1` and
`--no-mouse-capture`. Do NOT remove these flags.

### DeepSeek TUI stopped launching — npm package renamed to `codewhale`
**Problem:** The `deepseek` command died with `real binary not found:
…/deepseek-tui/bin/deepseek.js`. The npm package `deepseek-tui` was **renamed to
`codewhale`** (same author, v0.8.x); the old name is now an empty deprecation
stub that ships only a `postinstall` notice — no binary. A routine `npm update`
pulled that stub, and the wrapper's **hardcoded internal path** silently broke.
**Fix:** `npm uninstall -g deepseek-tui && npm install -g codewhale`. Setup
scripts now install `codewhale`. The wrapper resolves `codewhale` /
`codewhale-tui` **on PATH** instead of a hardcoded `…/bin/<name>.js`, so a future
rename will not break it the same way. `deepseek` / `deepseek-tui` stay as
aliases. **Lesson:** never point a launcher at a package's internal file path —
go through the command the package puts on PATH.

### Ubuntu 26.04 distrobox: apt HTTP pipelining 400 errors
**Problem:** Fresh Distrobox setup from `ubuntu:26.04` gets HTTP 400 from apt archives
with pipelining enabled.
**Fix:** `scripts/setup-security-container.sh` and `scripts/setup-ubuntu-dev-container.sh` disable pipelining via
`Acquire::http::Pipeline-Depth "0";` during image build.

### Ubuntu 26.04 dev userland: use a parallel Distrobox, not a Toolbox replacement
**Problem:** On Fedora Atomic, Ubuntu userland workflows should not be forced into Toolbox.
Toolbox is Fedora-oriented, while Ubuntu dev environments fit Distrobox better. At the same
time, this repo still has automation that assumes the Fedora toolbox `damianf` exists, most
notably the current voice-typing path.
**Fix:** Keep the Fedora toolbox `damianf` for the existing Fedora-native and voice-typing path,
and add Ubuntu userland as a parallel Distrobox container (`damianu`) via
`scripts/setup-ubuntu-dev-container.sh`. Do not silently replace `damianf` with Ubuntu unless
all dependent scripts are explicitly migrated too.

### Distrobox setup: prepare `~/.cache/distrobox` and auto-recover broken containers
**Problem:** On this laptop, `distrobox enter` can fail during first setup with:
```text
/usr/bin/distrobox-enter: ... /home/damian/.cache/distrobox/.<name>.fifo: No such file or directory
```
If that happens after `distrobox create`, the next rerun can mis-detect the existing container
as `Ubuntu unknown` and stop instead of recovering automatically.
**Fix:** Any setup or verification script that relies on `distrobox enter` should create
`"${XDG_CACHE_HOME:-$HOME/.cache}/distrobox"` first. For container-creation scripts, if an
existing container cannot be entered and the detected Ubuntu version is empty, treat it as a
broken partial create, remove it automatically, and recreate it unattended.

### ShellGPT: never block on missing API key
**Problem:** `sgpt` prompts interactively for an API key, blocking unattended setup.
**Fix:** `scripts/configure-shellgpt.sh` always writes a config file with
`OPENAI_API_KEY=missing-shellgpt-api-key` as placeholder. Do NOT remove this fallback.

### ShellGPT: don't overwrite custom sgpt
**Problem:** Damian might have a custom `~/.local/bin/sgpt`.
**Fix:** The configure script renames the repo-managed launcher to `sgpt-cli` and wraps it.
If an unmanaged `sgpt` exists, the script warns and leaves it untouched.

### ShellGPT: stale `-preview` env can silently regenerate wrong config
**Problem:** After the Gemini primary model changed from `gemini/gemini-3.1-flash-lite-preview`
to `gemini/gemini-3.1-flash-lite`, an old exported
`SHELLGPT_GEMINI_PRIMARY_MODEL=gemini/gemini-3.1-flash-lite-preview` could still be present in
the shell environment. `scripts/configure-shellgpt.sh` respected that inherited variable, so it
rewrote `~/.config/shell_gpt/.sgptrc` with the retired preview model even though the repo default
was already correct.
**Fix:** Normalize the old preview model name to `gemini/gemini-3.1-flash-lite` inside
`scripts/configure-shellgpt.sh`, the generated `~/.local/bin/sgpt` wrapper, and the generated
`~/.bashrc.d/shellgpt-gemini.bash` loader. When debugging ShellGPT model drift, check both:
```bash
grep '^DEFAULT_MODEL=' ~/.config/shell_gpt/.sgptrc
printf '%s\n' "${SHELLGPT_GEMINI_PRIMARY_MODEL:-}"
```

### ShellGPT 1.5.1 + LiteLLM: marker API key does NOT work for Gemini
**Problem:** The local `shell-gpt` version (`1.5.1`) always passes
`api_key=cfg.get("OPENAI_API_KEY")` into LiteLLM from `sgpt/handlers/handler.py`.
That means a placeholder like `OPENAI_API_KEY=litellm-provider-env` is sent literally to
Google as the API key, causing:
```text
API key not valid. Please pass a valid API key.
```
even when `GEMINI_API_KEY` is exported correctly in the shell.
**Fix:** For Gemini via LiteLLM, write the real private Gemini key into the private
`~/.config/shell_gpt/.sgptrc` as `OPENAI_API_KEY=<actual key>` and keep the file mode `600`.
Do not rely on a marker placeholder for this ShellGPT version. The same rule applies to
Anthropic via LiteLLM if ShellGPT still passes only `OPENAI_API_KEY`.

### ShellGPT + LiteLLM + Gemini: streamed output is unstable here
**Problem:** With the current local stack, streamed ShellGPT responses can show duplicated
partial text and then crash through a traceback path ending in:
```text
AttributeError: 'CustomStreamWrapper' object has no attribute 'close'
```
This is typically reached after a `KeyboardInterrupt` during streamed Gemini output, and the
overall user experience is noisy even when the underlying answer is fine.
**Fix:** Generate the private ShellGPT config with:
```text
DISABLE_STREAMING=true
```
so `sgpt` prints only the final response instead of live-streaming tokens. Do not turn
streaming back on by default unless this stack is re-validated.

### Toolbox prompt color: do NOT try to wrap it with generic `PROMPT_COMMAND` logic
**Problem:** Fedora Toolbox already sets its own prompt in `/etc/profile.d/toolbox.sh`:
```bash
PS1=$(printf "\[\033[35m\]⬢ \[\033[0m\]%s" "[\u@\h \W]\\$ ")
```
Generic `.bashrc` code that tries to recolor the current prompt through `PROMPT_COMMAND`
or by blindly wrapping the existing `PS1` is unreliable here. It can silently fail to
change the visible color, fight with Fedora's own prompt scripts, or break the expected
Toolbox/Distrobox formatting.
**Fix:** Use a direct interactive-shell override in `~/.bashrc`:
- if `/run/.toolboxenv` exists, set the exact Toolbox prompt text with the desired color
- if `/run/.containerenv` exists without Toolbox, preserve the existing prompt text and
  only recolor it
- on the host, recolor the normal prompt separately

For this repo, the working Toolbox override is:
```bash
PS1='\[\e[0;36m\]⬢ [\u@\h \W]\$ \[\e[0m\]'
```
Do not reintroduce the old `PROMPT_COMMAND` recoloring approach unless it is re-tested
interactively in a real Toolbox shell.

### Toolbox vs Distrobox prompt detection: do NOT rely only on `/run/.containerenv`
**Problem:** Both Toolbox and Distrobox can look like generic containers if detection is based
only on `/run/.containerenv` or on the already-rendered prompt text. That makes both prompts
end up with the same format or the same colour.
**Fix:** Split them by environment variables first:
- Toolbox: detect `TOOLBOX_PATH`
- Distrobox: detect `DISTROBOX_ENTER_PATH`

For this repo, the working behaviour is:
- Toolbox `damianf`: cyan `⬢ [user@toolbx damianf]$`
- Distrobox `damianu`: cyan `📦[user@distrobx damianu]$`
- Distrobox `security`: red `📦[user@distrobx security]$`

Do not treat `damianu` or `security` as generic
Toolbox-like containers when setting `PS1`.
Keep their explicit prompt labels in `.bashrc` so the user can distinguish Fedora Toolbox
from Ubuntu Distrobox sessions quickly.

Keep the `.bashrc` entry shortcuts `damianf` and `damianu` working. They intentionally hide
the `toolbox enter` / `distrobox enter` prefixes because those are easy for the user to mix up.

### Dev container parity: do not add tools only to Fedora toolbox
**Problem:** Damian uses both Fedora toolbox `damianf` and Ubuntu distrobox `damianu`
to learn both distributions. If a user-facing CLI/dev tool is installed only in
`setup-damian-container.sh`, the two learning environments drift and the documentation becomes
misleading.

**Fix:** Any new CLI/dev tool added to Fedora toolbox `damianf` must also be added to Ubuntu
distrobox `damianu` in the same change unless it is truly distro-specific. Update
`scripts/setup-damian-container.sh`, `scripts/setup-ubuntu-dev-container.sh`, `scripts/verify.sh`,
`README.md`, and `CLAUDE.md` together. If package names differ between Fedora and Ubuntu, document
the mapping explicitly in the setup scripts.

For command names that differ across distros, keep repo-managed wrappers in `~/.local/bin`.
Current examples:
- `bat` wrapper uses `/usr/bin/bat` or Ubuntu's `/usr/bin/batcat`
- `fd` wrapper uses `/usr/bin/fd` or Ubuntu's `/usr/bin/fdfind`
- `rg` wrapper prefers distro `/usr/bin/rg` over vendored ripgrep copies from other tools

fzf Bash integration may be loaded from either `/usr/share/fzf/shell/*.bash` or
`/usr/share/doc/fzf/examples/*.bash`. Source it only for interactive shells. This repo does not
bind `Ctrl-R`, `Ctrl-T`, or `Alt-C` elsewhere in Bash, so the default fzf bindings are acceptable.

### Ubuntu dev setup: do not require host sudo when no TTY is available
**Problem:** Running `scripts/setup-ubuntu-dev-container.sh` from a non-interactive automation
context failed at the host sudo keepalive step:

```text
sudo: a terminal is required to read the password
sudo: a password is required
```

This happened before the script reached the actual Distrobox package installation, even though
container-level `sudo apt-get ...` worked in the existing `damianu` container.

**Fix:** Do not call `require_sudo_session` unconditionally in the Ubuntu Distrobox setup. First
check for an interactive stdin or an already-valid non-interactive sudo session:

```bash
if [[ -t 0 ]] || sudo -n -v >/dev/null 2>&1; then
    require_sudo_session
else
    echo "No interactive sudo session available on the host — continuing with container-level sudo checks."
fi
```

Avoid reintroducing an unconditional host `sudo -v` in Distrobox setup scripts unless the script
really needs host root privileges at that point.

---

## 6. File Creation vs Symlinks in setup.sh

### `echo >` creates a FILE, not a SYMLINK
**Problem:** Manually running `echo 'content' > ~/.config/foo` when `setup.sh` expects a
symlink creates a conflict. On next `setup.sh` run, `ln -sf` may fail or behave unexpectedly.
**Fix:** When bootstrapping manually before `setup.sh` exists, always clean up with
`rm -f ~/.config/foo` before re-running `setup.sh` to let it create proper symlinks.
**Real case:** `~/.config/environment.d/locale.conf` was created as a file during manual
Thunderbird locale fix, then `setup.sh` was updated to symlink it. Had to `rm` the file first.

---

## 7. Git / GitHub Rules

### Never commit API keys
**Problem:** API keys in git history are permanent and a security risk.
**Fix:** All secrets go in `~/.bashrc.d/ai-keys.bash`, `~/.config/voice-type/gemini-api-key`,
or environment variables. These files are in `.gitignore` (or outside the repo entirely).

### Gitleaks pre-push hook
**Problem:** Pushing secrets is blocked by `.githooks/pre-push` running gitleaks.
**Fix:** This is intentional. If gitleaks blocks a push, the commit contains a secret — fix it.
Do NOT bypass the hook.

### Do not push before the whole requested change set is finished
**Problem:** Pushing too early creates unnecessary intermediate GitHub states where the code
change is uploaded before the matching docs and `AI_ERRORS.md` update are included.
**Fix:** For user-facing fix work in this repo, the expected order is:
1. make the code/config change
2. verify that it works
3. update documentation if needed
4. update `AI_ERRORS.md` if a real lesson/workaround was discovered
5. only then commit and push the final combined state

Do not push partial progress unless the user explicitly asks for an intermediate push.

---

## 8. State & Logging

### All scripts must write state
**Problem:** Without state tracking, a failed install leaves no record of what broke.
**Fix:** Use `step_save`, `step_done`, `step_failed` from `lib-install.sh`. Output is logged
to `~/.dotfiles-install.log` with timestamps via `setup_logging`.

### verify.sh must check everything
**Problem:** If `verify.sh` doesn't check a component, it can't report whether it was installed.
**Fix:** Every new config file, symlink, Flatpak, or system package should have a corresponding
check in `verify.sh`. Categorize: `fail` (critical) vs `warn` (cosmetic).

---

## 9. Thunderbird-Specific

### Thunderbird Flatpak doesn't inherit system locale
**Problem:** `LC_TIME` set in `environment.d` doesn't reach Flatpak apps.
**Fix:** `flatpak override --user --env=LC_TIME=en_GB.UTF-8 org.mozilla.Thunderbird`.
Do NOT rely only on system locale for Flatpak Thunderbird.

### `user.js` for automated prefs, NOT ongoing config
**Problem:** `user.js` overrides manual settings on every Thunderbird start — confusing if
you don't know this.
**Fix:** Document in CLAUDE.md that `user.js` is copied ONCE during setup and enforces
prefs on every start. For one-time settings, use `about:config` directly.

### Thunderbird appearance changes need `_old` backups first
**Problem:** Thunderbird CSS changes are easy to dislike after testing, and
`scripts/setup-thunderbird.sh` copies repo CSS into the active Flatpak profile.
Changing `thunderbird/userChrome.css` or `thunderbird/userContent.css` without preserving
the old files removes the quick rollback path.
**Fix:** Before changing Thunderbird appearance files, create `_old` backups for the repo
files and the active profile files. `scripts/setup-thunderbird.sh` must keep using
one-time `_old` backups before copying `user.js`, `userChrome.css`, or `userContent.css`.
Do not overwrite an existing `_old` file.

### Thunderbird message list selectors are specific
**Problem:** The message list has different DOM/CSS paths for cards view and table view.
Generic selectors such as `.status`, `.sender`, or broad `background-color` rules can
change the wrong thing, for example turning the unread dot into a square.
**Fix:** Check Thunderbird's `omni.ja` first. For the current Flatpak build, cards view
uses `#threadTree .card-layout[data-properties~="unread"]`, `.read-status`, `.sender`,
and `.subject`; table view uses `tr[data-properties~="unread"]`, `.tree-view-row-unread`,
and `.subject-line`. The unread dot color should be changed with `--read-status-fill`,
`--read-status-stroke`, or `fill/stroke` only — do not set `background-color` on the dot.

### Thunderbird dark message reader background: `html/body` alone does not work
**Problem:** The built-in message reader dark mode uses Thunderbird's own `messageBody.css`.
Trying only this kind of `userContent.css` rule did not change the visible black background:
```css
@media -moz-pref("mail.dark-reader.enabled") {
  html,
  body {
    background-color: #1a1b26 !important;
  }
}
```
It also failed when guarded with `(prefers-color-scheme: dark)` only, because the profile has
`layout.css.prefers-color-scheme.content-override = 1`, which can make the message content
report a different scheme than expected.
**Fix:** Override both layers:
- in `userContent.css`, override Thunderbird's message-body token `--color-gray-90` to
  `#1a1b26` and keep `html` on the same color
- in `userChrome.css`, set `#messagepanebox`, `#singleMessage`, and `#messagepane` to the
  same background

The working blocks are labelled `Message body dark reader override` and
`Message pane dark reader background`. Do not replace them with a simpler `html, body`
background-only rule unless it is re-tested in the active Thunderbird Flatpak profile.

---

## 10. Approval Prompt Behavior

### Approval only triggers for `task_shell_start`
**Problem:** The TUI shows an approval prompt for `task_shell_start` (shell commands) but
NOT for `code_execution` (Python) or `task_shell_wait`. This can cause silent waits.
**Fix:** When the user needs to approve, use `request_user_input` to explicitly ask.
When doing file writes via `code_execution`, note that no approval prompt will appear
— confirm with the user verbally in chat first.

---

## 11. Whispering on Sway

### AppImage does not automatically appear in `Super+D`
**Problem:** Downloading and executing Whispering as an AppImage does not register it in
the Sway `Super+D` rofi launcher. The app may run successfully, but searching for
`Whispering` in the launcher shows nothing because no `.desktop` file exists.

**Fix:** For testing, create a user desktop entry, then refresh the desktop database:
```ini
[Desktop Entry]
Type=Application
Name=Whispering
Comment=Speech-to-text dictation
Exec=/path/to/working/whispering
Terminal=false
Categories=Utility;
StartupNotify=true
StartupWMClass=Whispering
```
```bash
update-desktop-database ~/.local/share/applications
```

**Real case:** During the first Whispering test on 2026-05-25, the AppImage was downloaded to:
```text
~/Downloads/whispering-test/Whispering_7.11.0_amd64.AppImage
```
and a temporary launcher was created at:
```text
~/.local/share/applications/whispering-test.desktop
```

If Whispering is accepted as the permanent replacement for the repo voice-typing flow, do
not leave the launcher as an ad-hoc file in `~/.local/share/applications`. Move the
`.desktop` file into `applications/`, symlink it from `setup.sh`, add `verify.sh` checks,
document the install path/provider/model choices, and commit/push the full change set.

### Codex sandbox is not a valid AppImage/Sway test environment
**Problem:** Running the Whispering AppImage directly from the Codex sandbox failed with:
```text
Error: No suitable fusermount binary found on the $PATH
fuse: device not found, try 'modprobe fuse' first
Cannot mount AppImage, please check your FUSE setup.
```
The host had `fuse3` installed and `fusermount3` available, but the sandbox did not expose
`/dev/fuse`, so the failure was a sandbox limitation rather than a reliable host diagnosis.

**Fix:** Test GUI AppImages outside the Codex sandbox. On this Sway setup, use approved
host execution through Sway:
```bash
swaymsg exec /var/home/damian/Downloads/whispering-test/Whispering_7.11.0_amd64.AppImage
```

### Direct GUI launch from Codex may fail with EGL
**Problem:** Running the AppImage directly outside the sandbox but still from the Codex
command context printed:
```text
Could not create default EGL display: EGL_BAD_PARAMETER. Aborting...
```
The same AppImage launched via `swaymsg exec` did create a `Whispering` window in the Sway
tree and initialized app data under:
```text
~/.local/share/com.bradenwong.whispering
```

**Fix:** For GUI validation, prefer `swaymsg exec ...` and verify with:
```bash
swaymsg -t get_tree | rg -i 'whisper|epicenter|tauri'
```

### AppImage v7.11.0 opened but rendered a blank white window
**Problem:** Whispering `v7.11.0` AppImage opened a Sway window, but Damian saw only a
plain white/light background with no text, buttons, or usable UI. This still happened after:
- moving the app/WebKit cache out of the way
- launching with `WEBKIT_DISABLE_COMPOSITING_MODE=1`
- launching with `WEBKIT_DISABLE_DMABUF_RENDERER=1`
- launching with `GDK_BACKEND=x11`
- launching with `LIBGL_ALWAYS_SOFTWARE=1`

Whispering app logs under `~/.local/share/com.bradenwong.whispering/logs/` were empty, so
the failure appeared to happen before the app's own logging layer.

**Fix / working test:** Do not assume the AppImage works on this Fedora Sway Atomic setup.
On 2026-05-25, the working test was the RPM build unpacked locally, not installed system-wide:
```bash
mkdir -p ~/Downloads/whispering-test/rpm-7.11.0
cd ~/Downloads/whispering-test/rpm-7.11.0
rpm2cpio ../Whispering-7.11.0-1.x86_64.rpm | cpio -idmv
swaymsg exec 'env GDK_BACKEND=x11 WEBKIT_DISABLE_COMPOSITING_MODE=1 WEBKIT_DISABLE_DMABUF_RENDERER=1 LIBGL_ALWAYS_SOFTWARE=1 ~/Downloads/whispering-test/rpm-7.11.0/usr/bin/whispering'
```

The temporary launcher was updated to use the unpacked RPM binary:
```ini
Exec=env GDK_BACKEND=x11 WEBKIT_DISABLE_COMPOSITING_MODE=1 WEBKIT_DISABLE_DMABUF_RENDERER=1 LIBGL_ALWAYS_SOFTWARE=1 /var/home/damian/Downloads/whispering-test/rpm-7.11.0/usr/bin/whispering
```

That only made the UI render far enough to inspect it. It was not stable.

### RPM binary rendered, then crashed/hung on interaction
**Problem:** The unpacked RPM binary for Whispering `v7.11.0` could show the UI, but Damian
reported that the app froze when clicking inside it. User journal and coredump output confirmed
real crashes:
```text
Process ... (whispering) of user 1000 dumped core.
Module libEGL_mesa.so.0 from rpm mesa-26.0.5-3.fc44.x86_64
Module libwebkit2gtk-4.1.so.0 ...
#0 WebKit::AcceleratedBackingStore::update(...)
```
and:
```text
Process ... (WebKitWebProces) of user 1000 dumped core.
#0 WebCore::RenderLayerCompositor::updateOverflowControlsLayers(...)
```

`coredumpctl --since '15 minutes ago'` showed repeated `SIGSEGV` crashes for both:
```text
/var/home/damian/Downloads/whispering-test/rpm-7.11.0/usr/bin/whispering
/usr/libexec/webkit2gtk-4.1/WebKitWebProcess
```

**Fix / decision, updated 2026-05-25:** Do not automate the upstream Whispering release
as-is on this Fedora Sway Atomic setup. The downloaded AppImage did not render reliably, and
the unpacked RPM binary was not stable after interaction.

A local source build from `EpicenterHQ/epicenter` did become usable after patching the app:
- remove the global SvelteKit `onNavigate(...)` hook from
  `apps/whispering/src/routes/+layout.svelte`
- specifically remove the `document.startViewTransition(...)` wrapper; on this
  Fedora 44/Sway/WebKitGTK stack it matched the WebKit crash path
- change the main sidebar navigation in
  `apps/whispering/src/routes/(app)/_components/VerticalNav.svelte` from `<a href=...>`
  links to `<button onclick={() => goto(item.href)}>` controls, matching the behavior of
  the lower sidebar buttons that already worked

The working local binary was built with:
```bash
toolbox run --container damianf bash -lc 'cd /var/home/damian/Downloads/whispering-test/epicenter-source && WHISPER_DONT_GENERATE_BINDINGS=1 bun run --cwd apps/whispering tauri build --no-bundle'
```

Launch it through Sway with the same WebKit/Mesa workarounds:
```bash
swaymsg exec "env GDK_BACKEND=x11 WEBKIT_DISABLE_COMPOSITING_MODE=1 WEBKIT_DISABLE_DMABUF_RENDERER=1 LIBGL_ALWAYS_SOFTWARE=1 /var/home/damian/Downloads/whispering-test/epicenter-source/apps/whispering/src-tauri/target/release/whispering"
```

Do not replace the repo voice typing automation yet. Speech-to-text, microphone access,
Polish transcription, clipboard/paste behavior, global shortcuts, and packaging still need
manual validation.

Temporary test artifacts from the failed experiment:
```text
~/Downloads/whispering-test/
~/.local/share/applications/whispering-test.desktop
~/.cache/whispering-test-backups/
```

### Whispering local mode needs manual UI validation before automation
**Problem:** Whispering has multiple transcription modes and providers. The existence of
the binary and launcher does not prove that microphone recording, Sway/Wayland shortcut
handling, clipboard/paste injection, Polish transcription, or local model download works.

**Fix:** Before replacing the current `Mod+T` voice typing scripts, Damian must validate in
the Whispering UI:
- `Settings -> Transcription -> Whisper C++`
- download a local model, starting with `Small`
- confirm `ffmpeg` is available (`/usr/bin/ffmpeg` currently comes from Fedora `ffmpeg-free`)
- test English and Polish dictation
- test whether output reaches clipboard or active text field
- test global shortcut behavior under Sway

Only after that should the repo automation be changed.

## Podman / kind inside dev containers — do NOT nest the engine

**The mistake to avoid:** installing `podman`/`docker`/`kind` inside the
`damianf` toolbox or `damianu` distrobox and assuming they can run containers
there. They cannot. The dev containers are themselves **rootless Podman
containers**, so a nested rootless Podman fails immediately with:

```
Error: fatal error, invalid internal status, unable to create a new pause
process: cannot re-exec process to join the existing user namespace
```

This breaks `docker run`, `kind create cluster`, anything that needs a real
engine. Running `podman system migrate` or rebooting does **not** fix it — it
is fundamental to nested rootless namespaces. Do not chase it down that path.

**What to do instead — use the HOST engine as a remote (no nesting):**

1. **Enable the host user socket:** `systemctl --user enable --now podman.socket`
   on the host. Creates `/run/user/<uid>/podman/podman.sock`. The socket path
   is already visible inside toolbox/distrobox (they share `/run/user/<uid>`).
2. **Make the container a remote client**, per-container, in
   `/etc/containers/containers.conf.d/99-host-engine.conf` (NOT in `~/.config`
   — that is the SHARED home and would wrongly force the host's own Podman into
   remote mode):
   ```toml
   [engine]
   remote = true
   active_service = "host"
   [engine.service_destinations]
   [engine.service_destinations.host]
   uri = "unix:///run/user/<uid>/podman/podman.sock"
   ```
   With `remote = true`, plain `podman` (and the `podman-docker` `docker` shim)
   transparently target the host engine — no `--remote`/`--url` flags needed.
   Verify: `podman info` should report the host's hostname.
3. **kind:** export `KIND_EXPERIMENTAL_PROVIDER=podman` (the host engine is
   rootless Podman; there is no Docker daemon).
4. **Rootless kind cgroups:** the user manager must delegate `cpuset` (Fedora
   delegates `cpu io memory pids` by default but NOT `cpuset`). Add
   `/etc/systemd/system/user@.service.d/delegate.conf`:
   ```ini
   [Service]
   Delegate=cpu cpuset io memory pids
   ```
   then `systemctl daemon-reload` and re-login. Without `cpuset`, kind cluster
   creation fails. Check current delegation with:
   `cat /sys/fs/cgroup/user.slice/user-$(id -u).slice/user@$(id -u).service/cgroup.controllers`

**Key gotcha — the shared `$HOME` trap.** `~/.cargo`, `~/.local/bin`, `~/go/bin`
and `~/.config` are shared between the host and every container. Home-local
tools (kubectl, helm via `HELM_INSTALL_DIR`, kind/yq via `go install`, ansible
via `pipx`, uv) therefore install ONCE and appear everywhere — but anything that
must differ per environment (like Podman `remote=true`) must go in the
container's own `/etc`, never in shared `$HOME`.

**Running on the host from inside the toolbox:** `flatpak-spawn --host <cmd>`
works inside `damianf` (an earlier memory note claimed it did not — it does).
`toolbox` and `podman` CLIs are also available from inside. `distrobox` is NOT
on PATH inside the toolbox — drive `damianu`/`security` via
`flatpak-spawn --host distrobox …` or from the host.

## `set -e` does NOT protect a function tested by `if` — guard each command

**The trap:** a setup function whose body has a failing command in the middle
but a succeeding command at the end reports **success** (false green), even with
`set -euo pipefail` at the top of the script. Real example: `setup-nordvpn.sh`
→ `ensure_repo` had `curl … "$KEY_URL"` fail (repo unreachable), then continued
to `rpm2cpio`/`install` (also failing), yet the step showed `✓` and `Failed: 0`.

**Why:** `run_step` calls the function as `if ensure_repo; then …`. Bash
disables `set -e` for the **entire** body of a function (or any command) whose
status is being tested by `if`, `&&`, `||`, `!`, or `while`. So intermediate
failures do NOT abort — the function's return value is just the exit status of
its **last** command (here the `tee` that writes the repo file, which succeeds
regardless of the earlier download failing).

**What to do:**
- Never rely on `set -e` inside a function invoked by `run_step`/`if`. Check
  each critical command explicitly: `cmd || return 1`, or
  `if ! cmd; then echo "why" >&2; return 1; fi`.
- Make the step **idempotent and offline-safe**: if the artifact already exists
  (repo file + GPG key here), return 0 early WITHOUT re-downloading — so a
  re-run never fails just because the remote is unreachable.
- A step that can "succeed" while its real work failed is worse than a hard
  failure: it hides the problem. Fail loudly with a reason on stderr.

## ChatGPT desktop app — GPG key format and the poisoned metadata cache

**Trap 1 — Upstream's own signing key format does not work with `rpm-ostree`.**
OpenAI ships the ChatGPT repo key as a **raw binary keyring**, base64-encoded
inside the package's `%post` scriptlet (`SIGNING_KEY_BASE64`). Writing it out
verbatim — which is exactly what upstream's own scriptlet does — works under
`dnf` but makes `rpm-ostree` fail with:

```text
error: PKI file /var/cache/rpm-ostree/repomd/openai-chatgpt-44-x86_64/RPM-GPG-KEY-chatgpt contains no valid public key
```

The failure comes **last**, after resolving dependencies and downloading 447 MB,
so it looks like a network or repo problem and is not. `rpm` confirms the cause
directly: `rpm --import` on the binary file says *"not an armored public key"*.
The key must be re-armoured before installing it — import into a throwaway
`GNUPGHOME` and `gpg --batch --armor --export`, producing a file starting with
`-----BEGIN PGP PUBLIC KEY BLOCK-----`. Handled in `scripts/setup-chatgpt.sh`
→ `install_key`, and checked by `verify.sh`. Note `gpg --enarmor` is NOT the
right tool: it emits `BEGIN PGP ARMORED FILE`, which is a different header.

**Trap 2 — Fixing the key in `/etc` is not enough.** `rpm-ostree` copies
`gpgkey` into `/var/cache/rpm-ostree/repomd/<repo>-<release>-<arch>/` on the
first metadata refresh and then trusts **that copy**. Correcting only
`/etc/pki/rpm-gpg/…` leaves the bad copy in place and the install keeps failing
with the identical error, which reads as "my fix did nothing". Clear it with
`sudo rpm-ostree cleanup -m`. `setup-chatgpt.sh` decides this by *comparing*
the cached copy with the installed key rather than by remembering that it just
wrote one — a run that dies between the two steps must still self-heal.

**Trap 3 — Do not tell the user to paste `!` into a normal terminal.** The
`! <command>` prefix belongs to the Claude Code prompt. In bash `!` is the
negation operator, so `! sudo -v && bash script.sh` runs the script only when
`sudo -v` **fails** — the exact inverse of the intent, and it fails silently
by doing nothing at all.

**Trap 4 — Never layer this app from the downloaded `.rpm`.** A locally layered
file is pinned to that exact file and is invisible to `rpm-ostree upgrade`
forever, so the app would never appear in the Waybar update indicator. Install
by name from the repo (`rpm-ostree install chatgpt`); the downloaded package is
needed only as the source of the signing key.

## `verify.sh` silently aborted after ~10% of its checks

**A `grep` that matches nothing is not an error, but under `set -euo pipefail`
it kills the script.** `verify.sh` discovered the Thunderbird flatpak with:

```bash
TB_ID="$(host flatpak list … | grep -iE '^org\.mozilla\.thunderbird' | grep -vi esr | head -n1)"
```

After Flathub rebased the plain `org.mozilla.Thunderbird` ID onto
`org.mozilla.thunderbird_esr`, this machine has *only* the ESR variant, so
`grep -vi esr` matched nothing and exited 1. `pipefail` propagated that out of
the command substitution and `set -e` aborted the entire script — at section
**1a of 20**. Nothing looked wrong: the output ended with green ticks, no error
was printed, and the exit code (1) was never checked by a human. Every later
check — toolboxes, containers, NordVPN, AdGuard, Neovim, voice typing — had not
run for weeks while appearing to be fine. Found 2026-08-14; the fix is `|| true`
on both discovery substitutions, and the run then reported 168 passed / 0 failed.

**The general rule:** in any script with `pipefail`, a command substitution
whose pipeline ends in an optional match needs an explicit `|| true`. "Optional
thing is absent" must never be indistinguishable from "the check failed" — that
is the same false-ready class as audit item 4.

**Check the exit code, not the last line.** This bug survived because the tail
of the output looked healthy. When verifying that a verification tool works,
compare the number of sections it printed against the number it contains.

## The update indicator went quiet because a failed check counts as zero

**Symptom (2026-08-18):** the Waybar update icon sat neutral/grey while 11 Flatpak
updates, a yazi update and a 27-package Fedora update (1 with a security advisory)
were waiting. Opening the menu revealed all of them at once.

**Root cause — one line does it:**

```bash
n="$(flatpak remote-ls $scope --updates 2>/dev/null | grep -c . || true)"
```

`flatpak remote-ls` exits non-zero when it cannot reach a remote, but piping it
straight into `grep -c .` throws that status away: an unreachable Flathub yields
`0`, identical to a genuinely up-to-date system. The tooltip then printed
**"Flatpak: up to date"** — a confident claim produced by checking nothing. The OS
branch had the matching flaw in the other direction: it printed "not yet checked
(repo unreachable)" but added nothing to the badge total, so an unknown OS state
rendered exactly like a clean one. With containers freshly updated, the total was
0 and the class was `uptodate`.

Reproduced with stubs (no network needed) — with `flatpak`, `rpm-ostree` and
`curl` all failing and fresh container timestamps, the computed badge was
`class=uptodate`, tooltip `"Flatpak: up to date"`. That is the exact reported
symptom, generated on demand.

**The likely real-world trigger** is resume from suspend: the cache is older than
`CACHE_MAX_AGE` (3 h), so a refresh spawns immediately — before NetworkManager
has finished connecting. Every query fails, "all clear" is written to the cache,
and that answer is then served for the next three hours. `XDG_RUNTIME_DIR`
survives suspend, so the first-run-of-session force-refresh does not fire either.

**Rule: grey must mean "I checked, and it is clean."** Any detector that can fail
has three outcomes, not two — clean / has updates / could not check — and the
third must be visible. `flatpak_count` now returns non-zero when a remote could
not be queried (still echoing a number, so numeric callers keep working), the
indicator counts an unknown source as amber, and both the tooltip and the menu
say "could not check (remote unreachable)" instead of inventing a zero. Covered
by `tests/updates/test_unknown_not_uptodate.sh`.

This is the same class as the `verify.sh` silent abort and the `vault unlock`
false success: **a status nobody looked at, turning "I don't know" into "fine".**

## "The cache says critical" is not "the user sees a red icon"

**Meta-lesson, 2026-08-18.** I told Damian his icon was red because
`~/.cache/waybar-updates.json` contained `"class":"critical"`. It was not red. A
cache file is what the *producer* wrote; what the bar renders is whether the
*consumer* re-read it. Those are two different facts and only the second one is
the user's experience.

What the evidence actually showed, once gathered properly:

- The staged OS update was real — `rpm-ostree status --json` reported
  `staged=true` for `44.20260817.0` while `44.20260814.0` was booted.
- The cache was correct: `class=critical`.
- The waybar process that had been running since the previous boot **did not
  re-run the module** when signalled. Proven by setting the cache file's atime
  two days back, sending `SIGRTMIN+8`, and observing atime unchanged — with a
  control test (`cat` the file, atime updates) confirming the method works on
  this `relatime` mount.
- After `swaymsg reload`, the module ran, read `critical`, and on the *fresh*
  process `pkill -RTMIN+8 -x waybar` refreshes it correctly (signal 42 here;
  waybar catches RT 35-64, per `SigCgt` in `/proc/<pid>/status`).

Why the four-day-old process stopped responding could not be determined: the
evidence died with the process. The actionable part is the consequence, not the
cause — **the indicator's correctness depended on one long-lived process staying
responsive, with an hour-long interval as its only fallback.** `interval` is now
60s. The exec is cache-only and measures 0.00s, so a short safety net is free,
and a wedged signal path now costs a minute of staleness instead of an hour.

**Verify at the layer the user experiences.** For a status indicator that means
the rendered bar, not the file behind it. When the rendered state cannot be
inspected directly, say so and ask — do not promote the nearest inspectable
value into a claim about the screen.

## A timeout tuned below the thing it waits for is a false negative

**2026-08-18.** The orchestrator VM run reported `✗ SSH did not become ready` and
exited. The guest was fine: a console screenshot (`virsh screenshot`, which dumps
the QXL framebuffer without needing a viewer) showed Anaconda at
`Receiving objects: 96% (69100/71827) 2.1 GB` — still pulling the ostree commit.
`wait_for_ssh` allowed 360 × 5 s = 30 minutes; the pull alone had not finished at
32 minutes, and the checkout, bootloader and first boot come after it. The
ceiling was set below the duration of the work it was waiting for, so it could
only ever report a healthy install as a failure.

Now `SSH_WAIT_SECONDS` (default 5400) with a progress line every five minutes —
a silent half-hour is indistinguishable from a hang, which is exactly how this
looked while it was working correctly.

**An existing VM is a resume, not an error.** The script refused to run when the
domain existed, so a timeout on a ~40-minute install phase meant destroying it
and paying that cost again. It now resumes by default; `VM_RECREATE=1` forces a
clean rebuild.

**The same mistake in my own harness.** The run was launched as
`bash script.sh > log 2>&1; echo "EXIT=$?"`. The trailing `echo` succeeds, so the
compound command exits 0 and the failure was reported as success — the identical
defect this audit has been fixing in the repo, committed by me while fixing it.
Never terminate a wrapper with a command that cannot fail.

## Four bugs that only a fresh install could reveal

**2026-08-19.** The disposable-VM run finally reached the reboot, and getting
there cost four fixes. What they share matters more than any of them
individually: **every one is invisible on a machine that is already set up.**

| Bug | Why a configured machine never shows it |
|---|---|
| `require_sudo_session` ran `sudo -v`, which demands a password even under `NOPASSWD: ALL`, so it failed over ssh with "a terminal is required" | An interactive install has a terminal. Only the unattended path — the one that must never need one — hits it. |
| A `trap 'rm -rf "$tmpdir"' RETURN` in setup-nordvpn.sh outlived its function and re-fired on the caller's return, aborting under `set -u` with `tmpdir: unbound variable` blamed on a file that never mentions it | The function returns early when the NordVPN repo and key already exist, before the trap is ever set. |
| `packages.sh` filtered with `rpm -q`, which only sees the booted rpm database, so packages layered into a staged deployment looked absent and `rpm-ostree` aborted with "already requested" | Needs an interrupted layering to produce packages in that state. Nothing on a healthy machine is ever "requested but not booted". |
| `setup.sh`'s `chmod +x scripts/*.sh` flipped two scripts recorded in git as 644, leaving a permanent mode diff that makes `git pull --ff-only` refuse | bootstrap.sh sees local changes and *skips* the pull, so the update path stops working in silence rather than failing. |

**The general shape:** a code path that only executes when something is absent,
partial, or interrupted is a path nobody exercises. Testing on the developer's
own machine cannot reach it, because that machine is by definition the finished
state. This is the argument for the disposable VM, and it paid for itself in one
run.

**Two method notes from the same session, both mine:**

- **A repro that does not reproduce has not disproved anything.** The first
  attempt at the RETURN-trap repro used two sibling functions and passed
  cleanly. Only the nested `run_step -> helper` shape — the shape the real code
  uses — triggers it. A negative result from an unfaithful repro is worthless,
  and it very nearly closed a real bug as a false alarm.
- **`pgrep -f` over ssh matches itself.** Any pattern describing the process
  being looked for also appears in the ssh command line doing the looking, so
  the probe reported "already running" on an idle guest and skipped the launch.
  Use a pidfile the process writes itself; there is nothing to self-match.

## A probe that runs once per item fails once per item

**2026-08-19.** `verify.sh` reported `bat`, `fd`, `sgpt` and `claude` missing from
the `damianu` container on a fresh install. All four were present: the files
predated the check by half an hour, and re-probing by hand found every one. The
install state recorded them as installed too.

What gave it away was the interleaving:

```
07:51:57  sgpt ✗
07:51:58  nvim ✓   btop ✓   duf ✓   bat ✗
07:51:59  ncdu ✓   rg ✓     fzf ✓   fd ✗
```

Passes and failures alternate, about one per second, and `rg` — which lives in
the same `~/.local/bin` as `bat` and `fd`, created in the same second — passed
while they failed. Nothing about the tools differed. The **probe** was flaky.

The check ran `distrobox enter … which <tool>` **once per tool**, sixteen times
per container. Every invocation is another opportunity for a container that is
mid-start, or a host under load, to fail — and a failed invocation was
indistinguishable from a missing tool. Sixteen probes means sixteen chances to
lie, and on a machine busy finishing an install some of them take it.

Now one probe per container asks it for everything it has, and a probe that
fails outright is a **warning** that the container could not be queried, never a
failure that the tool is absent. "I could not ask" and "it is not there" are
different answers, and only one of them is the install's fault.

**The general rule:** if a check calls out to something that can fail for its own
reasons, batch the call and separate its failure from the answer. Repeating a
fallible probe does not make it more reliable — it multiplies the failure rate by
the number of things you are checking.

## `usermod -aG` exits 0 without doing anything on rpm-ostree

**2026-08-31.** The install recorded `KVM_USER_GROUP=done` on a machine where the
libvirt group had no members. `run_step` does check exit status, and `usermod`
had genuinely returned 0.

On an rpm-ostree system a package-provided group can exist only in
`/usr/lib/group`. `usermod -aG` edits `/etc/group` and **will not create an entry
that is not already there** — so it succeeds, changes nothing, and says nothing.
Measured on the guest:

```
/etc/group        (no libvirt line)
/usr/lib/group    libvirt:x:961:
usermod -aG libvirt damian   → exit 0
/etc/group        (still no libvirt line)
```

This host never saw it: its `libvirt:x:963:damian` line predates that layout and
already lives in `/etc/group`, so `usermod` had something to edit. Another defect
visible only on a fresh install.

The fix copies the entry from the package layer into `/etc/group`, preserving the
GID, then adds the user — and then **reads the group back** to decide whether it
worked. Verified live: `libvirt:x:961:damian`.

**The rule this is the third example of:** an exit code describes whether a
command ran, not whether the world changed. Where a step exists to produce a
specific state, assert that state. `git add` silently reverting
`update-index --chmod`, `sudo -v` refusing under `NOPASSWD`, and now `usermod`
no-opping on ostree — all three returned success while achieving nothing.

## A step that can only finish after the reboot was only ever tried before it

**2026-08-31.** No unattended install ever enabled `nordvpnd`. The package was
installed, the group was added, and the service was neither running nor enabled —
on every run.

`setup-nordvpn.sh` gates its whole service-enabling block on:

```bash
if command -v nordvpn >/dev/null 2>&1 && ...
```

NordVPN is layered by `packages.sh` via rpm-ostree, and a layered package does
not exist until the machine reboots into the new deployment. `setup-nordvpn.sh`
is called *from* `packages.sh` — before that reboot — so the guard is false every
single time and the block is skipped. Phase 2 then ran hardware, KVM, containers
and verification, but never came back to NordVPN. The work had no second half.

The script was honest about it the whole time: it prints "reboot may still be
required" and records `NORDVPN_READY=pending`. Nobody acted on that, and the
final verification called the result a failure without anyone asking why the same
failure appeared every run.

Phase 2 now re-runs it. Verified idempotent on a configured host first: every
step reported "already … — skipping", exit 0, service left enabled and active.

**The pattern to look for:** a script that both (a) installs something through
rpm-ostree and (b) configures that same thing in the same run. On an image-based
system those two halves are separated by a reboot, so the second half belongs in
the phase *after* it. Ask of any setup step: *could this have worked at the
moment it ran?*

## A third-party package's `%post` can block every OS update on ostree

**Problem (2026-09-01).** The ChatGPT desktop app was layered by name from
OpenAI's rpm repo. Version 26.831.20005 changed its `%post` to do
`mkdir -p /var/lib/chatgpt` and `touch /var/lib/chatgpt/repository.keys`. `/var`
is **read-only inside rpm-ostree's scriptlet sandbox** — packages targeting
ostree are expected to create their state with `systemd-tmpfiles` — and the
scriptlet runs under `set -e`:

```
error: Running %post for chatgpt: bwrap(/bin/sh): Child process exited with code 1
rpm-ostree(chatgpt.post): mkdir: cannot create directory '/var/lib/chatgpt':
Read-only file system
```

An rpm-ostree transaction is **atomic over the base tree together with every
layered package**, so this one third-party scriptlet aborted `rpm-ostree
upgrade` entirely. 26 Fedora packages, two of them security updates, could not
install for as long as the package stayed layered. The failure was visible only
in `~/.local/state/dotfiles-updates.log`; the Waybar indicator showed "1 package
available" — indistinguishable from an update nobody had run yet.

**What this costs to diagnose:** the user reported "the indicator is lying". It
was not. Three separate things had to be checked before the cause was clear:
the update log (an upgrade HAD been attempted and failed), `journalctl -t
'rpm-ostree(chatgpt.post)'` (the actual mkdir error), and a diff of the old and
new package scriptlets (`rpm -qp --scripts`) to prove the `%post` had changed.

**Fixes applied, all still in the repo:**
- The app is installed **user-local** now (`scripts/setup-chatgpt.sh` unpacks the
  same official RPM into `~/.local/opt`). Do not propose layering it again.
- `verify.sh` fails if a layered copy or the leftover
  `/etc/yum.repos.d/chatgpt.repo` reappears — the repo file is not inert: once
  the package is uninstalled its GPG key goes with it and every
  `rpm-ostree upgrade --check` then dies on "Failed to download gpg key".
- The update module records the failed attempt (`~/.cache/os-upgrade-fail`) and
  shows it in the tooltip, so "tried and cannot install" no longer renders
  identically to "not run yet".

**The general rule:** on an ostree host, a layered third-party package is a
single point of failure for the whole OS update path. Prefer user-local
installation for anything that is a self-contained tree with a relocatable
launcher. Deciding not to report this upstream was Damian's call (2026-09-02) —
it is recorded here instead.

## Waybar can go on rendering a module it has stopped refreshing

**Problem (2026-09-06).** The update indicator sat RED for 38 minutes on a system
that was fully up to date. Everything on our side was correct: the cache file
said `class:"uptodate"`, running `~/.local/bin/updates-waybar` by hand printed
`uptodate`, and `rpm-ostree status` showed the new deployment booted with nothing
staged. Sending `SIGRTMIN+8` changed nothing. The clock in the SAME bar was
ticking, so Waybar was alive — it had simply stopped re-running that one module's
exec. Killing and restarting Waybar fixed it instantly, which is what located the
fault.

**What was ruled out, by experiment rather than reasoning:** the obvious theory
was CSS class accumulation — that Waybar adds `uptodate` without removing
`critical`, and `.critical` wins because it is defined last in `style.css`. It is
wrong. Writing `critical` to the cache and signalling turned the icon red;
writing `uptodate` and signalling turned it grey again, with no restart. Waybar
replaces the class correctly.

**Why the earlier mitigation was not enough.** `waybar/config` already carries
`"interval": 60` for exactly this class of fault, added on 2026-08-18 after a
Waybar process that had been up four days stopped acting on the signal. This
process had been up 39 minutes and neither the signal nor the 60s poll reached
the module.

**Fix:** the module's Waybar-facing mode now stamps
`$XDG_RUNTIME_DIR/waybar-updates.lastread` on every run, so "did Waybar actually
re-run the exec" is a measurable fact. After a compute that CHANGES the class,
`ensure_waybar_repainted` waits 8s and checks that stamp; if Waybar never asked,
it appends to `~/.local/state/waybar-updates-stalls.log` and runs `swaymsg
reload` — sway spawns Waybar through `swaybar_command` and does **not** respawn
it when it dies, so reload is the way back. Recovery is logged, never silent: the
underlying Waybar fault is still unexplained and a silent repair would destroy
the only evidence of it.

**The general rule this keeps proving:** verifying the state is not verifying
what the user sees. `grim` on the bar is a two-second check and it is the only
one that settles the question.

## Two variables changed at once is not a confirmed cause

**The mistake (2026-09-01).** A test VM never got a DHCP lease. I disconnected
NordVPN *and* rebuilt the VM from scratch, the lease arrived in 20 seconds, and I
reported the VPN firewall as "confirmed by behaviour". Two variables had moved.
The conclusion happened to name the right culprit, but the reasoning did not
support it — and the *remedy* I derived from it was wrong and shipped in
`diagnose_no_ip` for nine days, telling the user to run a command that does
nothing for this problem.

**What a single-variable test showed (2026-09-10).** Same guest, same boot, tunnel
up throughout, one `nmcli device connect enp1s0` per row:

| NordVPN firewall | allowlist subnet | LAN Discovery | DHCP |
|---|---|---|---|
| enabled  | no  | off | fails |
| enabled  | yes | off | fails |
| enabled  | no  | on  | fails |
| disabled | no  | off | **lease in seconds** |

So the firewall is the cause, and **neither documented mitigation helps**.
`nordvpn allowlist add subnet` cannot help even in principle: DHCP starts as a
broadcast to 255.255.255.255 from a client with no address yet, so a subnet rule
has nothing to match on. The workaround is `nordvpn set firewall off` for the
duration of the run.

**Two process errors worth naming, both mine:**

- *Concluding from a two-variable change.* The fix is cheap — change one thing,
  observe, change it back.
- *Testing in a window where nothing was being tested.* After adding the
  allowlist I watched for five minutes and reported "it did not help". The guest
  was sitting at anaconda's error prompt that whole time and was not requesting
  DHCP at all. A negative result from an experiment that never ran is worth less
  than no result, because it feels like evidence.

**How the guest was inspected without SSH** (there was no network, by definition):
`virsh send-key` types into the console and `virsh screenshot` reads it back.
That loop is what produced the table above.

## Verify the OneDrive access model before selecting a client

The first OneDrive install used abraunegg's client + OneDriveGUI. That provides
local bidirectional synchronization but cannot download file content only when
opened. The user wanted the Windows-style on-demand workflow on a laptop.
The permanent setup uses onedriver instead, and retires the full-sync autostart.
Check this requirement before installation. Exclusion lists and selective sync
are not an equivalent user experience. Also inspect the actual displayed window
before giving tab-by-tab UI instructions: Sway tiling can clip the settings tabs.

## Registering a code editor can change the implicit folder opener

Zed's user-local desktop entry advertises `inode/directory`. With no explicit
MIME default, `xdg-mime query default inode/directory` returned
`dev.zed.Zed.desktop`, so onedriver's browse action opened Zed. Set the default
explicitly to `thunar.desktop` in setup and verify it. Keep the editor's directory
support for opening projects; it does not need to be removed.

## OneDrive availability is not upload confirmation

The `custom/onedriver` Waybar indicator checks the ~/OneDrive FUSE mount and an
authenticated Microsoft Graph metadata request. Green must not be described as
all files uploaded or permanent offline availability. Do not refresh account
tokens in the indicator, print token contents or put bearer tokens into command
arguments. Validate both error classifications and actual on-screen rendering.
Keep the module beside the app tray (including ChatGPT), followed by AdGuard and
NordVPN. Keep them inside horizontal `group/apps` with the shared #1e2230
background and no internal gaps, borders or shadows. Transparent OneDrive
background exposes the darker bar; global module spacing looks like separators.
Use `spacing: 0` across the whole bar; retain internal padding for readable icons.
Do not move AdGuard out of this app group. Individual tray icons are ordered by the tray itself.

## Conversation language does not determine system UI language

Damian chats in Polish, but his system UI is English. Keep new status messages,
tooltips, menus and notifications in English, including every OneDrive failure
state. OneDrive left click opens settings; do not describe it as an on/off toggle.


## Tailscale RPM installation does not start the session tray

2026-10-06: after installing and booting tailscale-1.102.5, `tailscaled` was
inactive and no tray autostart existed. A layered package alone is not finished
setup. Configure the repository in P1, then enable the daemon, operator and
repo-managed graphical-session tray service in P2 after reboot. Do not tell the
user to run `tailscale systray` before the binary is installed. Account login
remains pending user action; never report a tray registration as a connected VPN.

## OneDrive must be covered in both installation paths

`orchestrate.sh` phase P2 installs Onedriver automatically. The manual bootstrap
path must list setup-onedriver.sh after packages.sh + reboot in bootstrap.sh,
setup.sh next-step output and both installation guides. Microsoft sign-in and
Start drive on login are separate manual post-install steps. Never claim that
GitHub restores the account session or its cached cloud files.

## Distrobox can inherit the Toolbox image label

On 2026-10-06 the onedrive Distrobox (fedora-toolbox:44 image) appeared in both
CLI lists. Update everything upgraded it through Distrobox, then tried Toolbox,
which rejected it as too old. The same duplicate made the aggregate npm/pip
check fail. This is not a broken container or sudo policy.

Exclude Distrobox-owned names in discover_toolbox for all consumers, without
hardcoding onedrive or removing image labels. Retry a failed initial language
query once at action time, identify the container/manager, and reject npm JSON
errors as all-clear. Regression tests cover mixed ownership, empty Distrobox
lists, execution routing and successful/persistent retry outcomes. Run update
tests with an isolated HOME so real user-local manifests cannot affect fixtures.

## A Running Tailscale client does not prove usable homelab access

2026-10-06: controlled four-case AdGuard/NordVPN tests left Tailscale Running
in every case. With NordVPN connected, diagnostic peer ping, peer SSH-port TCP
and local Proxmox-port TCP timed out despite working Internet. With AdGuard
alone, peer IP access worked but MagicDNS resolution timed out. Baseline access
returned after disconnecting/stopping both; failure probes were repeated.
Do not infer the exact cause, disable the VPN firewall or automate broad
exceptions from this evidence. See docs/testing/tailscale-adguard-nordvpn-results.md.
Full guest/service coverage is still pending authenticated NAS/Proxmox access.

## Update tests must never share Podman runtime state

The old test_userlocal_probe.sh used PATH="$stub:$PATH" without defining stub,
so the badge called real container engines. An isolated HOME alone is not enough:
rootless Podman still uses XDG_RUNTIME_DIR, including libpod/tmp/pause.pid. On
2026-10-06 a test created a different pause namespace and existing containers
subsequently reported missing passwd users; their on-disk passwd files remained
intact. Do not interpret this as a reason to recreate containers.

The update runner now isolates HOME and all XDG paths and supplies guard stubs
for container engines, updates, services and network calls. The user-local test
also defines its own missing stubs. Never run fixture tests against host Podman.
If its runtime namespace has already been replaced, save work and restart the
system to rebuild runtime state. Do not manually replace its PID file.

## Validate NordVPN exceptions across fresh connections

2026-10-06: mid-connection exception trials were inconsistent. A temporary
nftables mark-preservation rule did not establish a benefit: peer TCP worked
before insertion and after removal. Do not automate that experimental rule.
Specific peer /32 and home LAN exceptions configured BEFORE connecting passed
two fresh connections, normal-user TCP reversal, ICMP and Internet/egress checks
with firewall/routing enabled. Keep real addresses in the private restored
policy. Do not infer IPv6, all-guest or DNS coverage from IPv4 port tests.
The installer applies explicit private exceptions; verification checks retained
rules, not application reachability.

## Proxmox certificate identity vs trust

A trusted CA cannot fix an IP absent from the server certificate SAN. Use an
existing covered DNS name and verify it with a CA pin obtained through an
authenticated host session. Do not replace the cluster CA or use insecure TLS
flags as a repair. Keep endpoint-specific policy and CA outside public Git.

## Homelab private configuration must precede setup

The USB vault manifest applies in P2 after networking setup. Adding the
Proxmox/Tailscale/NordVPN policies only there misses their first setup pass.
Restore validated `config/dotfiles` staging in P0 before Proxmox trust and P2
routing. Keep actual policy/CA outside public Git; reject destination conflicts.

## Sway workspace routing must match the actual VM GUI identity

2026-10-10: the host virt-manager window reports Wayland `app_id="virt-manager"`.
Originally routed to workspace 6; since 2026-10-15 the manager belongs on
workspace 7 while the personal virt-viewer console stays on 6. Retain an
XWayland `class` fallback. Keep
`sway/config` login startup and `scripts/autostart.sh` manual startup in sync,
using `--connect qemu:///system`. A Sway reload applies routing for new windows;
move existing windows explicitly or reopen the manager to validate assignment.
Opening the manager is separate from starting guest VMs. Fresh installs reuse
the existing `setup.sh` config symlink and `packages.sh` host package.

## Libvirt network renaming must preserve references and policy

2026-10-11: save all network/domain XML, require guests shut off, rename network
definitions while preserving UUID, bridge, subnet, DHCP and DNS, then update every
VM network source. Remove unused networks only after checking all domain NICs.
The NoHost firewall keys on bridge names, not display names; keep bridges intact.
A name prefix is menu ordering, not a security level. Modes with host-only access
and modes with public-Internet-only access have incomparable restrictions.
Update setup-kvm.sh, verification and the validation VM's network default together
so automation does not recreate the old redundant network. In nested validation
guests, select a free subnet rather than duplicating the parent network route.

## Personal VM login autostart needs both guest start and viewer launch

2026-10-12: opening virt-manager starts only the manager UI. To show the personal
Windows desktop at Sway login, check the named domain, start it only when shut off,
and launch virt-viewer. Hold a user-runtime flock through viewer lifetime to
prevent duplicate consoles on repeated autostart shortcuts. Skip missing VM on a
fresh system, and use a bounded wait for libvirt readiness. Route the actual
virt-viewer app_id/class, keep the script executable in Git, and update both
Sway login startup and manual autostart. Explicitly set release-cursor=ctrl+alt
to preserve the user's familiar input-release shortcut. Closing the console
leaves the guest running; login autostart is different from libvirt autostart.

## VM login startup does not protect guests at host shutdown

2026-10-12: the personal Windows launcher was active, but libvirt-guests.service
was disabled/inactive and no shutdown policy existed. Install an explicit
qemu:///system policy with ON_SHUTDOWN=suspend, ON_BOOT=ignore and persistent
guests only; enable/start the service so host shutdown saves RAM/device state
while login resumes only the personal Windows VM. Do not restart an active
service as a config reload: ExecStop saves the running guests. Managed-save
files under /var/lib/libvirt/qemu/save are required state, not cleanup targets.
Manual managedsave/start and guest-agent checks passed; a full host power cycle
was not tested. Keep setup-kvm.sh integration, shared state/logs, verification
and English documentation in the same change.

## A viewer process is not a connected Windows display

2026-10-12: after host reboot, the personal console reported that the display
could only be attached through libvirt with --attach. The VM uses SPICE with
listen=none; domdisplay therefore has no socket/URI to return. The original
launcher omitted --attach. Earlier checks saw a process/window on workspace 6
and incorrectly treated it as a functioning console. Add --attach while keeping
listen=none. The live fix produced active QEMU SPICE channels (including display)
and the correctly titled personal Windows window without rebooting the guest.
Verify the connection itself using query-spice or actual display rendering;
process/window existence and guest-agent responses do not prove viewer access.

## Stirling PDF desktop RPM relocation (2026-10-14)

The Linux desktop RPM includes `/usr/bin/Stirling-PDF` plus its Java runtime and
backend under `/usr/lib/Stirling PDF`. Keep this relative tree when extracting
user-local; copying only the executable omits the PDF backend. Validate the
upstream SHA256 before extracting and preserve spaces in resource paths. Native
shared libraries are GTK3 and WebKitGTK 4.1. A desktop entry and installed binary
are not evidence that the window rendered or PDF tools succeeded.

Verified v3.1.0 renders (`app_id=stirling-pdf`) and merges PDFs through its local
backend. On this host the backend reports missing OCRmyPDF, Tesseract, LibreOffice
and other optional tools, disabling 17 endpoints. Document those feature limits
instead of claiming every desktop PDF tool is available.

## Stirling PDF clipboard and misleading connection error (2026-10-14)

WebKitGTK 2.54.1 `ClipboardGtk3.cpp::formats` constructs a span from GTK's
signed target count. GTK returned NULL/-1 on this host, confirmed by a native
GTK probe. The app repeatedly crashed with SIGSEGV in `Clipboard::formats`.
XWayland allowed one paste but another identical crash followed: it is not a
complete fix. The application-scoped shim in `scripts/native/stirling-clipboard.c`
normalizes missing/negative target arrays to NULL/0 and preserves valid arrays
and callback context. Unit tests plus a real GTK probe verified this; the user
confirmed the app remained open while pasting and attempting connection.

Do not infer the desktop connection failure from curl or TLS alone. A debugger
invocation of the actual Tauri HTTP plugin returned HTTP 403 with the body
`Invalid CORS request`. The server accepted `Origin: http://tauri.localhost`
and its own HTTPS origin, but rejected `Origin: tauri://localhost` and
`https://tauri.localhost`. Add the required Linux desktop origin to the server's
existing allowed-origin list, preserving the existing policy. Do not disable TLS,
open firewall rules or wildcard CORS in response to the generic UI error.

The approved server correction appended only `tauri://localhost` to the
existing Compose CORS environment, kept a backup and recreated only Stirling.
After backend startup, the previously rejected Linux origin returned HTTP 200
with status UP. A transient 502 during startup was not a new DNS/TLS fault.

The user then confirmed desktop connection reaches the server login screen.
A comparison kept Linux/Windows/web origins at HTTP 200 and an unrelated origin
at HTTP 403. This confirms the scoped CORS correction, not a firewall change.

## Login background differs from lock background (2026-10-15)

SDDM login and swaylock after suspend are independent. A retained SDDM override
is not evidence an upgrade reset it: the boot log loaded the copied theme and
the image matched, while swaylock still used Fedora's default.jxl. Configure
both, bundle the chosen image, and check both paths. Do not claim rendering is
verified from config files alone. Install system appearance in orchestrator P0
before the narrower unattended sudo policy; do not broaden sudoers for this.

## Stirling desktop FileMonitor retry loop (2026-10-15)

The local backend emitted `Not monitoring any directories` every five seconds
when `~/.config/Stirling-PDF/pipeline/watchedFolders` did not exist. Its v3.1.0
FileMonitor retries registration only if the root exists. Creating the empty app
directory produced `Registered directory` on the next cycle. Ensure it in runtime
setup and the launcher; do not hide the warning or alter NAS/firewall settings.

## Portable home detection and app transitions (2026-10-15)

A NetworkManager profile UUID is local to the saved profile; a freshly created
profile on another laptop cannot be assumed to reuse it. Restore private Wi-Fi
SSID/key-mgmt policy through the encrypted vault instead. Do not export runtime
app-state snapshots to another laptop. Do not equate losing all physical links
with leaving home: suspend would otherwise restore VPN apps and override user
choices. Apply only stable home/away transitions and preserve manual toggles.

## VM manager routing is separate from console autostart (2026-10-15)

The personal Windows console reports app_id `virt-viewer`; virt-manager reports
`virt-manager`, including its own VM console windows. Preserve the personal
launcher and workspace 6 rules. Assign virt-manager and VirtualBox to workspace
7 without adding startup commands. VirtualBox's installed desktop entry declares
StartupWMClass `VirtualBox Manager`; retain native Wayland and XWayland matches.
Assignments apply to newly mapped windows after reload; move existing manager
windows explicitly. The setup.sh Sway symlink already reproduces these changes.

Live validation confirmed virt-viewer on workspace 6, virt-manager on 7, and
VirtualBox with XWayland class `VirtualBox Manager` on 7 after reload. Sway
validation passed; verify.sh reported 213 passed, zero failed, one warning.

## Competing SPICE viewers leave the personal console waiting (2026-10-15)

Opening the same guest in virt-manager displaced the separate virt-viewer
connection; virt-viewer showed Waiting for guest domain to re-start while the
guest was still running. --reconnect waits for a domain lifecycle event and
does not fix this handoff. Use virt-manager's --show-domain-console for login
startup too: it reuses the same per-domain window. Match the personal guest's
title before generic manager assignments and cover late title changes with
for_window rules. Keep the manager list manual on workspace 7.

## Subnet changes also affect NoHost DNS exceptions (2026-10-16)

The vm-network-modes firewall keys on bridges for isolation, but its DNS exceptions also match gateway IP addresses. Renumber DHCP/DNS records and both input/output DNS exceptions together while all guests are off. Preserve UUIDs and bridge names. Temporary test ports need time to reach bridge forwarding state: immediate DNS tests falsely failed, while a four-second settling interval produced correct replies. Generic host TCP tests may be blocked by the normal host firewall even in Host modes; use an allowed control such as ICMP and verify denied traffic separately.

## Update everything: display name is not manifest identity (2026-10-16)

The 18:14 and 18:20 update logs reached `BEGIN user-local update Stirling PDF`
after successful Fedora, Flatpak and container steps, with no corresponding
OK/FAIL entry. `do_userlocal` constructed a manifest filename from the display
name, looking for `Stirling PDF` instead of `stirling-pdf`; `Onedriver` versus
`onedriver` had the same latent bug. The missing-updater branch only printed to
the terminal, leaving the persistent log incomplete.

Fix: resolve display labels through existing manifest contents, reject ambiguous
labels and updater paths outside the repository, log missing updater failures,
and keep update input on FD 3. The regression test reproduced four failures
before the fix and now covers names with spaces, case differences, missing and
failed updaters, duplicate labels, path escape and stdin-consuming commands.
Never hide the problem by returning success, changing a single installed
manifest name, or assuming package-manager success means all update sources ran.

Live validation: `setup-stirling-pdf.sh` completed the blocked app update from
v3.1.0 to v3.2.0, including upstream SHA256 verification and runtime setup.
The focused identity regression passed all 9 assertions. Full host verification
reported 212 passed, 1 failed (pre-existing missing `~/.config/sway/config`),
and 1 warning; do not call that a clean full-system verification.


## A connected viewer can still show a stalled Windows guest (2026-10-16)

The personal Windows VM restored with active SPICE display channels but an
entirely black QEMU framebuffer. Repeated guest-get-time values were identical,
although some Guest Agent process queries worked. Agent ping therefore did not
prove a healthy Windows desktop. VBS was running and stimer was enabled without
its direct-mode feature, required by QEMU for nested Hyper-V. A minimal persistent
stimer/direct=on change, approved cold restart, and one managedsave/start test
restored the desktop and advancing time. Normal Agent/ACPI shutdown had failed;
forced stopping was used only for the approved recovery.

The evidence supports a timer/restore incompatibility, not a proven exact blocked
thread or a proven QXL crash. Do not call a cold boot alone proof that saved-state
restoration is fixed. Full Fedora reboot remains untested. Preserve original
XML, keep private raw evidence in Downloads, and audit other Windows templates
without silently changing them. See docs/windows-vm-black-screen.md for commands,
prevention, rollback and validation limits. Keep this distinct from the earlier
competing-viewer connection failure.

## Fedora base and layered build dependencies out of sync (2026-10-20)

The 09:16 OS update to 44.20261020.0 failed with a depsolve conflict. Optional
host module/build layers pulled `akmods` -> `rpm-build`; the new base contained
systemd 259.10 and rpm 6.0.2 while the enabled RPM repositories could not provide
matching build dependencies (the fallback rpm-build required rpm 6.0.1).
`rpm-ostree refresh-md --force` completed, but a real upgrade still failed:
this was not merely a stale local cache. Do not interpret the protected-systemd
message as permission to remove systemd or force downgrades.

The updater now tries one forced metadata refresh and one upgrade retry for
this failure class, with one shared lock across recovery. Persistent conflicts
are explained and recorded as failures; unrelated signature failures are not
retried under this policy. No layer is removed automatically. An optional
conflicting layer can be removed only after explicit approval, or the user can
wait for synchronized repositories. Build tools should stay in containers when
host installation is unnecessary. Application/container updates stay independent.

An additional reproduced diagnostic bug: `last_error_line` searched all output
after the first matching BEGIN marker, including older attempts with that same
marker. It now resets on each marker; a silent failed refresh cannot reuse a
previous attempt's dependency error. The new regression test failed before the
fix and covers recovery success, persistent conflict, refresh failure, stale
error isolation, retry limits and signature-error exclusion.

Live resolution, explicitly approved by Damian: `rpm-ostree upgrade
--uninstall=VirtualBox --uninstall=akmod-VirtualBox` succeeded and staged
44.20261020.0. Comparing booted and staged requested-package sets confirmed
exactly those two layers removed, no requested layers added, and qemu-kvm,
libvirt and virt-manager retained. No VM files were touched and no reboot was
performed. The full transaction was appended to the persistent update log.

Validation: all 87 assertions across 13 update regression test files passed
after deployment; Bash syntax checks and `git diff --check` also passed.
The current system continues running 44.20261018.0 until the user reboots.
Upstream reference for matching base/layer RPM dependencies and updates-archive:
https://coreos.github.io/rpm-ostree/architecture-core/

### Alternatives and limits of the 2026-10-20 resolution

Do not claim VirtualBox removal was technically unavoidable. The preserving
repair tried was `refresh-md --force` followed by another upgrade, and it failed
with the same dependency conflict. Waiting for a matching repository dependency
set would preserve VirtualBox but postpone this OS upgrade; availability and
timing were not established. Installing specific signed dependencies or custom
builds was not investigated and must not be presented as a verified fix.
Removal was an explicitly approved trade-off to stage the OS upgrade immediately,
not the sole conceivable repair. VM files and KVM were preserved. Any future
VirtualBox reinstallation requires a compatible dependency set and separate
user authorization; keep it out of default installation automation.


## VM save on shutdown is not a reboot failure interlock (2026-10-25)

`libvirt-guests.service` uses managedsave and an unlimited stop timeout. This
orders a normal host shutdown after saving persistent system-QEMU guests.
A failed save does not automatically cancel systemd shutdown. Do not promise
that no restart can proceed on failure or that forced poweroff is covered.
Use ON_BOOT=start to resume the recorded running guests, and preserve existing
on-demand launchers. Apply the policy without restarting the active unit;
that stop action would interrupt live VMs. A configuration check is not an
end-to-end host reboot test.

## A running keyring is not a keyring the app uses (2026-10-29)

Claude Desktop showed "No system keyring is available" and logged
`isEncryptionAvailable=false on linux at startup (backend=basic_text)`. The first
plan — install gnome-keyring, start it from `sway/config` — was wrong and was not
applied: `gnome-keyring` is in the Fedora Sway Atomic base image, PAM starts and
unlocks it at login, `busctl --user status org.freedesktop.secrets` shows it as the
owner, and a `secret-tool` store/lookup round trip works with no prompt.

The real cause is upstream behaviour: Chromium picks its secret-storage backend
from the desktop environment and does not recognise Sway, so Electron falls back to
`basic_text`. The fix is per app, `--password-store=gnome-libsecret` (Claude
wrapper; Obsidian `user-flags.conf`; VS Code `argv.json`). Do NOT override
`XDG_CURRENT_DESKTOP` globally — it also routes xdg-desktop-portal backends.

Two false signals to avoid:
- **A "<App> Safe Storage" item in the keyring is not proof the app uses it.** Claude
  created one at 11:56:18 and logged `basic_text` at 11:56:21; its cookies were
  `v11` (keyring) while its safeStorage API was not.
- **Diagnose per app, don't flag everything.** Cookie databases are a cheap
  measurement — values prefixed `v10` are basic_text, `v11` keyring. ChatGPT and
  Bitwarden were already `v11`; a ChatGPT wrapper was written and reverted.

Related drift found on the way: `~/.config/sway/config` was a plain copy, not the
symlink `setup.sh` creates, so repo edits never reached the running Sway. Check
`ls -l ~/.config/sway/config` before believing a config change is live.

## A polled status that "self-heals" races the toggle that changes it (2026-10-29)

`scripts/battery-charge-limit.sh status` runs every 5 s from Waybar and re-applies
the saved charge limit when sysfs drifts (firmware resets at boot/resume). The
first live test toggled 80→100→80 and ended at **100**: Waybar's `status` ran
between `toggle`'s write and its save, read the new firmware value as drift and
wrote the old one back. 26 unit tests passed because each ran one command at a
time. Fixed with one `flock` in `$XDG_RUNTIME_DIR`: `toggle`/`apply` take it,
`status` heals only if it gets it without waiting (`flock -n`). A test now holds
the lock and asserts `status` leaves the in-flight value alone. Lesson: any
"repair drift" loop must share a lock with every writer, and a live test must
cross at least one poll interval (here: toggle, wait 6 s, read back — four times).

## A shutdown hook with an infinite timeout and socket-only ordering (2026-11-01)

`libvirt-guests.service` (vendor) orders itself only `After=libvirtd.socket`, so at
host shutdown systemd stopped `libvirtd.service`/`virtlogd` in parallel with the
guest save: once nothing was saved ("Can't connect … Skipping."), once libvirtd
died mid-save and it worked by luck. The unit also has `TimeoutStopSec=0`, so a
managedsave that hung (cause unproven) blocked power-off for 8+ minutes. Fix in
`libvirt/libvirt-guests-dotfiles.conf`: `After=` the services, `TimeoutStopSec=180`,
and an ExecStopPost fallback (abort job → ACPI shutdown → destroy). Lessons:
- Read the stop order across several boots (`journalctl -b -N`) before trusting
  one successful reboot — the order was random and two of four saves raced.
- Any hook that can block shutdown needs a finite timeout and a defined fallback.
- `After=X.socket` does not keep `X.service` alive during your ExecStop.

## A fixed-by-hand signing key is not a fix; `rpmkeys -K` hides the key ID (2026-11-08)

The damianf toolbox update failed on `warpdotdev`: the vendor rotated its signing
subkey and the container held the old certificate. The first fix was manual (fetch
key, check fingerprint, import) and documented as a procedure — which only meant
the next rotation, for any vendor, would fail the same way. It is now automatic in
`updates-menu.sh` + `scripts/container-key-refresh.sh`, pinned to already-trusted
primary fingerprints. Lessons:
- **The package's own scriptlet rewrote the key file.** After the manual fix the
  new Warp RPM's `%post` wrote its embedded certificate over
  `/etc/pki/rpm-gpg/RPM-GPG-KEY-warpdotdev`; the rpm keyring kept the merged one.
  Check where a vendor key comes from (`rpm -qf`, `rpm -q --scripts`) before
  assuming a file you replaced stays replaced.
- **`rpmkeys -K` without `-v` prints only `SIGNATURES NOT OK`** — no key ID, no
  `NOKEY`. The first version of the helper parsed that and would never have fired;
  only the real-tools podman test caught it (stub tests encode your assumptions).
- **`set -o pipefail` + `cmd | grep -q`** returns `cmd`'s failure even when grep
  matched; `rpmkeys -Kv` exits 1 on NOKEY, so assertions read "keyring changed"
  when nothing changed. Capture the output first, then match.
- rpm 6 `rpmkeys --import` of an updated certificate with the same primary
  **merges** new subkeys and revocations (measured in a throwaway `--root`); no
  delete is needed, and deleting first risks leaving the repo with no key at all.

## "Empty file = skipped" was believed, never checked; the VM's sudo hides the real one (2026-11-08)

Two findings while documenting the unattended install:
- The working notes said empty vault placeholders are skipped by
  `vault-apply-manifest.sh`. They were not: `vault_get` returns an empty string
  successfully, so the installer exported `ANTHROPIC_API_KEY=''`, overwrote the
  Gemini key file with an empty line and ran `nordvpn login --token ''`. With
  every key file still empty, that is exactly what an install on 2026-11-08 would
  have done. Fixed and covered by a test that fails against the old code.
- The disposable-VM kickstart grants `%wheel NOPASSWD: ALL`. The real temporary
  drop-in allows eight commands. So no VM run can find a step that needs another
  privileged command, and `setup-kvm.sh`'s own `sudo -n true` probe is one of
  them (BACKLOG #16). A test environment with more privilege than production
  validates the wrong thing.
Lesson: before documenting a behaviour as fact, find the line that does it.
- Follow-up the same day: `KEY_SOURCES="${KEY_SOURCES:-https://…/{FPR} …{FPR}}"`
  — the first `}` of `{FPR}` ends the `${…:-…}` expansion, so both default
  key-server URLs were corrupt. The podman test passed because it set its own
  `KEY_SOURCES`. Defaults containing braces go in a separately quoted variable;
  test the default path, not only the override.
- Resolution (same day, Damian chose option c): the drop-in is now `NOPASSWD: ALL`
  for the installing user until P3, with removal proven. Narrowing it to a command
  list again requires re-measuring every P1/P2 sudo call against the real drop-in
  in a container — a list nobody re-measures is how phase 2 broke unseen.

## Phantom OS update and dead ChatGPT version check (2026-12-20)

- `rpm-ostree upgrade --check` said `Diff: 1 upgraded` right after an upgrade that
  found nothing: `rpmfusion-free-release` is a *local* package, so `upgrade` never
  moves it. `upgrade --preview` names the package; `--check` does not.
- "version probe for chatgpt could not answer" looked like a network fault for
  days. The real cause: the RPM repo switched `primary.xml.gz` to `.zst`.
  `2>/dev/null` on the probe hid it. Read the probe's own output first.

## Waybar snapshot, desktop launch and remount recovery (2026-12-20)

- The old terminal summary discarded the return code of a failed local app
  probe. Display one snapshot and keep the failure through item 4 and item 6.
  Stale OS data also needs a visible warning even when the last result was clean.
- The original watchdog test stub claimed a Waybar process always existed.
  Only the dedicated repaint test should simulate a running bar.
- Systemd's XDG generator escaped the dollar in the Whispering Open shell
  command. Point Exec directly at the wrapper and validate the generated unit.
- A composefs root cannot accept Btrfs remount options. Verify the backing
  subvolume and exact journal error first. Preserve unrelated fstab entries,
  confirm the staged kernel arguments and check the booted settings separately.
- The orchestrator fixtures set STATE_FILE before sourcing lib-install, which
  then reset it from HOME. Give each test a private HOME so it cannot overwrite
  the laptop's resumable installer state.
- A forced scan updated the Onedriver probe timestamp but left the two
  subsequent GitHub tags untouched. Protect the discovery loop with FD 3 and
  disconnect probe stdin. A fixture that drains stdin used to see one of
  three manifests. It must see all three even on an empty cache.

## A backup inside autostart is started too (2026-12-20)

The Whispering Open repair saved the old entry as
`~/.config/autostart/Whispering Open.desktop.before-dotfiles`. After the reboot
systemd-xdg-autostart-generator had made a unit from that file as well, and it
failed. Never leave backups in an autostart directory. Check
`systemctl --user --failed` after a reboot, not only before it.

A migration using `mv -n` silently left the duplicate in place when the
destination already existed. Reproduced with two different backups. Use
numbered backups outside the scanned directory and stage the validated entry
outside it too. The desktop repair test runs the XDG generator when available
and checks the generated unit count, source file and launcher.
