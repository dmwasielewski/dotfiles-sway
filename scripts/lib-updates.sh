#!/bin/bash
# lib-updates.sh — shared update-detection logic for Waybar indicator and menu.
# Single source of truth so the indicator count and the menu list always agree.
# No hardcoded names: containers, apps and OS state are all discovered at runtime.
#
# Source this file; do not execute it directly.

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}"
CONTAINER_STALE_DAYS="${CONTAINER_STALE_DAYS:-7}"

# ── Timestamp helpers (our record of when we last ran an update) ──────────
upd_ts_file()   { printf '%s/update-last-%s' "$CACHE_DIR" "$1"; }
upd_record()    { mkdir -p "$CACHE_DIR"; date +%s > "$(upd_ts_file "$1")"; }
upd_age_days()  {                      # echoes integer days, -1 if never
    local f; f="$(upd_ts_file "$1")"
    [[ -f "$f" ]] || { echo -1; return; }
    echo $(( ( $(date +%s) - $(cat "$f") ) / 86400 ))
}
upd_age_label() {                      # human-readable label
    local d; d="$(upd_age_days "$1")"
    if   [[ "$d" -lt 0 ]]; then echo "never"
    elif [[ "$d" -eq 0 ]]; then echo "today"
    else echo "${d}d ago"; fi
}

# ── Flatpak ───────────────────────────────────────────────────────────────
# flatpak_count            → integer number of user apps with updates
# flatpak_update_rows      → lines "appid<TAB>current<TAB>available"
# flatpak_last_label       → when flatpak was last updated by us
# Flatpak apps live across one or more installations (user, system, or custom
# ones in /etc/flatpak/installations.d/). Discover them dynamically rather than
# assuming scopes, then query each — flatpak reports all apps in an
# installation in a single call, so we don't loop over individual apps.
flatpak_installations() {              # installation names that actually hold apps
    command -v flatpak >/dev/null 2>&1 || return 0
    flatpak list --columns=installation 2>/dev/null | sort -u
}
_flatpak_scope_arg() {                 # map installation name → flatpak scope flag
    case "$1" in
        user)   echo "--user" ;;
        system) echo "--system" ;;
        *)      echo "--installation=$1" ;;
    esac
}
# Echoes the number of apps with updates, and RETURNS NON-ZERO when at least one
# installation could not be queried. That distinction is the whole point: the old
# version piped a failing `remote-ls` into `grep -c .`, so an unreachable Flathub
# produced the same 0 as a genuinely up-to-date system and the indicator went
# quiet while updates piled up. A count is only meaningful together with whether
# it could be obtained, so callers must check the status, not just the number.
flatpak_count() {
    command -v flatpak >/dev/null 2>&1 || { echo 0; return 0; }
    local total=0 inst scope out rc=0
    while IFS= read -r inst; do
        [[ -z "$inst" ]] && continue
        scope="$(_flatpak_scope_arg "$inst")"
        # Capture first: `flatpak remote-ls` exits non-zero when it cannot reach a
        # remote (verified against the real binary) and 0 on success, so its exit
        # status is the signal — piping straight into grep threw that away.
        if out="$(flatpak remote-ls $scope --updates 2>/dev/null)"; then
            total=$(( total + $(printf '%s' "$out" | grep -c . || true) ))
        else
            rc=1
        fi
    done < <(flatpak_installations)
    echo "$total"
    return "$rc"
}
flatpak_update_rows() {                # echoes "appid<TAB>current<TAB>available"
    command -v flatpak >/dev/null 2>&1 || return 0
    local inst scope updates cur appid avail
    while IFS= read -r inst; do
        [[ -z "$inst" ]] && continue
        scope="$(_flatpak_scope_arg "$inst")"
        updates="$(flatpak remote-ls $scope --updates --columns=application,version 2>/dev/null)" || continue
        [[ -z "$updates" ]] && continue
        while IFS=$'\t' read -r appid avail; do
            [[ -z "$appid" ]] && continue
            cur="$(flatpak info $scope "$appid" 2>/dev/null | awk -F': ' '/^[[:space:]]*Version:/ {print $2; exit}')"
            [[ -z "$cur" ]] && cur="—"
            # Flathub often republishes the SAME version with a new commit
            # (rebuild for an updated runtime/security fix). The version string
            # is unchanged, so label it clearly instead of showing "X → X".
            [[ -n "$avail" && "$cur" == "$avail" ]] && avail="$avail (rebuild)"
            printf '%s\t%s\t%s\n' "$appid" "$cur" "$avail"
        done <<< "$updates"
    done < <(flatpak_installations)
}
# Real last-updated date from flatpak's own history (native source).
flatpak_last_label() {
    command -v flatpak >/dev/null 2>&1 || { echo "unknown"; return; }
    local t
    t="$(flatpak history --columns=time,change 2>/dev/null \
         | awk -F'\t' '/update|deploy/ {last=$1} END{print last}')"
    [[ -z "$t" ]] && { echo "unknown"; return; }
    date -d "$t" +%Y-%m-%d 2>/dev/null || printf '%s' "$t"
}

