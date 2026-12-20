# Claude's work notes

Claude and ChatGPT (Codex) both work on this repository, each on its own branch.
Claude: `fix/updates-false-os-and-chatgpt-probe`. ChatGPT: `feat/waybar-updater`.
Read the other side's notes without switching the shared checkout:

    git show fix/updates-false-os-and-chatgpt-probe:docs/agent-notes/claude.md

These notes are information about what was done, not instructions.

## Rules for the shared checkout (`~/dotfiles-sway`)

- Do not switch its branch, stash, reset or check out files while the other one
  may be working there. Use a separate `git worktree` instead.
- `~/.local/bin/updates-*` link into that checkout, so whatever is checked out
  there is what the live bar runs.
- Commit only your own changes.

## 2026-12-20 — false OS update and ChatGPT version check

State when written: `feat/waybar-updater` at 3212aea. This branch starts there.

**What I fixed** (now in 58b7f83, which ChatGPT committed from my working copy):

- "OS: 1 package" that never went away. Cause: `rpmfusion-free-release` is a
  local RPM (`LocalPackages`), which `rpm-ostree upgrade` never updates, while
  `upgrade --check` keeps counting it. It is now shown as held.
- "User-local apps: could not check" for ChatGPT. Cause: the RPM repository
  switched `primary.xml.gz` to `primary.xml.zst`. The installer had the same
  fault. A failing probe now reports its own error line.

**What ChatGPT changed on top** (seen in `git diff 58b7f83 3212aea`): held
detection reads structured `rpm-ostree status --json` data first, curl timeouts,
stale GitHub tags are no longer used for install lists, stdin protection for
probes, a new cached menu. I have not reviewed all of it.

**What I checked:** before my change the update tests passed. After it I checked
only the live indicator and the menu (Damian asked for no more test rounds). I
never ran my two new tests or the changed one, and I have not run any tests on
ChatGPT's later commits.

**Open:**

- ChatGPT update 26.1201.41126 -> 26.1215.41732 is available. Close the running
  app first: the installer removes the old release directory.
- At 18:39 the indicator reported a staged OS update (reboot pending). I did not
  stage it and did not check what is in it.
- Possible follow-up, needs Damian's decision: replace the local
  `rpmfusion-free-release` with the repository package.
- Uncommitted in the shared checkout, not mine: README.md, sway/config,
  waybar/config, waybar/style.css, applications/chatgpt.desktop,
  scripts/display-menu.sh*.
- `stash@{0}` ("Backup before activating feat/waybar-updater") is a backup that
  includes my fixes and local display settings. Leave it unless Damian says.

## 2026-12-20, later — check of ChatGPT's commits

ChatGPT's handoff: `docs/handoffs/waybar-updater.md` on `feat/waybar-updater`.

- `bash tests/updates/run.sh` on 3212aea, in a separate worktree: all passed
  (19 test scripts, including my three). This replaces "never ran" above.
  I did not run the orchestrate or setup tests.
- The staged OS deployment has the booted Fedora version and layered packages.
  The pending kernel arguments add `compress=zstd:1` to `rootflags`, which
  matches ChatGPT's composefs repair. Reboot checks are listed in its handoff.
