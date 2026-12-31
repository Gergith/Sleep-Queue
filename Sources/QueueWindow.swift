import AppKit
import SwiftUI

/// What the window shows, and the actions its buttons call. AppDelegate fills these in.
final class QueueModel: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case player = "Player", settings = "Settings"
        var id: String { return rawValue }
    }

    /// What is chosen on the left.
    enum Place: Hashable { case queue, videos, channel(String) }

    @Published var tab = Tab.player
    @Published var place = Place.queue
    @Published var videos: [Track] = []
    /// Each channel's newest videos, once they have been fetched.
    @Published var listings: [String: [Track]] = [:]
    @Published var waker = Waker.anything
    @Published var updatesAutomatically = true
    @Published var updateTitle = "Check for updates"
    @Published var isUpdating = false
    @Published var tracks: [Track] = []
    @Published var index = 0
    @Published var status = ""
    @Published var time = ""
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
    var addVideos: ([Track], Bool) -> Void = { _, _ in }
    var keepVideo: (Track) -> Void = { _ in }
    var forgetVideo: (String) -> Void = { _ in }
    var addChannelOf: (Track) -> Void = { _ in }
    var setMode: (String, Channel.Mode) -> Void = { _, _ in }
    var removeChannel: (String) -> Void = { _ in }
    var browse: (Channel, @escaping (Result<[Track], SourceError>) -> Void) -> Void = { _, _ in }
    var volumeChanged: (Double) -> Void = { _ in }
    var setWaker: (Waker) -> Void = { _ in }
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
                    LibraryList(model: model).frame(width: 220)
                    Divider()
                    switch model.place {
                    case .queue: queueList
                    case .videos: SavedVideos(model: model)
                    case .channel(let id):
                        if let channel = model.channels.first(where: { $0.id == id }) {
                            ChannelVideos(model: model, channel: channel).id(id)
                        } else {
                            queueList
                        }
                    }
                }
                Divider()
                addBar.padding(12)
            }
        }
        .frame(minWidth: 700, minHeight: 420)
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
                Text(model.time).font(.caption.monospacedDigit()).foregroundColor(.secondary)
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
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .fontWeight(place == model.index ? .semibold : .regular)
                    .foregroundColor(place < model.index && selected != track.id ? .secondary : .primary)
                    .lineLimit(2)
                if !track.detail().isEmpty {
                    Text(track.detail()).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
            }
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
            LinkButtons(model: model, video: track)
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
