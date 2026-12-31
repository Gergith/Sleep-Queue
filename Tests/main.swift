import Foundation

// Simulates whole nights in a moment, with a pretend clock, player and YouTube.
// Build with: swiftc -o /tmp/sleeptests Sources/Core.swift Tests/main.swift

var clockNow = Date(timeIntervalSince1970: 1_800_000_000)
var checks = 0, problems = 0
func expect(_ ok: Bool, _ what: String) {
    checks += 1
    if !ok { problems += 1 }
    print((ok ? "ok    " : "FAIL  ") + what)
}

final class FakeEngine: AudioEngine {
    var position: Double = 0
    var failure: String?
    var detail: String { return "fake" }
    var onEnd: (() -> Void)?
    var running = false, stalled = false, loads = 0
    var stream: Stream?
    func load(_ s: Stream, at seconds: Double) { stream = s; position = seconds; failure = nil; stalled = false; loads += 1 }
    var preparedStreams = 0, isWellBuffered = true
    func prepare(_ s: Stream) { preparedStreams += 1 }
    func play() { running = true }
    func pause() { running = false }
    func stop() { running = false; stream = nil; position = 0; failure = nil }
    func advance(_ seconds: Double) {
        guard running, !stalled, let s = stream else { return }
        if let e = s.expires, clockNow >= e { failure = "403"; return }
        position = min(position + seconds, s.duration ?? .infinity)
        if position == s.duration { onEnd?() }
    }
}

final class FakeSource: TrackSource {
    var tracks: [Track] = []
    var length: Double = 3600
    var broken = Set<String>()
    var offline = false
    var works: Method? = nil
    var resolved: [String] = []
    var hold = false, held: [() -> Void] = []
    func list(keeping picked: [Track], completion: @escaping ([Track], SourceError?) -> Void) {
        offline ? completion([], SourceError("getaddrinfo failed")) : completion(tracks, nil)
    }
    func resolve(_ t: Track, method: Method, completion: @escaping (Result<Stream, SourceError>) -> Void) {
        resolved.append(t.id)
        if hold { held.append { self.hold = false; self.resolve(t, method: method, completion: completion) }; return }
        if offline { completion(.failure(SourceError("Failed to resolve host"))); return }
        if broken.contains(t.id) { completion(.failure(SourceError("Video unavailable"))); return }
        if let works = works, works != method { completion(.failure(SourceError("no such format"))); return }
        completion(.success(Stream(url: URL(string: "https://example.com/a")!, headers: [:], title: t.id,
                                   duration: length, expires: clockNow.addingTimeInterval(21600))))
    }
}

func setup(_ ids: [String], length: Double = 3600) -> (SleepPlayer, FakeEngine, FakeSource) {
    let e = FakeEngine(), s = FakeSource()
    s.tracks = ids.map { Track(id: $0, title: $0) }
    s.length = length
    return (SleepPlayer(source: s, engine: e, now: { clockNow }, log: { _ in }), e, s)
}
func run(_ p: SleepPlayer, _ e: FakeEngine, hours: Double, each: ((Double) -> Void)? = nil) {
    for step in 0..<Int(hours * 720) {
        each?(Double(step) / 720)
        clockNow.addTimeInterval(5); e.advance(5); p.tick()
    }
}

