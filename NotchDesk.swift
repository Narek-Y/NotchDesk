import AppKit
import SwiftUI
import SQLite3
import ApplicationServices
import QuartzCore

@main
struct NotchDeskApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: DashboardPanel!
    private let surface = AnchoredPanelSurface(frame: .zero)
    private var transitionTimer: Timer?
    private var transitionStart = 0.0
    private var transitionDuration = 0.55
    private var transitionFrom = NSSize.zero
    private var transitionTo = NSSize.zero
    private var transitionCenter: CGFloat = 0
    private var transitionTop: CGFloat = 0
    private var transitionRadius: CGFloat = 10
    private var transitionTargetRadius: CGFloat = 10
    private var statusItem: NSStatusItem!
    private let model = DashboardModel()
    private var expanded = false
    private var lastPlaying = false
    private var hoverSince: Date?
    private var lastActivity = Date()
    private var lastPointer: NSPoint?
    private var activityMonitor: Any?
    private var requiresPointerExit = false
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var swipeMonitor: Any?
    private var expandedSize: NSSize { NSSize(width: LayoutSettings.shared.width, height: model.mode == 4 ? max(360, LayoutSettings.shared.height) : LayoutSettings.shared.height) }

    private func cameraFrame(on screen: NSScreen) -> NSRect? {
        guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
              right.minX > left.maxX, screen.safeAreaInsets.top > 0 else { return nil }
        return NSRect(x: left.maxX, y: screen.frame.maxY - screen.safeAreaInsets.top,
                      width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
    }

    private var compactSize: NSSize {
        let camera = targetScreen().flatMap(cameraFrame(on:))
        let settings = LayoutSettings.shared
        let active = settings.isEditing ? settings.preview == "Compact" : model.isPlaying || model.activeCount > 0 || model.pendingApproval != nil
        return NSSize(width: (camera?.width ?? 185) + (active ? 2 * settings.wing : settings.idleExtraWidth),
                      height: (camera?.height ?? 32) + (active ? settings.extraHeight : settings.idleExtraHeight))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = DashboardPanel(contentRect: NSRect(origin: .zero, size: compactSize),
                               styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.contentView = surface
        updateContent()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // The panel must be above the menu bar to visually join the MacBook notch.
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        positionPanel()
        panel.orderFrontRegardless()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "NotchDesk")
            button.toolTip = "Show or hide NotchDesk"
            button.action = #selector(togglePanel)
            button.target = self
        }
        activityMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel, .keyDown]) { [weak self] event in
            if event.window === self?.panel { self?.lastActivity = Date() }
            return event
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53, event.window === self?.panel { self?.collapse(); return nil }
            return event
        }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.window === self.panel, self.expanded else { return event }
            if event.locationInWindow.y < 48 {
                self.model.setSystemVolume(max(0, min(100, self.model.systemVolume + (event.scrollingDeltaY > 0 ? 2 : -2))))
                return nil
            }
            return event
        }
        swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .swipe) { [weak self] event in
            guard let self, event.window === self.panel, event.deltaX != 0 else { return event }
            self.model.mode = (self.model.mode + (event.deltaX > 0 ? 4 : 1)) % 5
            return nil
        }
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.trackHover() }
        }
        SystemNowPlaying.shared.onChange = { [weak self] in
            Task { @MainActor in self?.model.refreshSystemMusic() }
        }
        model.onModeChange = { [weak self] in
            guard let self, self.expanded else { return }
            self.updateContent()
        }
        SystemNowPlaying.shared.start()
        model.refresh()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.model.refresh()
                if self.lastPlaying != (self.model.isPlaying || self.model.activeCount > 0 || self.model.pendingApproval != nil) {
                    self.lastPlaying = self.model.isPlaying || self.model.activeCount > 0 || self.model.pendingApproval != nil
                    if !self.expanded { self.updateContent() }
                }
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(layoutChanged), name: LayoutSettings.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        SystemNowPlaying.shared.stop()
    }

    @objc private func screenChanged() { updateContent() }

    @objc private func layoutChanged() {
        if LayoutSettings.shared.isEditing { expanded = LayoutSettings.shared.preview == "Expanded" }
        lastActivity = Date()
        updateContent()
    }

    private func trackHover() {
        guard panel.isVisible, !LayoutSettings.shared.isEditing else { return }
        let pointer = NSEvent.mouseLocation
        let inside = panel.frame.insetBy(dx: -8, dy: -8).contains(pointer)
        if expanded {
            if inside, pointer != lastPointer { lastActivity = Date() }
            lastPointer = pointer
            if NSApp.modalWindow == nil, model.pendingApproval == nil,
               Date().timeIntervalSince(lastActivity) >= 5 { collapse() }
        } else if !inside {
            requiresPointerExit = false
            hoverSince = nil
        } else if !requiresPointerExit {
            if hoverSince == nil { hoverSince = Date() }
            if let hoverSince, Date().timeIntervalSince(hoverSince) > 0.25 { expand() }
        }
    }

    private func updateContent() {
        guard let panel else { return }
        transitionTimer?.invalidate()
        transitionTimer = nil
        let previousFrame = panel.frame
        let size = expanded ? expandedSize : compactSize
        let screen = targetScreen()
        let camera = screen.flatMap(cameraFrame(on:))
        LayoutSettings.shared.cameraWidth = Double(camera?.width ?? 185)
        LayoutSettings.shared.cameraHeight = Double(camera?.height ?? 32)
        let center = camera?.midX ?? screen?.frame.midX ?? previousFrame.midX
        let top = screen?.frame.maxY ?? previousFrame.maxY
        let animate = panel.isVisible && previousFrame.size != size && !LayoutSettings.shared.isEditing
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let host: NSView
        if expanded {
            let view = NSHostingView(rootView: DashboardView(model: model, size: size, notchWidth: camera?.width ?? 185, notchHeight: camera?.height ?? 32) { [weak self] in self?.collapse() })
            view.sizingOptions = []
            host = view
        } else {
            let view = NSHostingView(rootView: CompactView(model: model, width: size.width, height: size.height) { [weak self] in self?.expand() })
            view.sizingOptions = []
            host = view
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.install(host, size: size, animated: animate)
        transitionFrom = previousFrame.size
        transitionTo = size
        transitionCenter = center
        transitionTop = top
        transitionRadius = surface.radius
        transitionTargetRadius = expanded ? 22 : 10
        transitionDuration = LayoutSettings.shared.animation
        transitionStart = ProcessInfo.processInfo.systemUptime
        renderTransition(progress: animate ? 0 : 1)
        CATransaction.commit()
        if animate {
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.advanceTransition() }
            }
            transitionTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func advanceTransition() {
        let progress = min(1, (ProcessInfo.processInfo.systemUptime - transitionStart) / transitionDuration)
        renderTransition(progress: progress)
        if progress >= 1 {
            transitionTimer?.invalidate()
            transitionTimer = nil
        }
    }

    private func renderTransition(progress: Double) {
        let frame = PanelGeometry.frame(from: transitionFrom, to: transitionTo, progress: progress,
                                        centerX: transitionCenter, topY: transitionTop)
        let eased = PanelGeometry.eased(progress)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(frame, display: false)
        surface.frame = NSRect(origin: .zero, size: frame.size)
        surface.render(progress: eased, radius: transitionRadius + (transitionTargetRadius - transitionRadius) * eased)
        surface.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        CATransaction.commit()
    }

    private func expand() {
        guard !expanded else { return }
        expanded = true
        lastActivity = Date()
        lastPointer = NSEvent.mouseLocation
        updateContent()
        panel.orderFrontRegardless()
        model.refresh()
    }

    private func collapse() {
        guard expanded else { return }
        expanded = false
        hoverSince = nil
        requiresPointerExit = true
        updateContent()
        panel.orderFrontRegardless()
    }

    private func positionPanel() {
        guard let panel else { return }
        guard let screen = targetScreen() else { return }
        let frame = screen.frame
        panel.setFrameOrigin(NSPoint(x: (cameraFrame(on: screen)?.midX ?? frame.midX) - panel.frame.width / 2,
                                     y: frame.maxY - panel.frame.height))
    }

    private func targetScreen() -> NSScreen? {
        NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) != 0
        } ?? NSScreen.main ?? NSScreen.screens.first
    }

    @objc private func togglePanel() {
        if panel.isVisible { panel.orderOut(nil) }
        else { positionPanel(); panel.orderFrontRegardless(); model.refresh() }
    }
}

