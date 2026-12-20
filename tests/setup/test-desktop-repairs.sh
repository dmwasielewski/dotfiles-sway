#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" XDG_CONFIG_HOME="$tmp/.config"
mkdir -p "$HOME/.local/bin" "$XDG_CONFIG_HOME/autostart"
ln -s /bin/true "$HOME/.local/bin/whispering-open"
file="$XDG_CONFIG_HOME/autostart/Whispering Open.desktop"
printf '%s\n' '[Desktop Entry]' 'Name=Whispering Open' 'Type=Application' 'Exec=sh -c current-binary' > "$file"
scripts/setup-whispering-autostart.sh
grep -Fqx "Exec=\"$HOME/.local/bin/whispering-open\"" "$file"
backup="$XDG_CONFIG_HOME/dotfiles/Whispering Open.desktop.before-dotfiles"
grep -Fq current-binary "$backup"
# systemd starts whatever lies in the autostart folder, backups included.
[[ "$(ls -A "$XDG_CONFIG_HOME/autostart")" == "Whispering Open.desktop" ]]
# A backup left there by the first version of the repair is moved out.
mv "$backup" "$file.before-dotfiles"
scripts/setup-whispering-autostart.sh
[[ ! -e "$file.before-dotfiles" ]]
grep -Fq current-binary "$backup"
scripts/setup-whispering-autostart.sh
printf 'Hidden=true\n' >> "$file"
scripts/setup-whispering-autostart.sh
grep -q Hidden=true "$file"
python3 -B - <<'PY'
import runpy
m=runpy.run_path('scripts/repair-composefs.py')
row='UUID=abc / btrfs subvol=root,compress=zstd:1,x-systemd.device-timeout=0,ro 0 0\n'
orig='# text\n'+row+'UUID=abc /home btrfs defaults 0 0\n'
new=m['candidate'](orig,'abc')
assert new==orig.replace(row,m['PREFIX']+row)
for other in [new,orig+row,orig.replace('UUID=abc','UUID=xyz'),orig.replace(',ro',',rw'),orig.replace('ro 0','ro,nodev 0')]:
    assert m['candidate'](other,'abc') is None
print('Desktop repair fixtures passed')
PY
