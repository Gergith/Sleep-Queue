import AppKit
import AVFoundation

final class FakeSource: TrackSource {
    let stream: Stream
    init(_ s: Stream) { stream = s }
    func list(keeping picked: [Track], completion: @escaping ([Track], SourceError?) -> Void) { completion([], nil) }
    func resolve(_ track: Track, method: Method, completion: @escaping (Result<Stream, SourceError>) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { completion(.success(self.stream)) }
    }
}
var keep: [Any] = []
func tryPlay(_ start: Double, hls: Bool) {
    let link = "http://127.0.0.1:8765/a.m4a"
    let data = try! Data(contentsOf: URL(string: link)!)
    let list = hls ? makePlaylist(start: data.prefix(200000), link: link) : nil
    print("start \(start) hls \(hls) playlist \(list != nil)")
    let s = Stream(url: URL(string: link)!, playlist: list, headers: [:], title: "t", duration: 600, expires: nil, loudness: nil)
    let audio = SystemAudio()
    let p = SleepPlayer(source: FakeSource(s), engine: audio, log: { print("LOG", $0) })
    p.restore([Track(id: "a", title: "t")], index: 0, position: start)
    keep = [audio, p]
    p.togglePlay()
    var n = 0
    let t = Timer(timeInterval: 1, repeats: true) { _ in
        n += 1
        if n % 5 == 0 { p.tick() }
        print("T\(n) shown \(progress(p.position, of: 600)) engine \(audio.position) resumeAt \(p.resumeAt) \(p.state) \(audio.detail)")
        fflush(stdout)
        if n == 22 { exit(0) }
    }
    RunLoop.main.add(t, forMode: .common)
    RunLoop.main.run()
}
