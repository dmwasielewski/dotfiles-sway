#!/bin/bash
# updates-menu.sh — interactive update menu, runs inside a foot terminal.
# Launched by updates-do.sh. Uses lib-updates.sh for all detection.
# Deliberately NOT 'set -e': updates continue on error and report a summary.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib-updates.sh
source "$SCRIPT_DIR/lib-updates.sh"

bar() { printf '%s\n' "────────────────────────────────────────────────────"; }

# ── Logging ───────────────────────────────────────────────────────────────
# Every update action is timestamped and tee'd to a persistent log, so if an
# update fails the output survives after the terminal closes.
LOG_DIR="${XDG_STATE_HOME:-$HOME/.local/state}"
LOG="$LOG_DIR/dotfiles-updates.log"
mkdir -p "$LOG_DIR"
log_line()   { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG"; }
# Run a command showing output on screen AND appending it to the log.
# pipefail (set at top) makes the pipeline keep the command's exit code.
run_logged() { "$@" 2>&1 | tee -a "$LOG"; }
# The most recent "error:" line in the log — what a failed rpm-ostree
# transaction prints as its cause. Read back from the log rather than captured
# from the command, so run_logged keeps streaming to the terminal live.
# Anchored to this run's BEGIN marker: a `tac`-over-the-whole-log search would
# happily report an error from an earlier, unrelated run as the reason for a
# failure that printed none of its own (killed, aborted transfer).
last_error_line() {                    # $1 = the BEGIN marker line for this run
    awk -v m="$1" '
        index($0,m) {seen=1; last=""; next}
        seen && tolower($0) ~ /^[[:space:]]*error:/ {last=$0}
        END {sub(/^[[:space:]]*/, "", last); if (last != "") print last}
    ' "$LOG" 2>/dev/null
}

# OS check uses the shared "last known good" cache from lib-updates.sh:
# os_refresh_cache() does a live check (with retries) and falls back to the
# last successful result when a repo is unreachable. OS_FRESHNESS records
# whether the data is fresh / stale / never-checked for this session.
OS_FRESHNESS="fresh"
refresh_os_cache() { OS_FRESHNESS="$(os_refresh_cache)"; }
# Language packages are queried per container over the network, so like the OS
# check they are read ONCE per session and reused, keeping the summary and the
# actions in agreement.
refresh_langpkg() { LP_ROWS="$(langpkg_update_rows)" && LP_OK=1 || LP_OK=0; }
os_raw_cached()    { os_cached_raw; }

# User-local app updates are queried once per session (network call) and reused
# across redraws, mirroring the OS cache. Refreshed after a user-local update.
UL_ROWS=""
refresh_userlocal() { UL_ROWS="$(userlocal_update_rows)"; }

# ── Summary screen (always shows every section) ──────────────────────────
show_summary() {
    # Gather (OS comes from the per-session cache, not a fresh slow check)
    # Same rule as the Waybar indicator: a count that could not be obtained must
    # not be printed as if it were zero.
    FP_COUNT="$(flatpak_count)" && FP_RC=0 || FP_RC=$?
    OS_RAW="$(os_raw_cached)"
    OS_STAGED="$(os_staged)"
    OS_STATE="$(os_parse_state "$OS_RAW")"
    OS_PENDING="$(os_parse_pending "$OS_RAW")"

    clear
    echo "╔══════════════════════════════════════════════════╗"
    echo "║   System Updates                                 ║"
    echo "╚══════════════════════════════════════════════════╝"
    echo ""

    # ── Flatpak ──
    echo "  Flatpak apps          last updated: $(flatpak_last_label)"
    if [[ "$FP_RC" -ne 0 ]]; then
        echo "    Updates:    could not check (remote unreachable)"
    else
        echo "    Updates:    $FP_COUNT"
    fi
    echo ""

    # ── Containers (dynamic) ──
    echo "  Containers"
    local found=0
    while IFS= read -r c; do
        [[ -z "$c" ]] && continue
        found=1
        local mark=""; container_is_stale "$c" && mark=" ⚠"
        printf '    %-22s last updated: %s%s\n' "$c" "$(container_age_label "$c")" "$mark"
    done < <(discover_distrobox; discover_toolbox)
    [[ "$found" -eq 0 ]] && echo "    (none found)"
    echo ""

    # ── Language packages inside containers (npm -g / pip --user) ──
    local lp_count; lp_count="$(printf '%s' "$LP_ROWS" | grep -c . || true)"
    echo "  Language packages     last updated: $(upd_age_label langpkg)"
    if [[ "$LP_OK" -ne 1 ]]; then
        echo "    could not check — an npm/pip query failed"
        langpkg_errors | sed 's/^/    /'
    elif [[ "$lp_count" -gt 0 ]]; then
        while IFS=$'\t' read -r lc lmgr lname lcur lnew; do
            [[ -z "$lname" ]] && continue
            printf '    %-10s %-4s %-22s %s → %s\n' "$lc" "$lmgr" "$lname" "$lcur" "$lnew"
        done <<< "$LP_ROWS"
    else
        echo "    up to date"
    fi
    echo ""

    # ── User-local apps (GitHub-release tools without a package/self updater) ──
    local ul_count; ul_count="$(printf '%s' "$UL_ROWS" | grep -c . || true)"
    echo "  User-local apps"
    if [[ "$ul_count" -gt 0 ]]; then
        while IFS=$'\t' read -r uname ucur unew; do
            [[ -z "$uname" ]] && continue
            printf '    %-22s %s → %s\n' "$uname" "$ucur" "$unew"
        done <<< "$UL_ROWS"
    else
        echo "    up to date"
    fi
    echo ""

    # ── Fedora OS ──
    echo "  Fedora OS             last updated: $(os_last_label)"
    echo "    Current:    $(os_current_version)"
    if [[ "$OS_STAGED" -eq 1 ]]; then
        echo "    Available:  staged — reboot to apply"
        echo "    Packages:   (staged)"
    elif [[ "$OS_FRESHNESS" == "none" ]]; then
        echo "    Available:  not yet checked (repo unreachable)"
        echo "    Packages:   ?"
    elif [[ "$OS_PENDING" -eq 1 ]]; then
        echo "    Available:  $(os_parse_version "$OS_RAW")"
        echo "    Packages:   $(os_parse_pkgcount "$OS_RAW")  (total to upgrade)"
        [[ "$OS_FRESHNESS" == "stale" ]] && echo "    Checked:    $(os_cache_date)  (cached — repo offline now)"
    else
        echo "    Available:  up to date"
        echo "    Packages:   0"
        [[ -n "$(os_held)" ]] && os_held | sed 's/^/    Held (local package): /'
        [[ "$OS_FRESHNESS" == "stale" ]] && echo "    Checked:    $(os_cache_date)  (cached — repo offline now)"
    fi
    if [[ "$OS_PENDING" -eq 1 ]]; then
        local sec reg pc
        sec="$(os_parse_sec_total "$OS_RAW")"
        pc="$(os_parse_pkgcount "$OS_RAW")"
        reg=$(( ${pc:-0} - sec )); [[ "$reg" -lt 0 ]] && reg=0
        echo "    Security:   $sec  (packages with a security advisory)"
        echo "    Regular:    $reg  (all other updates)"
    fi
    echo ""
    bar
}

# ── Update actions (each returns 0 on success, 1 on failure) ──────────────
do_flatpak() {
    local rc=0 inst scope ans app
    # A running app keeps the OLD version until its background process is fully
    # killed — closing the window (e.g. Alt+Shift+Q in Sway) only hides it;
    # Chromium/Electron apps keep a master process alive. So before updating we
    # find apps that (a) have a pending update and (b) are running, and offer
    # to close them so the new version actually takes effect.
    local running_updated
    running_updated="$(comm -12 \
        <(flatpak_update_rows | cut -f1 | sort -u) \
        <(flatpak ps --columns=application 2>/dev/null | sort -u) 2>/dev/null)"

    if [[ -n "$running_updated" ]]; then
        echo ""
        echo "  ⚠ These apps have an update AND are running right now:"
        printf '%s\n' "$running_updated" | sed 's/^/      • /'
        echo ""
        echo "    A running app keeps the OLD version until its background"
        echo "    process is closed. Closing just the window does NOT stop"
        echo "    browsers / Electron apps — they keep a master process alive."
        echo "    Save any unsaved work first; apps are asked to close (SIGTERM)."
        echo ""
        read -rp "  Close these apps now and continue with the update? [y/N] " ans
        if [[ "$ans" =~ ^[Yy]$ ]]; then
            # 1) graceful SIGTERM via flatpak kill
            while IFS= read -r app; do
                [[ -z "$app" ]] && continue
                echo "    Closing $app…"; log_line "flatpak kill (SIGTERM) $app"
                flatpak kill "$app" 2>/dev/null || true
            done <<< "$running_updated"
            sleep 2
            # 2) escalate to SIGKILL for any that ignored SIGTERM (Electron masters)
            local survivors
            survivors="$(comm -12 \
                <(printf '%s\n' "$running_updated" | sort -u) \
                <(flatpak ps --columns=application 2>/dev/null | sort -u) 2>/dev/null)"
            if [[ -n "$survivors" ]]; then
                while IFS= read -r app; do
                    [[ -z "$app" ]] && continue
                    echo "    $app ignored close — forcing (SIGKILL)…"; log_line "flatpak kill -s SIGKILL $app"
                    flatpak kill -s SIGKILL "$app" 2>/dev/null || true
                done <<< "$survivors"
                sleep 1
            fi
            # 3) report anything STILL alive (couldn't be killed)
            local still
            still="$(comm -12 \
                <(printf '%s\n' "$running_updated" | sort -u) \
                <(flatpak ps --columns=application 2>/dev/null | sort -u) 2>/dev/null)"
            if [[ -n "$still" ]]; then
                echo "  ⚠ Could not stop these — restart them manually after the update:"
                printf '%s\n' "$still" | sed 's/^/      • /'
                log_line "STILL RUNNING after kill: $(printf '%s ' $still)"
            fi
        else
            echo "  Leaving them open — restart them yourself afterwards to apply."
            log_line "user declined closing running apps"
        fi
    fi

    # Iterate the discovered installations (user needs no auth; system/custom
    # use polkit — an interactive prompt is fine, the user opened this menu).
    # FD 3 so `flatpak update` reading stdin can't swallow the rest of the list.
    while IFS= read -r inst <&3; do
        [[ -z "$inst" ]] && continue
        scope="$(_flatpak_scope_arg "$inst")"
        echo ""; echo "── Updating Flatpak ($inst) ─────────────────────────"
        log_line "BEGIN Flatpak update ($inst)"
        if run_logged flatpak update $scope -y; then
            log_line "OK Flatpak ($inst)"
        else
            # Flathub sometimes publishes a static delta whose decompressed size
            # exceeds flatpak's built-in limit, and the update then fails every
            # single time with "Decompressed delta part exceeds configured limit".
            # It is not transient and it does not clear itself: Bitwarden failed
            # this way three runs in a row (2026-08-25 twice, 2026-08-26) and sat
            # on a stale version for two days — on a password manager. Retrying
            # without deltas pulls the full object instead and succeeds.
            echo "  ⚠ $inst scope failed — retrying without static deltas…"
            log_line "RETRY Flatpak ($inst) with --no-static-deltas"
            if run_logged flatpak update $scope --no-static-deltas -y; then
                log_line "OK Flatpak ($inst) after --no-static-deltas"
                echo "  ✔ $inst succeeded on the retry."
            else
                log_line "FAIL Flatpak ($inst)"; echo "  ✗ $inst scope failed. Log: $LOG"; rc=1
            fi
        fi
    done 3< <(flatpak_installations)
    [[ "$rc" -eq 0 ]] && upd_record flatpak
    return "$rc"
}

# Package-manager-agnostic upgrade command run inside any container.
CONTAINER_UPGRADE_CMD='
    if   command -v dnf     >/dev/null 2>&1; then sudo dnf upgrade -y --skip-unavailable
    elif command -v apt-get >/dev/null 2>&1; then sudo apt-get update && sudo apt-get upgrade -y
    elif command -v zypper  >/dev/null 2>&1; then sudo zypper -n update
    elif command -v pacman  >/dev/null 2>&1; then sudo pacman -Syu --noconfirm
    elif command -v apk     >/dev/null 2>&1; then sudo apk upgrade
    else echo "no known package manager in this container"; exit 1; fi'

# Ensure passwordless sudo inside a container so updates never hang on a hidden
# password prompt (distrobox sets this up automatically; toolbox may not). If it
# is missing, ask the user once for their password to install a NOPASSWD rule —
# after that every future update is silent, consistent with distrobox.
# $1 = "toolbox"|"distrobox", $2 = container name. Returns 0 if sudo is usable.
# dnf aborts its WHOLE metadata refresh when any one enabled repo is unreachable,
# so a single third-party repo having a bad day takes the entire container update
# with it. That is how the `warpdotdev` repo killed the damianf toolbox update on
# 2026-08-25 with "Curl error (28): Timeout" — nothing was wrong with the
# container or with any package it needed. Same failure the NordVPN repo used to
# cause on the host, same cure: mark every repo skippable when offline.
# Discovered dynamically — no repo name is hardcoded, so a repo added tomorrow is
# covered too.
ensure_container_repos_resilient() {
    local kind="$1" name="$2" runner
    [[ "$kind" == "toolbox" ]] && runner=(toolbox run --container "$name") \
                               || runner=(distrobox enter "$name" --)
    # apt has no per-source equivalent, so this applies to dnf-based containers.
    "${runner[@]}" test -d /etc/yum.repos.d 2>/dev/null || return 0
    "${runner[@]}" sudo -n bash -c '
        shopt -s nullglob
        for f in /etc/yum.repos.d/*.repo; do
            grep -q "^[[:space:]]*skip_if_unavailable" "$f" && continue
            sed -i "/^\[/a skip_if_unavailable = True" "$f"
            echo "  hardened $(basename "$f")"
        done
    ' 2>/dev/null || true
}

# Vendor signing-key rotation (2026-11-08, warpdotdev): dnf rejects every new
# package with "OpenPGP check … has failed: Import of the key didn't help" when a
# vendor added a new signing subkey that the container's copy of its certificate
# does not have. After such a failure, container-key-refresh.sh refreshes ONLY
# certificates the container already trusts (pinned by primary fingerprint),
# proves the fix in a throwaway rpm root, and the upgrade is retried once.
# A new primary key is never trusted automatically; gpgcheck is never touched.
failed_signature_rpms() {           # $1 = BEGIN marker of this container's run
    awk -v m="$1" 'index($0,m) {seen=1; n=0; next} seen {line[++n]=$0}
        END {for (i=1;i<=n;i++) print line[i]}' "$LOG" 2>/dev/null |
        sed -n 's/.*OpenPGP check for package "[^"]*" (\(\/[^)]*\.rpm\)).*/\1/p' | sort -u
}
refresh_rotated_keys() {            # $1 kind  $2 name  $3 marker; 0 = retry is worthwhile
    local kind="$1" name="$2" runner rpms=()
    mapfile -t rpms < <(failed_signature_rpms "$3")
    [[ "${#rpms[@]}" -gt 0 ]] || return 1
    [[ "$kind" == "toolbox" ]] && runner=(toolbox run --container "$name") \
                               || runner=(distrobox enter "$name" --)
    echo "  ↻ package signature check failed — checking for a rotated vendor signing key…"
    if run_logged "${runner[@]}" sudo -n bash -s -- "${rpms[@]}" < "$SCRIPT_DIR/container-key-refresh.sh"; then
        log_line "KEY-REFRESH OK $kind $name"; return 0
    fi
    log_line "KEY-REFRESH FAILED $kind $name"; return 1
}

ensure_container_nopasswd() {
    local kind="$1" name="$2" runner
    [[ "$kind" == "toolbox" ]] && runner=(toolbox run --container "$name") \
                               || runner=(distrobox enter "$name" --)
    # Already passwordless?
    if "${runner[@]}" sudo -n true >/dev/null 2>&1; then return 0; fi
    echo "  ⚠ '$name' has no passwordless sudo — updates would hang on a prompt."
    echo "    Setting up a one-time NOPASSWD rule (asks your password once)…"
    log_line "configuring NOPASSWD sudo in $name"
    # This single sudo call prompts on the real terminal; afterwards it's silent.
    if "${runner[@]}" bash -c \
        "sudo install -m 0440 /dev/stdin /etc/sudoers.d/00-nopasswd-\$USER <<<\"\$USER ALL=(root) NOPASSWD:ALL\""; then
        echo "    ✓ passwordless sudo configured for '$name'."
        return 0
    fi
    echo "    ✗ could not configure sudo for '$name' — skipping it."
    log_line "FAILED to configure NOPASSWD in $name"
    return 1
}

do_containers() {
    local rc=0 name
    local failed=()        # names of containers that failed, for a clear summary
    # NOTE: read the container list on FD 3, not stdin. Commands inside the loop
    # (distrobox upgrade → apt, toolbox run → sudo) read stdin and would otherwise
    # consume the rest of the list, silently skipping later containers (this is
    # why damianu was skipped after security). Inner commands keep the real TTY
    # on FD 0 so sudo can still prompt when needed.
    # distrobox containers — distrobox upgrade picks the right package manager
    # and distrobox already provides passwordless sudo.
    while IFS= read -r name <&3; do
        [[ -z "$name" ]] && continue
        echo ""; echo "── Updating distrobox: $name ────────────────────────"
        ensure_container_repos_resilient distrobox "$name"
        log_line "BEGIN distrobox upgrade $name"
        if run_logged distrobox upgrade "$name"; then
            upd_record "container-$name"; log_line "OK distrobox $name"
        elif refresh_rotated_keys distrobox "$name" "BEGIN distrobox upgrade $name" &&
             run_logged distrobox upgrade "$name"; then
            upd_record "container-$name"; log_line "OK distrobox $name (after signing-key refresh)"
        else
            echo "  ✗ $name failed (continuing)."; log_line "FAIL distrobox $name"; failed+=("$name"); rc=1
        fi
    done 3< <(discover_distrobox)
    # toolbox containers — ensure passwordless sudo first, then upgrade with the
    # detected package manager.
    while IFS= read -r name <&3; do
        [[ -z "$name" ]] && continue
        echo ""; echo "── Updating toolbox: $name ──────────────────────────"
        log_line "BEGIN toolbox upgrade $name"
        if ! ensure_container_nopasswd toolbox "$name"; then failed+=("$name (sudo)"); rc=1; continue; fi
        ensure_container_repos_resilient toolbox "$name"
        if run_logged toolbox run --container "$name" bash -c "$CONTAINER_UPGRADE_CMD"; then
            upd_record "container-$name"; log_line "OK toolbox $name"
        elif refresh_rotated_keys toolbox "$name" "BEGIN toolbox upgrade $name" &&
             run_logged toolbox run --container "$name" bash -c "$CONTAINER_UPGRADE_CMD"; then
            upd_record "container-$name"; log_line "OK toolbox $name (after signing-key refresh)"
        else
            echo "  ✗ $name failed (continuing)."; log_line "FAIL toolbox $name"; failed+=("$name"); rc=1
        fi
    done 3< <(discover_toolbox)
    # Clear summary so the user always knows exactly what failed and where.
    if [[ "${#failed[@]}" -gt 0 ]]; then
        echo ""
        echo "  ⚠ These containers did NOT update:"
        printf '%s\n' "${failed[@]}" | sed 's/^/      • /'
        echo "    Full output: $LOG"
    fi
    return "$rc"
}

do_userlocal() {
    # Update GitHub-release tools that have no package/self updater (e.g. yazi)
    # by re-running each one's own setup script, recorded in its manifest.
    local rc=0 name cur new updater manifest
    if [[ -z "$UL_ROWS" ]]; then
        echo ""; echo "── User-local apps ──────────────────────────────────"
        echo "  ✔ All user-local apps up to date."
        return 2
    fi
    while IFS=$'\t' read -r name cur new <&3; do
        [[ -z "$name" ]] && continue
        echo ""; echo "── Updating $name ($cur → $new) ─────────────────────"
        log_line "BEGIN user-local update $name"
        manifest="$(userlocal_manifest_for_name "$name")" || manifest=""
        updater="$(userlocal_updater_path "$manifest")" || updater=""
        if [[ -n "$updater" && -f "$updater" ]]; then
            if run_logged bash "$updater"; then
                log_line "OK user-local $name"
            else
                echo "  ✗ $name failed (continuing)."; log_line "FAIL user-local $name"; rc=1
            fi
        else
            echo "  ✗ $name: missing/ambiguous manifest or invalid updater. Log: $LOG"
            log_line "FAIL user-local $name — missing/ambiguous manifest or invalid updater"; rc=1
        fi
    done 3<<< "$UL_ROWS"
    refresh_userlocal
    return "$rc"
}

do_langpkg() {
    echo ""; echo "── Updating language packages ───────────────────────"
    local rc=0 updated=0 c mgr name cur new
    if [[ "$LP_OK" -ne 1 ]]; then
        echo "  Retrying the failed npm/pip check after container updates…"
        refresh_langpkg
    fi
    if [[ "$LP_OK" -ne 1 ]]; then
        echo "  ✗ Cannot check language packages — not guessing what to update."
        langpkg_errors | tee -a "$LOG" | sed 's/^/    /'
        echo "    Full output: $LOG"
        return 1
    fi
    if [[ "$(printf '%s' "$LP_ROWS" | grep -c . || true)" -eq 0 ]]; then
        echo "  ✔ Language packages already up to date."
        return 2
    fi
    # Driven entirely by what the query reported — no package names in here.
    while IFS=$'\t' read -r c mgr name cur new <&3; do
        [[ -z "$name" ]] && continue
        echo ""; echo "  $c ($mgr) $name: $cur → $new"
        log_line "BEGIN $mgr upgrade $name in $c"
        local ok=0
        case "$mgr" in
            npm) run_logged container_exec_by_name "$c" npm i -g "$name@latest" && ok=1 ;;
            pip)
                if run_logged container_exec_by_name "$c" pip3 install --user -U "$name"; then
                    ok=1
                elif grep -q 'externally-managed-environment' <<< "$(tail -20 "$LOG")"; then
                    # PEP 668: Debian/Ubuntu mark their Python as externally
                    # managed and pip refuses to touch it. The repo's own setup
                    # scripts already install into these containers with
                    # --break-system-packages (setup-ubuntu-dev-container.sh,
                    # setup-security-container.sh), so the update path has to
                    # reach the same place the install did — otherwise every pip
                    # package in an Ubuntu container is detected as outdated
                    # forever and can never be updated (observed 2026-09-02: all
                    # four failed while every npm one succeeded).
                    # Retried rather than passed up front, so the flag is only
                    # used where pip actually demands it — same shape as the
                    # --no-static-deltas flatpak retry.
                    echo "    pip refuses an externally-managed environment — retrying the way setup installs here"
                    run_logged container_exec_by_name "$c" \
                        pip3 install --user --break-system-packages -U "$name" && ok=1
                fi
                ;;
            *)   echo "    ✗ unknown manager '$mgr' — skipping"; rc=1; continue ;;
        esac
        if [[ "$ok" -eq 1 ]]; then
            log_line "OK $mgr $name in $c"; updated=$(( updated + 1 ))
        else
            echo "    ✗ failed (continuing)."; log_line "FAIL $mgr $name in $c"; rc=1
        fi
    done 3<<< "$LP_ROWS"
    [[ "$updated" -gt 0 ]] && upd_record langpkg
    refresh_langpkg
    return "$rc"
}

