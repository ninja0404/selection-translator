import AppKit

@MainActor
final class RegionPicker: NSView {
    private final class Overlay: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private var start: NSPoint?
    private var area = NSRect.zero
    private var finish: ((CGRect?) -> Void)?

    static func begin(on screen: NSScreen, finish: @escaping (CGRect?) -> Void) -> NSPanel {
        let panel = Overlay(contentRect: screen.frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.hasShadow = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let region = RegionPicker(frame: NSRect(origin: .zero, size: screen.frame.size))
        region.finish = finish
        panel.contentView = region
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(region)
        return panel
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.25).setFill()
        bounds.fill()
        if area.isEmpty { return }
        NSColor.clear.setFill()
        area.fill(using: .copy)
        NSColor.white.setStroke()
        NSBezierPath(rect: area).stroke()
    }

    override func mouseDown(with event: NSEvent) { start = event.locationInWindow }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let end = event.locationInWindow
        area = NSRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x-start.x),
                      height: abs(end.y-start.y)).intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        finish?(area.width >= 8 && area.height >= 8 ? window?.convertToScreen(area) : nil)
    }

    override func cancelOperation(_ sender: Any?) { finish?(nil) }
    override func rightMouseDown(with event: NSEvent) { finish?(nil) }
}
