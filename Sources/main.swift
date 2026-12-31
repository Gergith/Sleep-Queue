import AppKit
import AVFoundation
import SwiftUI

let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("SleepQueue")
let logURL = support.appendingPathComponent("log.txt")
let toolsURL = support.appendingPathComponent("bin")
let oldListURL = support.appendingPathComponent("sources.txt")
let libraryURL = support.appendingPathComponent("library.json")

let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
let nameAndVersion = "Sleep Queue " + appVersion

func writeLog(_ message: String) {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let line = format.string(from: Date()) + "  " + message + "\n"
    guard let data = line.data(using: .utf8) else { return }
    if let file = try? FileHandle(forWritingTo: logURL) {
        _ = try? file.seekToEnd()
        try? file.write(contentsOf: data)
        try? file.close()
    } else {
        try? data.write(to: logURL)
    }
}

/// Gives macOS the list of pieces made by `makePlaylist`. macOS then gets the pieces from YouTube itself.
final class PlaylistServer: NSObject, AVAssetResourceLoaderDelegate {
    private let playlist: Data
    init(_ text: String) { playlist = Data(text.utf8) }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        guard request.request.url?.scheme == "sleepqueue" else { return false }
        if let info = request.contentInformationRequest {
            info.contentType = "public.m3u-playlist"
            info.contentLength = Int64(playlist.count)
            info.isByteRangeAccessSupported = false
        }
        if let wanted = request.dataRequest {
            let from = min(max(Int(wanted.requestedOffset), 0), playlist.count)
            let to = wanted.requestsAllDataToEndOfResource
                ? playlist.count : min(from + wanted.requestedLength, playlist.count)
            wanted.respond(with: playlist.subdata(in: from..<to))
        }
        request.finishLoading()
        return true
    }
}

/// One video in a player of its own, so the next one can fill its buffer while this one plays.
final class Deck {
    let url: URL
    let player = AVPlayer()
    let item: AVPlayerItem
    private let server: PlaylistServer?

    init(_ stream: Stream) {
        url = stream.url
        // Some YouTube links are refused unless they come with the headers yt-dlp used.
        let options = ["AVURLAssetHTTPHeaderFieldsKey": stream.headers]
        if let text = stream.playlist {
            let server = PlaylistServer(text)
            let asset = AVURLAsset(url: URL(string: "sleepqueue://playlist/audio.m3u8")!, options: options)
            asset.resourceLoader.setDelegate(server, queue: .main)
            self.server = server
            item = AVPlayerItem(asset: asset)
        } else {
            server = nil
            item = AVPlayerItem(asset: AVURLAsset(url: stream.url, options: options))
        }
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
    }

    func open() { player.replaceCurrentItem(with: item) }

