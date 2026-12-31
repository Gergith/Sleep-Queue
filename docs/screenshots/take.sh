#!/bin/bash
# Draws docs/images/the pictures in docs/images on a Mac, from made-up data. GitHub runs this too, for every version.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$root/docs/images"
bash "$root/scripts/build.sh" "$work"
"$work/Sleep Queue.app/Contents/MacOS/SleepQueue" --screenshot "$root/docs/images/queue.png"
"$work/Sleep Queue.app/Contents/MacOS/SleepQueue" --screenshot-settings "$root/docs/images/settings.png"
"$work/Sleep Queue.app/Contents/MacOS/SleepQueue" --screenshot-channel "$root/docs/images/channel.png"
"$work/Sleep Queue.app/Contents/MacOS/SleepQueue" --screenshot-videos "$root/docs/images/videos.png"
