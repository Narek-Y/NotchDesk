import AppKit
import QuartzCore

struct PanelGeometry {
    static func eased(_ progress: Double) -> Double {
        let t = min(1, max(0, progress))
        return t * t * (3 - 2 * t)
    }
    static func frame(from: NSSize, to: NSSize, progress: Double, centerX: CGFloat, topY: CGFloat) -> NSRect {
        let p = eased(progress)
        let width = from.width + (to.width - from.width) * p
        let height = from.height + (to.height - from.height) * p
        return NSRect(x: centerX - width / 2, y: topY - height, width: width, height: height)
    }
}

// This is the window's permanent content view. SwiftUI hosts never become the
// window contentView during a transition, so their intrinsic size cannot move it.
@MainActor
final class AnchoredPanelSurface: NSView {
    override var isFlipped: Bool { true }
    private var incoming: NSView?
    private var outgoing: NSView?
    private var incomingSize = NSSize.zero
    private var outgoingSize = NSSize.zero
    private var outgoingOpacity: CGFloat = 1
    var radius: CGFloat = 10 {
        didSet { layer?.cornerRadius = radius }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        layer?.cornerRadius = radius
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func install(_ view: NSView, size: NSSize, animated: Bool) {
        outgoing?.removeFromSuperview()
        outgoing = incoming
        outgoingSize = incomingSize
        outgoingOpacity = outgoing?.alphaValue ?? 1
        incoming = view
        incomingSize = size
        view.alphaValue = animated ? 0 : 1
        addSubview(view)
        if !animated { finish() }
        placeChildren()
    }

    func render(progress: Double, radius: CGFloat) {
        self.radius = radius
        incoming?.alphaValue = progress
        outgoing?.alphaValue = outgoingOpacity * (1 - progress)
        placeChildren()
        if progress >= 1 { finish() }
    }

    override func layout() {
        super.layout()
        placeChildren()
    }
    private func placeChildren() {
        // A flipped container makes y=0 the top, for both old and new content.
        incoming?.frame = NSRect(x: (bounds.width - incomingSize.width) / 2, y: 0,
                                 width: incomingSize.width, height: incomingSize.height)
        outgoing?.frame = NSRect(x: (bounds.width - outgoingSize.width) / 2, y: 0,
                                 width: outgoingSize.width, height: outgoingSize.height)
    }
    private func finish() {
        outgoing?.removeFromSuperview()
        outgoing = nil
        incoming?.alphaValue = 1
    }
}
