import AppKit

// Full snapshots arrive as newline-delimited JSON; title and artwork always
// belong to the same identity. Missing art may be retained only for that track.
struct NowPlayingState {
    private(set) var payload: [String: Any] = [:]
    private(set) var artwork: Data?
    private var identity: [String] = []

    mutating func replace(with value: [String: Any]) {
        let nextIdentity = ["bundleIdentifier", "contentItemIdentifier", "title", "artist", "album"]
            .map { value[$0] as? String ?? "" }
        if nextIdentity != identity { artwork = nil }
        identity = nextIdentity
        payload = value
        if let encoded = value["artworkData"] as? String, let data = Data(base64Encoded: encoded), !data.isEmpty {
            artwork = data
        }
    }

    var snapshot: MusicSnapshot? {
        guard let title = payload["title"] as? String, !title.isEmpty,
              let bundle = payload["bundleIdentifier"] as? String, !bundle.isEmpty else { return nil }
        let playing = payload["playing"] as? Bool ?? false
        let duration = max(0, (payload["duration"] as? Double) ?? 0)
        var position = max(0, (payload["elapsedTime"] as? Double) ?? 0)
        if playing, let timestamp = payload["timestamp"] as? String,
           let date = ISO8601DateFormatter().date(from: timestamp) {
            position += max(0, Date().timeIntervalSince(date)) * ((payload["playbackRate"] as? Double) ?? 1)
        }
        let source: String
        switch bundle {
        case "ru.yandex.desktop.music": source = "Yandex Music"
        case "com.spotify.client": source = "Spotify"
        case "com.apple.Music": source = "Apple Music"
        default: source = "System media"
        }
        return MusicSnapshot(title: title, artist: payload["artist"] as? String ?? source,
                             source: source, playing: playing, volume: 50, bundle: bundle,
                             position: duration > 0 ? min(position, duration) : position,
                             duration: duration, coverData: artwork,
                             trackIdentity: identity.joined(separator: "\u{1F}"), systemMetadata: true)
    }
}

final class SystemNowPlaying: @unchecked Sendable {
    static let shared = SystemNowPlaying()
    private let queue = DispatchQueue(label: "NotchDesk.nowPlaying")
    private var process: Process?
    private var state = NowPlayingState()
    private var buffer = Data()
    private var stopped = false
    private var revision = 0
    private var lastRecovery = Date.distantPast
    var onChange: (() -> Void)?

    private func helper(_ arguments: [String]) -> Process? {
        guard let resources = Bundle.main.resourceURL,
              let frameworks = Bundle.main.privateFrameworksURL else { return nil }
        let script = resources.appendingPathComponent("mediaremote-adapter.pl")
        let framework = frameworks.appendingPathComponent("MediaRemoteAdapter.framework")
        guard FileManager.default.fileExists(atPath: script.path),
              FileManager.default.fileExists(atPath: framework.path) else { return nil }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        task.arguments = [script.path, framework.path] + arguments
        task.standardError = FileHandle.nullDevice
        return task
    }

    func start() {
        queue.async { self.startStream() }
    }

    private func startStream() {
        guard !stopped, process == nil, let task = helper(["stream", "--no-diff", "--debounce=100"]) else { return }
        let pipe = Pipe()
        task.standardOutput = pipe
        buffer.removeAll()
        process = task
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak task] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            self?.queue.async { [weak self, weak task] in
                guard let self, let task, self.process === task else { return }
                self.buffer.append(data)
                while let end = self.buffer.firstIndex(of: 10) {
                    let line = self.buffer.subdata(in: self.buffer.startIndex..<end)
                    self.buffer.removeSubrange(self.buffer.startIndex...end)
                    guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                          let payload = object["payload"] as? [String: Any] else { continue }
                    self.state.replace(with: payload)
                    self.revision += 1
                    self.onChange?()
                }
                if self.buffer.count > 16 * 1024 * 1024 { self.buffer.removeAll() }
            }
        }
        task.terminationHandler = { [weak self, weak task] _ in
            pipe.fileHandleForReading.readabilityHandler = nil
            self?.queue.async { [weak self, weak task] in
                guard let self, let task, self.process === task else { return }
                self.process = nil
                self.state.replace(with: [:])
                self.onChange?()
                // A fatal helper error uses the existing player fallback.
                if task.terminationStatus == 0, !self.stopped {
                    self.queue.asyncAfter(deadline: .now() + 3) { self.startStream() }
                }
            }
        }
        do { try task.run() } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            process = nil
        }
    }

    func snapshot() -> MusicSnapshot? { queue.sync { state.snapshot } }

    // A periodic direct read also recovers when macOS misses a stream event.
    // Never let an older read overwrite a newer notification.
    func reconcile() {
        let version: Int? = queue.sync {
            guard Date().timeIntervalSince(lastRecovery) >= 2 else { return nil }
            lastRecovery = Date()
            return revision
        }
        guard let version else { return }
        var object = read(["get", "--now"])
        if object is NSNull,
           NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == "ru.yandex.desktop.music" }),
           let candidates = read(["get", "--bundle-id=ru.yandex.desktop.music"]) as? [[String: Any]] {
            object = candidates.first(where: { $0["playing"] as? Bool == true }) ?? candidates.first ?? [:]
        }
        guard let object else { return }
        queue.sync {
            guard revision == version else { return }
            state.replace(with: object as? [String: Any] ?? [:])
            revision += 1
            onChange?()
        }
    }

    private func read(_ arguments: [String]) -> Any? {
        guard let task = helper(arguments) else { return nil }
        let pipe = Pipe()
        task.standardOutput = pipe
        let read = DispatchSemaphore(value: 0)
        let result = OutputData()
        do { try task.run() } catch { return nil }
        DispatchQueue.global(qos: .utility).async {
            result.data = pipe.fileHandleForReading.readDataToEndOfFile()
            read.signal()
        }
        guard read.wait(timeout: .now() + 3) == .success else { task.terminate(); return nil }
        return try? JSONSerialization.jsonObject(with: result.data, options: .fragmentsAllowed)
    }

    private final class OutputData: @unchecked Sendable { var data = Data() }

    func stop() {
        queue.sync {
            stopped = true
            process?.terminate()
            process = nil
            state.replace(with: [:])
        }
    }

    func command(_ command: String, bundle: String) -> Bool {
        guard let current = snapshot(), current.bundle == bundle || bundle == "system.media",
              let id = ["playpause": 2, "next track": 4, "previous track": 5][command] else { return false }
        return run(["send", String(id)])
    }

    func seek(_ seconds: Double, bundle: String) -> Bool {
        guard seconds.isFinite, seconds >= 0, snapshot()?.bundle == bundle else { return false }
        return run(["seek", String(Int64(min(seconds, 1_000_000_000) * 1_000_000))])
    }

    private func run(_ arguments: [String]) -> Bool {
        guard let task = helper(arguments) else { return false }
        task.standardOutput = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in ended.signal() }
        do { try task.run() } catch { return false }
        guard ended.wait(timeout: .now() + 3) == .success else { task.terminate(); return false }
        return task.terminationStatus == 0
    }
}
