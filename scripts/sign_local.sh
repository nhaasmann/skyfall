#!/usr/bin/env bash
# Sign a Skyfall.app for this Mac, its dylibs first.
#
#   scripts/sign_local.sh <Skyfall.app> <identity>
#
# With the hardened runtime, as in a release. That loads only libraries of the
# app's own team, and an identity without a team, such as "Skyfall Local
# Development", has none: the model and voice dylibs would be refused. Such a
# copy gets the one exception for that, a Developer ID copy does not.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
app="${1:?the app}"
identity="${2:?the signing identity}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

entitlements="$work/Skyfall.entitlements"
cp "$root/config/Skyfall.entitlements" "$entitlements"
if [[ "$identity" != "Developer ID Application:"* ]]; then
	/usr/libexec/PlistBuddy -c "Add :com.apple.security.cs.disable-library-validation bool true" "$entitlements"
fi
sign() { codesign --force --sign "$identity" --options runtime --timestamp=none "$@"; }
for dylib in "$app"/Contents/Frameworks/*.dylib; do
	if [[ -f "$dylib" ]]; then sign "$dylib"; fi
done
sign --entitlements "$entitlements" "$app"