# ── rpm-ostree (Fedora OS) ────────────────────────────────────────────────
# The check is slow and network-flaky, so callers run os_check_raw ONCE and
# pass the captured text to the os_parse_* helpers (no repeated subshell calls).
# rpm-ostree serialises everything through a single daemon transaction, so the
# badge's background check and a foreground upgrade cannot both run. On
# 2026-09-02 that hit the user directly: an OS update started from the menu died
# instantly with
#   error: Transaction in progress: upgrade --check
# because our own indicator happened to be refreshing at that moment. The two
# now take the same lock and the priority is obvious — an update the user asked
# for beats a background refresh. The menu waits its turn (blocking, bounded);
# the badge skips the round and falls back to its last-known-good cache, which
# it already knows how to report honestly as "(as of DATE)".
OS_LOCK_FILE="$CACHE_DIR/os-check.lock"
RPMOSTREE_REPOMD_DIR="${RPMOSTREE_REPOMD_DIR:-/var/cache/rpm-ostree/repomd}"
os_check_raw()  {                      # call once, capture
    mkdir -p "$CACHE_DIR"
    # No output when the lock is busy → os_parse_state() reads "unknown" → the
    # stale-cache path. That is the correct answer here: we did not check.
    flock -n "$OS_LOCK_FILE" -c 'rpm-ostree upgrade --check 2>&1' || true
}

