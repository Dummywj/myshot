#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" == "--install" ]]; then ./scripts/install-app.sh; exit; fi
[[ $# -eq 0 ]] || { echo "usage: $0 [--install]" >&2; exit 2; }
swift build --configuration release
bin_dir="$(swift build --configuration release --show-bin-path)"
staging_dir="$(mktemp -d "$PWD/.build/myshot-app.XXXXXX")"
trap 'rm -rf "$staging_dir"' EXIT
bundle="$staging_dir/myshot.app"
mkdir -p "$bundle/Contents/MacOS"
cp App/Info.plist "$bundle/Contents/Info.plist"
cp "$bin_dir/myshot" "$bundle/Contents/MacOS/myshot"
if [[ -n "${MYSHOT_SIGN_IDENTITY:-}" ]]; then
    identity="$MYSHOT_SIGN_IDENTITY"
else
    identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    identity="$(printf '%s\n' "$identities" | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -n 1)"
    if [[ -z "$identity" ]]; then
        identity="-"
        echo "No valid Apple Development signing identity found. Falling back to ad-hoc signing. Screen Recording permission may not persist across rebuilds." >&2
    fi
fi
codesign --force --sign "$identity" "$bundle"
codesign --verify --deep --strict --verbose=2 "$bundle"
mkdir -p build
rm -rf build/myshot.app
ditto "$bundle" build/myshot.app
codesign --verify --deep --strict --verbose=2 build/myshot.app
printf '%s\n' "$PWD/build/myshot.app"
