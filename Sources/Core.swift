import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Everything here is plain Foundation, so the overnight logic can be tested without a Mac or a network.

struct Track: Equatable, Codable, Identifiable {
    let id: String
    var title: String
    /// Added by hand, so it stays when the queue is rebuilt from the channels.
    var picked = false
    /// In seconds, once known.
    var length: Double? = nil
    /// The channel or playlist it came from, if known.
    var channel: String? = nil
    var channelLink: String? = nil
    var pageURL: String { return "https://www.youtube.com/watch?v=" + id }
    /// For example "Quiet Histories · 4:12:08", with only what is known.
    func detail(withChannel: Bool = true) -> String {
        return [withChannel ? channel : nil, length.map { progress($0, of: nil) }].compactMap { $0 }.joined(separator: " · ")
    }
    var thumbnail: URL? { return URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") }
}

/// A channel or playlist, and how its videos get into the queue.
struct Channel: Equatable, Codable, Identifiable {
    enum Mode: String, Codable, CaseIterable, Identifiable {
        case newest, shuffle, picked
        var id: String { return rawValue }
        var name: String {
            switch self {
            case .newest: return "Newest first"
            case .shuffle: return "Shuffle"
            case .picked: return "Only ones I pick"
            }
        }
    }
    let link: String
    var name: String
    var mode = Mode.newest
    var picture: String? = nil
    var id: String { return link }
}

/// Everything that is remembered between launches.
struct Library: Equatable, Codable {
    var channels: [Channel] = []
    var tracks: [Track] = []
    var index = 0
    var position: Double = 0
    /// Single videos you keep, newest first, whether or not they are queued.
    /// Missing in files from before 0.18, so it has to be optional: otherwise those can't be read at all.
    private var saved: [Track]? = []

    var videos: [Track] { return saved ?? [] }

    static func load(_ file: URL) -> Library? {
        return (try? Data(contentsOf: file)).flatMap(read)
    }

    static func read(_ data: Data) -> Library? {
        guard var library = try? JSONDecoder().decode(Library.self, from: data) else { return nil }
        // Until 0.18, the videos you picked only existed in the queue.
        if library.saved == nil { library.saved = library.tracks.filter { $0.picked } }
        return library
    }

    mutating func keep(_ video: Track) {
        guard !videos.contains(where: { $0.id == video.id }) else { return }
        var video = video
        video.picked = true
        saved = [video] + videos
    }

    mutating func forget(_ id: String) { saved = videos.filter { $0.id != id } }

    mutating func update(_ id: String, _ change: (inout Track) -> Void) {
        guard let place = videos.firstIndex(where: { $0.id == id }) else { return }
        change(&saved![place])
    }

    func save(_ file: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: file, options: .atomic)
    }

    /// Reads the plain list of links that versions before 0.5 used.
    init(oldList text: String) {
        for line in sourceLines(text) {
            if let id = videoID(line) {
                let video = Track(id: id, title: "Video " + id, picked: true)
                tracks.append(video)
                keep(video)
            } else {
                channels.append(Channel(link: line, name: channelName(line)))
            }
        }
    }

    init() {}
}

/// The ways to get sound out of YouTube, in the order they are tried.
enum Method: Int, CaseIterable {
    /// The audio-only file, described to macOS as a list of short pieces (see `makePlaylist`).
    case pieces
    /// YouTube's ordinary small video file. Only its sound is used.
    case smallVideo
    /// YouTube's own piece list, if it offers one.
    case youtubeList

    var name: String {
        switch self {
        case .pieces: return "audio only"
        case .smallVideo: return "small video file"
        case .youtubeList: return "YouTube's own stream list"
        }
    }

    var format: String {
        switch self {
        case .pieces: return "ba[ext=m4a][protocol^=http]"
        case .smallVideo: return "18/b[ext=mp4][protocol^=http]"
        case .youtubeList: return "ba[protocol*=m3u8]/wb[protocol*=m3u8]"
        }
    }

    var next: Method { return Method(rawValue: (rawValue + 1) % Method.allCases.count)! }
}

struct Stream {
    let url: URL
    /// When set, macOS plays this list of pieces instead of opening `url` itself.
    var playlist: String? = nil
    let headers: [String: String]
    let title: String?
    let duration: Double?
    let expires: Date?
    /// YouTube's own measurement of how loud this audio is overall, in LUFS. Quieter is more negative.
    var loudness: Double? = nil
}

/// Every video is played as if it had this loudness. It is close to a typical Majuular video.
let targetLoudness = -22.0

/// How much to multiply the volume by so all videos sound equally loud. Unmeasured videos are left alone.
func evenGain(for loudness: Double?) -> Double {
    guard let loudness = loudness else { return 1 }
    // Limited to 12 dB each way, so a wrong measurement can't make a sudden loud video.
    let change = min(max(targetLoudness - loudness, -12), 12)
    return pow(10, change / 20)
}

struct SourceError: Error {
    let message: String
    /// True when the internet looks down. The player then keeps its place instead of skipping.
    let isNetwork: Bool