do_os() {
    echo ""; echo "── Updating Fedora OS ───────────────────────────────"
    local begin="BEGIN rpm-ostree upgrade"
    log_line "$begin"
    # rpm-ostree is atomic: a failed upgrade leaves the current deployment intact.
    # NOTE: `rpm-ostree upgrade` exits 0 even when there is nothing to upgrade
    # ("No upgrade available"), so command success does NOT imply an update was
    # staged. Ask the deployment state itself (os_staged reads the JSON staged
    # flag) to decide whether a reboot is actually warranted.
    # Blocking, bounded: the user asked for this, so it waits for a background
    # refresh to finish rather than dying on "Transaction in progress".
    if ! run_logged flock -w 300 "$OS_LOCK_FILE" rpm-ostree upgrade; then
        local reason; reason="$(last_error_line "$begin")"
        if os_failure_is_empty_cache "$reason"; then
            echo "  ⚠ Empty rpm-ostree cache entry detected — clearing repository metadata and retrying once…"
            log_line "RECOVERY empty rpm-ostree RPM cache — cleanup -m, then one retry"
            if run_logged rpm-ostree cleanup -m \
                && run_logged flock -w 300 "$OS_LOCK_FILE" rpm-ostree upgrade; then
                log_line "RECOVERED rpm-ostree upgrade after cleanup -m"
            else
                reason="$(last_error_line "$begin")"
                log_line "FAIL rpm-ostree upgrade after cache recovery — see log"
                os_fail_record "$reason" "$(os_check_target "$(os_cached_raw)")"
                echo "  ✗ OS update failed after one cache-recovery retry (system unchanged). Log: $LOG"
                return 1
            fi
        elif os_failure_is_dependency_conflict "$reason"; then
            echo "  ⚠ Package dependency conflict — refreshing repository metadata and retrying once…"
            log_line "RECOVERY dependency conflict — refresh-md --force, then one retry"
            begin="BEGIN rpm-ostree metadata recovery"
            log_line "$begin"
            # Keep the same lock across refresh AND upgrade: the badge must not
            # start another daemon transaction in the gap between them.
            if run_logged flock -w 300 "$OS_LOCK_FILE" bash -c \
                'rpm-ostree refresh-md --force && rpm-ostree upgrade'; then
                log_line "RECOVERED rpm-ostree upgrade after metadata refresh"
            else
                reason="$(last_error_line "$begin")"
                [[ -n "$reason" ]] || reason="metadata refresh or upgrade retry failed; see log"
                log_line "FAIL rpm-ostree upgrade after dependency recovery — see log"
                if os_failure_is_dependency_conflict "$reason"; then
                    reason="dependency conflict after metadata refresh: $reason"
                    echo "  ✗ Repository/package versions are still incompatible."
                    echo "    A layered package may require versions missing from the repositories."
                    echo "    Wait for repository synchronization or review the conflicting layers in the log."
                    echo "    No packages were removed and no signature checks were disabled."
                fi
                os_fail_record "$reason" "$(os_check_target "$(os_cached_raw)")"
                echo "  ✗ OS update failed after one metadata-recovery attempt. Log: $LOG"
                return 1
            fi
        else
            log_line "FAIL rpm-ostree upgrade — see log"
            # Keep the reason where the badge can read it. A failure that lives only
            # in a log file is a failure nobody sees: the tooltip would go on saying
            # "N packages available" for as long as the upgrade keeps aborting.
            os_fail_record "$reason" "$(os_check_target "$(os_cached_raw)")"
            echo "  ✗ OS update failed (system unchanged — rpm-ostree is atomic). Log: $LOG"
            return 1
        fi
    fi
    os_fail_clear
    if [[ "$(os_staged)" -eq 1 ]]; then
        echo "  ✔ OS update staged. Reboot required to apply."
        log_line "OK rpm-ostree upgrade (staged)"
        return 0
    fi
    echo "  ✔ Fedora OS already up to date — nothing staged, no reboot needed."
    log_line "OK rpm-ostree upgrade (no change)"
    return 2
}

