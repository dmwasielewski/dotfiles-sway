#!/usr/bin/env bash
set -euo pipefail

laptop=eDP-1
projector=HDMI-A-1

install_menu() {
    local config target
    if ! command -v wl-mirror >/dev/null; then
        printf '%s\n' 'Install wl-mirror on the Fedora host before running this setup.' >&2
        return 1
    fi

    target="$HOME/dotfiles-sway/scripts/display-menu.sh"
    config=$(swaymsg -r -t get_version | jq -er '.loaded_config_file_name | strings | select(length > 0)')
    if [[ ! -f $target || ! -w $target || ! -f $config ]]; then
        printf '%s\n' 'The existing display script or active Sway configuration could not be found or updated.' >&2
        return 1
    fi

    local watcher_pattern='^[[:space:]]*exec(_always)?[[:space:]].*display-menu\.sh.*[[:space:]]watch([[:space:]"]|$)'
    local add_watcher=false
    if ! grep -Eq "$watcher_pattern" "$config"; then
        if [[ ! -w $config ]]; then
            printf '%s\n' 'The active Sway configuration is read-only.' >&2
            return 1
        fi
        add_watcher=true
    fi

    bash -n "$0"
    if ! cmp -s -- "$0" "$target"; then
        cp --backup=numbered -- "$target" "$target.before-presentation"
        install -m 755 -- "$0" "$target"
    fi
    if "$add_watcher"; then
        printf '\n%s\n' 'exec bash "$HOME/dotfiles-sway/scripts/display-menu.sh" watch' >> "$config"
    fi
    printf '%s\n' 'HDMI menu installed. Save your work, then sign out of Sway and sign back in to start the new watcher.'
}

if [[ ${1:-} == --install ]]; then
    install_menu
    exit
fi

session=${SWAYSOCK##*/}
runtime_prefix="${XDG_RUNTIME_DIR:?}/display-menu-$session"
mirror_unit="sway-hdmi-mirror-$session.service"

notice() {
    notify-send "Displays" "$1"
}

projector_connected() {
    local status
    for status in /sys/class/drm/card*-"$projector"/status; do
        if [[ -r $status && $(<"$status") == connected ]]; then
            return 0
        fi
    done
    return 1
}

enable_output() {
    local output=$1
    swaymsg -q "output $output enable power on" &&
        swaymsg -r -t get_outputs |
        jq -e --arg output "$output" 'any(.[]; .name == $output and .active and .power)' >/dev/null
}

enable_both_outputs() {
    local position
    enable_output "$laptop" && enable_output "$projector" || return 1
    position=$(swaymsg -r -t get_outputs | jq -er --arg laptop "$laptop" '
        .[] | select(.name == $laptop and .active) | .rect | "\(.x + .width) \(.y)"
    ') || return 1
    swaymsg -q "output $projector pos $position"
}

stop_mirror() {
    if systemctl --user is-active --quiet "$mirror_unit"; then
        systemctl --user stop "$mirror_unit"
    fi
}

mirror_laptop() {
    local mirror
    projector_connected || return 1
    mirror=$(command -v wl-mirror) || return 1
    enable_both_outputs || return 1
    if systemctl --user is-active --quiet "$mirror_unit"; then
        return 0
    fi
    systemd-run --user --quiet --collect --unit="$mirror_unit" --property=Type=exec \
        --setenv="WAYLAND_DISPLAY=${WAYLAND_DISPLAY:?}" \
        --setenv="XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR" \
        "$mirror" --fullscreen-output "$projector" "$laptop"
}

project_workspace() {
    local number=$1
    [[ $number =~ ^[0-9]+$ ]] && projector_connected || return 1
    enable_both_outputs && stop_mirror || return 1
    swaymsg -q "workspace --no-auto-back-and-forth number $number; move workspace to output $projector; focus output $laptop"
}

laptop_only() {
    stop_mirror && enable_output "$laptop" || return 1
    if projector_connected; then
        swaymsg -q "output $projector disable"
    fi
}

with_display_lock() (
    flock -x 8 || return 1
    "$@"
) 8>"$runtime_prefix.actions.lock"

watch_outputs() {
    local connected=false
    # Reuse the previous watcher lock. The tick event also checks HDMI at login.
    exec 9>"$runtime_prefix.lock"
    flock -n 9 || return 0
    swaymsg -m -r -t subscribe '["output","tick"]' |
        jq --unbuffered -c . |
        while IFS= read -r _; do
            if projector_connected; then
                if ! "$connected"; then
                    connected=true
                    with_display_lock mirror_laptop ||
                        notice "Could not mirror the laptop. Try Mirror laptop from the Displays menu."
                fi
            elif "$connected"; then
                connected=false
                with_display_lock laptop_only ||
                    notice "Could not restore the laptop display."
            elif swaymsg -r -t get_outputs |
                jq -e 'all(.[]; .active != true or .name == "FALLBACK")' >/dev/null; then
                # Recover if the last output disappeared. Sleeping displays are still active.
                with_display_lock enable_output "$laptop" || true
            fi
        done
}

choose() {
    rofi -dmenu -no-custom -p "$1" -theme-str 'window {width: 300px;}'
}

case "${1:-}" in
    watch)
        watch_outputs
        exit
        ;;
    laptop-only)
        with_display_lock laptop_only
        exit
        ;;
esac

choice=$(printf '%s\n' "Mirror laptop" "Project workspace…" | choose "Displays") || exit 0
if ! projector_connected; then
    notice "Connect an HDMI display to continue."
    exit
fi
case "$choice" in
    "Mirror laptop")
        with_display_lock mirror_laptop || notice "Could not start mirroring."
        ;;
    "Project workspace…")
        numbers=$(swaymsg -r -t get_workspaces | jq -r '[.[] | .num | select(. >= 0)] | unique[]')
        if [[ -z $numbers ]]; then
            notice "Open a numbered workspace first."
            exit
        fi
        number=$(printf '%s\n' "$numbers" | choose "Workspace") || exit 0
        with_display_lock project_workspace "$number" || notice "Could not project workspace $number."
        ;;
esac