final class DashboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class DashboardModel: ObservableObject {
    fileprivate let coverLoader = YandexCoverLoader()
    @Published var yandexTrackPage: URL?
    @Published var coverURL: URL?
    @Published var coverData: Data?
    @Published var songTitle = "Nothing playing"
    @Published var songArtist = "Open Music or Spotify"
    @Published var sourceName = "Music"
    @Published var isPlaying = false
    @Published var musicVolume = 50.0
    @Published var position = 0.0
    @Published var duration = 0.0
    @Published var systemVolume = 50.0
    @Published var codexOpen = false
    @Published var runningAI: [String] = []
    @Published var aiChoice = "Auto"
    static let providers = ["Codex", "Claude", "Cursor", "Windsurf", "Gemini"]
    var selectedAI: String { aiChoice == "Auto" ? (runningAI.first ?? "Codex") : aiChoice }

    @Published var activeCount = 0
    @Published var workStarted: Date?
    @Published var limitSummary = "Limits unavailable"
    @Published var recentChat = "No recent local chat"
    @Published var pendingApproval: String?
    @Published var approvalCanRespond = false
    @Published var approvalPreview = false
    @Published var approvalError: String?
    @Published var approvalDiagnostic = "Approval detection: checking…"
    @Published var clock = Date()
    @Published var needsMusicAccess = false
    @Published var useSystemPlayer = false
    var onModeChange: (() -> Void)?
    @Published var mode = 0 { didSet { if oldValue != mode { onModeChange?() } } }
    let shelf = ShelfModel()

    private var lastMusicBundle: String?
    private var lastTrackIdentity: String?
    private var refreshInFlight = false
    private var lastCodexRefresh = Date.distantPast

    func respondToApproval(_ decision: CodexApprovalReader.Decision) {
        if approvalPreview {
            approvalPreview = false
            pendingApproval = nil
            return
        }
        Task.detached(priority: .userInitiated) { [self] in
            let success = CodexApprovalReader.respond(decision)
            await MainActor.run {
                if success { self.pendingApproval = nil; self.approvalError = nil }
                else { self.approvalError = "Open Codex to decide"; self.openApp("com.openai.codex") }
            }
        }
    }