ask_reboot() {
    # Recompute the badge before prompting so the icon already shows red
    # ("staged — reboot to apply") while the user decides, instead of only after.
    refresh_waybar
    echo ""; read -rp "  Reboot now to apply the OS update? [y/N] " rb
    [[ "$rb" =~ ^[Yy]$ ]] && systemctl reboot
}

# ── Show update list (scrollable, returns to menu) ────────────────────────
show_list() {
    {
        echo "╔══════════════════════════════════════════════════╗"
        echo "║   Update List   —   scroll: ↑ ↓ / PgUp PgDn      ║"
        echo "║                     press  q  to go back         ║"
        echo "╚══════════════════════════════════════════════════╝"
        echo ""
        local NAME_W=44 VER_W=22

        # Flatpak — count here equals the menu count (same source)
        local fp fp_rc; fp="$(flatpak_count)" && fp_rc=0 || fp_rc=$?
        if [[ "$fp_rc" -ne 0 ]]; then
            echo "FLATPAK APPS (could not check — remote unreachable)"
        else
            echo "FLATPAK APPS ($fp)"
        fi
        if [[ "$fp" -gt 0 ]]; then
            printf '  %-*s  %-*s    %s\n' "$NAME_W" "Package" "$VER_W" "Current" "New"
            printf '  %s\n' "$(printf '─%.0s' $(seq 1 $((NAME_W + VER_W + 18))))"
            while IFS=$'\t' read -r appid cur avail; do
                [[ -z "$appid" ]] && continue
                printf '  %-*s  %-*s →  %s\n' "$NAME_W" "$appid" "$VER_W" "$cur" "$avail"
            done < <(flatpak_update_rows)
        else
            echo "  (up to date)"
        fi
        echo ""

        # OS — table of package name | current → new (from session cache)
        echo "FEDORA OS"
        local os_raw; os_raw="$(os_raw_cached)"
        if [[ "$(os_parse_pending "$os_raw")" -eq 1 ]]; then
            local sec pc reg
            sec="$(os_parse_sec_total "$os_raw")"; pc="$(os_parse_pkgcount "$os_raw")"
            reg=$(( ${pc:-0} - sec )); [[ "$reg" -lt 0 ]] && reg=0
            printf '  %s → %s   (Security: %s, Regular: %s)\n\n' \
                "$(os_current_version)" "$(os_parse_version "$os_raw")" "$sec" "$reg"
            printf '  %-*s  %-*s    %s\n' "$NAME_W" "Package" "$VER_W" "Current" "New"
            printf '  %s\n' "$(printf '─%.0s' $(seq 1 $((NAME_W + VER_W + 18))))"
            # Parse "name oldver -> newver" from the Upgraded: section.
            # --preview is a separate (flaky) call; if it returns no rows,
            # show a clear fallback instead of a misleading empty table.
            local table
            table="$(rpm-ostree upgrade --preview 2>/dev/null \
                | awk '/Upgraded:/{p=1;next} /Removed:|Added:|Downgraded:/{p=0} p && NF>=3 {print}' \
                | awk -v nw="$NAME_W" -v vw="$VER_W" \
                    '{ name=$1; old=$2; new=$4; printf "  %-*s  %-*s →  %s\n", nw, name, vw, old, new }')"
            if [[ -n "$table" ]]; then
                printf '%s\n' "$table"
            else
                echo "  (package list temporarily unavailable — a repo is busy;"
                echo "   $pc packages are pending, shown above)"
            fi
        else
            echo "  (up to date)"
        fi
        echo ""

        # Containers
        echo "CONTAINERS"
        local found=0 name
        while IFS= read -r name; do
            [[ -z "$name" ]] && continue
            found=1
            printf '  %-*s  last updated: %s\n' "$NAME_W" "$name" "$(container_age_label "$name")"
        done < <(discover_distrobox; discover_toolbox)
        [[ "$found" -eq 0 ]] && echo "  (none found)"
        echo ""
        echo "(Container package details require entering the container.)"
        echo ""

        # User-local apps
        local ulc; ulc="$(printf '%s' "$UL_ROWS" | grep -c . || true)"
        echo "USER-LOCAL APPS ($ulc)"
        if [[ "$ulc" -gt 0 ]]; then
            printf '  %-*s  %-*s    %s\n' "$NAME_W" "Tool" "$VER_W" "Current" "New"
            printf '  %s\n' "$(printf '─%.0s' $(seq 1 $((NAME_W + VER_W + 18))))"
            while IFS=$'\t' read -r uname ucur unew; do
                [[ -z "$uname" ]] && continue
                printf '  %-*s  %-*s →  %s\n' "$NAME_W" "$uname" "$VER_W" "$ucur" "$unew"
            done <<< "$UL_ROWS"
        else
            echo "  (up to date)"
        fi
    } | less -R --prompt=' ↑/↓ scroll   ·   press q to return to the menu '
}

