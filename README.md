<div align="center">

# Sleep Queue

**Fall asleep to YouTube on your Mac, with the screen off.**

[Download](https://github.com/Gergith/Sleep-Queue/releases/latest) · [Set up](#set-up) · [What's new](CHANGELOG.md) · [Report a problem](https://github.com/Gergith/Sleep-Queue/issues)

</div>

Do you like falling asleep to long YouTube videos? And would you rather not have a bright screen, adverts or a sudden loud video at 3 am?

Sleep Queue sits in your Mac's menu bar and plays a queue of channels and videos you choose, as sound only, all night long.

![The queue window, with made-up channels and videos](docs/images/queue.png)

- **Sound only.** It streams just the audio, about 58 MB an hour. No picture is loaded or shown.
- **Screen off.** One click turns the screen off, and the Mac stays awake until you stop.
- **Your channels, your way.** Set each one to newest first, shuffle, or only videos you pick.
- **Even volume.** Loud and quiet videos are brought to the same level.
- **Keeps going.** It recovers from dropped internet at the same spot and skips videos that won't play.
- **Remembers your place.** Open it the next night and carry on from the same second.
- **Add from your browser.** Two bookmark buttons send a YouTube video, channel or playlist to the queue.
- **Updates itself.** The app and yt-dlp stay current, and never while something is playing.

## Install

You need macOS 12 (Monterey) or newer. It has been used on a 2015 Intel MacBook Pro with macOS 12.

1. Download **SleepQueue.zip** from the [latest release](https://github.com/Gergith/Sleep-Queue/releases/latest) and open it.
2. Move **Sleep Queue** to your Applications folder.
3. The first time, right-click it, choose **Open**, then **Open** again. macOS asks because the app isn't signed with a paid Apple developer account. On macOS 15 or newer, go to **System Settings > Privacy & Security** and choose **Open Anyway** instead.
4. Give it a minute or two to fetch [yt-dlp](https://github.com/yt-dlp/yt-dlp) and [Deno](https://deno.com), which it needs to reach YouTube.

You can also build it yourself: download the source code and run `bash install.sh`. This needs Apple's free Command Line Tools.

## Set up

Click the moon in the menu bar and choose **Open queue…** Paste the link of a YouTube channel, playlist or video at the bottom, then press Play.

The window has two parts on the left. **Queue** is what plays tonight. **Library** is what you keep: single videos under **Videos**, and your channels. Click a channel to see its videos and to choose whether it adds its newest ones, a shuffle, or only the ones you pick.

![A channel in the library](docs/images/channel.png)

| In the menu | What it does |
|---|---|
| Watch on YouTube | Opens the video on YouTube at the moment you're hearing |
| Open queue… | Shows the window where you add, reorder and remove videos |
| Play, Skip and the volume slider | What you'd expect |
| Turn screen off now | Turns the screen off while the sound carries on |
| Settings… | Opens the Settings tab of the window |

| In Settings | What it does |
|---|---|
| What wakes the screen | After **Turn screen off now**: the mouse or any key, any key, or only Escape |
| Update automatically | Looks for updates once a day |
| Firefox buttons | Shows the two bookmark buttons, which should work in other browsers too |
| Log | Shows or copies what played and any problems |

![The Settings tab](docs/images/settings.png)

For the night, plug your Mac in and leave the lid open. Closing the lid puts it to sleep.

## Questions

**Does it sign in to YouTube?**
No. It never asks for an account.

**Does it save videos?**
No. It streams the sound and keeps nothing.

**Is this allowed?**
Not by YouTube. Its terms don't allow apps like this one, which play only the sound, in the background. YouTube could also block your internet address for a while. Sleep Queue is meant for personal use, and using it is your decision.

**It stopped working. What now?**
YouTube changes things now and then, and yt-dlp catches up, usually quickly. Choose **Check for updates** in Settings. If that doesn't help, choose **Copy** next to Log and open an issue with the last few lines.

**Moving the mouse turns the screen back on. Can I stop that?**
Nearly. In Settings, choose what wakes the screen: any key, or only Escape. macOS doesn't let an app block the mouse and keyboard completely, so the screen lights up for a second or two and turns off again. If the right key doesn't work, move the mouse four separate times within a minute.

**My Mac shows the lock screen. Is that a problem?**
No, the sound carries on behind it. A real logout does stop it, so turn off any setting that logs you out when you're away.

## What has been tested

It has played through two whole nights on a 2015 MacBook Pro, including replacing a YouTube link that ran out partway through a video. The queue and recovery logic is tested automatically for every version. The [testing chart](docs/testing.md) shows what nobody has tried yet.

## More

- [What's new](CHANGELOG.md)
- [How it works and how to change it](docs/development.md)

Something wrong, or an idea? [Open an issue](https://github.com/Gergith/Sleep-Queue/issues). Sleep Queue is written with the help of AI. Every version is built and tested automatically on a Mac at GitHub, and used on a real one.

## License

[AGPLv3](LICENSE). Sleep Queue is not affiliated with or endorsed by YouTube or Google. YouTube is a trademark of Google LLC.