    func refresh() {
        clock = Date()
        codexOpen = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.openai.codex" }
        let runningNames = NSWorkspace.shared.runningApplications.map { $0.localizedName ?? "" }
        runningAI = Self.providers.filter { $0 == "Codex" ? codexOpen : runningNames.contains($0) }
        if !approvalPreview {
            let approval = CodexApprovalReader.pending()
            pendingApproval = approval?.message
            approvalCanRespond = false
            approvalDiagnostic = CodexApprovalReader.diagnostic()
        }
        guard !refreshInFlight else { return }
        refreshInFlight = true
        let systemPlayer = useSystemPlayer
        let refreshCodex = Date().timeIntervalSince(lastCodexRefresh) >= 3
        if refreshCodex { lastCodexRefresh = Date() }
        Task.detached(priority: .utility) { [self] in
            SystemNowPlaying.shared.reconcile()
            let music = systemPlayer ? MusicBridge.systemPlayerSnapshot() : MusicBridge.snapshot()
            let codex = refreshCodex ? CodexReader.snapshot() : nil
            let limits = refreshCodex ? CodexReader.limits() : nil
            let volume = MusicBridge.systemVolume()
            await MainActor.run {
                self.applyMusic(SystemNowPlaying.shared.snapshot() ?? music)
                self.systemVolume = Double(volume)
                if let codex {
                    self.activeCount = codex.activeCount
                    self.workStarted = codex.workStarted
                    self.recentChat = codex.recentTitle
                }
                if let limits { self.limitSummary = limits }
                self.refreshInFlight = false
            }
        }
    }

    func refreshSystemMusic() {
        if let music = SystemNowPlaying.shared.snapshot() { applyMusic(music) }
        else { refresh() }
    }

    private func applyMusic(_ music: MusicSnapshot) {
        let newTrackPage = music.yandexTrackPage != nil && self.yandexTrackPage != music.yandexTrackPage
        let sameTrack = self.lastTrackIdentity == music.trackIdentity && !newTrackPage && self.songTitle == music.title && self.songArtist == music.artist && self.lastMusicBundle == music.bundle
        if !sameTrack || music.yandexTrackPage != nil { self.yandexTrackPage = music.yandexTrackPage }
        if newTrackPage && self.coverURL == music.coverURL {
            self.coverURL = nil
        } else if !sameTrack || music.coverURL != nil {
            self.coverURL = music.coverURL
        }
        if !sameTrack || music.coverData != nil { self.coverData = music.coverData }
        self.songTitle = music.title
        self.songArtist = music.artist
        self.sourceName = music.source
        self.isPlaying = music.playing
        self.musicVolume = Double(music.volume)
        self.position = music.position
        self.duration = music.duration
        self.lastMusicBundle = music.bundle
        self.needsMusicAccess = music.needsAccess
        self.lastTrackIdentity = music.trackIdentity
    }

    func media(_ command: String) {
        guard let bundle = lastMusicBundle else { return }
        Task.detached(priority: .userInitiated) {
            MusicBridge.command(command, bundle: bundle)
            await MainActor.run { self.refresh() }
            if command == "next track" || command == "previous track" {
                for delay in [250, 500, 750] {
                    try? await Task.sleep(for: .milliseconds(delay))
                    await MainActor.run { self.refresh() }
                }
            }
        }
    }