    func close() {
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}

/// Streams audio with the player built into macOS. Nothing is ever drawn.
final class SystemAudio: NSObject, AudioEngine {
    var onEnd: (() -> Void)?
    /// The volume you picked. Each video is then raised or lowered to match the others.
    var volume: Double = 0.16 { didSet { applyVolume() } }
    private var gain: Double = 1
    private var deck: Deck?
    private var nextDeck: Deck?
    private var start: Double = 0
    private var ready = false
    private var wantsToPlay = false
    private var statusWatch: NSKeyValueObservation?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(ended(_:)),
                                               name: .AVPlayerItemDidPlayToEndTime, object: nil)
    }

    var position: Double {
        guard ready, let seconds = deck?.player.currentTime().seconds, seconds.isFinite else { return start }
        return seconds
    }

    var failure: String? {
        guard let item = deck?.item, item.status == .failed else { return nil }
        return item.error?.localizedDescription ?? "unknown error"
    }

    var isWellBuffered: Bool { return deck?.item.isPlaybackLikelyToKeepUp ?? false }

    var detail: String {
        guard let deck = deck else { return "No item" }
        var parts = ["status \(deck.item.status.rawValue)"]
        if let reason = deck.player.reasonForWaitingToPlay { parts.append("waiting: \(reason.rawValue)") }
        let loaded = deck.item.loadedTimeRanges.map { $0.timeRangeValue.end.seconds }.max() ?? 0
        parts.append("loaded to \(Int(loaded.isFinite ? loaded : 0))s")
        if let bytes = deck.item.accessLog()?.events.last?.numberOfBytesTransferred { parts.append("\(bytes) bytes") }
        if let event = deck.item.errorLog()?.events.last {
            parts.append("error \(event.errorStatusCode) \(event.errorDomain) \(event.errorComment ?? "")")
        }
        return parts.joined(separator: ", ")
    }

    func prepare(_ stream: Stream) {
        nextDeck?.close()
        let deck = Deck(stream)
        deck.item.preferredForwardBufferDuration = 60
        deck.open()
        nextDeck = deck
    }

    func load(_ stream: Stream, at seconds: Double) {
        stop()
        start = seconds
        gain = evenGain(for: stream.loudness)
        let new: Deck
        if let early = nextDeck, early.url == stream.url, early.item.status != .failed {
            new = early
            nextDeck = nil
            new.item.preferredForwardBufferDuration = 0 // Back to what macOS thinks is best.
        } else {
            new = Deck(stream)
            new.open()
        }
        deck = new
        applyVolume()
        statusWatch = new.item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async { self?.becameReady(item) }
        }
    }

    private func becameReady(_ item: AVPlayerItem) {
        guard item === deck?.item, item.status == .readyToPlay, !ready else { return }
        guard start > 0 else { return begin() }
        // Without zero tolerance, macOS starts at the beginning of a piece, up to half a minute early.
        item.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            DispatchQueue.main.async {
                guard let self = self, item === self.deck?.item else { return }
                if finished { return self.begin() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.becameReady(item) }
            }
        }
    }

    private func begin() {
        ready = true
        if wantsToPlay { deck?.player.play() }
    }

    private func applyVolume() { deck?.player.volume = Float(min(1, volume * gain)) }

    /// The sound only starts once the right place is found, so you never hear the beginning first.
    func play() {
        wantsToPlay = true
        if ready { deck?.player.play() }
    }

    func pause() {
        wantsToPlay = false
        deck?.player.pause()
    }

    func stop() {
        statusWatch = nil
        ready = false
        deck?.close()
        deck = nil
    }

    @objc private func ended(_ note: Notification) {
        DispatchQueue.main.async {
            guard let item = note.object as? AVPlayerItem, item === self.deck?.item else { return }
            self.onEnd?()
        }
    }
}

