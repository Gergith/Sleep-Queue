#!/bin/bash
# The version is the newest heading in CHANGELOG.md, so the app and the changelog can't disagree.
grep -m1 -oE '^## [0-9]+\.[0-9]+\.[0-9]+' "$(dirname "$0")/../CHANGELOG.md" | cut -c4-