    init(_ message: String) {
        self.message = message
        let text = message.lowercased()
        let signs = ["failed to resolve", "getaddrinfo", "nodename nor servname", "network is unreachable",
                     "network is down", "no route to host", "timed out", "connection reset", "connection refused",
                     "appears to be offline", "connection was lost", "hostname could not be found"]
        isNetwork = signs.contains { text.contains($0) }
    }
}

protocol TrackSource: AnyObject {
    /// Builds a queue from the channels, mixing in the videos picked by hand.
    func list(keeping picked: [Track], completion: @escaping ([Track], SourceError?) -> Void)
    func resolve(_ track: Track, method: Method, completion: @escaping (Result<Stream, SourceError>) -> Void)
}

protocol AudioEngine: AnyObject {
    var position: Double { get }
    var failure: String? { get }
    /// What the player is doing, for the log.
    var detail: String { get }
    /// True when playback should keep going without a pause for loading.
    var isWellBuffered: Bool { get }
    var onEnd: (() -> Void)? { get set }
    /// Starts filling a buffer for a stream that will probably be loaded next.
    func prepare(_ stream: Stream)
    func load(_ stream: Stream, at seconds: Double)
    func play()
    func pause()
    func stop()
}

/// Plays tracks one after another and recovers by itself. Use it from one thread only.
final class SleepPlayer {
    enum State: Equatable { case stopped, listing, loading, playing, paused, waiting }

    private(set) var state: State = .stopped
    private(set) var tracks: [Track] = []
    private(set) var index = 0
    private(set) var secondsPlayed: Double = 0
    private(set) var skipped = 0
    private(set) var recoveries = 0
    private(set) var method = Method.pieces
    var onChange: (() -> Void)?

    static let stallLimit: TimeInterval = 45
    static let triesPerTrack = 3
    static let refreshBeforeExpiry: TimeInterval = 600

    private let source: TrackSource
    private let engine: AudioEngine
    private let now: () -> Date
    private let log: (String) -> Void

    private var generation = 0
    private var stream: Stream?
    private(set) var resumeAt: Double = 0
    private var lastMoved = Date.distantPast
    private var steadyFor: Double = 0
    private var tries = 0
    private var failuresInARow = 0
    private var waitUntil = Date.distantPast
    private var afterWait: (() -> Void)?
    private var nextRefresh = Date.distantFuture
    private var lastHeartbeat = Date.distantPast
    /// The next video, fetched early so skipping is quick.
    private var prepared: (id: String, stream: Stream)?
    private var preparing: String?
    private var nextPrepare = Date.distantPast

    init(source: TrackSource, engine: AudioEngine, now: @escaping () -> Date = { Date() },
         log: @escaping (String) -> Void) {
        self.source = source
        self.engine = engine
        self.now = now
        self.log = log
        engine.onEnd = { [weak self] in self?.reachedEnd() }
    }

    /// Where the current video is right now, in seconds.
    var position: Double {
        let position = engine.position
        return state == .playing && (position > resumeAt || isSlightlyEarly(position)) ? position : resumeAt
    }

    /// The sound can start a little before the place it was asked for. Much earlier means it lost the place.
    private func isSlightlyEarly(_ position: Double) -> Bool {
        return position > 0 && position < resumeAt && resumeAt - position < 60
    }

    var current: Track? { return tracks.indices.contains(index) ? tracks[index] : nil }

    // MARK: Controls

    func togglePlay() {
        switch state {
        case .stopped:
            if current != nil { lastHeartbeat = now(); loadCurrent() } else { start() }
        case .paused:
            if stream != nil {
                lastMoved = now()
                lastHeartbeat = now()
                log("Resumed at \(clock(resumeAt))")
                set(.playing)
                engine.play()
            } else if current != nil {
                loadCurrent()
            } else {
                start()
            }
        case .listing, .loading, .waiting, .playing:
            if state != .playing { generation += 1; stream = nil; engine.stop() }
            if state == .playing {
                let place = position
                secondsPlayed += max(0, place - resumeAt)
                resumeAt = place
            }
            engine.pause()
            log("Paused at \(clock(resumeAt))")
            set(.paused)
        }
    }

    func skip() {
        guard !tracks.isEmpty else { return }
        log("Skipped by you")
        tries = 0
        advance()
    }

    /// Puts back the queue from last time, without starting it.
    func restore(_ saved: [Track], index: Int, position: Double) {
        guard state == .stopped, !saved.isEmpty else { return }
        tracks = saved
        self.index = saved.indices.contains(index) ? index : 0
        resumeAt = self.index == index ? max(0, position) : 0
        onChange?()
    }

    func play(at place: Int) {
        guard tracks.indices.contains(place) else { return }
        index = place
        resumeAt = 0
        tries = 0
        loadCurrent()
    }

    /// Adds videos you picked at the end, or right after the current one. Videos already queued are moved.
    func add(_ new: [Track], next: Bool = false) {
        let playing = current?.id
        let chosen = new.filter { $0.id != playing }.map { track -> Track in
            var track = track
            track.picked = true
            return track
        }
        let ids = Set(chosen.map { $0.id })
        tracks.removeAll { ids.contains($0.id) }
        index = tracks.firstIndex { $0.id == playing } ?? 0
        tracks.insert(contentsOf: chosen, at: next && !tracks.isEmpty ? index + 1 : tracks.count)
        if new.contains(where: { $0.id == playing }) { tracks[index].picked = true }
        onChange?()
    }

