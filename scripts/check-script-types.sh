#!/bin/zsh
# Type-checks the scripting declarations (lister.d.ts) against the JavaScript
# checks and examples, the way VS Code would check a Scripts folder.
# Needs Node (npx fetches TypeScript on first use).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/build/Lister.app/Contents/MacOS/Lister"
[[ -x "$BIN" ]] || "$ROOT/build.sh" >/dev/null

dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
"$BIN" --write-script-types "$dir"
cp "$ROOT"/scripts/ui-checks/*.js "$dir/"
for dts in "$ROOT"/scripts/ui-checks/*.d.ts(N); do cp "$dts" "$dir/"; done
for example in "$ROOT"/docs/script-examples/*.js(N); do cp "$example" "$dir/"; done

if npx --yes -p typescript@5 tsc -p "$dir/jsconfig.json"; then
    echo "script types check"
else
    echo "FAIL script types" >&2
    exit 1
fi