    func requestMusicAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options),
           let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(settings)
        }
        refresh()
    }

    func chooseSystemPlayer(_ enabled: Bool) {
        useSystemPlayer = enabled
        refresh()
    }

    func seek(_ value: Double) {
        guard let bundle = lastMusicBundle, duration > 0 else { return }
        position = value
        Task.detached { MusicBridge.seek(value, bundle: bundle) }
    }

    func setMusicVolume(_ value: Double) {
        musicVolume = value
        guard let bundle = lastMusicBundle else { return }
        Task.detached(priority: .userInitiated) { MusicBridge.setMusicVolume(Int(value), bundle: bundle) }
    }

    func setSystemVolume(_ value: Double) {
        systemVolume = value
        Task.detached(priority: .userInitiated) { MusicBridge.setSystemVolume(Int(value)) }
    }

    func openApp(_ bundleID: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

struct MusicSnapshot {
    var title: String
    var artist: String
    var source: String
    var playing: Bool
    var volume: Int
    var bundle: String?
    var needsAccess = false
    var position = 0.0
    var duration = 0.0
    var coverURL: URL? = nil
    var coverData: Data? = nil
    var yandexTrackPage: URL? = nil
    var trackIdentity: String? = nil
    var systemMetadata = false
}

private enum MusicBridge {
    static func run(_ script: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: script)?.executeAndReturnError(&error)
        return error == nil ? result : nil
    }

    static func snapshot() -> MusicSnapshot {
        if let music = SystemNowPlaying.shared.snapshot() { return music }
        let running = NSWorkspace.shared.runningApplications
        var candidates: [MusicSnapshot] = []
        if let yandex = running.first(where: { $0.bundleIdentifier == "ru.yandex.desktop.music" }) {
            candidates.append(YandexBridge.snapshot(pid: yandex.processIdentifier))
        }
        let sources = [("com.apple.Music", "Apple Music"), ("com.spotify.client", "Spotify")]
        for (bundle, name) in sources where running.contains(where: { $0.bundleIdentifier == bundle }) {
            let artProperty = bundle == "com.spotify.client" ? "artwork url of current track" : "raw data of artwork 1 of current track"
            let script = """
            tell application id "\(bundle)"
                try
                    set cover to missing value
                    try
                        set cover to \(artProperty)
                    end try
                    return {player state as text, name of current track, artist of current track, sound volume, player position, duration of current track, cover}
                on error
                    return {"stopped", "Nothing playing", "\(name)", 50}
                end try
            end tell
            """
            if let list = run(script), list.numberOfItems >= 4 {
                let cover = list.atIndex(7)
                let url = bundle == "com.spotify.client" ? cover?.stringValue.flatMap(URL.init(string:)) : nil
                let data = bundle == "com.apple.Music" ? cover?.data : nil
                candidates.append(MusicSnapshot(title: list.atIndex(2)?.stringValue ?? "Nothing playing",
                                     artist: list.atIndex(3)?.stringValue ?? name,
                                     source: name,
                                     playing: list.atIndex(1)?.stringValue == "playing",
                                     volume: Int(list.atIndex(4)?.int32Value ?? 50),
                                     bundle: bundle, position: list.atIndex(5)?.doubleValue ?? 0,
                                     duration: (list.atIndex(6)?.doubleValue ?? 0) / (bundle == "com.spotify.client" ? 1000 : 1),
                                     coverURL: url?.scheme == "https" ? url : nil, coverData: data))
                continue
            }
            candidates.append(MusicSnapshot(title: "Allow music access", artist: "macOS may ask for permission",
                                            source: name, playing: false, volume: 50, bundle: bundle))
        }
        return candidates.first(where: { $0.playing }) ?? candidates.first ??
            MusicSnapshot(title: "Nothing playing", artist: "Open a music app",
                          source: "Music", playing: false, volume: 50, bundle: nil)
    }

    static func systemPlayerSnapshot() -> MusicSnapshot {
        if let music = SystemNowPlaying.shared.snapshot() { return music }
        return MusicSnapshot(title: "System media player", artist: "Controls the current music app or browser",
                      source: "Other apps", playing: false, volume: systemVolume(),
                      bundle: "system.media", needsAccess: !AXIsProcessTrusted())
    }

    static func command(_ command: String, bundle: String) {
        let allowed = ["playpause", "next track", "previous track"]
        guard allowed.contains(command) else { return }
        if SystemNowPlaying.shared.command(command, bundle: bundle) { return }
        if bundle == "system.media" { SystemMediaKeys.command(command); return }
        if bundle == "ru.yandex.desktop.music" { YandexBridge.command(command); return }
        _ = run("tell application id \"\(bundle)\" to \(command)")
    }

    static func seek(_ seconds: Double, bundle: String) {
        if SystemNowPlaying.shared.seek(seconds, bundle: bundle) { return }
        guard ["com.apple.Music", "com.spotify.client"].contains(bundle), seconds.isFinite else { return }
        _ = run("tell application id \"\(bundle)\" to set player position to \(max(0, seconds))")
    }

    static func setMusicVolume(_ volume: Int, bundle: String) {
        if bundle == "system.media" { setSystemVolume(volume); return }
        if bundle == "ru.yandex.desktop.music" { YandexBridge.setVolume(volume); return }
        _ = run("tell application id \"\(bundle)\" to set sound volume to \(max(0, min(100, volume)))")
    }

    static func systemVolume() -> Int {
        Int(run("output volume of (get volume settings)")?.int32Value ?? 50)
    }

    static func setSystemVolume(_ volume: Int) {
        _ = run("set volume output volume \(max(0, min(100, volume)))")
    }
}

private enum SystemMediaKeys {
    static func command(_ command: String) {
        guard AXIsProcessTrusted() else { return }
        let code: Int32
        switch command {
        case "playpause": code = 16
        case "next track": code = 17
        case "previous track": code = 18
        default: return
        }
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data = Int((code << 16) | (down ? 0xA00 : 0xB00))
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                           modifierFlags: flags, timestamp: 0,
                                           windowNumber: 0, context: nil, subtype: 8,
                                           data1: data, data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
            if down { usleep(1000) }
        }
    }
}

private enum YandexBridge {
    private static let bundleID = "ru.yandex.desktop.music"

