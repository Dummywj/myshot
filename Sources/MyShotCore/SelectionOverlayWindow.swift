import AppKit
import QuartzCore

final class SelectionOverlayWindow: NSPanel {
    let selectionView: SelectionOverlayView

    init(snapshot: DisplaySnapshot) {
        selectionView = SelectionOverlayView(snapshot: snapshot)
        super.init(contentRect: snapshot.screenFrame, styleMask: [.borderless],
                   backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        hasShadow = false
        isOpaque = true
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        contentView = selectionView
        setFrame(snapshot.screenFrame, display: false)
        initialFirstResponder = selectionView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    func present() {
        contentView?.layoutSubtreeIfNeeded()
        displayIfNeeded()
        CATransaction.flush()
        orderFrontRegardless()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { selectionView.commitTextIfOutside(event) }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        selectionView.handleKey(event) || super.performKeyEquivalent(with: event)
    }
}
