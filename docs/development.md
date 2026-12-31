# How it works

Sleep Queue is a small Swift app with no dependencies of its own. It uses two programs, kept in `~/Library/Application Support/SleepQueue/bin`: yt-dlp finds the audio, and Deno runs the JavaScript that yt-dlp needs for YouTube.

| File | What's in it |
|---|---|
| `Sources/Core.swift` | The queue, recovery, yt-dlp and everything else that doesn't need a Mac. This is what the tests cover. |
| `Sources/main.swift` | The sound player, menu and window handling |
| `Sources/QueueWindow.swift` | The window |
| `Sources/Updater.swift` | Updates for the app, yt-dlp and Deno |
| `Sources/LibraryViews.swift` | The library: saved videos and channel pages |
| `Sources/SettingsView.swift` | The Settings tab |
| `Sources/Developer.swift` | The screenshot and other commands used while developing |

## Playing the sound

- **Format.** YouTube's audio-only file (format 140) is made of thousands of fragments with an index near the start. macOS's player stalls when it opens an hours-long file like that directly. `makePlaylist` reads the index and describes the same file as an HLS playlist, which the player handles well. If that fails, the app tries format 18, then YouTube's own HLS list, and keeps whichever works.
- **Links** stop working after about six hours. A new one is fetched ten minutes before that, while the old one still plays.
- **Loudness.** YouTube measures every audio file. yt-dlp doesn't pass that on, so the app reads it from the replies yt-dlp saves with `--write-pages`, and plays everything as if it were at -22 LUFS.
- **The next video** is fetched, and its first minute buffered, once the current one has played for a minute.

## Updates

Once a day the app asks GitHub for the newest release of yt-dlp, Deno and Sleep Queue. Each download must match the checksum published beside it. A new tool must also run before it replaces the old one, so a version that has dropped your macOS leaves the working one in place.

## Changing it

```
bash install.sh                 # build and install on your Mac
bash docs/screenshots/take.sh   # draw docs/images/queue.png again
python3 scripts/make-icons.py   # draw the icons again
swiftc -swift-version 5 -o /tmp/tests Sources/Core.swift Tests/main.swift && /tmp/tests
```

The tests also run on Linux. The version number comes from the newest heading in `CHANGELOG.md`, so there is nowhere else to change it. When that heading changes on `main`, GitHub builds the app for Intel and Apple silicon and publishes a release.