    /// Adds a new channel's videos at the end, leaving everything already queued where it is.
    func append(_ new: [Track]) {
        let ids = Set(tracks.map { $0.id }), titles = Set(tracks.map { $0.title })
        tracks += new.filter { !ids.contains($0.id) && !titles.contains($0.title) }
        onChange?()
    }

    func update(_ id: String, _ change: (inout Track) -> Void) {
        guard let place = tracks.firstIndex(where: { $0.id == id }) else { return }
        change(&tracks[place])
        onChange?()
    }

    func remove(_ id: String) {
        guard let place = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks.remove(at: place)
        if place < index { index -= 1 }
        if place == index { currentRemoved(at: place) }
        onChange?()
    }

    private func currentRemoved(at place: Int) {
        let wasActive = state != .paused && state != .stopped
        generation += 1
        stream = nil
        afterWait = nil
        resumeAt = 0
        tries = 0
        engine.stop()
        index = tracks.indices.contains(place) ? place : 0
        if tracks.isEmpty {
            set(.stopped)
        } else if wasActive {
            loadCurrent()
        }
    }

    /// Moves a video so that it sits before the one now at `target`.
    func move(from: Int, to target: Int) {
        guard tracks.indices.contains(from), target >= 0, target <= tracks.count else { return }
        let playing = current?.id
        let track = tracks.remove(at: from)
        tracks.insert(track, at: target > from ? target - 1 : target)
        index = tracks.firstIndex { $0.id == playing } ?? 0
        onChange?()
    }

    func shuffleUpcoming() {
        guard index + 1 < tracks.count else { return }
        tracks = Array(tracks[...index]) + tracks[(index + 1)...].shuffled()
        onChange?()
    }

    /// Gets the channels' videos again without interrupting the current one.
    func rebuild(completion: @escaping (SourceError?) -> Void) {
        source.list(keeping: tracks.filter { $0.picked }) { [weak self] found, error in
            guard let self = self else { return }
            if !found.isEmpty {
                let first = self.state == .stopped && self.resumeAt == 0 ? nil : self.current
                self.tracks = (first.map { [$0] } ?? []) + found.filter { $0.id != first?.id }
                self.index = 0
                self.log("Queue rebuilt with \(self.tracks.count) videos")
                self.onChange?()
            }
            completion(error)
        }
    }

    /// Call every few seconds.
    func tick() {
        let time = now()
        switch state {
        case .playing:
            watchPlayback(time)
        case .waiting:
            if time >= waitUntil, let action = afterWait {
                afterWait = nil
                action()
            }
        default:
            break
        }
    }

    // MARK: Queue

    private func start() {
        generation += 1
        let mine = generation
        lastHeartbeat = now()
        stream = nil
        engine.stop()
        set(.listing)
        source.list(keeping: tracks.filter { $0.picked }) { [weak self] found, error in
            guard let self = self, self.generation == mine else { return }
            let canRepeat = !self.tracks.isEmpty && error?.isNetwork != true
            if found.isEmpty, canRepeat { self.log("No new list, so playing the same queue again") }
            let found = found.isEmpty && canRepeat ? self.tracks : found
            if found.isEmpty {
                self.log("Could not get any videos: " + (error?.message ?? "the list is empty"))
                self.failuresInARow += 1
                self.wait { [weak self] in self?.start() }
                return
            }
            self.log("Queue has \(found.count) videos")
            self.tracks = found
            self.index = 0
            self.tries = 0
            self.resumeAt = 0
            self.loadCurrent()
        }
    }

    private func advance() {
        resumeAt = 0
        stream = nil
        if index + 1 < tracks.count {
            index += 1
            loadCurrent()
        } else {
            log("End of the queue. Starting again.")
            start()
        }
    }

    private func loadCurrent() {
        guard let track = current else { return }
        generation += 1
        let mine = generation
        stream = nil
        engine.stop()
        if let early = prepared, early.id == track.id, resumeAt == 0, tries == 0, isFresh(early.stream) {
            prepared = nil
            begin(early.stream, at: 0)
            log("Playing \(current?.title ?? track.id), which was ready early")
            return
        }
        set(.loading)
        // If this video is already being fetched early, finishPreparing starts it.
        if preparing == track.id, resumeAt == 0, tries == 0 { return }
        source.resolve(track, method: method) { [weak self] result in
            guard let self = self, self.generation == mine else { return }
            switch result {
            case .success(let stream):
                self.begin(stream, at: self.resumeAt)
                self.log("Playing \(self.current?.title ?? track.id) from \(clock(self.resumeAt)) (\(self.method.name), "
                    + (stream.loudness.map { String(format: "loudness %.1f)", $0) } ?? "loudness unknown)"))
            case .failure(let error):
                self.failed(error)
            }
        }
    }

    private func begin(_ new: Stream, at seconds: Double) {
        stream = new
        if let title = new.title { tracks[index].title = title }
        if let length = new.duration { tracks[index].length = length }
        resumeAt = seconds
        steadyFor = 0
        lastMoved = now()
        if let expires = new.expires {
            // Never sooner than 15 minutes, so an odd expiry time can't cause constant reloading.
            nextRefresh = max(expires.addingTimeInterval(-SleepPlayer.refreshBeforeExpiry),
                              now().addingTimeInterval(900))
        } else {
            nextRefresh = Date.distantFuture
        }
        set(.playing)
        engine.load(new, at: seconds)
        engine.play()
    }

