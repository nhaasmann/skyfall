#!/usr/bin/env bash
# Build this checkout and install it as /Applications/Skyfall.app on this Mac.
#
#   scripts/install_local.sh [--no-open]
#
# Safe to run again after a `git pull`. Signs with the Developer ID in the
# keychain, else with a self-signed identity it creates once (macOS asks for
# the login password then), so the privacy permissions survive a rebuild.
# SKYFALL_INSTALL_TO puts it somewhere else than /Applications/Skyfall.app.
# A copy already installed is moved to the Trash, not deleted.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
target="${SKYFALL_INSTALL_TO:-/Applications/Skyfall.app}"

open_app=1
case "${1:-}" in
"") ;;
--no-open) open_app=0 ;;
*) echo "usage: scripts/install_local.sh [--no-open]" >&2; exit 2 ;;
esac

[[ "$(uname -m)" == arm64 ]] || { echo "Skyfall needs an Apple silicon Mac" >&2; exit 1; }
major="$(sw_vers -productVersion | cut -d. -f1)"
[[ "$major" -ge 27 ]] || { echo "Skyfall needs macOS 27 or later, this is $(sw_vers -productVersion)" >&2; exit 1; }
xcrun --find swift >/dev/null 2>&1 || { echo "install Xcode 27 or later first" >&2; exit 1; }
# Building and the models (3.7 GB) need room.
free_gb="$(df -g / | awk 'NR==2 {print $4}')"
[[ "$free_gb" -ge 10 ]] || { echo "only $free_gb GB free, 10 GB needed" >&2; exit 1; }

# The downloads first: when one fails, nothing on this Mac has changed yet.
"$root/scripts/fetch_runtime.sh"
identities="$(security find-identity -v -p codesigning)"
if [[ "$identities" != *'"Developer ID Application:'* && "$identities" != *'"Skyfall Local Development"'* ]]; then
	# The system's openssl: the keychain cannot read what OpenSSL 3 writes.
	PATH="/usr/bin:$PATH" "$root/scripts/setup_local_codesign.sh"
fi
log="$root/build/install.log"
echo "==> building, which is quiet for some minutes (log: $log)"
if ! "$root/scripts/build_app.sh" --release >"$log" 2>&1; then
	# The compiler repeats its whole command line; only the errors help.
	echo "the build failed:" >&2
	grep -E "error: |fatal error|Stack dump|unable to|No space left" "$log" | cut -c1-400 | sort -u | head -20 >&2 || true
	echo "with $(xcodebuild -version 2>/dev/null | tr '\n' ' ')on macOS $(sw_vers -productVersion), $(df -g / | awk 'NR==2 {print $4}') GB free" >&2
	exit 1
fi

# Copied and checked beside its place, so a failure leaves the old copy there.
staged="$(dirname "$target")/.Skyfall-new-$$.app"
trap 'rm -rf "$staged"' EXIT
ditto "$root/build/Skyfall.app" "$staged"
codesign --verify --strict "$staged"

if pgrep -xq Skyfall; then
	echo "==> closing the running copy"
	osascript -e 'tell application "Skyfall" to quit' >/dev/null 2>&1 || true
	for _ in {1..20}; do pgrep -xq Skyfall || break; sleep 0.25; done
	if pgrep -xq Skyfall; then echo "Skyfall is still running: quit it and run this again" >&2; exit 1; fi
fi
previous=""
if [[ -e "$target" ]]; then
	previous="$HOME/.Trash/Skyfall $(date +%Y-%m-%d-%H%M%S).app"
	mv "$target" "$previous"
fi
if ! mv "$staged" "$target"; then
	if [[ -n "$previous" ]]; then mv "$previous" "$target"; fi
	echo "could not put the new copy in place; the previous one is back" >&2
	exit 1
fi
if [[ -n "$previous" ]]; then echo "==> moved the previous copy to the Trash"; fi
echo "==> installed $target"
if [[ $open_app -eq 1 ]]; then open "$target"; fi
