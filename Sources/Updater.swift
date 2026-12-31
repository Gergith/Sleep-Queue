import CryptoKit
import Foundation

/// Keeps yt-dlp, Deno and the app itself up to date from their GitHub releases.
/// Every download is checked against the checksum published with it, and tried out before it replaces anything.
final class Updater {
    static let home = "Gergith/Sleep-Queue"

    private let tools: URL
    private let appVersion: String
    private let log: (String) -> Void
    /// Swaps a tool in while nothing is using it.
    private let swap: (_ change: () throws -> Void) throws -> Void
    private let queue = DispatchQueue(label: "updates")

    /// A newer version of the app, downloaded and ready to be put in place. Used on the main thread.
    private(set) var readyApp: (version: String, app: URL)?

    init(tools: URL, appVersion: String, log: @escaping (String) -> Void,
         swap: @escaping (_ change: () throws -> Void) throws -> Void) {
        self.tools = tools
        self.appVersion = appVersion
        self.log = log
        self.swap = swap
    }

    var hasTools: Bool {
        return FileManager.default.isExecutableFile(atPath: tools.appendingPathComponent("yt-dlp/yt-dlp_macos").path)
            && FileManager.default.isExecutableFile(atPath: tools.appendingPathComponent("deno").path)
    }

    /// Calls back on the main thread with one line about what happened.
    func check(completion: @escaping (String) -> Void) {
        queue.async {
            var results: [String] = []
            for (name, step) in [("yt-dlp", self.updateYtDlp), ("Deno", self.updateDeno), ("Sleep Queue", self.fetchApp)] {
                do {
                    if let news = try step() { results.append(news) }
                } catch {
                    results.append("Could not update \(name): \(error.localizedDescription)")
                }
            }
            let summary = results.isEmpty ? "Everything is up to date." : results.joined(separator: " ")
            DispatchQueue.main.async {
                self.log("Update check: " + summary)
                completion(summary)
            }
        }
    }

    // MARK: The tools

    private func updateYtDlp() throws -> String? {
        let current = tools.appendingPathComponent("yt-dlp")
        let release = try newestRelease("yt-dlp/yt-dlp")
        let installed = try? run(current.appendingPathComponent("yt-dlp_macos"), ["--version"])
        guard installed != release.version else { return nil }
        return try inTemporaryFolder { folder in
            let zip = try download(release, "yt-dlp_macos.zip", checksums: "SHA2-256SUMS", to: folder)
            let new = folder.appendingPathComponent("yt-dlp")
            try unpack(zip, to: new)
            let program = new.appendingPathComponent("yt-dlp_macos")
            try makeExecutable(program)
            guard try run(program, ["--version"]) == release.version else { throw UpdateError("the new version did not run") }
            try swap { try replace(current, with: new) }
            return "yt-dlp is now \(release.version)."
        }
    }

    private func updateDeno() throws -> String? {
        let current = tools.appendingPathComponent("deno")
        let release = try newestRelease("denoland/deno")
        let installed = (try? run(current, ["--version"])) ?? ""
        guard !installed.hasPrefix("deno \(release.version) ") else { return nil }
        #if arch(arm64)
        let name = "deno-aarch64-apple-darwin.zip"
        #else
        let name = "deno-x86_64-apple-darwin.zip"
        #endif
        return try inTemporaryFolder { folder in
            let zip = try download(release, name, checksums: name + ".sha256sum", to: folder)
            try unpack(zip, to: folder.appendingPathComponent("new"))
            let program = folder.appendingPathComponent("new/deno")
            try makeExecutable(program)
            // A newer Deno may one day need a newer macOS. Then this fails, and the old one stays.
            guard try run(program, ["--version"]).hasPrefix("deno ") else { throw UpdateError("the new version did not run") }
            try swap { try replace(current, with: program) }
            return "Deno is now \(release.version)."
        }
    }

    // MARK: The app