    // MARK: Getting the next video ready

    private func isFresh(_ stream: Stream) -> Bool {
        guard let expires = stream.expires else { return true }
        return expires.timeIntervalSince(now()) > 3600
    }

    private func prepareNext(_ time: Date) {
        guard preparing == nil, time >= nextPrepare, tracks.indices.contains(index + 1) else { return }
        let next = tracks[index + 1]
        if let early = prepared, early.id == next.id, isFresh(early.stream) { return }
        prepared = nil
        preparing = next.id
        source.resolve(next, method: method) { [weak self] result in
            self?.finishPreparing(next, result)
        }
    }

    private func finishPreparing(_ track: Track, _ result: Result<Stream, SourceError>) {
        preparing = nil
        let isWanted = state == .loading && current?.id == track.id && resumeAt == 0 && tries == 0
        switch result {
        case .success(let stream):
            prepared = (track.id, stream)
            if isWanted {
                loadCurrent()
            } else if tracks.indices.contains(index + 1), tracks[index + 1].id == track.id {
                engine.prepare(stream)
            }
        case .failure(let error):
            nextPrepare = now().addingTimeInterval(600)
            log("Could not get the next video ready yet: " + error.message)
            // The video on now is not affected. If this one is really broken, it gets skipped when its turn comes.
            if isWanted { failed(error) }
        }
    }

    // MARK: Watching playback

    private func watchPlayback(_ time: Date) {
        if let problem = engine.failure {
            failed(SourceError("Playback stopped: " + problem + ". " + engine.detail))
            return
        }
        let position = engine.position
        if isSlightlyEarly(position) {
            resumeAt = position
            lastMoved = time
        }
        let moved = position - resumeAt
        if moved > 0 {
            secondsPlayed += moved
            steadyFor += moved
            resumeAt = position
            lastMoved = time
            // Only once this video is clearly fine, so the next one never competes with it.
            if steadyFor >= 60, engine.isWellBuffered { prepareNext(time) }
            if steadyFor > 30, steadyFor - moved <= 30 {
                log("Sound is playing (\(method.name))")
                tries = 0
                failuresInARow = 0
            }
        } else if time.timeIntervalSince(lastMoved) > SleepPlayer.stallLimit {
            failed(SourceError("Sound stalled. " + engine.detail))
            return
        }
        if let length = stream?.duration, length > 0, position >= length - 0.5 {
            reachedEnd()
            return
        }
        if time >= nextRefresh { refreshLink(time) }
        if time.timeIntervalSince(lastHeartbeat) >= 1800 {
            lastHeartbeat = time
            log("Still playing. Total so far \(clock(secondsPlayed)), recoveries \(recoveries), skipped \(skipped)")
        }
    }

    /// YouTube's links stop working after about six hours. Get a new one while the old one still plays.
    private func refreshLink(_ time: Date) {
        guard let track = current else { return }
        nextRefresh = time.addingTimeInterval(120)
        let mine = generation
        source.resolve(track, method: method) { [weak self] result in
            guard let self = self, self.generation == mine, self.stream != nil else { return }
            switch result {
            case .success(let fresh):
                let wasPaused = self.state == .paused
                self.begin(fresh, at: max(self.engine.position, self.resumeAt))
                if wasPaused { self.engine.pause(); self.set(.paused) }
                self.log("Renewed the link at \(clock(self.resumeAt))")
            case .failure(let error):
                self.log("Could not renew the link yet: " + error.message)
            }
        }
    }

    private func reachedEnd() {
        guard state == .playing else { return }
        let position = max(engine.position, resumeAt)
        if let length = stream?.duration, position < length - 30 {
            resumeAt = position
            failed(SourceError("Sound ended early at \(clock(position)) of \(clock(length))"))
            return
        }
        log("Finished \(current?.title ?? "video")")
        tries = 0
        advance()
    }

    private func failed(_ error: SourceError) {
        generation += 1
        stream = nil
        engine.stop()
        failuresInARow += 1
        if error.isNetwork {
            log("Internet problem, keeping my place at \(clock(resumeAt)): " + error.message)
            wait { [weak self] in self?.recover() }
            return
        }
        tries += 1
        // A stream that played for a while and then broke gets the same method again.
        if steadyFor <= 30 { method = method.next }
        steadyFor = 0
        if tries < SleepPlayer.triesPerTrack {
            log("Problem \(tries) at \(clock(resumeAt)), trying again: " + error.message)
            wait { [weak self] in self?.recover() }
        } else {
            log("Skipping \(current?.title ?? "video"): " + error.message)
            skipped += 1
            tries = 0
            wait { [weak self] in self?.advance() }
        }
    }

    private func recover() {
        recoveries += 1
        loadCurrent()
    }

    /// Waits 5 seconds after the first failure in a row, then longer each time, up to 2 minutes.
    private func wait(then action: @escaping () -> Void) {
        let step = min(max(failuresInARow - 1, 0), 5)
        waitUntil = now().addingTimeInterval(min(120, 5 * pow(2, Double(step))))
        afterWait = action
        set(.waiting)
    }

