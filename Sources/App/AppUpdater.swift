import AppKit

/// Keeps the app up to date: soon after it starts and then daily, it looks for a newer release,
/// puts the new SnowWorld.app in place of this one and starts it.
@MainActor
final class AppUpdater: ObservableObject {
    /// What the menu shows, such as the version it just updated to.
    @Published private(set) var status: String?
    /// Set when the app cannot replace itself, for example when it runs from a folder it may not change.
    @Published private(set) var releasePage: URL?

    private static let attemptedKey = "app.updateAttempted"
    static let updatedFlag = "--updated"
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    func start() {
        if CommandLine.arguments.contains(Self.updatedFlag) {
            status = "\(Self.version) 버전으로 업데이트했어요 ❄️"
        }
        let environment = ProcessInfo.processInfo.environment
        let delay = environment["SNOW_WORLD_UPDATE_DELAY"].flatMap(Double.init) ?? 20
        Task {
            try? await Task.sleep(for: .seconds(delay))
            while !Task.isCancelled {
                await checkOnce()
                try? await Task.sleep(for: .seconds(24 * 60 * 60))
            }
        }
    }

    func openReleasePage() {
        if let releasePage { NSWorkspace.shared.open(releasePage) }
    }

    private func checkOnce() async {
        do {
            guard let release = try await Self.newerRelease() else { return }
            let defaults = UserDefaults.standard
            // Tried once already: if it failed, trying again every day would not help.
            guard defaults.string(forKey: Self.attemptedKey) != release.tagName else {
                NSLog("Snow World: \(release.tagName) was tried before; staying at \(Self.version)")
                return
            }
            let current = Bundle.main.bundleURL
            guard Self.canReplace(current) else {
                status = "새 버전 \(release.tagName.trimmingCharacters(in: ["v"]))이 나왔어요"
                releasePage = URL(string: "https://github.com/dltldn1234/Snow-World/releases/latest")
                return
            }
            defaults.set(release.tagName, forKey: Self.attemptedKey)
            try await Self.install(release, over: current)
            NSLog("Snow World: updated to \(release.tagName), starting it")
            Self.relaunch(current)
            NSApp.terminate(nil)
        } catch {
            NSLog("Snow World: update failed: \(error.localizedDescription)")
        }
    }

    private static func newerRelease() async throws -> Release? {
        var feed = Release.feed
        if let text = ProcessInfo.processInfo.environment["SNOW_WORLD_UPDATE_FEED"], let url = URL(string: text) {
            feed = url
        }
        let (data, _) = try await URLSession(configuration: .ephemeral).data(from: feed)
        guard let release = Release.parse(data) else { throw UpdateError("the release could not be read") }
        guard Release.isNewer(release.tagName, than: version) else {
            NSLog("Snow World: up to date: \(version), latest \(release.tagName)")
            return nil
        }
        return release
    }

    /// An installed copy in a folder this user may change, not one macOS runs from a hidden, read-only place.
    private static func canReplace(_ app: URL) -> Bool {
        app.pathExtension == "app"
            && !app.path.contains("/AppTranslocation/")
            && FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
    }

    private static func install(_ release: Release, over current: URL) async throws {
        guard let asset = release.asset(named: "SnowWorld.zip") else { throw UpdateError("the release has no SnowWorld.zip") }
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("SnowWorld-update-\(UUID().uuidString)")
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }

        let (downloaded, _) = try await URLSession(configuration: .ephemeral).download(from: asset.browserDownloadURL)
        let zip = work.appendingPathComponent("SnowWorld.zip")
        try files.moveItem(at: downloaded, to: zip)
        guard asset.isIntact(try Data(contentsOf: zip)) else { throw UpdateError("the download is damaged") }

        let unpacked = work.appendingPathComponent("new")
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
        let new = unpacked.appendingPathComponent("SnowWorld.app")
        let info = Bundle(url: new)
        guard info?.bundleIdentifier == Bundle.main.bundleIdentifier,
              let newVersion = info?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              Release.numbers(newVersion) == Release.numbers(release.tagName)
        else { throw UpdateError("the download is not the release it should be") }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", new.path])
        try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", new.path])

        // The running app can be moved aside; it keeps running from where it was opened.
        let old = work.appendingPathComponent("old.app")
        try files.moveItem(at: current, to: old)
        do {
            try files.moveItem(at: new, to: current)
        } catch {
            try? files.moveItem(at: old, to: current)
            throw error
        }
    }

    /// Opens the new copy once this one has quit.
    private static func relaunch(_ app: URL) {
        let script = "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; "
            + "/usr/bin/open \"$0\" --args \(updatedFlag)"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, app.path]
        try? process.run()
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError("\(URL(fileURLWithPath: tool).lastPathComponent) failed: \(process.terminationStatus)")
        }
        return process.terminationStatus
    }
}

private struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