/// How long ago any of these last happened. Needs no permission, and doesn't say which key it was.
private func secondsSince(_ events: [CGEventType]) -> TimeInterval {
    return events.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let audio = SystemAudio()
    private var sleepPlayer: SleepPlayer!
    private var statusItem: NSStatusItem!
    private let titleItem = NSMenuItem(title: "Ready", action: nil, keyEquivalent: "")
    private let timeItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var menuIsOpen = false
    private var clockTimer: Timer?
    private let playItem = NSMenuItem(title: "Play", action: #selector(AppDelegate.togglePlay), keyEquivalent: "")
    private let slider = NSSlider(value: 0.4, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let model = QueueModel()
    private var source: YtDlpSource!
    private var updater: Updater!
    private var isUpdating = false
    private var nextUpdateCheck = Date.distantPast
    private var idleSince = Date()
    private let updateItem = NSMenuItem(title: "Check for updates", action: #selector(AppDelegate.updateNow), keyEquivalent: "")
    private var screenGuard = ScreenGuard()
    private var isFillingLengths = false
    private var lengthsTried = Set<String>()
    private var guardTimer: Timer?
    private var escapeTimer: Timer?
    private var escapeSeen: TimeInterval = -.infinity
    private var library = Library()
    private var savedLibrary = Library()
    private var window: NSWindow?
    private var described = Set<String>()
    private var waitingLinks: [URL] = []
    private var menuIcon: NSImage?
    private var timer: Timer?
    private var awake: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let saved = Library.load(libraryURL) {
            library = saved
        } else {
            library = Library(oldList: (try? String(contentsOf: oldListURL, encoding: .utf8)) ?? "")
        }
        source = YtDlpSource(tool: toolsURL.appendingPathComponent("yt-dlp/yt-dlp_macos").path,
                             runtime: toolsURL.appendingPathComponent("deno").path,
                             channels: { [weak self] in self?.library.channels ?? [] }, log: writeLog)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        updater = Updater(tools: toolsURL, appVersion: appVersion, log: writeLog,
                          swap: { [source] change in try source!.whileIdle(change) })
        sleepPlayer = SleepPlayer(source: source, engine: audio, log: writeLog)
        sleepPlayer.restore(library.tracks, index: library.index, position: library.position)
        sleepPlayer.onChange = { [weak self] in self?.refresh() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // A template image, so macOS makes it black or white to suit the menu bar.
        let icon = NSImage(named: "MenuIcon")
            ?? NSImage(systemSymbolName: "moon.zzz", accessibilityDescription: nil)
        icon?.isTemplate = true
        icon?.accessibilityDescription = "Sleep Queue"
        menuIcon = icon
        statusItem.button?.image = icon
        buildMenu()
        buildKeyboardShortcuts()
        connectModel()

        setVolume(UserDefaults.standard.object(forKey: "volume") as? Double ?? 0.4)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screenWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        writeLog(nameAndVersion + " opened")
        refresh()
        let links = waitingLinks
        waitingLinks = []
        receive(links)
        if !updater.hasTools { getTools() }
        if UserDefaults.standard.bool(forKey: "reopenWindow") {
            UserDefaults.standard.removeObject(forKey: "reopenWindow")
            showWindow(inFront: false)
        }

        var ticks = 0
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.sleepPlayer.tick()
            self.refresh()
            self.updateIfDue()
            ticks += 1
            if ticks % 6 == 0 { self.save() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        // Counts the seconds, but only while there is something to see.
        let clockTimer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self, self.menuIsOpen || self.window?.isVisible == true else { return }
            self.showTime()
        }
        RunLoop.main.add(clockTimer, forMode: .common)
        self.clockTimer = clockTimer
    }

    func applicationWillTerminate(_ notification: Notification) {
        save()
        writeLog("Closed. Played \(clock(sleepPlayer.secondsPlayed)), recoveries \(sleepPlayer.recoveries), "
            + "skipped \(sleepPlayer.skipped)")
    }

    /// Links from the browser buttons. If one of them started the app, they wait until it is ready.
    func application(_ application: NSApplication, open urls: [URL]) {
        if sleepPlayer == nil || statusItem == nil { waitingLinks += urls } else { receive(urls) }
    }

    private func receive(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        for url in urls {
            guard let (link, next) = incomingLink(url), addLink(link, next: next) else {
                writeLog("Could not add a link from the browser")
                flash("exclamationmark.triangle.fill")
                continue
            }
            writeLog("Added from the browser: " + link)
            flash("checkmark.circle.fill")
        }
        // Go straight back to the browser, unless the queue window is open.
        if window?.isVisible != true { NSApp.hide(nil) }
    }

    /// Shows a symbol in the menu bar for two seconds.
    private func flash(_ symbol: String) {
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: model.message)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.statusItem.button?.image = self?.menuIcon
        }
    }

    @objc private func setUpBrowserButton() {
        guard let page = Bundle.main.url(forResource: "firefox-button", withExtension: "html") else { return }
        if let firefox = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.mozilla.firefox") {
            NSWorkspace.shared.open([page], withApplicationAt: firefox,
                                    configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        } else {
            NSWorkspace.shared.open(page)
        }
    }

    /// Opening the app again while it runs shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    private func save() {
        library.tracks = sleepPlayer.tracks
        library.index = sleepPlayer.index
        library.position = sleepPlayer.resumeAt
        guard library != savedLibrary else { return }
        do {
            try library.save(libraryURL)
            savedLibrary = library
        } catch {
            writeLog("Could not save the queue: " + error.localizedDescription)
        }
    }

    // MARK: Updates

    private var updatesAutomatically: Bool {
        return UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true
    }

    /// The first time the app opens, it needs yt-dlp and Deno before it can play anything.
    private func getTools() {
        model.message = "Getting yt-dlp and Deno. This takes a minute or two, the first time only."
        checkForUpdates()
        showWindow()
    }

    /// Checks once a day. The app itself is only replaced when nothing has played for ten minutes and you're
    /// not using the window, so an update never interrupts you. An open window is opened again afterwards.
    private func updateIfDue() {
        let isInUse = NSApp.isActive && secondsSince([.mouseMoved, .leftMouseDown, .scrollWheel, .keyDown]) < 600
        if model.isActive || isInUse || screenGuard.isArmed { idleSince = Date() }
        guard updatesAutomatically, !isUpdating else { return }
        if updater.readyApp != nil, Date().timeIntervalSince(idleSince) > 600 {
            installUpdate()
        } else if Date() >= nextUpdateCheck {
            checkForUpdates()
        }
    }

    private func checkForUpdates() {
        isUpdating = true
        nextUpdateCheck = Date().addingTimeInterval(86400)
        model.message = "Checking for updates…"
        model.isUpdating = true
        updater.check { [weak self] summary in
            guard let self = self else { return }
            self.isUpdating = false
            self.model.isUpdating = false
            self.model.message = summary
            self.showUpdateState()
        }
    }

    private func showUpdateState() {
        model.updateTitle = updater.readyApp.map { "Update to \($0.version) and reopen" } ?? "Check for updates"
        // The menu only mentions updates when there is one to install.
        updateItem.title = model.updateTitle
        updateItem.isHidden = updater.readyApp == nil
    }

    private func installUpdate() {
        do {
            save()
            try updater.installApp()
            UserDefaults.standard.set(window?.isVisible == true, forKey: "reopenWindow")
            writeLog("Installing the update")
            NSApp.terminate(nil)
        } catch {
            writeLog("Could not install the update: " + error.localizedDescription)
            model.message = "Could not install the update: " + error.localizedDescription
            idleSince = Date() // Try again later instead of every few seconds.
        }
    }

    @objc private func updateNow() {
        guard !isUpdating else { return }
        if updater.readyApp != nil { installUpdate() } else { checkForUpdates() }
    }

    private func setUpdatesAutomatically(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "autoUpdate")
        model.updatesAutomatically = on
    }

    // MARK: Window

    private func connectModel() {
        model.channels = library.channels
        model.videos = library.videos
        model.togglePlay = { [weak self] in self?.togglePlay() }
        model.skip = { [weak self] in self?.sleepPlayer.skip() }
        model.openInBrowser = { [weak self] in self?.openInBrowser() }
        model.openVideo = { [weak self] track in self?.openVideo(track) }
        model.openLink = { link in
            if let url = URL(string: link) { NSWorkspace.shared.open(url) }
        }
        model.copyLink = { link in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link, forType: .string)
        }
        model.play = { [weak self] place in self?.sleepPlayer.play(at: place) }
        model.remove = { [weak self] id in self?.sleepPlayer.remove(id) }
        model.move = { [weak self] from, to in self?.sleepPlayer.move(from: from, to: to) }
        model.shuffle = { [weak self] in self?.sleepPlayer.shuffleUpcoming() }
        model.rebuild = { [weak self] in self?.rebuild() }
        model.addLink = { [weak self] link in self?.addLink(link) ?? false }
        model.addVideos = { [weak self] videos, next in self?.sleepPlayer.add(videos, next: next) }
        model.keepVideo = { [weak self] video in self?.changeVideos { $0.keep(video) } }
        model.forgetVideo = { [weak self] id in self?.changeVideos { $0.forget(id) } }
        model.addChannelOf = { [weak self] video in self?.addChannel(of: video) }
        model.setMode = { [weak self] id, mode in
            self?.changeChannels { channels in
                if let place = channels.firstIndex(where: { $0.id == id }) { channels[place].mode = mode }
            }
        }
        model.removeChannel = { [weak self] id in
            self?.model.place = .queue
            self?.model.listings[id] = nil
            self?.changeChannels { channels in channels.removeAll { $0.id == id } }
        }
        model.browse = { [weak self] channel, completion in self?.source.browse(channel, completion: completion) }
        model.volumeChanged = { [weak self] value in self?.setVolume(value) }
        model.waker = waker
        model.setWaker = { [weak self] new in self?.setWaker(new) }
        model.updatesAutomatically = updatesAutomatically
        model.setUpdatesAutomatically = { [weak self] on in self?.setUpdatesAutomatically(on) }
        model.updateNow = { [weak self] in self?.updateNow() }
        model.setUpBrowser = { [weak self] in self?.setUpBrowserButton() }
        model.showLog = { [weak self] in self?.showLog() }
        model.copyLog = { [weak self] in
            let text = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
            if !text.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            self?.model.message = text.isEmpty ? "The log is empty." : "Log copied."
        }
        model.clearLog = { [weak self] in
            self?.clearLog()
            self?.model.message = "Log cleared."
        }
    }

    private func changeVideos(_ change: (inout Library) -> Void) {
        change(&library)
        model.videos = library.videos
        save()
    }

    private func addChannel(of video: Track) {
        if let link = video.channelLink { _ = addLink(link); return }
        model.message = "Finding the channel…"
        lookUp(video.id) { [weak self] found in
            guard let self = self else { return }
            guard let link = found?.channelLink, self.addLink(link) else {
                self.model.message = "Could not find the channel of that video."
                return
            }
        }
    }

    private func changeChannels(_ change: (inout [Channel]) -> Void) {
        change(&library.channels)
        model.channels = library.channels
        model.message = "Choose \u{201C}Rebuild queue from channels\u{201D} to use this now."
        save()
    }

    private func rebuild() {
        model.isRebuilding = true
        model.message = ""
        sleepPlayer.rebuild { [weak self] error in
            self?.model.isRebuilding = false
            self?.model.message = error.map { "Some videos could not be fetched: " + $0.message } ?? "Queue rebuilt."
            self?.save()
        }
    }

    private func addLink(_ link: String, next: Bool = false) -> Bool {
        if let id = videoID(link) {
            let known = library.videos.first { $0.id == id } ?? sleepPlayer.tracks.first { $0.id == id }
            let video = known ?? Track(id: id, title: "Video " + id)
            sleepPlayer.add([video], next: next)
            changeVideos { $0.keep(video) }
            model.message = next ? "Saved, and added to play next." : "Saved, and added to the end of the queue."
            lookUp(id) { [weak self] found in
                guard let found = found else { return }
                let change = { (track: inout Track) in
                    track.title = found.title
                    track.channel = found.channel
                    track.channelLink = found.channelLink
                }
                self?.sleepPlayer.update(id, change)
                self?.changeVideos { $0.update(id, change) }
            }
            fillLengths()
            save()
            return true
        }
        guard isListLink(link) else {
            model.message = "That doesn\u{2019}t look like a YouTube video, channel or playlist link."
            return false
        }
        let link = cleanListLink(link)
        if library.channels.contains(where: { $0.link.lowercased() == link.lowercased() }) {
            model.message = "You already have that one."
        } else {
            let channel = Channel(link: link, name: channelName(link))
            changeChannels { $0.append(channel) }
            describeChannels()
            model.message = "Getting the newest videos from \(channel.name)…"
            source.browse(channel) { [weak self] result in
                switch result {
                case .success(let found):
                    self?.sleepPlayer.append(Array(found.prefix(15)))
                    self?.model.message = "Added the newest videos from \(channel.name) to the end of the queue."
                case .failure(let error):
                    self?.model.message = "Could not get videos from \(channel.name): " + error.message
                }
            }
        }
        return true
    }

    /// Gets each channel's real name and picture, once.
    private func describeChannels() {
        for channel in library.channels where channel.picture == nil && !described.contains(channel.id) {
            described.insert(channel.id)
            source.describe(channel) { [weak self] name, picture in
                guard let self = self,
                      let place = self.library.channels.firstIndex(where: { $0.id == channel.id }) else { return }
                if let name = name { self.library.channels[place].name = name }
                self.library.channels[place].picture = picture
                self.model.channels = self.library.channels
                self.save()
            }
        }
    }

    /// Finds the length of videos that don't have one yet, such as those added by their link.
    /// One at a time, so it never holds up what is playing for long.
    private func fillLengths() {
        guard !isFillingLengths, updater.hasTools else { return }
        let all = sleepPlayer.tracks + library.videos
        guard let id = all.first(where: { $0.length == nil && !lengthsTried.contains($0.id) })?.id else { return }
        lengthsTried.insert(id)
        isFillingLengths = true
        let finish = { [weak self] (length: Double?) in
            guard let self = self else { return }
            self.isFillingLengths = false
            if let length = length {
                self.sleepPlayer.update(id) { $0.length = length }
                self.changeVideos { $0.update(id) { $0.length = length } }
            }
            self.fillLengths()
        }
        let known = (all + model.listings.values.joined()).first { $0.id == id && $0.length != nil }
        if let known = known { finish(known.length) } else { source.length(of: id, completion: finish) }
    }

    /// Asks YouTube for a video's title and channel.
    private func lookUp(_ id: String, completion: @escaping (Track?) -> Void) {
        var parts = URLComponents(string: "https://www.youtube.com/oembed")!
        parts.queryItems = [URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=" + id),
                            URLQueryItem(name: "format", value: "json")]
        URLSession.shared.dataTask(with: parts.url!) { data, _, _ in
            let video = data.flatMap { parseVideo(id, $0) }
            DispatchQueue.main.async { completion(video) }
        }.resume()
    }

    private func showWindow(inFront: Bool = true) {
        if window == nil {
            let new = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 520),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable],
                               backing: .buffered, defer: false)
            new.title = nameAndVersion
            new.isReleasedWhenClosed = false
            new.contentView = NSHostingView(rootView: QueueView(model: model))
            new.center()
            new.setFrameAutosaveName("Queue")
            new.delegate = self
            window = new
        }
        describeChannels()
        fillLengths()
        // While the window is open this is a normal app, so Command-Tab and the Dock can reach it.
        NSApp.setActivationPolicy(.regular)
        guard inFront else {
            window?.orderBack(nil)
            return
        }
        window?.makeKeyAndOrderFront(nil)
        // One step later, because macOS can ignore this right after the line above.
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
    }

    @objc private func openQueue() {
        model.tab = .player
        model.place = .queue
        showWindow()
    }

    @objc private func openSettings() {
        model.tab = .settings
        showWindow()
    }

    /// Closing the window goes back to only the moon icon. The sound carries on.
    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    @objc private func openInBrowser() {
        if let track = sleepPlayer.current { openVideo(track) }
    }

    /// Opens a video and pauses, so you don't hear both. The current one opens at the moment you're hearing.
    private func openVideo(_ track: Track) {
        let time = track.id == sleepPlayer.current?.id ? "&t=\(Int(sleepPlayer.position))s" : ""
        guard let url = URL(string: track.pageURL + time) else { return }
        if model.isActive { sleepPlayer.togglePlay() }
        NSWorkspace.shared.open(url)
    }

    // MARK: Menu

    /// The menu bar shown while the window is open. Copy, paste and close only work if these exist.
    private func buildKeyboardShortcuts() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        let app = NSMenu(title: "Sleep Queue")
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        app.addItem(settings)
        app.addItem(NSMenuItem(title: "Hide Sleep Queue", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        app.addItem(NSMenuItem(title: "Quit Sleep Queue", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        let window = NSMenu(title: "Window")
        window.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        window.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        let main = NSMenu()
        for menu in [app, edit, window] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        NSApp.mainMenu = main
    }

    private func buildMenu() {
        let menu = NSMenu()
        let versionItem = NSMenuItem(title: nameAndVersion, action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        menu.addItem(versionItem)
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        timeItem.isEnabled = false
        menu.addItem(timeItem)
        menu.addItem(NSMenuItem(title: "Watch on YouTube", action: #selector(openInBrowser), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Open queue…", action: #selector(openQueue), keyEquivalent: ""))
        menu.addItem(playItem)
        menu.addItem(NSMenuItem(title: "Skip", action: #selector(skip), keyEquivalent: ""))

        slider.target = self
        slider.action = #selector(sliderMoved)
        slider.frame = NSRect(x: 16, y: 4, width: 188, height: 22)
        slider.setAccessibilityLabel("Volume")
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 30))
        holder.addSubview(slider)
        let volumeItem = NSMenuItem()
        volumeItem.view = holder
        menu.addItem(volumeItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Turn screen off now", action: #selector(screenOff), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(updateItem)
        showUpdateState()
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        for item in menu.items where item.action != nil { item.target = self }
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
        showTime()
    }

    func menuDidClose(_ menu: NSMenu) { menuIsOpen = false }

    private func showTime() {
        let text = sleepPlayer.current.map { progress(sleepPlayer.position, of: $0.length) } ?? ""
        timeItem.title = text
        timeItem.isHidden = text.isEmpty
        if model.time != text { model.time = text }
    }

    private func refresh() {
        let name = sleepPlayer.current?.title ?? "video"
        switch sleepPlayer.state {
        case .stopped: titleItem.title = sleepPlayer.current == nil ? "Ready" : "Ready: \(name)"
        case .listing: titleItem.title = "Getting your channels…"
        case .loading: titleItem.title = "Loading \(name)…"
        case .playing: titleItem.title = name
        case .paused: titleItem.title = "Paused: \(name)"
        case .waiting: titleItem.title = "Problem, trying again soon"
        }
        let active = sleepPlayer.state != .stopped && sleepPlayer.state != .paused
        playItem.title = active ? "Pause" : "Play"
        if model.tracks != sleepPlayer.tracks { model.tracks = sleepPlayer.tracks }
        if model.index != sleepPlayer.index { model.index = sleepPlayer.index }
        if model.status != titleItem.title { model.status = titleItem.title }
        if model.isActive != active { model.isActive = active }
        showTime()
        keepAwake(active)
    }

    /// Keeps the Mac running but lets the screen turn off.
    private func keepAwake(_ on: Bool) {
        if on, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                          reason: "Playing sleep audio")
        } else if !on, let activity = awake {
            ProcessInfo.processInfo.endActivity(activity)
            awake = nil
        }
    }

    @objc private func togglePlay() {
        if library.channels.isEmpty && sleepPlayer.tracks.isEmpty {
            openQueue()
            model.message = "Add a channel or video first, by pasting its YouTube link here."
        } else {
            sleepPlayer.togglePlay()
        }
    }
    @objc private func skip() { sleepPlayer.skip() }

    @objc private func sliderMoved() { setVolume(slider.doubleValue) }

    private func setVolume(_ value: Double) {
        slider.doubleValue = value
        model.volume = value
        // Squared, so the quiet end of the slider is easy to adjust.
        audio.volume = value * value
        UserDefaults.standard.set(value, forKey: "volume")
    }

    private var waker: Waker {
        let saved = UserDefaults.standard
        return Waker(saved: saved.string(forKey: "waker"), oldSwitch: saved.bool(forKey: "onlyKeysWake"))
    }

    private func setWaker(_ new: Waker) {
        UserDefaults.standard.set(new.rawValue, forKey: "waker")
        model.waker = new
        if new == .anything { screenGuard.disarm() }
    }

    @objc private func screenOff() {
        if waker != .anything { screenGuard.arm() }
        if waker == .escape { watchForEscape() }
        sleepScreen()
    }

    /// macOS only tells an app that some key was pressed, not which one, so this looks at the Escape key itself
    /// until the screen is back on. It needs no permission and can't see what is typed.
    private func watchForEscape() {
        escapeTimer?.invalidate()
        escapeSeen = -.infinity
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self = self, self.screenGuard.isArmed else { return timer.invalidate() }
            if CGEventSource.keyState(.hidSystemState, key: 53) { self.escapeSeen = ProcessInfo.processInfo.systemUptime }
        }
        RunLoop.main.add(timer, forMode: .common)
        escapeTimer = timer
    }

    @objc private func screenWoke() {
        guard screenGuard.isArmed else { return }
        guardTimer?.invalidate()
        let woke = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] timer in
            guard let self = self else { return timer.invalidate() }
            let now = ProcessInfo.processInfo.systemUptime
            var mouse = secondsSince([.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel])
            var key = secondsSince([.keyDown, .flagsChanged])
            if self.waker == .escape {
                mouse = min(mouse, key)
                key = now - self.escapeSeen
            }
            let choice = self.screenGuard.choose(now: now, wake: now - woke, mouse: mouse, key: key)
            if choice == .wait { return }
            timer.invalidate()
            writeLog(String(format: "Screen woke, %@ (%@ %.0f s ago, %@ %.0f s ago)",
                            choice == .turnOff ? "turning it off again" : "leaving it on",
                            self.waker == .escape ? "mouse or other key" : "mouse", mouse,
                            self.waker == .escape ? "Escape" : "key", key))
            if choice == .turnOff { self.sleepScreen() }
        }
        RunLoop.main.add(timer, forMode: .common)
        guardTimer = timer
    }

    private func sleepScreen() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        try? process.run()
    }

    @objc private func showLog() { openInTextEdit(logURL) }
    @objc private func clearLog() {
        try? Data().write(to: logURL)
        writeLog("Log cleared")
    }
    @objc private func quit() { NSApp.terminate(nil) }

    private func openInTextEdit(_ url: URL) {
        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }
}

if runDeveloperCommand(CommandLine.arguments) { exit(0) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