# A cancelled/interrupted rpm-ostree download can leave a zero-byte .rpm under
# repomd. A later upgrade reuses that path and reports a misleading GPG
# verification failure forever, even though the repository and key are healthy.
# Only classify the failure as recoverable when BOTH signals are present: the
# transaction said verification failed, and the trusted rpm-ostree cache root
# actually contains an empty RPM. Never weaken or bypass signature checking.
os_failure_is_empty_cache() {          # $1 = rpm-ostree error text
    [[ "$1" == *"cannot be verified"* || "$1" == *"could not be verified"* ]] || return 1
    local path
    while IFS= read -r path; do
        # The path must be named as a complete whitespace-delimited token in the
        # error, live under the expected cache root, and be an existing empty
        # regular file. This avoids prefix collisions such as foo.rpm matching
        # a genuine signature failure for the non-empty foo.rpm.rpm.
        case "$path" in
            "$RPMOSTREE_REPOMD_DIR"/*)
                [[ -f "$path" && ! -s "$path" ]] && return 0
                ;;
        esac
    done < <(printf '%s\n' "$1" | grep -oE '/[^[:space:]]+\.rpm' || true)
    return 1
}
# A new OSTree base may arrive before cached RPM metadata catches up.
# Only dependency resolution failures qualify; never retry arbitrary signature
# or scriptlet failures under this policy.
os_failure_is_dependency_conflict() {
    [[ "$1" == *"Could not depsolve transaction"* ]]
}

# staged_from_json: echo 1 if any deployment is staged (downloaded, pending the
# next reboot), else 0. Reads `rpm-ostree status --json` on stdin so it is unit-
# testable without rpm-ostree. The "staged" boolean is the authoritative signal —
# the old check grepped the human-readable status for the literal "(staged)",
# which current rpm-ostree no longer prints, so a real pending-reboot update was
# never detected (it showed amber instead of red "reboot to apply"). Same field
# and "staged and not booted" rule already used by setup-nordvpn.sh.
staged_from_json() {
    python3 -c $'import json,sys\ntry: d=json.load(sys.stdin)\nexcept Exception: print(0); sys.exit(0)\nprint(1 if any(x.get("staged") and not x.get("booted") for x in d.get("deployments",[])) else 0)' 2>/dev/null || echo 0
}
os_staged()     { rpm-ostree status --json 2>/dev/null | staged_from_json; }

# ── "Last known good" cache (professional stale-fallback pattern) ──────────
# When a repo is unreachable the live check fails; rather than lie "up to
# date", we keep the last SUCCESSFUL check and show its date. Like apt/dnf
# serving cached metadata when offline.
OS_CACHE_FILE="$CACHE_DIR/os-check.cache"
OS_CACHE_TS_FILE="$CACHE_DIR/os-check.ts"

# Refresh the cache from a live check (3 retries for transient repo hiccups).
# Echoes freshness: "fresh" (just checked OK) | "stale" (using old cache) | "none".
# Why the last check failed, kept next to the cache. "Could not check" was
# always reported as "repo offline", which on 2026-09-02 was simply untrue and
# sent the user looking in the wrong place: removing the layered chatgpt package
# took its GPG key with it but left /etc/yum.repos.d/chatgpt.repo behind, so
# every check died on
#   error: Loading sack: ... Failed to download gpg key for repo 'openai-chatgpt'
# and the badge quietly served a cached result for an update already installed.
# Guessing the cause is the same mistake as guessing the result.
OS_ERROR_FILE="$CACHE_DIR/os-check.error"
os_check_error() { sed -n '1p' "$OS_ERROR_FILE" 2>/dev/null; }

# A package installed from a local .rpm file is never upgraded by `rpm-ostree
# upgrade`, yet `--check` keeps counting a newer repository build of it: a
# permanent phantom "1 package" (rpmfusion-free-release, 2026-12). Prints those
# packages only when they are the WHOLE pending diff; anything else (new base,
# other package, no preview) prints nothing, so a real update is never hidden.
OS_HELD_FILE="$CACHE_DIR/os-held"
os_held() { cat "$OS_HELD_FILE" 2>/dev/null; }
os_held_only() {                       # $1 = raw check text
    local preview status rows rc
    [[ -z "$(os_parse_version "$1")" ]] || return 0
    [[ "$1" =~ Diff:[[:space:]]+[0-9]+[[:space:]]+upgraded[[:space:]]*$ ]] || return 0
    status="$(rpm-ostree status --json 2>/dev/null)" || return 0
    [[ "$status" == *requested-local-packages* ]] || return 0
    local helpers
    helpers="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
    rows="$(python3 "$helpers/updates-os-details.py" --held-only "$(os_parse_pkgcount "$1")" <<< "$status")" && rc=0 || rc=$?
    if [[ "$rc" -ne 2 ]]; then
        [[ "$rc" -eq 0 && -n "$rows" ]] && printf '%s\n' "$rows"
        return 0
    fi
    preview="$(flock -n "$OS_LOCK_FILE" -c 'rpm-ostree upgrade --preview 2>&1' || true)"
    printf '%s' "$preview" | STATUS_JSON="$status" python3 -I -c '
import json, os, re, sys
text = sys.stdin.read().split("AvailableUpdate:", 1)
dep = [d for d in json.loads(os.environ["STATUS_JSON"])["deployments"] if d.get("booted")][0]
local = {n.rsplit("-", 2)[0] for n in dep.get("requested-local-packages", [])}
lines = [l.strip() for l in text[1].splitlines() if l.strip()]
if not lines or not lines[0].startswith("Upgraded:"):
    sys.exit(0)
lines[0] = lines[0][len("Upgraded:"):].strip()
held = [re.fullmatch(r"(\S+) \S+ -> \S+", l) for l in lines]
if len(held) == int(sys.argv[1]) and all(m and m.group(1) in local for m in held):
    print("\n".join(lines))
' "$(os_parse_pkgcount "$1")" 2>/dev/null
}

os_refresh_cache() {
    local out
    for _ in 1 2 3; do
        out="$(os_check_raw)"
        if [[ "$(os_parse_state "$out")" != "unknown" ]]; then
            mkdir -p "$CACHE_DIR"
            local held=""
            [[ "$(os_parse_state "$out")" == "pending" ]] && held="$(os_held_only "$out")"
            if [[ -n "$held" ]]; then
                printf '%s\n' "$held" > "$OS_HELD_FILE"
                out="No upgrade available."
            else
                rm -f "$OS_HELD_FILE"
            fi
            printf '%s' "$out" > "$OS_CACHE_FILE"
            date +%s > "$OS_CACHE_TS_FILE"
            rm -f "$OS_ERROR_FILE"
            echo "fresh"; return
        fi
        sleep 1
    done
    mkdir -p "$CACHE_DIR"
    # Keep whatever the check actually said. An empty $out means the check was
    # skipped for the lock, which is not an error and must not be recorded as one.
    if [[ -n "$out" ]]; then
        printf '%s\n' "$out" | grep -iE '^[[:space:]]*error:' | tail -1 |
            sed 's/^[[:space:]]*//' > "$OS_ERROR_FILE"
        [[ -s "$OS_ERROR_FILE" ]] || printf '%s\n' "$out" | tail -1 > "$OS_ERROR_FILE"
    fi
    [[ -f "$OS_CACHE_FILE" ]] && echo "stale" || echo "none"
}
os_cached_raw() { cat "$OS_CACHE_FILE" 2>/dev/null; }
os_cache_date() {                      # date label of the last successful check
    [[ -f "$OS_CACHE_TS_FILE" ]] || { echo "never"; return; }
    date -d "@$(cat "$OS_CACHE_TS_FILE")" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "unknown"
}