    private func set(_ new: State) {
        state = new
        onChange?()
    }
}

/// For example "2:22:10 / 4:37:31", or "3:05 / 12:40" for a video under an hour.
func progress(_ position: Double, of length: Double?) -> String {
    let long = max(position, length ?? 0) >= 3600
    func text(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        return long ? clock(seconds) : String(format: "%d:%02d", total / 60, total % 60)
    }
    return text(position) + (length.map { " / " + text($0) } ?? "")
}

func clock(_ seconds: Double) -> String {
    let total = Int(max(0, seconds))
    return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
}

// MARK: yt-dlp

/// Gets video lists and direct audio links from yt-dlp. It never downloads a video.
final class YtDlpSource: TrackSource {
    private let tool: String
    private let runtime: String
    private let channels: () -> [Channel]
    private let perChannel: Int
    private let log: (String) -> Void
    // Concurrent, so fetching the next video early never holds up the one you want now.
    private let queue = DispatchQueue(label: "yt-dlp", attributes: .concurrent)

    init(tool: String, runtime: String, channels: @escaping () -> [Channel], perChannel: Int = 15,
         log: @escaping (String) -> Void) {
        self.tool = tool
        self.runtime = runtime
        self.channels = channels
        self.perChannel = perChannel
        self.log = log
    }

    /// Runs `change` once nothing is using yt-dlp, and holds new requests until it is done.
    func whileIdle(_ change: () throws -> Void) throws {
        try queue.sync(flags: .barrier) { try change() }
    }

    func list(keeping picked: [Track], completion: @escaping ([Track], SourceError?) -> Void) {
        let wanted = channels().filter { $0.mode != .picked }
        queue.async {
            var lists: [[Track]] = picked.isEmpty ? [] : [picked]
            var lastError: SourceError?
            for channel in wanted {
                let shuffle = channel.mode == .shuffle
                switch self.videos(channel, limit: shuffle ? 200 : self.perChannel) {
                case .success(let found):
                    lists.append(shuffle ? Array(found.shuffled().prefix(self.perChannel)) : found)
                case .failure(let error):
                    lastError = error
                    DispatchQueue.main.async { self.log("Could not list \(channel.name): " + error.message) }
                }
            }
            let tracks = interleave(lists)
            DispatchQueue.main.async { completion(tracks, lastError) }
        }
    }

