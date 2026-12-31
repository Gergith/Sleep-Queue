import SwiftUI

/// The Settings tab of the window.
struct SettingsView: View {
    @ObservedObject var model: QueueModel

    init(model: QueueModel) { self.model = model }

    @ViewBuilder var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                group("Screen") {
                    HStack(spacing: 12) {
                        label("What wakes the screen", wakerDetail)
                        Spacer()
                        Picker("", selection: Binding(get: { model.waker }, set: { model.setWaker($0) })) {
                            ForEach(Waker.allCases) { Text($0.name).tag($0) }
                        }
                        .labelsHidden()
                        .accessibilityLabel("What wakes the screen")
                        .frame(width: 170)
                    }
                }
                group("Updates") {
                    choice("Update automatically",
                           "Checks once a day for new versions of Sleep Queue, yt-dlp and Deno. "
                               + "Sleep Queue is only replaced when nothing has played for ten minutes and you're not using this window.",
                           Binding(get: { model.updatesAutomatically }, set: { model.setUpdatesAutomatically($0) }))
                    Divider()
                    action(nameAndVersion, "") {
                        Button(model.updateTitle, action: model.updateNow).disabled(model.isUpdating)
                    }
                }
                group("Browser") {
                    action("Firefox buttons", "Two bookmark buttons that add the YouTube page you're on to the queue.") {
                        Button("Set up…", action: model.setUpBrowser)
                    }
                }
                group("Something wrong?") {
                    action("Log", "Notes what played and any problems. Useful when something goes wrong.") {
                        Button("Copy", action: model.copyLog).help("Copies the whole log, ready to paste")
                        Button("Show", action: model.showLog)
                        Button("Clear", action: model.clearLog)
                    }
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        // Below the scrolling part, so an answer is always in sight.
        if !model.message.isEmpty {
            Divider()
            Text(model.message).font(.caption).foregroundColor(.secondary).padding(10)
        }
    }

    private var wakerDetail: String {
        switch model.waker {
        case .anything: return "After “Turn screen off now”, the mouse or any key turns the screen back on."
        case .keys: return "After “Turn screen off now”, a bumped mouse lights the screen only for a moment. " + wayOut
        case .escape:
            return "After “Turn screen off now”, the mouse and the other keys light the screen only for a moment. "
                + "Hold Escape for a second to turn it on. " + wayOut
        }
    }

    private var wayOut: String { return "If that doesn't work, move the mouse four separate times within a minute." }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 10, content: content)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
        }
    }

    private func label(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            if !detail.isEmpty {
                Text(detail).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func choice(_ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            label(title, detail)
            Spacer()
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch)
        }
    }

    private func action<Content: View>(_ title: String, _ detail: String, @ViewBuilder _ buttons: () -> Content) -> some View {
        HStack(spacing: 8) {
            label(title, detail)
            Spacer()
            buttons()
        }
    }
}
