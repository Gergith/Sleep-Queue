#!/bin/bash
# Draws docs/images/queue.png and settings.png on a Mac, from made-up data. GitHub runs this too, for every version.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$root/docs/images"
bash "$root/scripts/build.sh" "$work"
"$work/Sleep Queue.app/Contents/MacOS/SleepQueue" --screenshot "$root/docs/images/queue.png"
"$work/Sleep Queue.app/Contents/MacOS/SleepQueue" --screenshot-settings "$root/docs/images/settings.png"