    /// The newest videos of one channel, for picking by hand.
    func browse(_ channel: Channel, completion: @escaping (Result<[Track], SourceError>) -> Void) {
        queue.async {
            let result = self.videos(channel, limit: 100)
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// How long a video is, in seconds.
    func length(of id: String, completion: @escaping (Double?) -> Void) {
        queue.async {
            let result = self.run(["--no-playlist", "--ignore-no-formats-error", "--print", "duration",
                                   "https://www.youtube.com/watch?v=" + id])
            let text = (try? result.get()).map { String(decoding: $0, as: UTF8.self) } ?? ""
            let length = Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
            DispatchQueue.main.async { completion(length) }
        }
    }

    /// The channel's real name and picture.
    func describe(_ channel: Channel, completion: @escaping (String?, String?) -> Void) {
        queue.async {
            let result = self.run(["--flat-playlist", "--playlist-end", "1", "-J", listingURL(channel.link)])
            guard case .success(let data) = result else { return }
            let (name, picture) = parseChannel(data)
            DispatchQueue.main.async { completion(name, picture) }
        }
    }

    private func videos(_ channel: Channel, limit: Int) -> Result<[Track], SourceError> {
        return run(["--flat-playlist", "--playlist-end", String(limit), "-J", listingURL(channel.link)]).map { data in
            parseListing(data).map { track in
                var track = track
                track.channel = channel.name
                track.channelLink = channel.link
                return track
            }
        }
    }

    func resolve(_ track: Track, method: Method, completion: @escaping (Result<Stream, SourceError>) -> Void) {
        queue.async {
            // --write-pages puts YouTube's replies in the temporary folder. The loudness is only found there.
            var replies: [Data] = []
            var result = self.run(["--no-playlist", "--write-pages", "-f", method.format, "-J", track.pageURL]) {
                replies = playerReplies(in: $0)
            }.flatMap(parseStream).map { stream -> Stream in
                var measured = stream
                measured.loudness = findLoudness(of: stream.url, in: replies)
                return measured
            }
            if method == .pieces { result = result.flatMap(self.addPlaylist) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Reads the index at the start of the audio file and turns it into a list of pieces.
    private func addPlaylist(_ stream: Stream) -> Result<Stream, SourceError> {
        var request = URLRequest(url: stream.url, timeoutInterval: 30)
        for (name, value) in stream.headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("bytes=0-524287", forHTTPHeaderField: "Range")
        let done = DispatchSemaphore(value: 0)
        var answer: Result<Data, SourceError> = .failure(SourceError("The audio server timed out"))
        URLSession.shared.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error = error {
                answer = .failure(SourceError(error.localizedDescription))
            } else if status == 206, let data = data {
                answer = .success(data)
            } else {
                answer = .failure(SourceError("The audio server answered \(status)"))
            }
            done.signal()
        }.resume()
        done.wait()
        return answer.flatMap { data in
            guard let playlist = makePlaylist(start: data, link: stream.url.absoluteString) else {
                return .failure(SourceError("Could not read the audio file's index"))
            }
            var ready = stream
            ready.playlist = playlist
            return .success(ready)
        }
    }

    private func run(_ arguments: [String], inspect: (URL) -> Void = { _ in }) -> Result<Data, SourceError> {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sleepqueue-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            // Output goes to files, not pipes, so a stuck helper process can never freeze the player.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let outURL = folder.appendingPathComponent("out")
            let errURL = folder.appendingPathComponent("err")
            _ = FileManager.default.createFile(atPath: outURL.path, contents: nil)
            _ = FileManager.default.createFile(atPath: errURL.path, contents: nil)
            let out = try FileHandle(forWritingTo: outURL)
            let err = try FileHandle(forWritingTo: errURL)
            defer { try? out.close(); try? err.close() }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = ["--ignore-config", "--no-warnings", "--socket-timeout", "20",
                                 "--js-runtimes", "deno:" + runtime] + arguments
            process.currentDirectoryURL = folder
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = out
            process.standardError = err
            let done = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in done.signal() }
            try process.run()
            if done.wait(timeout: .now() + 120) == .timedOut {
                process.terminate()
                return .failure(SourceError("yt-dlp timed out"))
            }
            inspect(folder)
            if process.terminationStatus == 0 { return .success(try Data(contentsOf: outURL)) }
            let message = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
            let last = message.split(separator: "\n").last.map(String.init) ?? "yt-dlp failed"
            return .failure(SourceError(last))
        } catch {
            return .failure(SourceError("Could not run yt-dlp: \(error.localizedDescription)"))
        }
    }
}

// MARK: Parsing

func sourceLines(_ text: String) -> [String] {
    return text.split(whereSeparator: { $0.isNewline })
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { $0.hasPrefix("https://") }
}

func videoID(_ link: String) -> String? {
    guard let parts = URLComponents(string: link), let host = parts.host else { return nil }
    let pieces = parts.path.split(separator: "/").map(String.init)
    if host == "youtu.be" { return pieces.first }
    guard host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
    if parts.path == "/watch" { return parts.queryItems?.first { $0.name == "v" }?.value }
    if pieces.count == 2, pieces[0] == "shorts" || pieces[0] == "live" { return pieces[1] }
    return nil
}

/// Whether a link can be added as a channel or playlist.
func isListLink(_ link: String) -> Bool {
    guard let parts = URLComponents(string: link), let host = parts.host,
          host == "youtube.com" || host.hasSuffix(".youtube.com") else { return false }
    return listingURL(link) != link || parts.path == "/playlist" || parts.path.hasPrefix("/@")
}

/// The same channel or playlist can have many addresses, such as its Shorts tab. This picks one for each.
func cleanListLink(_ link: String) -> String {
    guard isListLink(link), let parts = URLComponents(string: link) else { return link }
    let base = "https://www.youtube.com/"
    if parts.path == "/playlist", let list = parts.queryItems?.first(where: { $0.name == "list" })?.value {
        return base + "playlist?list=" + list
    }
    let pieces = parts.path.split(separator: "/").map(String.init)
    if let handle = pieces.first, handle.hasPrefix("@") { return base + handle }
    return base + pieces.joined(separator: "/")
}

/// Reads links such as sleepqueue://add?url=... from the browser buttons. Any website can open these, so the
/// caller must still check that the address inside is a YouTube one.
func incomingLink(_ url: URL) -> (link: String, next: Bool)? {
    guard url.scheme == "sleepqueue", url.host == "add",
          let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
          let link = items.first(where: { $0.name == "url" })?.value, link.hasPrefix("https://") else { return nil }
    return (link, items.contains { $0.name == "next" && $0.value == "1" })
}

func channelName(_ link: String) -> String {
    let pieces = (URLComponents(string: link)?.path ?? "").split(separator: "/").map(String.init)
    if let handle = pieces.first(where: { $0.hasPrefix("@") }) { return String(handle.dropFirst()) }
    return pieces.first == "playlist" ? "Playlist" : pieces.last ?? link
}

/// A bare channel link lists tabs, not videos, so point it at the Videos tab.
func listingURL(_ link: String) -> String {
    guard let parts = URLComponents(string: link) else { return link }
    let pieces = parts.path.split(separator: "/").map(String.init)
    let isHandle = pieces.count == 1 && pieces[0].hasPrefix("@")
    let isChannel = pieces.count == 2 && ["channel", "c", "user"].contains(pieces[0])
    guard isHandle || isChannel else { return link }
    return "https://www.youtube.com/" + pieces.joined(separator: "/") + "/videos"
}

func parseListing(_ data: Data) -> [Track] {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let entries = root["entries"] as? [Any] else { return [] }
    return entries.compactMap { entry in
        guard let item = entry as? [String: Any], let id = item["id"] as? String else { return nil }
        if let live = item["live_status"] as? String, live == "is_live" || live == "is_upcoming" { return nil }
        return Track(id: id, title: item["title"] as? String ?? id,
                     length: (item["duration"] as? NSNumber)?.doubleValue)
    }
}

func parseChannel(_ data: Data) -> (name: String?, picture: String?) {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return (nil, nil) }
    let pictures = root["thumbnails"] as? [[String: Any]] ?? []
    guard let avatar = pictures.first(where: { $0["id"] as? String == "avatar_uncropped" })?["url"] as? String else {
        // Playlists have no picture of their own, and their title says more than who made them.
        return (root["title"] as? String, nil)
    }
    // The ending sets the size. "s0" is the original, which can be huge.
    let small = avatar.hasSuffix("=s0") ? String(avatar.dropLast(3)) + "=s88" : avatar
    return (root["channel"] as? String, small)
}

func parseStream(_ data: Data) -> Result<Stream, SourceError> {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let link = root["url"] as? String, let url = URL(string: link) else {
        return .failure(SourceError("yt-dlp gave no audio link"))
    }
    if let live = root["live_status"] as? String, live == "is_live" || live == "is_upcoming" {
        return .failure(SourceError("This is a live stream"))
    }
    return .success(Stream(url: url,
                           headers: root["http_headers"] as? [String: String] ?? [:],
                           title: root["title"] as? String,
                           duration: (root["duration"] as? NSNumber)?.doubleValue,
                           expires: expiry(of: link)))
}

func expiry(of link: String) -> Date? {
    var text = URLComponents(string: link)?.queryItems?.first { $0.name == "expire" }?.value
    if text == nil, let range = link.range(of: "/expire/") {
        text = String(link[range.upperBound...].prefix { $0.isNumber })
    }
    guard let value = text, let seconds = Double(value) else { return nil }
    return Date(timeIntervalSince1970: seconds)
}

/// First video of each channel, then the second of each, and so on, without repeats.
/// Some channels post the same video twice, so a repeated title counts as a repeat too.
func interleave(_ lists: [[Track]]) -> [Track] {
    var seen = Set<String>(), titles = Set<String>()
    var result: [Track] = []
    for row in 0..<(lists.map { $0.count }.max() ?? 0) {
        for list in lists where row < list.count {
            let track = list[row]
            guard !seen.contains(track.id), track.picked || !titles.contains(track.title) else { continue }
            seen.insert(track.id)
            titles.insert(track.title)
            result.append(track)
        }
    }
    return result
}

// MARK: Pieces

/// YouTube's audio files are made of thousands of small fragments, with an index ("sidx") near the start.
/// macOS struggles to open hours-long files like that directly, but it plays the same fragments well from
/// an HLS playlist, so this turns the index into one. The audio itself is not changed or saved.
func makePlaylist(start data: Data, link: String, pieceLength: Double = 30) -> String? {
    let bytes = [UInt8](data)
    func number(_ offset: Int, _ size: Int) -> Int? {
        guard offset >= 0, offset + size <= bytes.count else { return nil }
        return bytes[offset..<(offset + size)].reduce(0) { ($0 << 8) | Int($1) }
    }

    var box = 0
    var setupEnd: Int?
    while let size = number(box, 4), size >= 8, box + 8 <= bytes.count {
        let kind = String(decoding: bytes[(box + 4)..<(box + 8)], as: UTF8.self)
        if kind == "moov" { setupEnd = box + size }
        if kind == "sidx" { break }
        box += size
    }
    guard let setup = setupEnd, let sidxSize = number(box, 4), box + sidxSize <= bytes.count,
          bytes.count > box + 32, bytes[(box + 4)..<(box + 8)].elementsEqual(Array("sidx".utf8)),
          let scale = number(box + 16, 4), scale > 0 else { return nil }
    let wide = bytes[box + 8] != 0
    var at = box + 20 + (wide ? 8 : 4)
    guard let firstOffset = number(at, wide ? 8 : 4) else { return nil }
    at += (wide ? 8 : 4) + 2
    guard let count = number(at, 2), count > 0 else { return nil }
    at += 2

    var position = box + sidxSize + firstOffset
    var pieces: [(offset: Int, size: Int, seconds: Double)] = []
    for _ in 0..<count {
        guard let sizeField = number(at, 4), let length = number(at + 4, 4),
              sizeField & 0x8000_0000 == 0 else { return nil }
        let seconds = Double(length) / Double(scale)
        if let last = pieces.last, last.seconds + seconds <= pieceLength {
            pieces[pieces.count - 1].size += sizeField
            pieces[pieces.count - 1].seconds += seconds
        } else {
            pieces.append((position, sizeField, seconds))
        }
        position += sizeField
        at += 12
    }

    let longest = Int((pieces.map { $0.seconds }.max() ?? pieceLength).rounded(.up))
    var lines = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(longest)", "#EXT-X-MEDIA-SEQUENCE:0",
                 "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-MAP:URI=\"\(link)\",BYTERANGE=\"\(setup)@0\""]
    for piece in pieces {
        lines.append(String(format: "#EXTINF:%.5f,", piece.seconds))
        lines.append("#EXT-X-BYTERANGE:\(piece.size)@\(piece.offset)")
        lines.append(link)
    }
    lines.append("#EXT-X-ENDLIST")
    return lines.joined(separator: "\n") + "\n"
}