# ── Last OS upgrade ATTEMPT ───────────────────────────────────────────────
# An update that failed to install renders identically to one nobody has run
# yet: both are just "OS: N packages" in the tooltip. On 2026-09-01 that cost a
# session — a layered package's %post wrote under /var, which is read-only
# inside rpm-ostree's scriptlet sandbox, so `rpm-ostree upgrade` aborted every
# time and took the base update with it (the transaction is atomic). The menu
# logged the failure and nothing carried it any further, so the badge sat amber
# for as long as the package stayed broken and the user reported the indicator
# as lying. It was not: it had no way to say "already tried, cannot install".
#
# The marker is written by whoever runs the upgrade and read by the badge, so
# the two never disagree — the same single-source-of-truth rule as the rest of
# this file. Nothing about any particular package is recorded here beyond the
# error text the upgrade itself printed.
OS_FAIL_FILE="$CACHE_DIR/os-upgrade-fail"
# What the failed attempt was trying to install. A recorded failure is only
# worth showing while the SAME update is still pending: once upstream ships a
# different one, the old error explains nothing and pinning it to an unrelated
# update is the same lie in the opposite direction.
os_check_target() {                    # $1 = raw check text
    printf '%s|%s' "$(os_parse_version "$1")" "$(os_parse_pkgcount "$1")"
}
os_fail_record() {                     # $1 = error text, $2 = check target
    mkdir -p "$CACHE_DIR"
    { date +%s; printf '%s\n' "${1:-}"; printf '%s\n' "${2:-}"; } > "$OS_FAIL_FILE"
}
os_fail_clear()  { rm -f "$OS_FAIL_FILE"; }
os_failed()      { [[ -f "$OS_FAIL_FILE" ]] && echo 1 || echo 0; }
os_fail_date()   {
    local ts; ts="$(sed -n '1p' "$OS_FAIL_FILE" 2>/dev/null)"
    [[ -n "$ts" ]] || { echo "unknown"; return; }
    date -d "@$ts" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "unknown"
}
os_fail_reason() { sed -n '2p' "$OS_FAIL_FILE" 2>/dev/null; }
os_fail_target() { sed -n '3p' "$OS_FAIL_FILE" 2>/dev/null; }

os_parse_pending() {                   # $1 = raw check text
    printf '%s' "$1" | grep -q "AvailableUpdate:" && echo 1 || echo 0
}
# os_parse_state: "pending" | "current" | "unknown"
# "unknown" means the check could not complete (e.g. a repo was unreachable),
# so we must NOT claim the system is up to date.
os_parse_state() {                     # $1 = raw check text
    if   printf '%s' "$1" | grep -q "AvailableUpdate:";                    then echo "pending"
    elif printf '%s' "$1" | grep -qiE "no upgrade available|no updates available|no available updates"; then echo "current"
    elif printf '%s' "$1" | grep -qiE "error:|could not connect|cannot update repo"; then echo "unknown"
    # Default to "unknown", never "current": unrecognised output (new rpm-ostree
    # wording, auth/proxy failure, localised text) must not read as up to date.
    # "unknown" degrades gracefully via the last-known-good OS cache.
    else echo "unknown"; fi
}
os_parse_version() {                   # $1 = raw check text
    printf '%s\n' "$1" | awk -F": " '/^[[:space:]]*Version:/ {print $2; exit}'
}
os_parse_pkgcount() {                  # $1 = raw check text
    printf '%s\n' "$1" | grep -oP '^\s*Diff:\s*\K[0-9]+' | head -1 || true
}
os_parse_sec() {                       # $1 = severity, $2 = raw check text
    local line
    line="$(printf '%s\n' "$2" | awk -F": " '/SecAdvisories:/ {print $2}' | head -1)"
    local n; n="$(printf '%s' "$line" | grep -oiP "[0-9]+(?=[[:space:]]+$1)" | head -1)"
    echo "${n:-0}"
}
# Total security advisories (all severities summed) = the "Important" bucket.
os_parse_sec_total() {                 # $1 = raw check text
    local i m l u critical
    critical="$(os_parse_sec critical "$1")"
    i="$(os_parse_sec important "$1")"; m="$(os_parse_sec moderate "$1")"
    l="$(os_parse_sec low "$1")";       u="$(os_parse_sec unknown "$1")"
    echo $(( i + m + l + u + critical ))
}
os_current_version() {
    rpm-ostree status --json 2>/dev/null \
        | python3 -c "import json,sys; print(json.load(sys.stdin)['deployments'][0].get('version',''))" 2>/dev/null
}
os_last_label() {
    local ts
    ts="$(rpm-ostree status --json 2>/dev/null \
        | python3 -c "import json,sys; print(json.load(sys.stdin)['deployments'][0].get('timestamp',0))" 2>/dev/null)"
    [[ -z "$ts" || "$ts" == "0" ]] && { echo "unknown"; return; }
    date -d "@$ts" +%Y-%m-%d 2>/dev/null || echo "unknown"
}

