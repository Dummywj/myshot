#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh
bundle_id="io.github.dummywj.myshot"
source_app="$PWD/build/myshot.app"
install_dir="$HOME/Applications"
destination="$install_dir/myshot.app"
mkdir -p "$install_dir"
osascript -e "tell application id \"$bundle_id\" to quit" >/dev/null 2>&1 || true
quit_running_myshot() {
    local pattern="$1"
    for _ in {1..40}; do
        pgrep -f "$pattern" >/dev/null 2>&1 || return 0
        sleep 0.1
    done
    pkill -TERM -f "$pattern" >/dev/null 2>&1 || true
    for _ in {1..30}; do
        pgrep -f "$pattern" >/dev/null 2>&1 || return 0
        sleep 0.1
    done
    pkill -KILL -f "$pattern" >/dev/null 2>&1 || true
}
quit_running_myshot "^$destination/Contents/MacOS/myshot$"
quit_running_myshot "^$source_app/Contents/MacOS/myshot$"
lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
signing_summary() {
    codesign -dvv "$1" 2>&1 | awk -F= '/^(Authority|Signature|TeamIdentifier)=/{print}' | sort
}
old_sig=""
if [[ -e "$destination" ]]; then
    old_sig="$(signing_summary "$destination" || true)"
fi
new_sig="$(signing_summary "$source_app" || true)"

staging="$install_dir/.myshot.app.staging.$$"
backup="$install_dir/.myshot.app.previous.$$"
replaced=0
cleanup() {
    rm -rf "$staging"
    if [[ "$replaced" -eq 0 && -e "$backup" && ! -e "$destination" ]]; then
        mv "$backup" "$destination"
    else
        rm -rf "$backup"
    fi
}
trap cleanup EXIT
rm -rf "$staging" "$backup"
ditto "$source_app" "$staging"
codesign --verify --deep --strict "$staging"
if [[ -e "$destination" ]]; then mv "$destination" "$backup"; fi
mv "$staging" "$destination"
replaced=1
rm -rf "$backup"
if [[ -x "$lsregister" ]]; then
    "$lsregister" -u "$source_app" >/dev/null 2>&1 || true
fi
rm -rf "$source_app"
if [[ -x "$lsregister" ]]; then
    "$lsregister" -f "$destination" >/dev/null 2>&1 || true
fi
if [[ -n "$old_sig" && "$old_sig" != "$new_sig" ]]; then
    echo "Signing identity changed; resetting stale Screen Recording TCC entry for $bundle_id..." >&2
    tccutil reset ScreenCapture "$bundle_id" >/dev/null 2>&1 || true
fi
codesign --verify --deep --strict "$destination"
open -a "$destination"
for _ in {1..30}; do
    if pgrep -f "^$destination/Contents/MacOS/myshot$" >/dev/null 2>&1; then
        printf 'Installed and launched: %s\n' "$destination"
        exit 0
    fi
    sleep 0.1
done
echo "Warning: $destination did not appear in running processes within timeout." >&2
exit 1