// MARK: Loudness

func playerReplies(in folder: URL) -> [Data] {
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    return files.filter { $0.pathExtension == "dump" && $0.lastPathComponent.contains("youtubei_v1_player") }
        .compactMap { try? Data(contentsOf: $0) }
}

/// Finds the entry for exactly this audio file (same format and version), because one video can have several
/// audio tracks at very different levels. Falls back to the video's overall loudness.
func findLoudness(of link: URL, in replies: [Data]) -> Double? {
    let query = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
    let itag = query.first { $0.name == "itag" }?.value
    let version = query.first { $0.name == "lmt" }?.value
    var overall: Double?
    for data in replies {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
        let streaming = root["streamingData"] as? [String: Any]
        for format in streaming?["adaptiveFormats"] as? [[String: Any]] ?? [] {
            if let number = format["itag"] as? NSNumber, number.stringValue == itag,
               let modified = format["lastModified"] as? String, modified == version,
               let value = format["trackAbsoluteLoudnessLkfs"] as? NSNumber {
                return value.doubleValue
            }
        }
        let config = (root["playerConfig"] as? [String: Any])?["audioConfig"] as? [String: Any]
        if let value = config?["perceptualLoudnessDb"] as? NSNumber { overall = value.doubleValue }
    }
    return overall
}