do {
    let (p, e, _) = setup(["a", "b", "c"])
    p.togglePlay(); run(p, e, hours: 12)
    expect(p.secondsPlayed > 11.9 * 3600, "12 hours of one-hour videos play back to back, looping")
    expect(p.recoveries == 0 && p.skipped == 0, "a normal night needs no recoveries")
}
do {
    let (p, e, _) = setup(["long"], length: 20 * 3600)
    p.togglePlay(); run(p, e, hours: 13)
    expect(p.secondsPlayed > 12.9 * 3600 && p.recoveries == 0, "a very long video outlives YouTube's six-hour links")
    expect(e.loads == 3, "links are renewed twice in 13 hours, not constantly")
}
do {
    let (p, e, s) = setup(["a", "bad", "c"]); s.broken = ["bad"]
    p.togglePlay(); run(p, e, hours: 2)
    expect(p.skipped == 1 && p.current?.id == "c", "a removed video is skipped")
    expect(s.resolved.filter { $0 == "bad" }.count >= 3, "it is tried at least three times first")
}
do {
    let (p, e, s) = setup(["a", "b"], length: 5 * 3600)
    p.togglePlay()
    run(p, e, hours: 3) { h in
        if h == 1 { s.offline = true; e.stalled = true }
        if h == 2 { s.offline = false }
    }
    expect(p.current?.id == "a" && p.skipped == 0, "an hour without internet does not lose the video")
    expect(e.position > 1.7 * 3600 && e.position < 2.1 * 3600, "it carries on from the same place")
}
do {
    let (p, e, _) = setup(["a"], length: 5 * 3600)
    p.togglePlay(); run(p, e, hours: 1); e.stalled = true; run(p, e, hours: 0.1)
    expect(p.recoveries == 1 && e.position > 3600, "a stall is noticed and recovered")
}
do {
    let (p, e, s) = setup(["a", "b", "c"]); s.works = .smallVideo
    p.togglePlay(); run(p, e, hours: 2.5)
    expect(p.skipped == 0 && p.method == .smallVideo && p.recoveries == 1, "a method that works is found once and then kept")
}
do {
    let (p, e, s) = setup(["a"]); s.offline = true
    p.togglePlay(); run(p, e, hours: 0.5); s.offline = false; run(p, e, hours: 0.5)
    expect(p.state == .playing, "it starts by itself when the internet comes back")
}
do {
    let (p, e, _) = setup(["a", "b"], length: 5 * 3600)
    p.togglePlay(); run(p, e, hours: 1); p.togglePlay(); let at = e.position
    run(p, e, hours: 7); expect(p.state == .paused && e.position == at, "pause stays paused")
    p.togglePlay(); run(p, e, hours: 0.5)
    expect(p.state == .playing && e.position > at && p.current?.id == "a", "play works after a pause longer than the link lasts")
    p.skip(); expect(p.current?.id == "b" && p.state == .playing, "skip goes to the next video")
}

do {
    let (p, e, s) = setup(["a", "b", "c"], length: 7 * 3600)
    p.togglePlay(); run(p, e, hours: 50.0 / 3600)
    expect(s.resolved == ["a"], "nothing is fetched early in a video's first minute")
    e.isWellBuffered = false; run(p, e, hours: 0.05)
    expect(s.resolved == ["a"], "nor while the current video is short of buffer")
    e.isWellBuffered = true; run(p, e, hours: 0.05)
    expect(s.resolved == ["a", "b"] && e.preparedStreams == 1, "the next video is fetched once while the first plays")
    p.skip()
    expect(p.state == .playing && p.current?.id == "b" && s.resolved == ["a", "b"], "skip then starts at once, with no new request")
    s.hold = true; run(p, e, hours: 0.02); p.skip()
    expect(p.state == .loading && s.resolved == ["a", "b", "c"], "skipping while it is being fetched waits for that fetch")
    s.held.removeFirst()()
    expect(p.state == .playing && p.current?.id == "c", "and plays it when it arrives")
}
do {
    let (p, e, s) = setup(["a", "b"], length: 6.9 * 3600)
    p.togglePlay(); run(p, e, hours: 6.8)
    let fetches = s.resolved.filter { $0 == "b" }.count
    run(p, e, hours: 1)
    expect(fetches == 2 && p.current?.id == "b" && p.recoveries == 0, "an early link that gets old is replaced before it is needed")
}

