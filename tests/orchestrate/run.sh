#!/bin/bash
# Run every tests/orchestrate/test_*.sh; exit nonzero if any fails.
set -uo pipefail
cd "$(dirname "$0")"
# lib-install.sh derives state from HOME when sourced. Never let a test
# overwrite the real installation phase or inspect its completion markers.
root="$(mktemp -d)" || exit 1
trap 'rm -rf "$root"' EXIT
unset DOTFILES_LOG_FILE DOTFILES_LOG_ACTIVE
fail=0
for t in test_*.sh; do
    echo "== $t =="
    mkdir -p "$root/$t"
    if HOME="$root/$t" bash "$t"; then :; else fail=1; fi
done
[[ "$fail" -eq 0 ]] && echo "ALL TESTS PASSED" || echo "SOME TESTS FAILED"
exit "$fail"