// MARK: Updates

struct Release: Equatable {
    let version: String
    let files: URL
}

/// GitHub sends ".../releases/latest" on to ".../releases/tag/v1.2.0", which names the newest release.
/// A project without releases ends up somewhere else.
func release(at page: URL) -> Release? {
    let parts = page.pathComponents
    guard page.scheme == "https", page.host == "github.com", parts.count == 6,
          parts[3] == "releases", parts[4] == "tag",
          let files = URL(string: "https://github.com/\(parts[1])/\(parts[2])/releases/download/\(parts[5])/") else { return nil }
    return Release(version: parts[5].hasPrefix("v") ? String(parts[5].dropFirst()) : parts[5], files: files)
}

/// Compares number by number, so 0.10.1 is newer than 0.9.3.
func isNewer(_ new: String, than old: String) -> Bool {
    let a = new.split(separator: ".").map { Int($0) ?? 0 }, b = old.split(separator: ".").map { Int($0) ?? 0 }
    for place in 0..<max(a.count, b.count) {
        let left = place < a.count ? a[place] : 0, right = place < b.count ? b[place] : 0
        if left != right { return left > right }
    }
    return false
}

/// Finds one file's checksum in a list with lines like "abc123  name.zip".
func findChecksum(of name: String, in list: String) -> String? {
    for line in list.split(whereSeparator: { $0.isNewline }) {
        let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        if parts.count == 2, parts[1] == name || parts[1] == "*" + name { return parts[0].lowercased() }
    }
    return nil
}

// MARK: Only keys wake the screen

/// What turns the screen back on after "Turn screen off now".
enum Waker: String, CaseIterable, Identifiable {
    case anything, keys, escape
    var id: String { return rawValue }

    var name: String {
        switch self {
        case .anything: return "Mouse or any key"
        case .keys: return "Any key"
        case .escape: return "Only Escape"
        }
    }

    /// From the saved settings. Version 0.16 only had a switch for keys.
    init(saved: String?, oldSwitch: Bool) {
        self = saved.flatMap { Waker(rawValue: $0) } ?? (oldSwitch ? .keys : .anything)
    }
}

/// Decides what to do after the screen lights up. macOS doesn't let an app stop the mouse from
/// waking the screen, so when the wrong thing did it, the screen is turned off again.
struct ScreenGuard {
    enum Choice { case wait, turnOff, leaveOn }

    /// Set when the app turns the screen off, until the right key or, for example, the lid wakes it.
    private(set) var isArmed = false
    private var mouseWakes: [TimeInterval] = []

    mutating func arm() {
        isArmed = true
        mouseWakes = []
    }

    mutating func disarm() { isArmed = false }

    /// Ask a few times a second after a wake. `now` only has to count up in seconds.
    /// The other times are how many seconds ago each thing happened: `key` is a key that may wake the screen,
    /// and `mouse` is anything that may not, which includes the other keys if only Escape may.
    mutating func choose(now: TimeInterval, wake: TimeInterval, mouse: TimeInterval, key: TimeInterval) -> Choice {
        guard isArmed else { return .leaveOn }
        // The event that wakes the screen comes up to a few seconds before the screen is on.
        let start = wake + 3
        if key <= start { return stayOn() }
        if mouse > start { return wake < 1 ? .wait : stayOn() } // The lid or the charger, for example.
        if mouse < 1 { return .wait } // Still moving, so it would only light up again.
        mouseWakes = mouseWakes.filter { now - $0 < 60 } + [now]
        // The way out if keys go unnoticed: the fourth time within a minute, the screen stays on.
        return mouseWakes.count > 3 ? stayOn() : .turnOff
    }

    private mutating func stayOn() -> Choice {
        isArmed = false
        return .leaveOn
    }
}

/// Reads YouTube's short description of one video.
func parseVideo(_ id: String, _ data: Data) -> Track? {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let title = root["title"] as? String else { return nil }
    return Track(id: id, title: title, channel: root["author_name"] as? String, channelLink: root["author_url"] as? String)
}
