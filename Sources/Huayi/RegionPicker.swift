import AppKit

@MainActor
final class RegionPicker: NSView {
    private final class Overlay: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private var start: NSPoint?
    private var area = NSRect.zero
    private var finish: ((CGRect?) -> Void)?
    private let hint = NSAttributedString(string: "拖动框选翻译区域     ·     Esc 取消", attributes: [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white
    ])

    static func begin(on screen: NSScreen, finish: @escaping (CGRect?) -> Void) -> NSPanel {
        let panel = Overlay(contentRect: screen.frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.hasShadow = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let region = RegionPicker(frame: NSRect(origin: .zero, size: screen.frame.size))
        region.setAccessibilityLabel(region.hint.string)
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
        dirtyRect.fill(using: .copy)
        if start == nil {
            let size = hint.size()
            let box = CGRect(x: bounds.midX - size.width / 2, y: bounds.maxY - 90, width: size.width, height: size.height)
            NSColor.black.withAlphaComponent(0.78).setFill()
            NSBezierPath(roundedRect: box.insetBy(dx: -16, dy: -9), xRadius: 18, yRadius: 18).fill()
            hint.draw(in: box)
        }
        if area.isEmpty { return }
        NSColor.clear.setFill()
        area.fill(using: .copy)
        NSColor.black.withAlphaComponent(0.4).setStroke()
        NSBezierPath(rect: area.insetBy(dx: -1, dy: -1)).stroke()
        NSColor.white.setStroke()
        NSBezierPath(rect: area).stroke()
        NSColor.white.setFill()
        for x in [area.minX, area.maxX] {
            for y in [area.minY, area.maxY] {
                NSBezierPath(ovalIn: NSRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5)).fill()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        start = event.locationInWindow
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let end = event.locationInWindow
        let previous = area
        area = NSRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x-start.x),
                      height: abs(end.y-start.y)).intersection(bounds)
        let changed = previous.isEmpty ? area : previous.union(area)
        setNeedsDisplay(changed.insetBy(dx: -4, dy: -4))
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        finish?(area.width >= 8 && area.height >= 8 ? window?.convertToScreen(area) : nil)
    }

    override func cancelOperation(_ sender: Any?) { finish?(nil) }
    override func rightMouseDown(with event: NSEvent) { finish?(nil) }
}