    static func snapshot(pid: pid_t) -> MusicSnapshot {
        guard AXIsProcessTrusted() else {
            return MusicSnapshot(title: "Enable player access", artist: "Needed for Yandex Music",
                                 source: "Yandex Music", playing: false, volume: 50,
                                 bundle: bundleID, needsAccess: true)
        }
        let allNodes = elements(pid: pid)
        let nodes = playerElements(allNodes)
        guard allNodes.contains(where: { attribute($0, kAXRoleAttribute) == "AXWebArea" }) else {
            return MusicSnapshot(title: "Open Yandex Music", artist: "Keep the player window open",
                                 source: "Yandex Music", playing: false, volume: 50, bundle: bundleID)
        }
        let cover = nodes.lazy.filter { attribute($0, kAXRoleAttribute) == "AXImage" }
            .compactMap { element -> URL? in
                var raw: CFTypeRef?
                guard AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &raw) == .success else { return nil }
                let url = (raw as? URL) ?? (raw as? String).flatMap(URL.init(string:))
                guard let url, url.scheme == "https", let host = url.host?.lowercased(),
                      host == "avatars.yandex.net" || host.hasSuffix(".yandex.net") || host == "avatars.mds.yandex.net" else { return nil }
                return url
            }.first
        let playerCover = nodes.count == allNodes.count ? nil : cover
        let trackElement = nodes.first { label($0).hasPrefix("Track ") || label($0).hasPrefix("Трек ") }
        let track = trackElement.map { String(label($0).split(separator: " ", maxSplits: 1).last ?? "") }
        let page = trackElement.flatMap { element -> URL? in
            var raw: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &raw)
            if raw == nil { AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &raw) }
            guard let url = (raw as? URL) ?? (raw as? String).flatMap(URL.init(string:)),
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            let identifiers = components.queryItems ?? []
            guard let album = identifiers.first(where: { $0.name == "albumId" })?.value.flatMap(Int.init),
                  let track = identifiers.first(where: { $0.name == "trackId" })?.value.flatMap(Int.init),
                  album > 0, track > 0 else { return nil }
            return URL(string: "https://music.yandex.ru/album/\(album)/track/\(track)")
        }
        let artist = nodes.first(where: { attribute($0, kAXDescriptionAttribute).hasPrefix("Artist ") })
            .map { String(attribute($0, kAXDescriptionAttribute).dropFirst(7)) }
        let slider = nodes.first(where: { attribute($0, kAXDescriptionAttribute) == "Manage volume" })
        let volume = slider.map { Int((number($0, kAXValueAttribute) ?? 0.5) * 100) } ?? 50
        return MusicSnapshot(title: track ?? "Nothing playing", artist: artist ?? "Yandex Music",
                             source: "Yandex Music", playing: nodes.contains { label($0) == "Pause" || label($0) == "Пауза" }, volume: volume,
                             bundle: bundleID, coverURL: playerCover, yandexTrackPage: page)
    }

    static func command(_ command: String) {
        guard AXIsProcessTrusted(), let pid = processID() else { return }
        let labels = command == "next track" ? ["Next song", "Следующий трек"] :
                    command == "previous track" ? ["Previous song", "Предыдущий трек"] : ["Playback", "Pause", "Play", "Пауза", "Воспроизвести"]
        if let button = playerElements(elements(pid: pid)).first(where: { labels.contains(label($0)) }) {
            _ = AXUIElementPerformAction(button, kAXPressAction as CFString)
        }
    }

    static func setVolume(_ volume: Int) {
        guard AXIsProcessTrusted(), let pid = processID() else { return }
        if let slider = playerElements(elements(pid: pid)).first(where: { attribute($0, kAXDescriptionAttribute) == "Manage volume" }) {
            _ = AXUIElementSetAttributeValue(slider, kAXValueAttribute as CFString,
                                             NSNumber(value: Double(max(0, min(100, volume))) / 100))
        }
    }

    private static func processID() -> pid_t? {
        NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID })?.processIdentifier
    }

    private static func elements(pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var windows: CFTypeRef?
        AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows)
        return descendants((windows as? [AXUIElement]).flatMap { $0.isEmpty ? nil : $0 } ?? [app], limit: 1500)
    }

    private static func playerElements(_ nodes: [AXUIElement]) -> [AXUIElement] {
        guard let player = nodes.first(where: {
            ["Player", "Плеер"].contains(label($0)) && attribute($0, kAXRoleAttribute) == "AXGroup"
        }) else { return nodes }
        return descendants([player], limit: 150)
    }

    private static func descendants(_ roots: [AXUIElement], limit: Int) -> [AXUIElement] {
        var result: [AXUIElement] = []
        var stack = roots
        while let element = stack.popLast(), result.count < limit {
            result.append(element)
            var raw: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &raw) == .success,
               let children = raw as? [AXUIElement] {
                stack.append(contentsOf: children)
            }
        }
        return result
    }

    private static func label(_ element: AXUIElement) -> String {
        let description = attribute(element, kAXDescriptionAttribute)
        return description.isEmpty ? attribute(element, kAXTitleAttribute) : description
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> String {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &raw) == .success else { return "" }
        return raw as? String ?? ""
    }

    private static func number(_ element: AXUIElement, _ key: String) -> Double? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &raw) == .success else { return nil }
        return (raw as? NSNumber)?.doubleValue
    }
}

private struct CodexSnapshot {
    var activeCount: Int
    var workStarted: Date? = nil
    var recentTitle: String
}

