#!/bin/bash
# The ChatGPT version probe must follow the repository's own metadata index.
#
# Regression (2026-12): OpenAI switched primary.xml from gzip to zstd. The script
# only matched "primary.xml.gz", so the probe (and the installer) failed from
# that day on and the badge said "could not check" while a release was waiting.
#
# Hermetic: curl is a stub serving files from a temp directory.
source "$(dirname "$0")/assert.sh"
DIR="$(cd "$(dirname "$0")/../.." && pwd)"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
stub="$tmp/bin"; repo="$tmp/repo"; mkdir -p "$stub" "$repo/repodata"
cat > "$stub/curl" <<'EOS'
#!/bin/bash
url="${!#}"
cat "$FAKE_REPO/repodata/${url##*/repodata/}"
EOS
chmod +x "$stub/curl"

publish() {                            # $1 = gz|zst, $2 = version
    rm -f "$repo/repodata/"*
    local xml="<package><version epoch=\"0\" ver=\"$2\" rel=\"1\"/></package>"
    case "$1" in
        gz)  printf '%s\n' "$xml" | gzip -c > "$repo/repodata/abc-primary.xml.gz" ;;
        zst) printf '%s\n' "$xml" | zstd -qc > "$repo/repodata/abc-primary.xml.zst" ;;
    esac
    printf '  <location href="repodata/abc-primary.xml.%s"/>\n' "$1" > "$repo/repodata/repomd.xml"
}
probe() { PATH="$stub:$PATH" FAKE_REPO="$repo" bash "$DIR/scripts/setup-chatgpt.sh" --print-latest-version 2>&1; }

publish zst 26.2.3
assert_eq "$(probe)" "26.2.3-1" "reads zstd-compressed metadata"
publish gz 26.2.4
assert_eq "$(probe)" "26.2.4-1" "still reads gzip-compressed metadata"

assert_summary
