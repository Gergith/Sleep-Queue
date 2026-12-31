#!/bin/bash
# Builds Sleep Queue on this Mac and puts it in the Applications folder inside your home folder.
# The app fetches yt-dlp and Deno by itself the first time it opens.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app="$HOME/Applications/Sleep Queue.app"

if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install || true
  echo "macOS is asking to install Apple's Command Line Tools. Accept, wait for it to finish, then run this again."
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$HOME/Applications"
echo "Building the app..."
bash "$here/scripts/build.sh" "$work"

osascript -e 'if application id "io.github.gergith.sleepqueue" is running then tell application id "io.github.gergith.sleepqueue" to quit' >/dev/null 2>&1 || true
# Give it a few seconds to save and close. If it is still open, stop it, or the old version would keep running.
for _ in 1 2 3 4 5; do
  pgrep -x SleepQueue >/dev/null || break
  sleep 1
done
pkill -x SleepQueue || true

rm -rf "$app"
mv "$work/Sleep Queue.app" "$app"
open "$app"
echo "Done. Look for the moon icon in the menu bar and choose Play."