# ── Refresh Waybar after any change ──────────────────────────────────────
# Recompute the cache via the heavy worker (--compute) in the background; when it
# finishes it writes the cache and signals Waybar (SIGRTMIN+8) to redraw at once.
# setsid -f fully detaches it so the recompute still completes (and the icon still
# updates) even when this menu's terminal closes right after — e.g. on Cancel.
refresh_waybar() {
    setsid -f "$SCRIPT_DIR/updates-waybar.sh" --compute >/dev/null 2>&1 || \
        ( "$SCRIPT_DIR/updates-waybar.sh" --compute >/dev/null 2>&1 & )
}

# Every exit path (Cancel, Ctrl-C, end of an action) ends with one recompute, so
# the icon always reflects the real post-session state — including an update that
# silently failed (its count stays > 0, so the badge stays lit).
trap refresh_waybar EXIT

# ── Run "everything" with continue-on-error + summary ─────────────────────
do_everything() {
    local r_fp r_ct r_lp r_ul r_os
    do_os;         r_os=$?
    do_flatpak;    r_fp=$?
    do_containers; r_ct=$?
    do_langpkg;    r_lp=$?
    do_userlocal;  r_ul=$?
    echo ""; bar
    echo "  Results:"
    case "$r_os" in
        0) echo "    ✔ Fedora OS staged (reboot to apply)" ;;
        2) echo "    ✔ Fedora OS up to date" ;;
        *) echo "    ✗ Fedora OS failed" ;;
    esac
    [[ "$r_fp" -eq 0 ]] && echo "    ✔ Flatpak apps updated"      || echo "    ✗ Flatpak apps failed"
    [[ "$r_ct" -eq 0 ]] && echo "    ✔ Containers updated"        || echo "    ✗ Some containers failed"
    case "$r_lp" in
        0) echo "    ✔ Language packages updated" ;;
        2) echo "    ✔ Language packages up to date" ;;
        *) echo "    ✗ Some language packages failed" ;;
    esac
    case "$r_ul" in
        0) echo "    ✔ User-local apps updated" ;;
        2) echo "    ✔ User-local apps up to date" ;;
        *) echo "    ✗ Some user-local apps failed" ;;
    esac
    if [[ "$r_fp" -ne 0 || "$r_ct" -ne 0 || "$r_os" -eq 1 \
          || ( "$r_ul" -ne 0 && "$r_ul" -ne 2 ) \
          || ( "$r_lp" -ne 0 && "$r_lp" -ne 2 ) ]]; then
        echo ""; echo "    Some steps failed — full output logged to:"; echo "      $LOG"
    fi
    [[ "$r_os" -eq 0 ]] && ask_reboot
}

