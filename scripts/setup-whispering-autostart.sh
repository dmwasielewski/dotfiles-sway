#!/bin/bash
# XDG autostart is parsed twice (desktop entry, then systemd). Use the
# installed wrapper directly, without embedding a shell in Exec.
set -euo pipefail
file="${XDG_CONFIG_HOME:-$HOME/.config}/autostart/Whispering Open.desktop"
launcher="$HOME/.local/bin/whispering-open"
# The backup must live outside autostart: systemd also started a
# "*.desktop.before-dotfiles" file left there, as a second, failing unit.
backup="${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/Whispering Open.desktop.before-dotfiles"
if [[ -f "$file.before-dotfiles" ]]; then
    mkdir -p "$(dirname "$backup")"
    mv -T --backup=numbered -- "$file.before-dotfiles" "$backup"
fi
[[ -x "$launcher" ]] || { echo "Whispering Open launcher missing" >&2; exit 1; }
mkdir -p "$(dirname "$file")"
if [[ -e "$file" || -L "$file" ]]; then
    [[ -f "$file" && ! -L "$file" ]] || { echo "Custom autostart link left intact"; exit 0; }
    grep -Eiq '^Hidden=true' "$file" && exit 0
    grep -Fq 'current-binary' "$file" || exit 0
    mkdir -p "$(dirname "$backup")"
    cp -aT --backup=numbered -- "$file" "$backup"
fi
# A generator run during validation must only see the published entry.
stage="$(mktemp -d "${XDG_CONFIG_HOME:-$HOME/.config}/.whispering.XXXXXX")"
tmp="$stage/Whispering Open.desktop"
trap 'rm -f "$tmp"; rmdir "$stage"' EXIT
if [[ -f "$file" ]]; then
    sed "s|^Exec=.*|Exec=\"$launcher\"|" "$file" > "$tmp"
else
    printf '%s\n' '[Desktop Entry]' 'Type=Application' 'Name=Whispering Open' \
        "Exec=\"$launcher\"" 'Terminal=false' 'StartupNotify=false' > "$tmp"
fi
if command -v desktop-file-validate >/dev/null; then
    desktop-file-validate "$tmp"
fi
chmod 644 "$tmp"
mv -f "$tmp" "$file"
