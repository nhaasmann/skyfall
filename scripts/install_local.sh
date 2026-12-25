#!/usr/bin/env bash
# Build this checkout and install it as /Applications/Skyfall.app on this Mac.
#
#   scripts/install_local.sh [--no-open]
#
# Safe to run again after a `git pull`. Signs with the Developer ID in the
# keychain, else with a self-signed identity it creates once (macOS asks for
# the login password then), so the privacy permissions survive a rebuild.
# A copy already installed is moved to the Trash, not deleted.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
target="/Applications/Skyfall.app"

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

if ! security find-identity -v -p codesigning | grep -Eq '"(Developer ID Application:|Skyfall Local Development")'; then
	# The system's openssl: the keychain cannot read what OpenSSL 3 writes.
	PATH="/usr/bin:$PATH" "$root/scripts/setup_local_codesign.sh"
fi
"$root/scripts/fetch_runtime.sh"
"$root/scripts/build_app.sh" --release

if pgrep -xq Skyfall; then
	echo "==> closing the running copy"
	osascript -e 'tell application "Skyfall" to quit' >/dev/null 2>&1 || true
	for _ in {1..20}; do pgrep -xq Skyfall || break; sleep 0.25; done
	if pgrep -xq Skyfall; then echo "Skyfall is still running: quit it and run this again" >&2; exit 1; fi
fi
if [[ -e "$target" ]]; then
	mv "$target" "$HOME/.Trash/Skyfall $(date +%Y-%m-%d-%H%M%S).app"
	echo "==> moved the previous copy to the Trash"
fi
ditto "$root/build/Skyfall.app" "$target"
codesign --verify --strict "$target"
echo "==> installed $target"
if [[ $open_app -eq 1 ]]; then open "$target"; fi
