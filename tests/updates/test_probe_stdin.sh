#!/bin/bash
source "$(dirname "$0")/assert.sh"
dir="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DOTFILES="$tmp/repo" XDG_CACHE_HOME="$tmp/cache" XDG_DATA_HOME="$tmp/share"
mkdir -p "$DOTFILES/scripts" "$XDG_DATA_HOME/dotfiles-updates"
cat > "$DOTFILES/scripts/read.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
echo 2
EOF
chmod +x "$DOTFILES/scripts/read.sh"
for name in first second third; do
    printf 'name=%s\ninstalled_version=1\nversion_probe=scripts/read.sh %s\n' "$name" "$name" \
        > "$XDG_DATA_HOME/dotfiles-updates/$name"
done
source "$dir/scripts/lib-updates.sh"
rows="$(userlocal_update_rows </dev/null)"
assert_eq "$(cut -f1 <<< "$rows")" $'first\nsecond\nthird' "a probe cannot consume later manifests"
assert_summary
