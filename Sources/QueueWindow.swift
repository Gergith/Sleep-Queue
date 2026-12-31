import AppKit
import SwiftUI

/// What the window shows, and the actions its buttons call. AppDelegate fills these in.
final class QueueModel: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case queue = "Queue", settings = "Settings"
        var id: String { return rawValue }
    }

    @Published var tab = Tab.queue
    @Published var onlyKeysWake = false
    @Published var updatesAutomatically = true
    @Published var updateTitle = "Check for updates"
    @Published var isUpdating = false
    @Published var tracks: [Track] = []
    @Published var index = 0
    @Published var status = ""
    @Published var place = ""
    @Published var isActive = false
    @Published var channels: [Channel] = []
    @Published var message = ""
    @Published var isRebuilding = false
    @Published var volume: Double = 0.4

    var thumbnail: (Track) -> URL? = { $0.thumbnail }
    var togglePlay: () -> Void = {}
    var skip: () -> Void = {}
    var openInBrowser: () -> Void = {}
    var openVideo: (Track) -> Void = { _ in }
    var openLink: (String) -> Void = { _ in }
    var copyLink: (String) -> Void = { _ in }
    var play: (Int) -> Void = { _ in }
    var remove: (String) -> Void = { _ in }
    var move: (Int, Int) -> Void = { _, _ in }
    var shuffle: () -> Void = {}
    var rebuild: () -> Void = {}
    var addLink: (String) -> Bool = { _ in false }
    var addVideo: (Track, Bool) -> Void = { _, _ in }
    var setMode: (String, Channel.Mode) -> Void = { _, _ in }
    var removeChannel: (String) -> Void = { _ in }
    var browse: (Channel, @escaping (Result<[Track], SourceError>) -> Void) -> Void = { _, _ in }
    var volumeChanged: (Double) -> Void = { _ in }
    var setOnlyKeysWake: (Bool) -> Void = { _ in }
    var setUpdatesAutomatically: (Bool) -> Void = { _ in }
    var updateNow: () -> Void = {}
    var setUpBrowser: () -> Void = {}
    var showLog: () -> Void = {}
    var copyLog: () -> Void = {}
    var clearLog: () -> Void = {}
}

/// A picture from the web, with an icon until it arrives or if there is none.
struct Picture: View {
    let url: URL?
    let icon: String
    let width: CGFloat
    let height: CGFloat
    let radius: CGFloat

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            ZStack {
                Color.secondary.opacity(0.15)
                Image(systemName: icon).foregroundColor(.secondary)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .accessibilityHidden(true)
    }
}

struct QueueView: View {
    @ObservedObject var model: QueueModel
    @State private var link = ""
    @State private var browsing: Channel?
    @State private var selected: String?

    init(model: QueueModel) { self.model = model }

