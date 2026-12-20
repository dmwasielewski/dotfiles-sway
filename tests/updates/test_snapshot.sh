#!/bin/bash
# Exercise the real display and menu with mocked sources and renewable snapshots.
source "$(dirname "$0")/assert.sh"
dir="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export XDG_CACHE_HOME="$tmp/cache" XDG_STATE_HOME="$tmp/state" XDG_RUNTIME_DIR="$tmp/run"
export XDG_DATA_HOME="$tmp/share" HOME="$tmp/home" PATH="$tmp/bin:$PATH" TERM=dumb
mkdir -p "$tmp"/{bin,cache,run,state,home}
for c in podman flatpak toolbox distrobox setsid pkill swaymsg clear notify-send; do
    printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/$c"
done
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/pgrep"
cat > "$tmp/bin/rpm-ostree" <<'EOF'
#!/bin/bash
if [[ "$1" == status ]]; then
    printf '{"deployments":[{"booted":true,"version":"44.1"},{"staged":%s}],"cached-update":{"rpm-diff":{"upgraded":[[0,"kernel",["1","x86_64"],["2","x86_64"]]]}}}\n' "${STAGED:-false}"
elif [[ "$CHECK" == offline ]]; then
    echo 'error: offline'
    exit 1
elif [[ "$CHECK" == pending ]]; then
    printf 'AvailableUpdate:\n Version: 44.2\n Diff: 1 upgraded\n SecAdvisories: 1 critical\n'
else
    echo 'No upgrade available.'
fi
EOF
chmod +x "$tmp/bin/"*
snapshot="$XDG_CACHE_HOME/waybar-updates.json"
badge() { "$dir/scripts/updates-waybar.sh" --compute && cat "$snapshot"; }
out="$(badge)"
assert_contains "$out" '"class":"uptodate"' 'empty successful snapshot is neutral'
assert_contains "$out" 'Last successful check:' 'snapshot dates the successful check'
out="$(CHECK=offline badge)"
assert_contains "$out" '"class":"error"' 'a stale clean result cannot stay neutral'
assert_contains "$out" 'incomplete' 'stale result is labelled'
out="$(CHECK=pending badge)"
assert_contains "$out" '"text":"⬆ 1"' 'one package counts once'
assert_contains "$out" '"class":"warning"' 'downloads are amber'
assert_contains "$out" 'kernel  1 → 2' 'package names come from status JSON'
assert_contains "$out" 'Security: 1' 'critical advisories count toward security'
assert_contains "$out" 'Regular:  0' 'regular and security counts do not overlap'
out="$(STAGED=true badge)"
assert_contains "$out" '"class":"critical"' 'only a staged deployment requests a reboot'
echo 'flatpak' > "$XDG_STATE_HOME/updates-failed-flatpak"
out="$(badge)"
assert_contains "$out" '"class":"error"' 'failed action stays visible across checks'
out="$(flock "$XDG_CACHE_HOME/updates-operation.lock" "$dir/scripts/updates-waybar.sh")"
assert_contains "$out" '"class":"busy"' 'a running operation displays a blue busy indicator'
old="$(cat "$snapshot")"
flock "$XDG_CACHE_HOME/updates-operation.lock" "$dir/scripts/updates-waybar.sh" --compute
assert_eq "$(cat "$snapshot")" "$old" 'concurrent refresh cannot overwrite a snapshot'
out="$(timeout 2 "$dir/scripts/updates-menu.sh" <<< q)"
assert_contains "$out" 'Last update failed: flatpak' 'opening the menu reads the existing snapshot immediately'
out="$(flock "$XDG_CACHE_HOME/updates-menu.lock" "$dir/scripts/updates-menu.sh" <<< q)"
assert_contains "$out" 'already open' 'second menu cannot run'
echo '{broken' > "$snapshot"
out="$("$dir/scripts/updates-waybar.sh")"
assert_contains "$out" '"class":"busy"' 'malformed cache starts a refresh'
out="$(printf 'a < b & c' | python3 "$dir/scripts/updates-display.py" encode '⬆' error)"
assert_contains "$out" 'a &lt; b &amp; c' 'markup from upstream cannot break the tooltip'
# Verify JSON held detection independently from the preview fallback.
status='{"deployments":[{"booted":true,"version":"44.1","requested-local-packages":["demo-1.noarch"]}],"cached-update":{"version":"44.1","ref-has-new-commit":false,"rpm-diff":{"upgraded":[[1,"demo",["1","noarch"],["2","noarch"]]]}}}'
held() { python3 "$dir/scripts/updates-os-details.py" --held-only 1; }
assert_eq "$(held <<< "$status")" "demo 1 -> 2" 'exact held package recognised from structured status'
assert_eq "$(held <<< "${status/false/true}")" "" 'a new base must stay visible'
assert_eq "$(held <<< "${status/demo-1/demo-3}")" "" 'local build must match the old package exactly'
assert_summary
