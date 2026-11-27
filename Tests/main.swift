import AppKit
var state = NowPlayingState()
let artA = Data([1, 2, 3])
let artB = Data([4, 5, 6])
var a: [String: Any] = ["bundleIdentifier": "ru.yandex.desktop.music", "contentItemIdentifier": "A", "title": "Трек А", "artist": "Исполнитель", "artworkData": artA.base64EncodedString(), "playing": true, "elapsedTime": 10.0, "duration": 120.0]
state.replace(with: a)
assert(state.snapshot?.title == "Трек А" && state.snapshot?.coverData == artA)
a.removeValue(forKey: "artworkData")
state.replace(with: a)
assert(state.snapshot?.coverData == artA, "Missing same-track art must stay visible")
a["title"] = "Трек Б"; a["contentItemIdentifier"] = "B"
state.replace(with: a)
assert(state.snapshot?.title == "Трек Б" && state.snapshot?.coverData == nil, "Never use old cover for next track")
a["artworkData"] = artB.base64EncodedString()
state.replace(with: a)
assert(state.snapshot?.coverData == artB)
a["contentItemIdentifier"] = "C"
a.removeValue(forKey: "artworkData")
state.replace(with: a)
assert(state.snapshot?.coverData == nil, "Different recordings with same title must not share art")
state.replace(with: [:])
assert(state.snapshot == nil, "Player exit must clear state")
print("PASS: title changes, same-track artwork retention, delayed artwork, identity changes, player exit")

for (from, to) in [(NSSize(width: 900, height: 240), NSSize(width: 247, height: 36)),
                   (NSSize(width: 247, height: 36), NSSize(width: 640, height: 166)),
                   (NSSize(width: 710, height: 192), NSSize(width: 185, height: 32))] {
    for tick in 0...240 {
        let frame = PanelGeometry.frame(from: from, to: to, progress: Double(tick) / 240, centerX: 756, topY: 982)
        assert(abs(frame.maxY - 982) < 0.000001, "Window top must never fall below screen top")
        assert(abs(frame.midX - 756) < 0.000001, "Window center must not drift")
        assert(frame.height >= min(from.height, to.height) && frame.height <= max(from.height, to.height))
    }
}
MainActor.assumeIsolated {
let shell = AnchoredPanelSurface(frame: NSRect(x: 0, y: 0, width: 900, height: 240))
let oldHost = NSView(frame: .zero)
shell.install(oldHost, size: NSSize(width: 900, height: 240), animated: false)
let newHost = NSView(frame: .zero)
shell.install(newHost, size: NSSize(width: 247, height: 36), animated: true)
assert(shell.frame.size == NSSize(width: 900, height: 240), "Replacing content must not resize its shell")
for tick in 0...60 {
    let progress = Double(tick) / 60
    let frame = PanelGeometry.frame(from: NSSize(width: 900, height: 240), to: NSSize(width: 247, height: 36), progress: progress, centerX: 756, topY: 982)
    shell.frame = NSRect(origin: .zero, size: frame.size)
    shell.render(progress: progress, radius: 22 - 12 * progress)
    assert(newHost.frame.minY == 0, "Compact content must be attached to top from the first frame")
    assert(abs(newHost.frame.midX - shell.bounds.midX) < 0.000001)
}
assert(shell.subviews.count == 1, "Outgoing view must be removed")
print("PASS: anchored opening/closing, interrupted sizes, top-aligned content, transition cleanup")

}