do {
    expect(Waker(saved: nil, oldSwitch: true) == .keys && Waker(saved: nil, oldSwitch: false) == .anything
           && Waker(saved: "escape", oldSwitch: true) == .escape, "the old mouse setting carries over")
    var screen = ScreenGuard()
    expect(screen.choose(now: 0, wake: 0.2, mouse: 0.1, key: 900) == .leaveOn, "the mouse wakes the screen when the setting is off")
    screen.arm()
    expect(screen.choose(now: 100, wake: 0.2, mouse: 0.1, key: 900) == .wait
           && screen.choose(now: 101.2, wake: 1.4, mouse: 1.2, key: 901) == .turnOff && screen.isArmed,
           "a bumped mouse turns the screen on only for a moment")
    expect(screen.choose(now: 110, wake: 0.2, mouse: 9, key: 0.6) == .leaveOn && !screen.isArmed, "a key wakes the screen")
    screen.arm()
    expect(screen.choose(now: 200, wake: 1, mouse: 0.2, key: 0.1) == .leaveOn, "a key wins while the mouse is moving")
    screen.arm()
    expect(screen.choose(now: 300, wake: 0.2, mouse: 900, key: 900) == .wait
           && screen.choose(now: 301, wake: 1.2, mouse: 901, key: 901) == .leaveOn, "opening the lid leaves the screen on")
    screen.arm()
    let quick = [400.0, 405, 410, 415].map { screen.choose(now: $0, wake: 2, mouse: 1.5, key: 900) }
    expect(quick == [.turnOff, .turnOff, .turnOff, .leaveOn], "moving the mouse four times in a minute gets the screen back")
    screen.arm()
    let slow = [500.0, 600, 700, 800, 900].map { screen.choose(now: $0, wake: 2, mouse: 1.5, key: 900) }
    expect(slow.allSatisfy { $0 == .turnOff }, "bumps spread over the night never keep the screen on")
}
expect(videoID("https://www.youtube.com/watch?v=abc&t=5") == "abc" && videoID("https://youtu.be/xyz") == "xyz"
       && videoID("https://www.youtube.com/@Majuular") == nil, "video links are recognised")
expect(listingURL("https://www.youtube.com/@Majuular") == "https://www.youtube.com/@Majuular/videos"
       && listingURL("https://www.youtube.com/playlist?list=PL1") == "https://www.youtube.com/playlist?list=PL1",
       "channel links point at the Videos tab and playlists are left alone")
expect(expiry(of: "https://x.googlevideo.com/videoplayback?expire=100&a=1")?.timeIntervalSince1970 == 100
       && expiry(of: "https://m.googlevideo.com/a/expire/200/b")?.timeIntervalSince1970 == 200, "link expiry is read")
let a = Track(id: "1", title: "A"), b = Track(id: "2", title: "B"), c = Track(id: "3", title: "C")
expect(interleave([[a, b], [c, a]]) == [a, c, b], "channels alternate without repeats")
expect(interleave([[a, Track(id: "4", title: "A")]]) == [a], "a video posted twice is queued once")
expect(isListLink("https://www.youtube.com/@X") && isListLink("https://youtube.com/playlist?list=1")
       && !isListLink("https://example.com/@X") && !isListLink("https://www.youtube.com/"), "only channel and playlist links count as channels")
