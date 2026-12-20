#!/bin/bash
# A package installed from a local file is never upgraded by `rpm-ostree upgrade`,
# yet `upgrade --check` keeps counting a newer repository build of it. That was a
# permanent phantom "OS: 1 package" (rpmfusion-free-release, 2026-12).
source "$(dirname "$0")/assert.sh"
DIR="$(cd "$(dirname "$0")/../.." && pwd)"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
stub="$tmp/bin"; mkdir -p "$stub"
cat > "$stub/rpm-ostree" <<'EOS'
#!/bin/bash
case "$*" in
    "upgrade --check")   printf 'AvailableUpdate:\n%b' "$CHECK_BODY" ;;
    "upgrade --preview") printf 'Importing rpm-md...done\nAvailableUpdate:\n%b' "$PREVIEW_BODY" ;;
    "status --json")     echo '{"deployments":[{"booted":true,"staged":false,"version":"44.0","timestamp":0,"requested-local-packages":["rpmfusion-free-release-44-3.noarch"]}]}' ;;
esac
exit 0
EOS
for c in flatpak distrobox toolbox podman; do printf '#!/bin/bash\nexit 0\n' > "$stub/$c"; done
chmod +x "$stub"/*

badge() {                              # $1 = cache dir name
    mkdir -p "$tmp/$1"
    PATH="$stub:$PATH" XDG_CACHE_HOME="$tmp/$1" XDG_DATA_HOME="$tmp/share" \
        bash "$DIR/scripts/updates-waybar.sh" --compute >/dev/null 2>&1
    cat "$tmp/$1/waybar-updates.json"
}
klass() { printf '%s' "$1" | sed -n 's/.*"class":"\([^"]*\)".*/\1/p'; }

# ── only the local package differs: nothing upgrade can install ───────────
export CHECK_BODY='           Diff: 1 upgraded\n'
export PREVIEW_BODY='       Upgraded: rpmfusion-free-release 44-3 -> 44-4\n'
b="$(badge local)"
assert_eq "$(klass "$b")" "uptodate" "a local package alone is not a pending update"
assert_contains "$b" "OS: up to date" "tooltip reports the OS as current"
plain="$(python3 -c 'import json,html,sys;print(html.unescape(json.load(sys.stdin)["tooltip"]))' <<< "$b")"
assert_contains "$plain" "rpmfusion-free-release 44-3 -> 44-4" "tooltip still names the held package"

menu="$(PATH="$stub:$PATH" XDG_CACHE_HOME="$tmp/local" XDG_DATA_HOME="$tmp/share" TERM=dumb \
    bash "$DIR/scripts/updates-menu.sh" <<< 'q' 2>&1)"
assert_contains "$menu" "OS: up to date" "the menu agrees with the badge"
assert_contains "$menu" "rpmfusion-free-release 44-3 -> 44-4" "the menu names the held package"

# ── anything more than that stays visible ─────────────────────────────────
export CHECK_BODY='           Diff: 2 upgraded\n'
export PREVIEW_BODY='       Upgraded: rpmfusion-free-release 44-3 -> 44-4\n                 kernel 1-1 -> 1-2\n'
assert_contains "$(badge mixed)" "OS: 2 packages" "a real package next to it is still reported"

export CHECK_BODY='        Version: 44.1 (2026-01-01T00:00:00Z)\n           Diff: 1 upgraded\n'
export PREVIEW_BODY='        Version: 44.1 (2026-01-01T00:00:00Z)\n       Upgraded: rpmfusion-free-release 44-3 -> 44-4\n'
assert_contains "$(badge base)" "OS: 1 package" "a new base version is still reported"

export CHECK_BODY='           Diff: 1 upgraded\n'
export PREVIEW_BODY=''
assert_contains "$(badge nopreview)" "OS: 1 package" "without a preview nothing is hidden"

assert_summary
