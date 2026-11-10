#!/bin/bash
#
# Fails on a blocking call in Sources/Lister that is not in
# scripts/main-thread-allowlist.txt, and on an entry that matches no code.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ALLOWLIST="$ROOT/scripts/main-thread-allowlist.txt"
PATTERN='contentsOfDirectory|Data\(contentsOf|String\(contentsOf|waitUntilExit|Thread\.sleep|usleep\(|[^a-zA-Z]sleep\(|DispatchQueue\.main\.sync|enumerator\(at|DispatchSemaphore|\.wait\(\)|readDataToEndOfFile'

HITS="$(mktemp)"
trap 'rm -f "$HITS"' EXIT

cd "$ROOT/Sources/Lister"
for file in *.swift; do
    case "$file" in SelfTest*) continue ;; esac
    { grep -nE "$PATTERN" "$file" || true; } | while IFS= read -r line; do
        text="${line#*:}"
        text="${text#"${text%%[![:space:]]*}"}"
        printf '%s\t%s\n' "$file" "$text"
    done
done | LC_ALL=C sort -u > "$HITS"

ENTRIES="$(grep -v '^#' "$ALLOWLIST" | grep -v '^[[:space:]]*$' | LC_ALL=C sort -u || true)"

status=0
unlisted="$(LC_ALL=C comm -23 "$HITS" <(printf '%s\n' "$ENTRIES"))"
stale="$(LC_ALL=C comm -13 "$HITS" <(printf '%s\n' "$ENTRIES"))"

if [[ -n "$unlisted" ]]; then
    echo "Blocking calls not in scripts/main-thread-allowlist.txt:" >&2
    printf '%s\n' "$unlisted" | sed 's/^/  /' >&2
    echo "Move them to a background queue, or review them and add an entry with a reason." >&2
    status=1
fi
if [[ -n "$stale" ]]; then
    echo "Allowlist entries that match no code any more:" >&2
    printf '%s\n' "$stale" | sed 's/^/  /' >&2
    status=1
fi
if [[ $status == 0 ]]; then
    echo "main-thread audit ok: $(wc -l < "$HITS" | tr -d ' ') reviewed call(s)"
fi
exit $status