do {
    let (p, e, s) = setup(["n"])
    p.restore([a, b, c], index: 1, position: 500)
    expect(p.state == .stopped && s.resolved.isEmpty, "last night's queue comes back without starting")
    p.togglePlay(); run(p, e, hours: 0.05)
    expect(p.current == Track(id: "2", title: "2", length: 3600) && p.position == e.position && e.position > 600 && e.position < 720, "play carries on from the saved place")
    p.move(from: 2, to: 0); expect(p.tracks.map { $0.id } == ["3", "1", "2"] && p.index == 2 && p.state == .playing, "moving a video up keeps the current one playing")
    p.move(from: 0, to: 3); expect(p.tracks.map { $0.id } == ["1", "2", "3"] && p.index == 1, "moving a video to the end works")
    p.remove("1"); expect(p.index == 0 && p.current?.id == "2" && p.state == .playing, "removing an earlier video changes nothing you hear")
    p.add([Track(id: "9", title: "Nine")], next: true)
    expect(p.tracks.map { $0.id } == ["2", "9", "3"] && p.tracks[1].picked, "a picked video can go next")
    p.remove("2"); expect(p.current?.id == "9" && p.state == .playing, "removing the current video plays the next")
    p.shuffleUpcoming(); expect(p.current?.id == "9" && p.tracks.count == 2, "shuffle leaves the current video alone")
    p.play(at: 1); expect(p.index == 1 && p.state == .playing, "any video can be played directly")
    p.rebuild { _ in }; expect(p.tracks.map { $0.id } == ["3", "n"] && p.state == .playing, "a rebuild keeps the current video playing")
    p.append([Track(id: "n", title: "again"), Track(id: "m", title: "M")])
    expect(p.tracks.map { $0.id } == ["3", "n", "m"] && !p.tracks[2].picked && p.current?.id == "3", "a new channel's videos go at the end without repeats")
    p.remove("3"); p.remove("n"); p.remove("m"); expect(p.state == .stopped && p.tracks.isEmpty, "the queue can be emptied")
    p.add([a]); expect(p.current?.id == "1", "and filled again")
}
do {
    let (p, e, _) = setup([])
    p.add([a, b]); p.togglePlay(); run(p, e, hours: 3)
    expect(p.secondsPlayed > 2.9 * 3600 && p.tracks.count == 2, "a queue of only picked videos repeats")
}
do {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let old = #"{"channels":[],"index":1,"position":5,"tracks":[{"id":"a","title":"A","picked":true},{"id":"b","title":"B","picked":false}]}"#
    var kept = Library.read(Data(old.utf8))
    expect(kept?.tracks.count == 2 && kept?.position == 5 && kept?.videos.map { $0.id } == ["a"], "a queue saved by an older version is read, and its picked videos are kept")
    kept?.forget("a"); kept?.keep(Track(id: "c", title: "C")); kept?.keep(Track(id: "c", title: "C"))
    kept?.update("c") { $0.title = "New" }
    let again = kept.flatMap { try? JSONEncoder().encode($0) }.flatMap(Library.read)
    expect(again == kept && again?.videos.map { $0.title } == ["New"] && again?.tracks.count == 2, "saved videos are separate from the queue")
    let page = parseVideo("x", Data(#"{"title":"T","author_name":"N","author_url":"https://www.youtube.com/@n"}"#.utf8))
    expect(page?.title == "T" && page?.channel == "N" && page?.channelLink == "https://www.youtube.com/@n", "a video's channel is read")
    var library = Library(oldList: "# x\nhttps://www.youtube.com/@Majuular\nhttps://youtu.be/v1\n")
    expect(library.channels.map { $0.name } == ["Majuular"] && library.tracks.map { $0.id } == ["v1"], "the old channel list is carried over")
    library.channels[0].mode = .shuffle; library.position = 12
    try! library.save(file)
    expect(Library.load(file) == library, "everything is saved and read back")
    try! FileManager.default.removeItem(at: file)
}

if CommandLine.arguments.count > 2 { // An audio file with an index, and where to write its playlist.
    let file = CommandLine.arguments[1]
    let head = try! Data(contentsOf: URL(fileURLWithPath: file)).prefix(524288)
    let text = makePlaylist(start: Data(head), link: "http://127.0.0.1:8765/" + URL(fileURLWithPath: file).lastPathComponent)
    expect(text != nil, "the index of a real fragmented file is read")
    try! (text ?? "").write(toFile: CommandLine.arguments[2], atomically: true, encoding: .utf8)
}
expect(makePlaylist(start: Data([0, 0, 0, 8, 1, 2, 3, 4]), link: "x") == nil, "a file without an index is refused, not crashed on")

expect(evenGain(for: nil) == 1 && evenGain(for: -22) == 1, "unmeasured and typical videos keep your volume")
expect(abs(-13.8 + 20 * log10(evenGain(for: -13.8)) + 22) < 0.001 && evenGain(for: -60) < 4, "loud videos drop to the target and boosts are limited")
if CommandLine.arguments.count > 3 { // A folder of saved YouTube replies.
    let replies = playerReplies(in: URL(fileURLWithPath: CommandLine.arguments[3]))
    func level(_ query: String) -> Double? { return findLoudness(of: URL(string: "https://x/v?" + query)!, in: replies) }
    expect(level("itag=140&lmt=1789994854373922") == -13.79, "real reply: the English track is measured")
    expect(level("itag=18&lmt=1") == -13.79, "real reply: other formats use the overall loudness")
}

let page = Data("""
{"channel":"Majuular","title":"Majuular - Videos","thumbnails":[{"id":"0","url":"https://x/b=w1"},{"id":"avatar_uncropped","url":"https://x/a=s0"}]}
""".utf8)
expect(parseChannel(page).name == "Majuular" && parseChannel(page).picture == "https://x/a=s88", "a channel's name and small picture are read")
expect(parseChannel(Data("{\"title\":\"Mix\",\"channel\":\"Z\"}".utf8)) == ("Mix", nil), "a playlist keeps its own title")
let old = Data("{\"channels\":[{\"link\":\"l\",\"name\":\"n\",\"mode\":\"newest\"}],\"tracks\":[],\"index\":0,\"position\":0}".utf8)
expect((try? JSONDecoder().decode(Library.self, from: old))?.channels.count == 1, "a queue saved by 0.5 still opens")
for file in CommandLine.arguments.dropFirst(4) { // Saved channel listings.
    let real = parseChannel(try! Data(contentsOf: URL(fileURLWithPath: file)))
    expect(real.name != nil && real.picture?.hasSuffix("=s88") == true, "real listing: \(real.name ?? "?") has a picture")
}

do {
    let s = FakeSource(), e = FakeEngine()
    s.tracks = [Track(id: "a", title: "a")]
    let p = SleepPlayer(source: s, engine: e, now: { clockNow }, log: { _ in })
    p.restore(s.tracks, index: 0, position: 1000)
    p.togglePlay()
    e.position = 980
    expect(p.position == 980, "the time counts even if the sound starts a little early")
    p.tick(); e.advance(7)
    expect(p.position == 987, "the time keeps counting")
    p.togglePlay()
    expect(p.position == 987 && p.resumeAt == 987, "pausing keeps the exact second")
    p.togglePlay(); e.position = 0
    expect(p.position == 987, "a player that lost its place doesn't lose yours")
}
expect(Track(id: "a", title: "a", length: 15128, channel: "C").detail() == "C · 4:12:08"
       && Track(id: "a", title: "a", length: 760, channel: "C").detail(withChannel: false) == "12:40"
       && Track(id: "a", title: "a").detail() == "", "a video's channel and length are shown")
expect(progress(8530, of: 16651) == "2:22:10 / 4:37:31" && progress(185, of: 760) == "3:05 / 12:40"
       && progress(5, of: nil) == "0:05" && progress(65, of: 7200) == "0:01:05 / 2:00:00", "elapsed and full time are shown")
expect(isNewer("0.10.1", than: "0.9.3") && isNewer("1.0.0", than: "0.15.2") && !isNewer("0.15.0", than: "0.15") && !isNewer("0.9", than: "0.14"), "versions are compared as numbers")
expect(findChecksum(of: "a.zip", in: "11  b.zip\nAB *a.zip\n") == "ab" && findChecksum(of: "a", in: "11  a.zip") == nil, "the right checksum is found")
func newest(_ page: String) -> Release? { return release(at: URL(string: page)!) }
expect(newest("https://github.com/x/y/releases/tag/v1.2.0")
       == Release(version: "1.2.0", files: URL(string: "https://github.com/x/y/releases/download/v1.2.0/")!)
       && newest("https://github.com/x/y/releases/tag/2026.12.12")?.version == "2026.12.12", "the newest release is found")
expect(newest("https://github.com/x/y/releases") == nil && newest("https://evil.example/x/y/releases/tag/v9") == nil,
       "a project without releases, or another website, is refused")
func incoming(_ text: String) -> String? { return URL(string: text).flatMap(incomingLink).map { $0.link + ($0.next ? " next" : "") } }
expect(incoming("sleepqueue://add?url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3Dabc%26t%3D9s") == "https://www.youtube.com/watch?v=abc&t=9s", "a browser link is read, with its inner address intact")
expect(incoming("sleepqueue://add?next=1&url=https%3A%2F%2Fyoutu.be%2Fx") == "https://youtu.be/x next", "play next is recognised")
expect(incoming("sleepqueue://run?url=https%3A%2F%2Fx") == nil && incoming("sleepqueue://add?url=file%3A%2F%2F%2Fetc") == nil, "other commands and local files are refused")
expect(cleanListLink("https://www.youtube.com/@X/shorts?a=1") == "https://www.youtube.com/@X"
       && cleanListLink("https://m.youtube.com/playlist?list=P&si=z") == "https://www.youtube.com/playlist?list=P"
       && cleanListLink("https://www.youtube.com/channel/UC1") == "https://www.youtube.com/channel/UC1", "one channel has one address")

// A pretend yt-dlp checks the real helper code.
let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sq-" + UUID().uuidString)
try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let tool = dir.appendingPathComponent("yt-dlp").path
try! """
#!/bin/sh
case "$*" in
  *bad*) echo "ERROR: Video unavailable" >&2; exit 1;;
  *flat-playlist*) echo '{"entries":[{"id":"n1","title":"New"},{"id":"up","live_status":"is_upcoming"}]}';;
  *) echo '{"playerConfig":{"audioConfig":{"perceptualLoudnessDb":-14}},"streamingData":{"adaptiveFormats":[{"itag":140,"lastModified":"8","trackAbsoluteLoudnessLkfs":-29},{"itag":140,"lastModified":"7","trackAbsoluteLoudnessLkfs":-13.5}]}}' > v_youtubei_v1_player.dump
     echo '{"url":"https://x/a?expire=5&itag=140&lmt=7","title":"T","duration":12,"http_headers":{"User-Agent":"U"}}';;
esac
""".write(toFile: tool, atomically: true, encoding: .utf8)
try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool)
let real = YtDlpSource(tool: tool, runtime: "/x", channels: {
    [Channel(link: "https://www.youtube.com/@X", name: "X", mode: .shuffle),
     Channel(link: "https://www.youtube.com/@bad", name: "Y", mode: .picked)]
}, log: { print("      log: " + $0) })
real.list(keeping: [Track(id: "v1", title: "V", picked: true)]) { found, error in
    expect(found.map { $0.id } == ["v1", "n1"] && error == nil, "picked videos and channels are mixed, and picked-only channels add nothing")
    real.resolve(found[0], method: .smallVideo) { result in
        if case .success(let s) = result {
            expect(s.duration == 12 && s.headers["User-Agent"] == "U", "the audio link is read")
            expect(s.loudness == -13.5, "the loudness of the right audio track is read")
        } else { expect(false, "the audio link is read") }
        real.resolve(Track(id: "bad", title: ""), method: .pieces) { result in
            if case .failure(let f) = result { expect(f.message.contains("unavailable") && !f.isNetwork, "errors are reported") }
            else { expect(false, "errors are reported") }
            try? FileManager.default.removeItem(at: dir)
            print("\(checks - problems) of \(checks) passed")
            exit(problems == 0 ? 0 : 1)
        }
    }
}
dispatchMain()
