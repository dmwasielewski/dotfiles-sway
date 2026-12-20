#!/bin/bash
# Waybar update indicator — icon-only, five states, multiline tooltip.
# All detection lives in lib-updates.sh (shared with the update menu).
#
# Two modes:
#   (default)   what Waybar runs every minute — ALWAYS instant: it just
#               prints the cached JSON and, if the cache is stale/missing, kicks
#               off a detached background refresh. Never blocks Waybar on the
#               slow (~10s) rpm-ostree check.
#   --compute   the heavy worker: runs all checks and writes the cache. Invoked
#               in the background by the default mode and by the update menu.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib-updates.sh
source "$SCRIPT_DIR/lib-updates.sh"

CACHE_FILE="$UPDATES_SNAPSHOT"
DISPLAY_HELPER="$SCRIPT_DIR/updates-display.py"
LASTREAD_FILE="${XDG_RUNTIME_DIR:-/tmp}/waybar-updates.lastread"
# When a check could not answer, retry sooner than the ordinary 3h cache life.
# A failed check used to freeze its "could not check" for the full three hours —
# so a laptop resumed before NetworkManager had connected, an unreachable repo,
# or an rpm-ostree transaction held by something else all cost three hours of a
# stale answer. The backoff fixes the whole class instead of guessing at one
# cause: 1 min, then 5, then 15, capped at 30, reset the moment a check succeeds.
RETRY_FILE="$CACHE_DIR/waybar-updates.retry"
RETRY_BACKOFF=(60 300 900 1800)
RENDER_LOG="${XDG_STATE_HOME:-$HOME/.local/state}/waybar-updates-stalls.log"
CACHE_MAX_AGE=10800    # background-refresh the cache when older than 3 hours

emit() { printf '%s' "$3" | python3 "$DISPLAY_HELPER" encode "$1" "$2"; }