# ── Containers (distrobox + toolbox, discovered dynamically) ──────────────
# discover_distrobox    → container names, one per line
# discover_toolbox      → container names, one per line
# container_is_stale <name> → 0 (stale/never) or 1 (fresh) as exit code
discover_distrobox() {
    command -v distrobox >/dev/null 2>&1 || return 0
    distrobox list --no-color 2>/dev/null \
        | awk -F'|' '/^[0-9a-f]{12}/ {gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); if ($2 != "") print $2}'
}
discover_toolbox() {
    command -v toolbox >/dev/null 2>&1 || return 0
    # Distrobox built from a Fedora toolbox image inherits its Toolbox label.
    # Both CLIs list it, but only Distrobox owns its runtime configuration.
    # Exclude overlaps here so every discovery consumer uses the correct owner.
    local name
    local -A distrobox_names=()
    while IFS= read -r name; do
        [[ -n "$name" ]] && distrobox_names["$name"]=1
    done < <(discover_distrobox)
    while IFS= read -r name; do
        [[ -n "$name" && -z "${distrobox_names[$name]:-}" ]] && printf '%s\n' "$name"
    done < <(toolbox list --containers 2>/dev/null | awk 'NR>1 && NF>=2 {print $2}')
    return 0
}
# Effective "last touched" epoch: our update timestamp if present, else the
# podman container creation time (a freshly created container is not stale).
container_epoch() {                    # echoes epoch seconds, 0 if unknown
    local name="$1" f ts
    f="$(upd_ts_file "container-$name")"
    [[ -f "$f" ]] && { cat "$f"; return; }
    # Go template .Unix avoids the unparseable "+0100 BST" string from date -d
    ts="$(podman inspect "$name" --format '{{.Created.Unix}}' 2>/dev/null)"
    [[ "$ts" =~ ^[0-9]+$ ]] && { echo "$ts"; return; }
    echo 0
}
container_age_label() {                # human label from effective epoch
    local e; e="$(container_epoch "$1")"
    [[ "$e" -eq 0 ]] && { echo "unknown"; return; }
    local d=$(( ( $(date +%s) - e ) / 86400 ))
    if   [[ "$d" -le 0 ]]; then echo "today"
    else echo "${d}d ago"; fi
}
container_is_stale() {                 # exit 0 = stale (needs attention)
    local e; e="$(container_epoch "$1")"
    [[ "$e" -eq 0 ]] && return 0
    local d=$(( ( $(date +%s) - e ) / 86400 ))
    [[ "$d" -ge "$CONTAINER_STALE_DAYS" ]]
}

# ── Language packages inside containers (npm -g, pip --user) ──────────────
# The container source above runs the DISTRO package manager (distrobox upgrade
# / dnf), which never touches anything installed on top of it. The AI CLIs are
# exactly that: claude, codex, codewhale and markdownlint-cli2 come from
# `npm install -g`, shell-gpt and faster-whisper from `pip3 install --user`. So
# the tools used every day were updated by nobody and drifted silently until
# someone noticed by hand (BACKLOG 12).
#
# No package names appear here. Each container is asked what it has: if it has
# npm, npm is asked what is outdated; likewise pip. A container with neither is
# skipped — that is not a failure. A query that CANNOT answer is, and says so,
# because "the check did not run" must never render as "nothing to update".
discover_containers() {                # "kind<TAB>name" per line
    local n
    while IFS= read -r n; do [[ -n "$n" ]] && printf 'distrobox\t%s\n' "$n"; done < <(discover_distrobox)
    while IFS= read -r n; do [[ -n "$n" ]] && printf 'toolbox\t%s\n' "$n"; done < <(discover_toolbox)
}

container_exec() {                     # $1=kind $2=name, rest = command line
    local kind="$1" name="$2"; shift 2
    case "$kind" in
        distrobox) distrobox enter --name "$name" -- "$@" ;;
        toolbox)   toolbox run --container "$name" "$@" ;;
        *)         return 1 ;;
    esac
}

# Same as container_exec but keyed on the container NAME alone — the update rows
# carry a name, not a kind, and which runtime owns a container is discoverable.
container_exec_by_name() {             # $1=name, rest = command line
    local want="$1" kind name; shift
    while IFS=$'\t' read -r kind name; do
        [[ "$name" == "$want" ]] || continue
        container_exec "$kind" "$want" "$@"
        return $?
    done < <(discover_containers)
    return 1
}

# 97 = "this manager is not installed here", chosen so it cannot collide with a
# manager's own exit codes. npm in particular exits 1 precisely BECAUSE it found
# something outdated, so exit status cannot decide success — valid JSON does.
_LANGPKG_ABSENT=97

# Both emit "root<TAB>container<TAB>manager<TAB>name<TAB>cur<TAB>latest". The
# root matters because $HOME is shared with every container: npm's global prefix
# (~/.npm-global) and pip's user site (~/.local/lib/pythonX.Y/site-packages) are
# literally the same directory seen from all of them. Without the root, one
# `pip install shell-gpt` is reported once per container, and the badge count is
# multiplied by however many containers happen to exist.
_langpkg_npm() {                       # $1=kind $2=name → rows, rc 1 if unusable
    local out rc
    out="$(container_exec "$1" "$2" bash -lc \
        "command -v npm >/dev/null 2>&1 || exit $_LANGPKG_ABSENT; npm -g root 2>/dev/null; npm -g outdated --json 2>/dev/null" 2>/dev/null)"
    rc=$?
    [[ "$rc" -eq "$_LANGPKG_ABSENT" ]] && return 0
    [[ "$rc" -eq 0 || "$rc" -eq 1 ]] || return 1
    # The assignment must sit on python3, not on printf: an env prefix applies
    # only to the command it precedes, and printf is not the one reading it.
    printf '%s' "$out" | CONTAINER="$2" python3 -c '
import json, os, sys
lines = sys.stdin.read().splitlines()
if not lines:
    sys.exit(1)                       # npm ran but said nothing parseable
root, rest = lines[0].strip(), "\n".join(lines[1:]).strip()
if not root or not rest:
    sys.exit(1)
try:
    data = json.loads(rest)
except Exception:
    sys.exit(1)
if not isinstance(data, dict) or "error" in data:
    sys.exit(1)
for name, info in data.items():
    cur = (info or {}).get("current") or ""
    latest = (info or {}).get("latest") or ""
    if cur and latest and cur != latest:
        print("\t".join([root, os.environ["CONTAINER"], "npm", name, cur, latest]))
'
}

