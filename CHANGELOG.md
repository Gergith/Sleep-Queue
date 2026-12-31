# What's new

## 0.18.1
- The queue shows how long each video is, and the app looks up the length of videos you add by their link.
- If the next video can't be fetched early, the app tries again after 10 minutes instead of 30, and the log says why.

## 0.18.0
- The left side of the window now has the **Queue** and your **Library**. The queue is what plays. The library is what you keep.
- **Videos** keeps the single videos you add, even after they have played or left the queue.
- Click a channel to see its newest videos, add any of them, and choose how it fills the queue. This replaces "Pick videos…".
- Videos in the queue show their channel.
- Right-click a video to save it or to add its channel.
- **Watch on YouTube** is now right below the video's title and time in the menu. It was called Open in browser.

## 0.17.0
- The window has a **Settings** tab. The mouse setting, updates, Firefox buttons and the log have moved there, so the moon menu is shorter.
- The menu still shows an update when one is ready to install.
- You can choose what wakes the screen after **Turn screen off now**: the mouse or any key, any key, or only Escape.
- Updates install by themselves even if the window is open, once nothing has played for ten minutes and you're not using it. The window comes back afterwards.
- **Copy** puts the whole log on the clipboard, ready to paste.
- Command-comma opens Settings while the window is open.

## 0.16.0
- New setting in the menu: **Only keys wake the screen**. After **Turn screen off now**, a bumped mouse lights the screen only for a moment. Any key, such as Escape, turns it on properly. It's off until you choose it.
- Fixed: after reopening the app, a video could start up to half a minute early, with the elapsed time stuck until it caught up.
- Pausing remembers the exact second.

## 0.15.0
- Sleep Queue now updates itself. Once a day it looks for a new version of the app, yt-dlp and Deno. The app is only replaced when nothing has played for ten minutes and its window is closed. You can turn this off, or check yourself, from the menu.
- The app fetches yt-dlp and Deno by itself the first time it opens.
- The log shows when you pause and resume.
- Pressing Play with nothing to play now opens the window and tells you what to do.

## 0.14.0
- The menu and the window show the elapsed and full time, counting live.
- **Open in browser** jumps to the exact second.

## 0.13.0
- The menu and the log show the app's version.
- The installer closes the old version even if it won't quit by itself.

## 0.12.0
- Clicking a video in the queue highlights it. The arrow keys move the highlight and Delete removes the video.

## 0.11.0
- Right-click menus for videos and channels: open in the browser, copy the link, play now, play next and remove.

## 0.10.1
- The window title shows the version.

## 0.10.0
- Two bookmark buttons add YouTube videos, channels and playlists straight from the browser.

## 0.9.3
- The final icon: a moon, two Z's and a music note, for the app and the menu bar. Versions 0.8 to 0.9.2 were steps on the way.

## 0.7.0
- The app appears in Command-Tab and the Dock while its window is open.

## 0.6.0
- Pictures for videos and channels.

## 0.5.0
- The queue window: reorder, remove, shuffle and pick videos, and choose how each channel is used.
- The app remembers the queue and your place.
- **Open in browser** opens the video where you are listening.
- Episodes that a channel posted twice are queued once.

## 0.4.0
- The next video is made ready early, so skipping is quick.
- **Clear log** in the menu.

## 0.3.0
- All videos play at the same loudness.

## 0.2.0
- Fixed long videos that never started playing.
- yt-dlp starts faster.

## 0.1.0
- First version: plays the newest videos of two channels as audio only, with the screen off.