    private func fetchApp() throws -> String? {
        let release: Release
        do {
            release = try newestRelease(Updater.home)
        } catch let error as UpdateError where error.status == 404 {
            return "New versions of Sleep Queue can't be checked, because its GitHub page is private or has no releases yet."
        }
        guard isNewer(release.version, than: appVersion) else { return nil }
        if DispatchQueue.main.sync(execute: { readyApp?.version }) == release.version { return nil }
        // Kept beside the tools, on the same disk as the app's own data, until it is put in place.
        let place = tools.deletingLastPathComponent().appendingPathComponent("update")
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let zip = try download(release, "SleepQueue.zip", checksums: "SleepQueue.zip.sha256", to: place)
        try unpack(zip, to: place.appendingPathComponent("new"))
        let app = place.appendingPathComponent("new/Sleep Queue.app")
        guard let bundle = Bundle(url: app), bundle.bundleIdentifier == "io.github.gergith.sleepqueue",
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == release.version else {
            throw UpdateError("the download is not Sleep Queue \(release.version)")
        }
        _ = try run(URL(fileURLWithPath: "/usr/bin/codesign"), ["--verify", "--deep", app.path])
        DispatchQueue.main.sync { readyApp = (release.version, app) }
        return "Sleep Queue \(release.version) is ready to install."
    }

    /// Puts the downloaded app in place and arranges for it to open once this one has quit.
    func installApp() throws {
        guard let ready = readyApp else { return }
        let here = Bundle.main.bundleURL
        guard here.pathExtension == "app" else { throw UpdateError("Sleep Queue is not running as an app") }
        try replace(here, with: ready.app)
        readyApp = nil
        let opener = Process()
        opener.executableURL = URL(fileURLWithPath: "/bin/sh")
        opener.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; open -g \"$1\"",
                            String(ProcessInfo.processInfo.processIdentifier), here.path]
        try opener.run()
    }

    // MARK: Helpers

    private func newestRelease(_ project: String) throws -> Release {
        let (_, page) = try fetch(URL(string: "https://github.com/\(project)/releases/latest")!)
        guard let newest = release(at: page) else { throw UpdateError("there are no releases", status: 404) }
        return newest
    }

    private func download(_ release: Release, _ name: String, checksums: String, to folder: URL) throws -> URL {
        let sums = try fetch(release.files.appendingPathComponent(checksums)).0
        let expected = findChecksum(of: name, in: String(decoding: sums, as: UTF8.self))
        let data = try fetch(release.files.appendingPathComponent(name)).0
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard let wanted = expected, wanted == actual else { throw UpdateError("the checksum of \(name) does not match") }
        let file = folder.appendingPathComponent(name)
        try data.write(to: file)
        return file
    }

    /// Returns the contents and the address they came from in the end.
    private func fetch(_ url: URL) throws -> (Data, URL) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("SleepQueue", forHTTPHeaderField: "User-Agent")
        let done = DispatchSemaphore(value: 0)
        var answer: Result<(Data, URL), Error> = .failure(UpdateError("no answer"))
        URLSession.shared.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error = error {
                answer = .failure(error)
            } else if status == 200, let data = data {
                answer = .success((data, response?.url ?? url))
            } else {
                answer = .failure(UpdateError("GitHub answered \(status)", status: status))
            }
            done.signal()
        }.resume()
        done.wait()
        return try answer.get()
    }

    private func unpack(_ zip: URL, to folder: URL) throws {
        _ = try run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", zip.path, folder.path])
    }

    private func makeExecutable(_ file: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    /// Moves the old one aside first, so it can be put back if the new one can't be moved in.
    private func replace(_ old: URL, with new: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        let aside = files.temporaryDirectory.appendingPathComponent("sleepqueue-old-" + UUID().uuidString)
        let hadOld = files.fileExists(atPath: old.path)
        if hadOld { try files.moveItem(at: old, to: aside) }
        do {
            try files.moveItem(at: new, to: old)
        } catch {
            if hadOld { try? files.moveItem(at: aside, to: old) }
            throw error
        }
        try? files.removeItem(at: aside)
    }

    private func inTemporaryFolder<T>(_ work: (URL) throws -> T) throws -> T {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sleepqueue-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try work(folder)
    }

    private func run(_ program: URL, _ arguments: [String]) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError("\(program.lastPathComponent) failed") }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct UpdateError: LocalizedError {
    let message: String
    var status = 0
    init(_ message: String, status: Int = 0) {
        self.message = message
        self.status = status
    }
    var errorDescription: String? { return message }
}