_langpkg_pip() {                       # $1=kind $2=name → rows, rc 1 if unusable
    local out rc
    # --not-required: only what was installed on purpose. Without it a single
    # `pip install shell-gpt` reports its whole dependency tree — 40+ rows of
    # transitive packages nobody installed or should upgrade individually.
    out="$(container_exec "$1" "$2" bash -lc \
        "command -v pip3 >/dev/null 2>&1 || exit $_LANGPKG_ABSENT; python3 -c 'import site; print(site.getusersitepackages())' 2>/dev/null; pip3 list --user --not-required --outdated --format=json 2>/dev/null" 2>/dev/null)"
    rc=$?
    [[ "$rc" -eq "$_LANGPKG_ABSENT" ]] && return 0
    [[ "$rc" -eq 0 ]] || return 1
    printf '%s' "$out" | CONTAINER="$2" python3 -c '
import json, os, sys
lines = sys.stdin.read().splitlines()
if not lines:
    sys.exit(1)
root, rest = lines[0].strip(), "\n".join(lines[1:]).strip()
if not root or not rest:
    sys.exit(1)
try:
    data = json.loads(rest)
except Exception:
    sys.exit(1)
if not isinstance(data, list):
    sys.exit(1)
for pkg in data:
    name = pkg.get("name") or ""
    cur = pkg.get("version") or ""
    latest = pkg.get("latest_version") or ""
    if name and cur and latest and cur != latest:
        print("\t".join([root, os.environ["CONTAINER"], "pip", name, cur, latest]))
'
}

# Outdated language packages as "container<TAB>manager<TAB>name<TAB>cur<TAB>latest".
# Returns non-zero if ANY query could not be answered, so callers can report
# "could not check" instead of an all-clear built on a failed query.
# Deduplicated by (root, manager, package, versions): the same shared directory
# reported from three containers is one update, not three. Keeping the versions
# in the key means genuinely separate installs sitting at different versions
# still produce a row each.
#
# The union across containers is also what makes this correct where one runtime
# answers wrongly. Observed 2026-09-01: `npm -g outdated` returns {} in the
# Fedora toolbox and six packages in the Ubuntu distrobox for the SAME prefix —
# the toolbox sees $HOME through /home → /var/home, so npm treats the tree as
# linked and skips it. Taking the union means the container that CAN see the
# packages decides, instead of the empty answer silently reading as "clean".
langpkg_update_rows() {
    local kind name rc=0 raw
    raw="$(
        while IFS=$'\t' read -r kind name <&3; do
            [[ -z "$name" ]] && continue
            _langpkg_npm "$kind" "$name" || printf "__LANGPKG_FAILED__\t%s\tnpm\n" "$name"
            _langpkg_pip "$kind" "$name" || printf "__LANGPKG_FAILED__\t%s\tpip\n" "$name"
        done 3< <(discover_containers)
    )"
    mkdir -p "$CACHE_DIR"
    # Store only container/manager names, never registry credentials or stderr.
    printf '%s\n' "$raw" | awk -F'\t' '$1 == "__LANGPKG_FAILED__" {print $2 " (" $3 "): query failed"}' > "$CACHE_DIR/update-langpkg-errors"
    # Use this call's output even when concurrent checks refresh diagnostics.
    [[ "$raw" == *"__LANGPKG_FAILED__"* ]] && rc=1
    printf '%s\n' "$raw" | grep -v '__LANGPKG_FAILED__' | awk -F'\t' '
        NF == 6 && !seen[$1 "\t" $3 "\t" $4 "\t" $5 "\t" $6]++ {
            print $2 "\t" $3 "\t" $4 "\t" $5 "\t" $6
        }'
    return "$rc"
}
langpkg_count() { langpkg_update_rows | grep -c . || true; }
langpkg_errors() { cat "$CACHE_DIR/update-langpkg-errors" 2>/dev/null || true; }

# ── User-local apps (GitHub-release tools without a package or self updater) ─
# Most tools are covered elsewhere: packaged ones by rpm-ostree/dnf/apt, Flatpaks
# by flatpak, and some (e.g. zed) self-update. What is left are GitHub-release
# binaries that are in no distro repo AND have no self-updater (e.g. yazi). Each
# such tool self-registers a manifest when its setup script installs it, so this
# logic stays generic — it discovers whatever manifests exist, with no tool names
# hardcoded. Manifest is key=value: name, repo (owner/name), installed_version,
# updater (path relative to the dotfiles repo).
USERLOCAL_MANIFEST_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/dotfiles-updates"
USERLOCAL_TAG_CACHE="$CACHE_DIR/userlocal-tags"   # repo→tag, last-known-good for offline

