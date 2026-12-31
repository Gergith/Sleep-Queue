import AppKit
import SwiftUI

/// Commands used while developing, never by the app itself:
///   SleepQueue --screenshot FILE     draws the queue window with made-up data
///   SleepQueue --screenshot-settings FILE     the same, on the Settings tab. Also -channel and -videos
///   SleepQueue --get-tools FOLDER    fetches yt-dlp and Deno the way the app does
///   SleepQueue --check-resume LINK   plays an audio file of pieces from the middle and checks the time
func runDeveloperCommand(_ arguments: [String]) -> Bool {
    guard arguments.count == 3 else { return false }
    switch arguments[1] {
    case "--screenshot": takeScreenshot(URL(fileURLWithPath: arguments[2]), .player)
    case "--screenshot-channel": takeScreenshot(URL(fileURLWithPath: arguments[2]), .player, .channel("demo2"))
    case "--screenshot-videos": takeScreenshot(URL(fileURLWithPath: arguments[2]), .player, .videos)
    case "--screenshot-settings": takeScreenshot(URL(fileURLWithPath: arguments[2]), .settings)
    case "--get-tools": getToolsForTesting(URL(fileURLWithPath: arguments[2]))
    case "--check-resume": checkResume(arguments[2])
    default: return false
    }
    return true
}

private func getToolsForTesting(_ folder: URL) {
    let updater = Updater(tools: folder, appVersion: appVersion, log: { print($0) }, swap: { try $0() })
    updater.check { _ in
        updater.check { second in
            // The second time, everything must already be up to date.
            exit(updater.hasTools && !second.contains("is now") ? 0 : 1)
        }
    }
    RunLoop.main.run()
}

/// The sound must start at the place it was asked for, and the time must count from there.
private func checkResume(_ link: String) {
    guard let url = URL(string: link), let data = try? Data(contentsOf: url),
          let list = makePlaylist(start: data, link: link) else { print("Could not read the audio file"); exit(1) }
    let audio = SystemAudio()
    audio.load(Stream(url: url, playlist: list, headers: [:], title: nil, duration: nil, expires: nil), at: 100)
    audio.play()
    var places: [Double] = []
    let timer = Timer(timeInterval: 1, repeats: true) { _ in
        places.append(audio.position)
        guard places.count == 10 else { return }
        print("Places after each second: " + places.map { String(format: "%.1f", $0) }.joined(separator: " "))
        exit(places.allSatisfy { $0 >= 99.9 } && places[9] - places[4] > 4 && places[9] < 111 ? 0 : 1)
    }
    RunLoop.main.add(timer, forMode: .common)
    RunLoop.main.run()
}

private func takeScreenshot(_ file: URL, _ tab: QueueModel.Tab, _ place: QueueModel.Place = .queue) {
    let model = QueueModel()
    model.place = place
    model.tab = tab
    model.waker = .escape
    model.channels = [Channel(link: "demo1", name: "Quiet Histories"),
                      Channel(link: "demo2", name: "Lighthouse Radio", mode: .shuffle),
                      Channel(link: "demo3", name: "Slow Game Reviews", mode: .picked)]
    let titles = ["The Salt Roads: Four Hours of Desert Trade", "Night Rain on a Tin Roof",
                  "How Lighthouses Were Built", "The Longest Village Cricket Match",
                  "A Slow Look at Every Farming Game of 1999", "Canals of the North, Part 2"]
    model.tracks = titles.enumerated().map { Track(id: "demo\($0.offset)", title: $0.element, picked: $0.offset == 4,
                                                             length: [14410, 16651, 15128, 28805, 11047, 3125][$0.offset],
                                                             channel: ["Quiet Histories", "Lighthouse Radio", "Slow Game Reviews"][$0.offset % 3]) }
    model.videos = [model.tracks[4], Track(id: "demo7", title: "Night Train Across the Plains", length: 28800, channel: "Sleepy Railways"),
                    Track(id: "demo8", title: "A Short History of Tea, Told Slowly", length: 11220, channel: "Quiet Histories")]
    model.listings["demo2"] = [model.tracks[1]] + ["Fog Signals of the World", "The Keeper's Winter", "Harbour Sounds, Volume 4", "Letters From a Lightship",
        "The Longest Night of the Year"].enumerated().map { Track(id: "demo2\($0.offset)", title: $0.element, length: 13255 + Double($0.offset) * 4000) }
    model.index = 1
    model.status = titles[1]
    model.time = progress(8530, of: 16651)
    model.isActive = true
    model.message = "Everything is up to date."
    let folder = FileManager.default.temporaryDirectory
    model.thumbnail = { track in
        let picture = folder.appendingPathComponent(track.id + ".png")
        if !FileManager.default.fileExists(atPath: picture.path) { drawDemoPicture(track.id, picture) }
        return picture
    }

    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.appearance = NSAppearance(named: .darkAqua)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 580),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.title = nameAndVersion
    window.contentView = NSHostingView(rootView: QueueView(model: model))
    window.center()
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
        guard let frame = window.contentView?.superview,
              let image = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { exit(1) }
        frame.cacheDisplay(in: frame.bounds, to: image)
        guard let png = image.representation(using: .png, properties: [:]) else { exit(1) }
        do { try png.write(to: file) } catch { exit(1) }
        exit(0)
    }
    app.run()
}

private func drawDemoPicture(_ id: String, _ file: URL) {
    let hue = CGFloat((id.unicodeScalars.reduce(0) { $0 + Int($1.value) } * 47) % 100) / 100
    guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 180, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    NSGradient(starting: NSColor(hue: hue, saturation: 0.5, brightness: 0.75, alpha: 1),
               ending: NSColor(hue: hue, saturation: 0.7, brightness: 0.25, alpha: 1))?
        .draw(in: NSRect(x: 0, y: 0, width: 320, height: 180), angle: -70)
    NSColor(white: 1, alpha: 0.8).setFill()
    NSBezierPath(ovalIn: NSRect(x: 225, y: 105, width: 45, height: 45)).fill()
    NSGraphicsContext.restoreGraphicsState()
    try? image.representation(using: .png, properties: [:])?.write(to: file)
}