    var body: some View {
        VStack(spacing: 0) {
            nowPlaying.padding(12)
            Picker("", selection: $model.tab) {
                ForEach(QueueModel.Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 200)
            .padding(.bottom, 10)
            Divider()
            if model.tab == .settings {
                SettingsView(model: model)
            } else {
                HStack(spacing: 0) {
                    channelList.frame(width: 250)
                    Divider()
                    queueList
                }
                Divider()
                addBar.padding(12)
            }
        }
        .frame(minWidth: 700, minHeight: 420)
        .sheet(item: $browsing) { channel in
            BrowseView(model: model, channel: channel, close: { browsing = nil })
        }
    }

    private var nowPlaying: some View {
        HStack(spacing: 12) {
            Button(action: model.togglePlay) {
                Image(systemName: model.isActive ? "pause.fill" : "play.fill").frame(width: 18)
            }
            .help(model.isActive ? "Pause" : "Play")
            .accessibilityLabel(model.isActive ? "Pause" : "Play")
            Button(action: model.skip) { Image(systemName: "forward.end.fill") }
                .help("Skip")
                .accessibilityLabel("Skip")
                .disabled(model.tracks.isEmpty)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.status).font(.headline).lineLimit(1)
                Text(model.place).font(.caption.monospacedDigit()).foregroundColor(.secondary)
            }
            Spacer()
            Image(systemName: "speaker.wave.1.fill").foregroundColor(.secondary)
            Slider(value: Binding(get: { model.volume }, set: { model.volumeChanged($0) }), in: 0...1)
                .frame(width: 110)
                .accessibilityLabel("Volume")
            Button("Open in browser", action: model.openInBrowser)
                .disabled(model.tracks.isEmpty)
        }
    }

    private var channelList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Channels").font(.headline).padding(10)
            List {
                ForEach(model.channels) { channel in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Picture(url: channel.picture.flatMap { URL(string: $0) }, icon: "person.fill",
                                    width: 32, height: 32, radius: 16)
                            Text(channel.name).lineLimit(1)
                            Spacer()
                            Button(action: { model.removeChannel(channel.id) }) { Image(systemName: "xmark") }
                                .buttonStyle(.borderless)
                                .help("Remove this channel")
                                .accessibilityLabel("Remove \(channel.name)")
                        }
                        Picker("", selection: Binding(get: { channel.mode },
                                                      set: { model.setMode(channel.id, $0) })) {
                            ForEach(Channel.Mode.allCases) { mode in
                                Text(mode.name).tag(mode)
                            }
                        }
                        .labelsHidden()
                        Button("Pick videos…") { browsing = channel }.controlSize(.small)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button("Open channel in browser") { model.openLink(channel.link) }
                        Button("Copy link") { model.copyLink(channel.link) }
                    }
                }
            }
            Button(model.isRebuilding ? "Getting videos…" : "Rebuild queue from channels", action: model.rebuild)
                .disabled(model.isRebuilding || model.channels.isEmpty)
                .help("Gets fresh videos using the choices above. What's playing now and videos you picked are kept.")
                .padding(10)
        }
    }

    private var queueList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Queue").font(.headline)
                Spacer()
                Button("Shuffle what's next", action: model.shuffle)
                    .disabled(model.index + 2 >= model.tracks.count)
            }
            .padding(10)
            if model.tracks.isEmpty {
                Text("The queue is empty. Press Play to fill it from your channels, or paste a link below.")
                    .foregroundColor(.secondary)
                    .padding()
                Spacer()
            } else {
                List(selection: $selected) {
                    ForEach(Array(model.tracks.enumerated()), id: \.element.id) { place, track in
                        row(place, track)
                    }
                    .onMove { from, to in
                        if let first = from.first { model.move(first, to) }
                    }
                }
                .onDeleteCommand {
                    if let id = selected { model.remove(id) }
                    selected = nil
                }
            }
        }
    }

    private func row(_ place: Int, _ track: Track) -> some View {
        HStack {
            Image(systemName: place == model.index ? "moon.zzz.fill" : "line.3.horizontal")
                // The highlight is also the accent colour, so the moon needs another one there.
                .foregroundColor(selected == track.id ? .primary : place == model.index ? .accentColor : .secondary)
                .frame(width: 20)
            Picture(url: model.thumbnail(track), icon: "play.rectangle", width: 72, height: 40, radius: 4)
                .opacity(place < model.index ? 0.5 : 1)
            Text(track.title)
                .fontWeight(place == model.index ? .semibold : .regular)
                .foregroundColor(place < model.index && selected != track.id ? .secondary : .primary)
                .lineLimit(2)
            if track.picked {
                Image(systemName: "pin.fill").font(.caption).foregroundColor(.secondary).help("Picked by you")
            }
            Spacer()
            Button(action: { model.play(place) }) { Image(systemName: "play.fill") }
                .buttonStyle(.borderless)
                .help("Play this now")
                .accessibilityLabel("Play \(track.title)")
            Button(action: { model.remove(track.id) }) { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("Remove from the queue")
                .accessibilityLabel("Remove \(track.title)")
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Open in browser") { model.openVideo(track) }
            Button("Copy link") { model.copyLink(track.pageURL) }
            Divider()
            Button("Play now") { model.play(place) }
            Button("Play next") { model.move(place, model.index + 1) }
                .disabled(place == model.index || place == model.index + 1)
            Divider()
            Button("Remove from queue") { model.remove(track.id) }
        }
    }

    private var addBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Paste a YouTube video, channel or playlist link", text: $link, onCommit: add)
                    .textFieldStyle(.roundedBorder)
                Button("Add", action: add).disabled(link.isEmpty)
            }
            if !model.message.isEmpty {
                Text(model.message).font(.caption).foregroundColor(.secondary)
            }
        }
    }

    private func add() {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, model.addLink(text) { link = "" }
    }
}

/// A channel's newest videos, to pick from.
struct BrowseView: View {
    @ObservedObject var model: QueueModel
    let channel: Channel
    let close: () -> Void
    @State private var videos: [Track] = []
    @State private var note = "Getting videos…"

    init(model: QueueModel, channel: Channel, close: @escaping () -> Void) {
        self.model = model
        self.channel = channel
        self.close = close
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(channel.name).font(.headline)
            if videos.isEmpty {
                Text(note).foregroundColor(.secondary)
                Spacer()
            } else {
                List(videos) { video in
                    HStack {
                        Picture(url: model.thumbnail(video), icon: "play.rectangle", width: 72, height: 40, radius: 4)
                        Text(video.title).lineLimit(2)
                        Spacer()
                        if model.tracks.contains(where: { $0.id == video.id && $0.picked }) {
                            Text("Added").foregroundColor(.secondary)
                        } else {
                            Button("Play next") { model.addVideo(video, true) }
                            Button("Add to end") { model.addVideo(video, false) }
                        }
                    }
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button("Open in browser") { model.openVideo(video) }
                        Button("Copy link") { model.copyLink(video.pageURL) }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 580, height: 420)
        .onAppear {
            model.browse(channel) { result in
                switch result {
                case .success(let found):
                    videos = found
                    if found.isEmpty { note = "No videos found." }
                case .failure(let error):
                    note = "Could not get the videos: " + error.message
                }
            }
        }
    }
}