private enum CodexReader {
    static func limits() -> String {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
        // Resumed chats keep their original creation-date directory. Discover
        // sessions across all dates, then prioritize recently updated files.
        let enumerator = FileManager.default.enumerator(at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles])
        let files = (enumerator?.allObjects as? [URL] ?? [])
            .filter { $0.pathExtension == "jsonl" }.compactMap { url -> (URL, Date)? in
                guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                      values.isRegularFile == true, let date = values.contentModificationDate else { return nil }
                return (url, date)
            }.sorted { $0.1 > $1.1 }
        var latest = ""
        var result = "Limits unavailable"
        for (url, _) in files.prefix(6) {
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            guard let end = try? handle.seekToEnd(), (try? handle.seek(toOffset: end > 1_000_000 ? end - 1_000_000 : 0)) != nil,
                  let data = try? handle.read(upToCount: 1_000_000) else { continue }
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
                guard let event = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                      let timestamp = event["timestamp"] as? String,
                      let payload = event["payload"] as? [String: Any],
                      let limits = payload["rate_limits"] as? [String: Any], limits["limit_id"] as? String == "codex" else { continue }
                guard timestamp > latest else { break }
                let values = ["primary", "secondary"].compactMap { key -> String? in
                    guard let window = limits[key] as? [String: Any], let used = window["used_percent"] as? Double,
                          used.isFinite, let minutes = window["window_minutes"] as? Int,
                          let reset = window["resets_at"] as? Double, reset > Date().timeIntervalSince1970 else { return nil }
                    let name = minutes == 10080 ? "7d" : minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes)m"
                    return "\(name): \(Int(max(0, min(100, 100 - used))))%"
                }
                latest = timestamp
                result = values.isEmpty ? "Awaiting limit update" : values.joined(separator: " · ")
                break
            }
        }
        return result
    }

    static func snapshot() -> CodexSnapshot {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dbPath = home + "/.codex/thread_history_1.sqlite"
        let statePath = home + "/.codex/state_5.sqlite"
        guard FileManager.default.fileExists(atPath: dbPath), FileManager.default.fileExists(atPath: statePath) else {
            return CodexSnapshot(activeCount: 0, recentTitle: "Local chat history unavailable")
        }
        var db: OpaquePointer?
        let uri = "file:\(dbPath)?mode=ro"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK, let db else {
            return CodexSnapshot(activeCount: 0, recentTitle: "Local chat history unavailable")
        }
        defer { sqlite3_close(db) }
        let attach = "ATTACH DATABASE 'file:\(statePath)?mode=ro' AS state"
        guard sqlite3_exec(db, attach, nil, nil, nil) == SQLITE_OK else {
            return CodexSnapshot(activeCount: 0, recentTitle: "Local chat history unavailable")
        }
        // The local Codex schema is read only. A recent inProgress turn is treated as active.
        let sql = """
        SELECT COALESCE(NULLIF(t.name, ''), NULLIF(t.title, ''), 'Untitled chat'), h.status, h.started_at
        FROM state.threads t
        JOIN thread_turns h ON h.thread_id = t.id
        WHERE t.archived = 0
          AND t.source IN ('cli', 'vscode', '{"custom":"atlas"}', '{"custom":"chatgpt"}')
          AND t.attached_thread_parent_id IS NULL
          AND h.started_at = (
          SELECT MAX(h2.started_at) FROM thread_turns h2 WHERE h2.thread_id = t.id
        )
        ORDER BY h.started_at DESC LIMIT 20
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            return CodexSnapshot(activeCount: 0, recentTitle: "Local chat history unavailable")
        }
        defer { sqlite3_finalize(statement) }
        let now = Date().timeIntervalSince1970
        var active = 0
        var workStarted: Date?
        var recent = "No recent local chat"
        var first = true
        while sqlite3_step(statement) == SQLITE_ROW {
            let title = sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? "Untitled chat"
            let status = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
            let started = Double(sqlite3_column_int64(statement, 2))
            if first { recent = title; first = false }
            if status == "inProgress" && started > 0 && now - started < 3600 {
                active += 1
                if workStarted == nil { workStarted = Date(timeIntervalSince1970: started); recent = title }
            }
        }
        return CodexSnapshot(activeCount: active, workStarted: workStarted, recentTitle: recent)
    }
}

private struct CompactView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: DashboardModel
    @ObservedObject private var layout = LayoutSettings.shared
    let width: CGFloat
    let height: CGFloat
    let expand: () -> Void

    var body: some View {
        Button(action: expand) {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || (!model.isPlaying && model.activeCount == 0 && model.pendingApproval == nil))) { tick in
                let phase = tick.date.timeIntervalSinceReferenceDate
                let pulse = reduceMotion ? 1 : (1 + cos(phase * .pi)) / 2
                HStack {
                    Group {
                        if model.isPlaying, let data = model.coverData, let cover = NSImage(data: data) {
                            Image(nsImage: cover).resizable().scaledToFill()
                        } else if model.isPlaying, let url = model.yandexTrackPage ?? model.coverURL {
                            YandexPageCover(page: url, loader: model.coverLoader, fallback: model.coverURL)
                        } else {
                            Image(systemName: model.isPlaying ? "music.note" : "sparkle")
                                .font(.system(size: 11, weight: .bold))
                                .scaleEffect(model.activeCount > 0 || model.pendingApproval != nil ? 0.88 + 0.12 * pulse : 1)
                        }
                    }.frame(width: layout.icon, height: layout.icon)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay {
                            if model.pendingApproval != nil {
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(Color.orange, lineWidth: 2)
                            }
                        }
                        .frame(width: layout.wing)
                    Spacer(minLength: 0)
                    if model.pendingApproval != nil {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                            .opacity(0.55 + 0.45 * pulse)
                            .frame(width: layout.wing)
                    } else if model.isPlaying {
                        HStack(spacing: 2) {
                            ForEach(0..<3) { index in
                                let level = reduceMotion ? 0.6 : (1 + sin(phase * 8 + Double(index) * 1.7)) / 2
                                Capsule().frame(width: 2, height: 3 + 8 * level)
                            }
                        }.frame(width: layout.wing, height: 12)
                    } else {
                        Circle().frame(width: 7, height: 7)
                            .opacity(0.36 + 0.64 * pulse)
                            .frame(width: layout.wing)
                    }
                }
                .foregroundStyle(model.pendingApproval != nil ? Color.orange : model.isPlaying ? Color.red : Color.cyan)
                .opacity(layout.isEditing ? (layout.preview == "Compact" ? 1 : 0) : (model.isPlaying || model.activeCount > 0 || model.pendingApproval != nil ? 1 : 0))
                .accessibilityHidden(true)
            }
            .padding(.top, 0)
            .frame(width: width, height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open music and Codex controls")
        .help("Open music and Codex controls")
    }
}

private struct YandexPageCover: View {
    let page: URL
    @ObservedObject var loader: YandexCoverLoader
    var fallback: URL? = nil

    var body: some View {
        Group {
            if let cover = loader.image, loader.page == page {
                Image(nsImage: cover).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").foregroundStyle(.pink)
            }
        }.task(id: page) { await loader.load(page, fallback: fallback) }
    }
}

@MainActor private final class YandexCoverLoader: ObservableObject {
    @Published var image: NSImage?
    private(set) var page: URL?
    private var cache: [URL: NSImage] = [:]

    func load(_ page: URL, fallback: URL? = nil) async {
        self.page = page
        image = cache[page]
        guard image == nil else { return }
        if page.host != "music.yandex.ru" {
            await fetchImage(page, for: page)
            return
        }
        let lookup = await pageImageURL(page)
        if let url = lookup ?? fallback { await fetchImage(url, for: page) }
    }

    private func pageImageURL(_ page: URL) async -> URL? {
        var request = URLRequest(url: page, timeoutInterval: 5)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: data, encoding: .utf8), !Task.isCancelled, self.page == page else { return nil }
        let pattern = #"(?i)<meta\b[^>]*(?:property|name)=["']og:image["'][^>]*content=["']([^"']+)["']|<meta\b[^>]*content=["']([^"']+)["'][^>]*(?:property|name)=["']og:image["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: match.range(at: 1).location != NSNotFound ? 1 : 2), in: html),
              let url = URL(string: html[range].replacingOccurrences(of: "&amp;", with: "&")),
              url.scheme == "https", let host = url.host, host.hasSuffix(".yandex.net") else { return nil }
        return url
    }

    private func fetchImage(_ url: URL, for page: URL) async {
        let request = URLRequest(url: url, timeoutInterval: 5)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let cover = NSImage(data: data), !Task.isCancelled, self.page == page else { return }
        if cache.count >= 30 { cache.removeAll() }
        cache[page] = cover
        image = cover
    }
}

private struct DashboardView: View {
    @ObservedObject var model: DashboardModel
    let size: NSSize
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 13) {
            HStack(spacing: 13) {
                Menu {
                    Picker("AI source", selection: $model.aiChoice) {
                        ForEach(["Auto"] + DashboardModel.providers, id: \.self) { Text($0).tag($0) }
                    }
                    Button("Open Codex") { model.openApp("com.openai.codex") }
                } label: { Label(model.selectedAI, systemImage: "chevron.left.forwardslash.chevron.right") }
                .menuStyle(.borderlessButton).frame(width: 114, alignment: .leading)
                Button { model.mode = model.mode == 3 ? 0 : 3 } label: { Label("Tray", systemImage: "tray") }
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "speaker.wave.2.fill")
                    Slider(value: Binding(get: { model.systemVolume }, set: { model.setSystemVolume($0) }), in: 0...100)
                        .accessibilityLabel("Mac volume")
                }.controlSize(.mini).frame(width: 95)
                Menu {
                    Button("Auto: Yandex, Music, Spotify") { model.chooseSystemPlayer(false) }
                    Button("Other apps and browsers") { model.chooseSystemPlayer(true) }
                    Button(model.mode == 4 ? "Hide Mirror" : "Mirror") { model.mode = model.mode == 4 ? 0 : 4 }
                    Button("Test approval alert") {
                        model.approvalPreview.toggle()
                        model.pendingApproval = model.approvalPreview ? "Test: Codex needs your approval" : nil
                        model.approvalCanRespond = model.approvalPreview
                    }
                    Button(model.approvalDiagnostic) {}.disabled(true)
                    Button("Developer panel…") { LayoutSettingsWindow.shared.show() }
                    Divider()
                    Button("Quit NotchDesk") { NSApplication.shared.terminate(nil) }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
                Button(action: dismiss) { Image(systemName: "xmark") }.accessibilityLabel("Close panel")
            }.font(.system(size: 13, weight: .semibold)).buttonStyle(.plain).frame(height: 24)
            Group {
            if model.mode == 4 {
                MirrorView()
            } else if model.mode == 3 {
                ShelfView(shelf: model.shelf)
            } else {
                HStack(spacing: 13) {
                    HStack(spacing: 9) {
                        Button { model.openApp(model.sourceName == "Spotify" ? "com.spotify.client" : model.sourceName == "Apple Music" ? "com.apple.Music" : "ru.yandex.desktop.music") } label: {
                            RoundedRectangle(cornerRadius: 10).fill(.pink.opacity(0.16))
                                .overlay {
                                    if let data = model.coverData, let cover = NSImage(data: data) {
                                        Image(nsImage: cover).resizable().scaledToFill()
                                    } else if let url = model.yandexTrackPage ?? model.coverURL {
                                        YandexPageCover(page: url, loader: model.coverLoader, fallback: model.coverURL)
                                    } else {
                                        Image(systemName: "music.note").foregroundStyle(.pink)
                                    }
                                }
                                .frame(width: 76, height: 76)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain).accessibilityLabel("Open music app")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.songTitle).font(.system(size: 13, weight: .bold)).lineLimit(1)
                            Text(model.songArtist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            if model.needsMusicAccess {
                                Button("Open access settings") { model.requestMusicAccess() }
                                    .buttonStyle(.plain).foregroundStyle(.pink)
                                    .help("If NotchDesk is already enabled, remove the old entry and add the current app.")
                            } else {
                                HStack(spacing: 18) {
                                    mediaButton("backward.fill") { model.media("previous track") }
                                    mediaButton(model.useSystemPlayer ? "playpause.fill" : model.isPlaying ? "pause.fill" : "play.fill") { model.media("playpause") }
                                    mediaButton("forward.fill") { model.media("next track") }
                                }
                                TrackProgressView(model: model)
                            }
                        }
                        Spacer(minLength: 0)
                    }.frame(width: 230)
                    Divider().frame(height: 58)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Label(model.selectedAI, systemImage: "circle.fill").foregroundStyle(model.runningAI.contains(model.selectedAI) ? .green : .secondary)
                                .font(.system(size: 12, weight: .semibold))
                            Spacer(minLength: 0)
                            if model.selectedAI == "Codex", let start = model.workStarted {
                                Text(start, style: .timer).monospacedDigit().font(.system(size: 10))
                                    .fixedSize().accessibilityLabel("Elapsed time for current Codex turn")
                            }
                        }
                        if model.selectedAI != "Codex" {
                            Text(model.runningAI.contains(model.selectedAI) ? "App open" : "App closed").foregroundStyle(.secondary)
                        } else {
                        if let approval = model.pendingApproval {
                            Label(approval, systemImage: "exclamationmark.circle.fill")
                                .foregroundStyle(.orange).lineLimit(1)
                            if model.approvalCanRespond || model.approvalPreview {
                                HStack(spacing: 6) {
                                    Button("No") { model.respondToApproval(.reject) }
                                    Button("Yes") { model.respondToApproval(.approve) }
                                        .tint(.orange)
                                }.controlSize(.mini)
                            } else {
                                Button("Review in Codex") { model.openApp("com.openai.codex") }
                                    .controlSize(.mini)
                            }
                            if let error = model.approvalError {
                                Text(error).font(.system(size: 9)).foregroundStyle(.orange).lineLimit(1)
                            }
                        } else if model.activeCount > 0 { Text(model.recentChat).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                        if model.pendingApproval == nil { ForEach(model.limitSummary.components(separatedBy: " · "), id: \.self) { limit in
                            let parts = limit.components(separatedBy: ": ")
                            if parts.count == 2, let percent = Double(parts[1].dropLast()) {
                                HStack(spacing: 4) {
                                    Text(parts[0]).frame(width: 15, alignment: .leading)
                                    ProgressView(value: percent, total: 100)
                                        .progressViewStyle(.linear).tint(.white).controlSize(.mini)
                                        .accessibilityLabel(parts[0] + " remaining")
                                    Text(parts[1]).monospacedDigit().frame(width: 29, alignment: .trailing)
                                }.help("Remaining quota from the latest local Codex usage report")
                            } else {
                                Text(limit).lineLimit(1)
                            }
                        } }

                        }
                    }.font(.system(size: 10)).frame(width: 130, alignment: .leading)
                    Divider().frame(height: 58)
                    HUDCalendarView()
                }.frame(height: max(86, size.height - 64))
            }
            }.frame(height: max(86, size.height - 64))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 17)
        .padding(.top, 15)
        .padding(.bottom, 6)
        .frame(width: size.width, height: size.height)
        .foregroundStyle(.white)
        .onExitCommand(perform: dismiss)

    }

    private func mediaButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 18, height: 20) }
            .buttonStyle(.plain).disabled(model.sourceName == "Music" || model.needsMusicAccess)
    }

    private func quickButton(_ icon: String, _ label: String, _ bundle: String) -> some View {
        Button { model.openApp(bundle) } label: {
            Image(systemName: icon).help("Open \(label)")
        }.buttonStyle(IconButtonStyle())
    }
}

private extension View {
    func card() -> some View {
        self.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(red: 0.078, green: 0.094, blue: 0.129)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(red: 0.141, green: 0.169, blue: 0.227), lineWidth: 1))
    }
}

private struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(7)
            .background(Circle().fill(.white.opacity(configuration.isPressed ? 0.2 : 0.08)))
    }
}

private struct PillButtonStyle: ButtonStyle {
    var tint: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(tint.opacity(configuration.isPressed ? 0.35 : 0.22)))
            .foregroundStyle(tint)
    }
}

private final class TrackSliderState: ObservableObject {
    @Published var dragging = false
    @Published var draft = 0.0
}

private struct TrackProgressView: View {
    @ObservedObject var model: DashboardModel
    @StateObject private var state = TrackSliderState()
    private func time(_ seconds: Double) -> String {
        let value = Int(max(0, seconds.isFinite ? seconds : 0))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
    var body: some View {
        VStack(spacing: 0) {
            Slider(value: Binding(get: { state.dragging ? state.draft : min(model.position, max(1, model.duration)) },
                                  set: { state.draft = $0 }), in: 0...max(1, model.duration), onEditingChanged: { editing in
                if editing { state.draft = model.position }
                state.dragging = editing
                if !editing { model.seek(state.draft) }
            })
            .controlSize(.mini).tint(.pink).frame(height: 12)
            .disabled(model.duration <= 0).accessibilityLabel("Song progress")
            HStack {
                Text(time(state.dragging ? state.draft : model.position))
                Spacer()
                Text(model.duration > 0 ? time(model.duration) : "--:--")
            }.font(.system(size: 8, design: .monospaced)).foregroundStyle(.secondary)
        }
    }
}