# ── Heavy worker: compute everything and write the cache atomically ────────
compute_and_cache() {
    local total=0 os_is_staged=0 sec_high=0 unknown=0 failed=0
    local lines=()

    # Flatpak (first — most frequently updated).
    # `flatpak_count` returns non-zero when a remote could not be reached. Silence
    # from a check that never ran is not the same as "nothing to update", and
    # saying "up to date" for it is the failure this whole module exists to avoid.
    local fp fp_rc
    fp=$(flatpak_count) && fp_rc=0 || fp_rc=$?
    if [[ "$fp_rc" -ne 0 ]]; then
        lines+=("Flatpak: could not check (remote unreachable) — last updated $(flatpak_last_label)")
        unknown=$(( unknown + 1 ))
    elif [[ "$fp" -gt 0 ]]; then
        lines+=("Flatpak: $fp app(s) — last updated $(flatpak_last_label)")
        total=$(( total + fp ))
    else
        lines+=("Flatpak: up to date — last updated $(flatpak_last_label)")
    fi

    # Containers (second)
    local container_lines=() container_warn=0 c
    add_container() {
        local name="$1" label; label="$(container_age_label "$1")"
        if container_is_stale "$name"; then
            container_lines+=("  $name: $label ⚠"); container_warn=$(( container_warn + 1 ))
        else
            container_lines+=("  $name: $label")
        fi
    }
    while IFS= read -r c <&3; do [[ -n "$c" ]] && add_container "$c"; done 3< <(discover_distrobox)
    while IFS= read -r c <&3; do [[ -n "$c" ]] && add_container "$c"; done 3< <(discover_toolbox)
    if [[ "${#container_lines[@]}" -gt 0 ]]; then
        lines+=("Containers:")
        for c in "${container_lines[@]}"; do lines+=("$c"); done
        total=$(( total + container_warn ))
    fi

    # Language packages inside containers (npm -g / pip --user). These sit ON TOP
    # of the container's distro packages, so the container source above never
    # touches them — see lib-updates.sh.
    local lp_rows lp lp_rc c mgr lname lcur lnew
    lp_rows="$(langpkg_update_rows)" && lp_rc=0 || lp_rc=$?
    lp="$(printf '%s' "$lp_rows" | grep -c . || true)"
    if [[ "$lp_rc" -ne 0 ]]; then
        lines+=("Language packages: could not check (an npm/pip query failed)")
        while IFS= read -r error; do [[ -n "$error" ]] && lines+=("  $error"); done < <(langpkg_errors)
        unknown=$(( unknown + 1 ))
    fi
    if [[ "$lp" -gt 0 ]]; then
        lines+=("Language packages: $lp update(s)")
        while IFS=$'\t' read -r c mgr lname lcur lnew; do
            [[ -z "$lname" ]] && continue
            lines+=("  $c ($mgr) $lname: $lcur → $lnew")
        done <<< "$lp_rows"
        total=$(( total + lp ))
    elif [[ "$lp_rc" -eq 0 ]]; then
        lines+=("Language packages: up to date")
    fi

    # User-local apps (GitHub-release tools without a package/self updater, e.g. yazi)
    local ul_rows ul ul_rc
    ul_rows="$(userlocal_update_rows)" && ul_rc=0 || ul_rc=$?
    ul="$(printf '%s' "$ul_rows" | grep -c . || true)"
    if [[ "$ul_rc" -ne 0 ]]; then
        lines+=("User-local apps: could not check")
        [[ -n "$(userlocal_error)" ]] && lines+=("    $(userlocal_error)")
        unknown=$(( unknown + 1 ))
    fi
    if [[ "$ul" -gt 0 ]]; then
        lines+=("User-local apps: $ul update(s)")
        while IFS=$'\t' read -r uname ucur unew; do
            [[ -z "$uname" ]] && continue
            lines+=("  $uname: $ucur → $unew")
        done <<< "$ul_rows"
        total=$(( total + ul ))
    elif [[ "$ul_rc" -eq 0 ]]; then
        lines+=("User-local apps: up to date")
    fi

    # Fedora OS (last-known-good cache; stale fallback when repo offline)
    local os_fresh os_raw os_state stale_note=""
    os_fresh="$(os_refresh_cache)"
    os_raw="$(os_cached_raw)"
    os_state="$(os_parse_state "$os_raw")"
    # Say what actually happened, not a guess at it: the check may be failing for
    # a reason that has nothing to do with the network.
    local os_err; os_err="$(os_check_error)"
    [[ "$os_fresh" == "stale" ]] && stale_note=" (as of $(os_cache_date) — the check is failing)"

    local package_rows staged
    staged="$(os_staged)"
    if [[ "$staged" == 1 ]]; then
        os_is_staged=1; lines+=("OS: staged update — reboot to apply"); total=$(( total + 1 ))
    elif [[ "$os_fresh" == "none" ]]; then
        # Never checked and no last-known-good to fall back on. This used to add
        # nothing to the badge, so "I have no idea" rendered identically to
        # "all clear".
        lines+=("OS: could not check, and there is no cached result to fall back on")
        [[ -n "$os_err" ]] && lines+=("    $os_err")
        unknown=$(( unknown + 1 ))
    elif [[ "$os_state" == "pending" ]]; then
        local nv pc reg
        nv="$(os_parse_version "$os_raw")"; pc="$(os_parse_pkgcount "$os_raw")"
        sec_high="$(os_parse_sec_total "$os_raw")"
        reg=$(( ${pc:-0} - sec_high )); [[ "$reg" -lt 0 ]] && reg=0
        local noun=packages
        [[ "$pc" == 1 ]] && noun=package
        lines+=("OS: ${pc:-?} $noun${nv:+ → $nv}$stale_note")
        package_rows="$(updates_packages)"
        if [[ -n "$package_rows" ]]; then
            while IFS= read -r row; do lines+=("  $row"); done < <(head -8 <<< "$package_rows")
            [[ "$(wc -l <<< "$package_rows")" -gt 8 ]] && lines+=("  … see menu → 7 for all packages")
        fi
        lines+=("  Security: $sec_high")
        lines+=("  Regular:  $reg")
        # A stale figure is only as good as the reason it is stale — print it, so
        # "this update is already installed" is diagnosable from the tooltip.
        [[ "$os_fresh" == "stale" && -n "$os_err" ]] && lines+=("    $os_err")
        # "Update waiting" and "update that cannot install" are different jobs
        # for the user — one is 'run the updater', the other is 'this needs
        # fixing, and it is blocking every OS update behind it'. Without this
        # line they render identically and the badge looks stuck for no reason.
        if [[ "$(os_failed)" -eq 1 ]]; then
            if [[ "$(os_fail_target)" == "$(os_check_target "$os_raw")" ]]; then
                failed=1
                lines+=("  last attempt FAILED $(os_fail_date) — this will not install as is:")
                lines+=("    $(os_fail_reason)")
            else
                # A different update is pending now, so the recorded error is
                # about something that is no longer on offer. Showing it would
                # blame the new update for the old one's failure.
                os_fail_clear
            fi
        fi
        total=$(( total + ${pc:-1} ))
        [[ "$pc" == 0 ]] && total=$((total + 1))
    else
        lines+=("OS: up to date (booted $(os_last_label))$stale_note")
        local held
        while IFS= read -r held; do
            [[ -n "$held" ]] && lines+=("  Held (local package): $held")
        done <<< "$(os_held)"
        # Self-healing: reaching "current" means whatever failed is behind us
        # (fixed upstream, or the package is gone). A marker that outlived its
        # cause would be the same lie in the opposite direction.
        [[ "$os_fresh" == fresh ]] && os_fail_clear
    fi

    local klass prev_klass label="⬆" now last reason marker
    now="$(date '+%Y-%m-%d %H:%M')"
    [[ "$os_fresh" == fresh ]] || unknown=$((unknown + 1))
    for marker in "$UPDATES_STATE"/updates-failed-*; do
        [[ -s "$marker" ]] || continue
        read -r reason < "$marker"
        lines+=("Last update failed: $reason — middle-click for history")
        failed=1
    done
    if [[ "$unknown" -eq 0 ]]; then
        printf '%s\n' "$now" > "$UPDATES_SUCCESS"
    else
        lines+=("Last attempt: $now • incomplete, retry scheduled")
    fi
    last="$(cat "$UPDATES_SUCCESS" 2>/dev/null || echo never)"
    lines+=("Last successful check: $last")
    lines+=("Left: menu   •   Right: refresh   •   Middle: history")
    prev_klass="$(sed -n 's/.*"class":"\([^"]*\)".*/\1/p' "$CACHE_FILE" 2>/dev/null)"
    if [[ "$os_is_staged" -eq 1 ]]; then klass=critical
    elif (( unknown || failed )); then klass=error
    elif (( total )); then klass=warning
    else klass=uptodate; fi
    if (( total && !os_is_staged )); then label="⬆ $total"; fi
    local tooltip result
    tooltip="$(printf '%s\n' "System updates  •  $now" "${lines[@]}")"
    result="$(emit "$label" "$klass" "$tooltip")" || return 1

    # Schedule the next attempt whenever this round did not get a straight answer.
    # Two distinct cases, and missing either one leaves a stale badge for 3h:
    #   - unknown > 0: a source said outright that it could not be queried;
    #   - the OS check was not "fresh": it fell back to the last-known-good cache,
    #     either because a repo failed or because another rpm-ostree transaction
    #     held the lock and this round skipped. Skipping is not an error — but it
    #     is also not an answer, and it must not cost three hours.
    local want_retry=0
    [[ "$unknown" -gt 0 ]] && want_retry=1
    [[ "$os_fresh" != "fresh" ]] && want_retry=1
    if [[ "$want_retry" -eq 1 ]]; then
        local tries idx
        tries="$(sed -n '1p' "$RETRY_FILE" 2>/dev/null)"
        [[ "$tries" =~ ^[0-9]+$ ]] || tries=0
        idx="$tries"; [[ "$idx" -ge "${#RETRY_BACKOFF[@]}" ]] && idx=$(( ${#RETRY_BACKOFF[@]} - 1 ))
        mkdir -p "$CACHE_DIR"
        printf '%s\n%s\n' "$(( tries + 1 ))" "$(( $(date +%s) + RETRY_BACKOFF[idx] ))" > "$RETRY_FILE"
    else
        rm -f "$RETRY_FILE"
    fi

    # Write atomically so Waybar never reads a half-written file.
    mkdir -p "$CACHE_DIR"
    printf '%s\n' "$result" > "$CACHE_FILE.tmp" && mv -f "$CACHE_FILE.tmp" "$CACHE_FILE" || return 1
    printf '%s\n' "$result"

    # Release before signalling or Waybar will still see a busy lock.
    flock -u 9
    updates_signal
    [[ "$klass" == "$prev_klass" ]] || ensure_waybar_repainted "$klass" "$prev_klass"
}

ensure_waybar_repainted() {
    local klass="$1" prev="$2" signalled stamp
    signalled="$(date +%s)"
    pgrep -x waybar >/dev/null 2>&1 || return 0   # no bar running: nothing to repaint
    # Waybar's poll is 60s but the signal should land at once; 8s is generous for
    # the signal path and short enough that a stale colour is never on screen for
    # long. Overridable so the test does not have to wait.
    sleep "${WAYBAR_REPAINT_GRACE:-8}"
    stamp="$(cat "$LASTREAD_FILE" 2>/dev/null || echo 0)"
    [[ "$stamp" =~ ^[0-9]+$ ]] || stamp=0
    [[ "$stamp" -ge "$signalled" ]] && return 0   # it repainted — nothing to do

    # The minute heartbeat can still recover a missed signal. Avoid reloading
    # a healthy Sway session just because one redraw arrived late.
    if [[ -z "${WAYBAR_REPAINT_GRACE:-}" ]]; then
        sleep 62
        stamp="$(cat "$LASTREAD_FILE" 2>/dev/null || echo 0)"
        [[ "$stamp" =~ ^[0-9]+$ && "$stamp" -ge "$signalled" ]] && return 0
        pgrep -x waybar >/dev/null 2>&1 || return 0
    fi
    mkdir -p "$(dirname "$RENDER_LOG")"
    printf '[%s] waybar did not re-run the updates exec after a %s→%s change (last read %s) — reloading sway bars\n' \
        "$(date '+%Y-%m-%d %H:%M:%S')" "${prev:-none}" "$klass" \
        "$([[ "$stamp" -gt 0 ]] && date -d "@$stamp" '+%H:%M:%S' || echo never)" >> "$RENDER_LOG"
    swaymsg reload >/dev/null 2>&1 || true
}

# Spawn the heavy worker fully detached so Waybar doesn't wait on it.
spawn_refresh() {
    setsid -f "$SCRIPT_DIR/updates-waybar.sh" --compute >/dev/null 2>&1 || \
        ( "$SCRIPT_DIR/updates-waybar.sh" --compute >/dev/null 2>&1 & )
}

# ── Mode dispatch ─────────────────────────────────────────────────────────
mkdir -p "$CACHE_DIR"
case "${1:-}" in
    --refresh) export UPDATES_FORCE=1; spawn_refresh; exit 0 ;;
    --compute)
        exec 9>"$UPDATES_LOCK" || exit 1
        flock -n 9 || exit 0
        updates_signal
        if ! compute_and_cache >/dev/null; then
            flock -u 9
            updates_signal
            exit 1
        fi
        exit 0 ;;
esac

# Default (Waybar) mode — always instant: print the cached JSON, then decide
# whether to kick off a background recompute. The recompute (not the poll) is what
# keeps the icon correct: it signals Waybar when done. Waybar's poll interval is
# therefore just a slow heartbeat, so it can be long — no fast 5s polling needed.
SESSION_MARKER="${XDG_RUNTIME_DIR:-/tmp}/waybar-updates.session"
# Proof that Waybar actually re-ran this exec. Written on every poll and every
# signal, and read by the watchdog in --compute below. Without it there is no way
# to tell "the badge is correct" from "Waybar stopped asking" — on 2026-09-06 the
# icon sat red for 38 minutes while this script, run by hand, returned
# class "uptodate"; the clock in the same bar was ticking, so Waybar was alive and
# had simply stopped refreshing this one module. Restarting Waybar fixed it
# instantly, which is what proved where the fault was.
printf '%s' "$(date +%s)" > "$LASTREAD_FILE" 2>/dev/null
need_refresh=0

if updates_busy; then
    python3 "$DISPLAY_HELPER" busy "$CACHE_FILE"
    exit 0
fi

if [[ -s "$CACHE_FILE" ]] && python3 "$DISPLAY_HELPER" cached "$CACHE_FILE"; then
    age=$(( $(date +%s) - $(stat -c %Y "$CACHE_FILE" 2>/dev/null || echo 0) ))
    [[ "$age" -ge "$CACHE_MAX_AGE" ]] && need_refresh=1   # periodic discovery of new updates
    # A pending retry from a check that could not answer.
    if [[ -f "$RETRY_FILE" ]]; then
        retry_at="$(sed -n '2p' "$RETRY_FILE" 2>/dev/null)"
        [[ "$retry_at" =~ ^[0-9]+$ ]] && [[ "$(date +%s)" -ge "$retry_at" ]] && need_refresh=1
    fi
else
    emit "⟳" "busy" "Checking for updates…"           # no cache yet
    need_refresh=1
fi

# First run of this login session (e.g. right after a reboot): force one refresh
# so a staged update applied by the reboot is reflected even when the cache is
# younger than CACHE_MAX_AGE. XDG_RUNTIME_DIR is wiped on logout/reboot, so the
# marker's absence reliably means "first time since boot".
if [[ ! -f "$SESSION_MARKER" ]]; then
    : > "$SESSION_MARKER" 2>/dev/null
    need_refresh=1
fi

[[ "$need_refresh" -eq 1 ]] && spawn_refresh
exit 0