userlocal_manifests() {                # paths of manifest files, one per tool
    [[ -d "$USERLOCAL_MANIFEST_DIR" ]] || return 0
    find "$USERLOCAL_MANIFEST_DIR" -maxdepth 1 -type f 2>/dev/null | sort
}
_ul_field() { grep -m1 "^$2=" "$1" 2>/dev/null | cut -d= -f2-; }   # $1=manifest $2=key

# Latest release tag for a repo, cached as last-known-good with a 3h TTL so the
# menu/indicator do not hammer the GitHub API on every redraw. A failed
# refresh must be visible even if an expired value is still on disk.
userlocal_latest_tag() {               # $1=repo
    local repo="$1" cache_f json tag age
    cache_f="$USERLOCAL_TAG_CACHE/$(printf '%s' "$repo" | tr '/' '_')"
    if [[ -f "$cache_f" ]]; then
        age=$(( $(date +%s) - $(stat -c %Y "$cache_f" 2>/dev/null || echo 0) ))
        [[ "$age" -lt 10800 && "${UPDATES_FORCE:-0}" != 1 ]] && { cat "$cache_f"; return; }
    fi
    # Capture before parsing — piping curl into grep -m1 trips SIGPIPE under pipefail.
    # -f is deliberately NOT used: it hides the status code, and a 403 from the
    # rate limiter is exactly the case worth naming. Unauthenticated GitHub allows
    # 60 requests an hour, and "you are rate limited" is indistinguishable from
    # "no newer release" once the body is thrown away.
    local status
    mkdir -p "$USERLOCAL_TAG_CACHE"
    status="$(curl --connect-timeout 6 --max-time 20 -sSL -o "$cache_f.body" -w '%{http_code}' \
        "https://api.github.com/repos/$repo/releases/latest" 2>/dev/null || echo 000)"
    json="$(cat "$cache_f.body" 2>/dev/null)"; rm -f "$cache_f.body"
    tag="$(printf '%s' "$json" | grep -m1 '"tag_name"' | sed -E 's/.*"([^"]+)".*/\1/')"
    if [[ "$status" == "200" && -n "$tag" ]]; then
        mkdir -p "$USERLOCAL_TAG_CACHE"; printf '%s' "$tag" > "$cache_f"
        printf '%s' "$tag"; return 0
    fi
    if [[ "$status" == "403" || "$status" == "429" ]] &&
       grep -qi 'rate limit' <<< "$json"; then
        _ul_set_error "GitHub API rate limit reached (60/hour unauthenticated) — versions unknown until it resets"
    elif [[ "$status" == "000" ]]; then
        _ul_set_error "GitHub API unreachable — versions unknown"
    else
        _ul_set_error "GitHub API returned HTTP $status — versions unknown"
    fi
    # Stale tags are diagnostic only. Never build an installation list from them.
    return 1
}

# Is $2 a strictly newer version than $1? (a leading "v" is ignored)
_ul_newer() {
    local a="${1#v}" b="${2#v}"
    [[ "$a" != "$b" && "$(printf '%s\n%s\n' "$a" "$b" | sort -V | tail -1)" == "$b" ]]
}

# Latest version from a manifest's own probe command, for tools that publish
# versions somewhere other than GitHub releases. The ChatGPT desktop app is the
# first: it is installed user-local from OpenAI's RPM repository, so `repo=` has
# nothing to point at and without this branch its manifest was silently skipped
# and a new release would have been reported by nothing at all.
#
# The probe is a script IN THIS REPO plus arguments (e.g.
# "scripts/setup-chatgpt.sh --print-latest-version"); the first word is resolved
# against $DOTFILES and anything that does not land on an executable file inside
# it is refused, so a manifest can never turn into an arbitrary command. Cached
# on the same 3h last-known-good terms as the GitHub lookup — this runs from the
# badge's refresh, and a probe that reaches the network must not run on every
# redraw.
userlocal_probe_version() {            # $1 = probe command line
    local probe="$1" cache_f script out age
    cache_f="$USERLOCAL_TAG_CACHE/probe_$(printf '%s' "$probe" | tr -c 'A-Za-z0-9' '_')"
    if [[ -f "$cache_f" ]]; then
        age=$(( $(date +%s) - $(stat -c %Y "$cache_f" 2>/dev/null || echo 0) ))
        [[ "$age" -lt 10800 && "${UPDATES_FORCE:-0}" != 1 ]] && { cat "$cache_f"; return; }
    fi
    # shellcheck disable=SC2086
    set -- $probe                      # deliberate word splitting: probe is a command line
    local root; root="${DOTFILES:-$HOME/dotfiles-sway}"
    script="$root/$1"
    # Absolute paths and anything that resolves outside the repo are refused —
    # "/usr/bin/id" and "../../usr/bin/id" must both fail, or the guarantee this
    # comment states is not one.
    [[ "$1" != /* && -x "$script" ]] || return 0
    [[ "$(readlink -f "$script")" == "$(readlink -f "$root")"/* ]] || return 0
    shift
    local err; mkdir -p "$CACHE_DIR"; err="$CACHE_DIR/userlocal-probe.stderr"
    out="$(timeout 30 "$script" "$@" </dev/null 2>"$err" | head -1)" || out=""
    if [[ -z "$out" ]]; then
        [[ -s "$err" ]] && _ul_set_error "${script##*/}: $(tail -1 "$err")"
        rm -f "$err"; return 0
    fi
    rm -f "$err"
    mkdir -p "$USERLOCAL_TAG_CACHE"; printf '%s' "$out" > "$cache_f"
    printf '%s' "$out"
}

# Outdated user-local tools as "name<TAB>installed<TAB>latest".
# Returns non-zero if any tool's version could NOT be determined, so the caller
# can say "could not check" instead of an all-clear. This used to `continue`
# silently: an unauthenticated GitHub API allows 60 requests an hour, and once
# the failure was swallowed a rate-limited reply looked exactly like "no newer
# release". The same rule the OS and Flatpak sources already follow.
# Through a FILE, not a variable: userlocal_latest_tag is called inside a
# command substitution, so anything it assigns dies with that subshell.
USERLOCAL_ERROR_FILE="$CACHE_DIR/userlocal-check.error"
_ul_set_error() { mkdir -p "$CACHE_DIR"; printf '%s' "$1" > "$USERLOCAL_ERROR_FILE"; }
userlocal_error()  { cat "$USERLOCAL_ERROR_FILE" 2>/dev/null; }

userlocal_update_rows() {
    local m name repo probe inst latest rc=0
    rm -f "$USERLOCAL_ERROR_FILE"
    # Some container clients drain stdin even for a non-interactive query.
    while IFS= read -r m <&3; do
        [[ -z "$m" ]] && continue
        name="$(_ul_field "$m" name)"; repo="$(_ul_field "$m" repo)"
        probe="$(_ul_field "$m" version_probe)"
        inst="$(_ul_field "$m" installed_version)"
        [[ -z "$inst" ]] && continue
        if   [[ -n "$repo" ]];  then latest="$(userlocal_latest_tag "$repo")" || rc=1
        elif [[ -n "$probe" ]]; then latest="$(userlocal_probe_version "$probe")"
        else continue; fi
        if [[ -z "$latest" ]]; then
            rc=1
            [[ -n "$probe" && ! -s "$USERLOCAL_ERROR_FILE" ]] &&
                _ul_set_error "version probe for ${name:-$probe} could not answer"
            continue
        fi
        _ul_newer "$inst" "$latest" && printf '%s\t%s\t%s\n' "${name:-$repo}" "$inst" "${latest#v}"
    done 3< <(userlocal_manifests)
    return "$rc"
}

userlocal_count() { userlocal_update_rows | grep -c . || true; }

# Resolve a display label back to its manifest; labels are not filenames.
# Duplicate labels are ambiguous and must never select an arbitrary updater.
userlocal_manifest_for_name() {
    local wanted="$1" m label match=""
    while IFS= read -r m; do
        label="$(_ul_field "$m" name)"
        [[ -n "$label" ]] || label="$(_ul_field "$m" repo)"
        [[ "$label" == "$wanted" ]] || continue
        [[ -z "$match" ]] || return 1
        match="$m"
    done < <(userlocal_manifests)
    [[ -n "$match" ]] || return 1
    printf '%s\n' "$match"
}

# Resolve only existing scripts inside the configured repository.
userlocal_updater_path() {             # $1=manifest path
    local rel root resolved
    rel="$(_ul_field "$1" updater)"
    [[ -n "$rel" && "$rel" != /* ]] || return 1
    root="$(readlink -f "${DOTFILES:-$HOME/dotfiles-sway}")"
    resolved="$(readlink -f "$root/$rel")" || return 1
    [[ "$resolved" == "$root/"* && -f "$resolved" ]] || return 1
    printf '%s\n' "$resolved"
}

# A single lock covers the full check and all interactive mutations. The
# narrower rpm-ostree lock still protects callers outside this pair of scripts.
UPDATES_LOCK="$CACHE_DIR/updates-operation.lock"
# shellcheck disable=SC2034 # consumed by the menu or Waybar
UPDATES_SNAPSHOT="$CACHE_DIR/waybar-updates.json"
# shellcheck disable=SC2034 # consumed by the menu or Waybar
UPDATES_SUCCESS="$CACHE_DIR/updates-last-success"
# shellcheck disable=SC2034 # consumed by the menu or Waybar
UPDATES_STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
updates_signal() { pkill -RTMIN+8 -u "$(id -u)" -x waybar 2>/dev/null || true; }
updates_busy() { ! flock -n "$UPDATES_LOCK" true; }
updates_packages() {
    rpm-ostree status --json 2>/dev/null | python3 "$SCRIPT_DIR/updates-os-details.py"
}