# ── Main loop ─────────────────────────────────────────────────────────────
# One OS check at startup (with retries), reused for the whole session so the
# summary and the list always agree. Refreshed only after an OS update.
clear
echo "Checking for updates… (querying repositories, please wait)"
log_line "=== update menu session started ==="
refresh_os_cache
refresh_userlocal
refresh_langpkg

while true; do
    show_summary
    echo ""
    echo "  What would you like to do?"
    echo ""
    echo "    1) Update Flatpak apps      (fastest, no reboot)"
    echo "    2) Update containers        (no reboot)"
    echo "    3) Update language packages (npm/pip inside containers, no reboot)"
    echo "    4) Update user-local apps   (no reboot)"
    echo "    5) Update Fedora OS         (reboot required)"
    echo "    6) Update everything        (OS → apps → containers → language → user-local)"
    echo "    7) Show update list"
    echo "    q) Cancel"
    echo ""
    read -rp "  Choice: " choice

    case "$choice" in
        1) do_flatpak    && echo "  ✔ Done." || echo "  ✗ Failed."; refresh_waybar
           echo ""; read -rp "  Press Enter to return to menu…" _ ;;
        2) do_containers && echo "  ✔ Done." || echo "  ✗ Some failed."; refresh_waybar
           echo ""; read -rp "  Press Enter to return to menu…" _ ;;
        3) do_langpkg; rc=$?; [[ "$rc" -eq 0 || "$rc" -eq 2 ]] && echo "  ✔ Done." || echo "  ✗ Some failed."
           refresh_waybar
           echo ""; read -rp "  Press Enter to return to menu…" _ ;;
        4) do_userlocal; rc=$?; [[ "$rc" -eq 0 || "$rc" -eq 2 ]] && echo "  ✔ Done." || echo "  ✗ Some failed."
           refresh_waybar
           echo ""; read -rp "  Press Enter to return to menu…" _ ;;
        5) if do_os; then ask_reboot; fi; refresh_os_cache; refresh_waybar
           echo ""; read -rp "  Press Enter to return to menu…" _ ;;
        6) do_everything; refresh_os_cache; refresh_waybar
           echo ""; read -rp "  Press Enter to return to menu…" _ ;;
        7) show_list; refresh_waybar ;;       # less → returns straight to menu
        q|Q|"") break ;;
        *) echo "  Unknown option."; sleep 1 ;;
    esac
done
