import SwiftUI

/// The left side of the window: the queue, then everything you keep.
struct LibraryList: View {
    @ObservedObject var model: QueueModel

    init(model: QueueModel) { self.model = model }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(selection: Binding<QueueModel.Place?>(get: { model.place }, set: { model.place = $0 ?? model.place })) {
                item("Queue", "moon.zzz", model.tracks.count).tag(QueueModel.Place.queue)
                Section(header: Text("Library")) {
                    item("Videos", "play.rectangle", model.videos.count).tag(QueueModel.Place.videos)
                    ForEach(model.channels) { channel in
                        HStack {
                            Picture(url: channel.picture.flatMap { URL(string: $0) }, icon: "person.fill",
                                    width: 22, height: 22, radius: 11)
                            Text(channel.name).lineLimit(1)
                        }
                        .tag(QueueModel.Place.channel(channel.id))
                        .contextMenu {
                            Button("Open channel in browser") { model.openLink(channel.link) }
                            Button("Copy link") { model.copyLink(channel.link) }
                            Divider()
                            Button("Remove channel") { model.removeChannel(channel.id) }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            Button(model.isRebuilding ? "Getting videos…" : "Rebuild queue from channels", action: model.rebuild)
                .disabled(model.isRebuilding || model.channels.isEmpty)
                .help("Gets fresh videos, using each channel's own setting. What's playing now and videos you picked are kept.")
                .padding(10)
        }
    }

    private func item(_ name: String, _ icon: String, _ count: Int) -> some View {
        HStack {
            Image(systemName: icon).frame(width: 22)
            Text(name)
            Spacer()
            Text(String(count)).foregroundColor(.secondary)
        }
    }
}

/// The single videos you keep. They stay after they have played.
struct SavedVideos: View {
    @ObservedObject var model: QueueModel

    init(model: QueueModel) { self.model = model }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Videos").font(.headline)
                Spacer()
                Button("Add all to queue") { model.addVideos(model.videos.filter { !model.isComing($0) }, false) }
                    .disabled(model.videos.allSatisfy(model.isComing))
            }
            .padding(10)
            if model.videos.isEmpty {
                Text("Videos you add by their link are kept here. You can also right-click a video anywhere and choose Save to Videos.")
                    .foregroundColor(.secondary)
                    .padding()
                Spacer()
            } else {
                List(model.videos) { VideoRow(model: model, video: $0, showsChannel: true) }
            }
        }
    }
}

/// A channel's newest videos, and how they get into the queue.
struct ChannelVideos: View {
    @ObservedObject var model: QueueModel
    let channel: Channel
    @State private var note = ""

    init(model: QueueModel, channel: Channel) {
        self.model = model
        self.channel = channel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(channel.name).font(.headline).lineLimit(1)
                Button(action: fetch) { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Look for new videos")
                    .accessibilityLabel("Look for new videos")
                Spacer()
                Text("In the queue:").foregroundColor(.secondary)
                Picker("", selection: Binding(get: { channel.mode }, set: { model.setMode(channel.id, $0) })) {
                    ForEach(Channel.Mode.allCases) { Text($0.name).tag($0) }
                }
                .labelsHidden()
                .accessibilityLabel("How this channel's videos get into the queue")
                .frame(width: 150)
            }
            .padding(10)
            if let videos = model.listings[channel.id], !videos.isEmpty {
                List(videos) { VideoRow(model: model, video: $0, showsChannel: false) }
            } else {
                Text(note).foregroundColor(.secondary).padding()
                Spacer()
            }
        }
        .onAppear { if model.listings[channel.id] == nil { fetch() } }
    }

    private func fetch() {
        note = "Getting videos…"
        model.browse(channel) { result in
            switch result {
            case .success(let found):
                model.listings[channel.id] = found
                note = "No videos found."
            case .failure(let error):
                note = "Could not get the videos: " + error.message
            }
        }
    }
}

/// A video outside the queue.
struct VideoRow: View {
    @ObservedObject var model: QueueModel
    let video: Track
    let showsChannel: Bool

    init(model: QueueModel, video: Track, showsChannel: Bool) {
        self.model = model
        self.video = video
        self.showsChannel = showsChannel
    }

    private var detail: String {
        return [showsChannel ? video.channel : nil, video.length.map(clock)].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack {
            Picture(url: model.thumbnail(video), icon: "play.rectangle", width: 72, height: 40, radius: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(video.title).lineLimit(2)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundColor(.secondary).lineLimit(1) }
            }
            Spacer()
            if model.isComing(video) {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                    Text("In queue")
                }
                .foregroundColor(.secondary)
            } else {
                Button("Play next") { model.addVideos([video], true) }
                Button("Add to end") { model.addVideos([video], false) }
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .contextMenu { LinkButtons(model: model, video: video) }
    }
}

/// The part of the right-click menu that every video has.
struct LinkButtons: View {
    @ObservedObject var model: QueueModel
    let video: Track

    init(model: QueueModel, video: Track) {
        self.model = model
        self.video = video
    }

    var body: some View {
        Button("Open in browser") { model.openVideo(video) }
        Button("Copy link") { model.copyLink(video.pageURL) }
        Divider()
        if model.videos.contains(where: { $0.id == video.id }) {
            Button("Remove from Videos") { model.forgetVideo(video.id) }
        } else {
            Button("Save to Videos") { model.keepVideo(video) }
        }
        if !model.channels.contains(where: { $0.link == video.channelLink }) {
            Button("Add its channel") { model.addChannelOf(video) }
        }
    }
}

extension QueueModel {
    /// Playing now or still to come.
    func isComing(_ video: Track) -> Bool {
        return tracks.dropFirst(index).contains { $0.id == video.id }
    }
}
