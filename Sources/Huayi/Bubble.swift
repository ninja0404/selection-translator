import SwiftUI

enum Placement {
    static func flip(_ point: CGPoint, desktopTop: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: desktopTop - point.y)
    }

    static func flip(_ rect: CGRect, desktopTop: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: desktopTop - rect.maxY, width: rect.width, height: rect.height)
    }

    static func frame(size: CGSize, selection: CGRect, pointer: CGPoint, screen: CGRect) -> CGRect {
        let safe = screen.insetBy(dx: 10, dy: 10)
        let w = min(size.width, safe.width)
        let bottom = min(selection.minY - 10, pointer.y - 15)
        let above = max(selection.maxY + 10, pointer.y + 18)
        let room = max(bottom - safe.minY, safe.maxY - above)
        let h = min(size.height, 300, floor(screen.height * 0.4), max(96, floor(room)))
        let x = min(max(safe.minX, (selection.width > 430 ? pointer.x : selection.midX) - w/2), safe.maxX - w)
        let below = bottom - h
        let y: CGFloat
        if below >= safe.minY {
            y = below
        } else if above+h <= safe.maxY {
            y = above
        } else {
            y = pointer.y > safe.midY ? pointer.y - h - 14 : pointer.y + 18
        }
        return CGRect(x: x.rounded(), y: min(max(safe.minY, y), safe.maxY-h).rounded(), width: w, height: h)
    }
}

struct BubbleBody: View {
    let text: String
    let selectionOnly: Bool
    let waiting: Bool
    let failed: Bool
    private var short: Bool { text.count <= 12 && !text.contains("\n") }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if waiting {
                ProgressView().controlSize(.small).frame(height: 18)
            } else if failed {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange).font(.system(size: 15)).frame(height: 18)
            } else {
                Capsule().fill(LinearGradient(colors: [.teal, .blue], startPoint: .top, endPoint: .bottom))
                    .frame(width: 3, height: 16).padding(.top, 3)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: text)
                    .font(.system(size: waiting || failed ? 13 : (short ? 17 : 15), weight: short ? .medium : .regular))
                    .lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                if selectionOnly && !failed && !waiting {
                    Text("仅选区").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.leading, 13).padding(.trailing, 16).padding(.vertical, short ? 11 : 14)
    }
}

private final class BubbleSurface: NSView {
    static let radius: CGFloat = 14
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let stroke = 1 / (window?.backingScaleFactor ?? 1)
        let inset = stroke / 2
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: Self.radius, yRadius: Self.radius)
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        (dark ? NSColor(srgbRed: 0.15, green: 0.16, blue: 0.19, alpha: 1) : .white).setFill()
        path.fill()
        NSColor.labelColor.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.6 : 0.16).setStroke()
        path.lineWidth = stroke
        path.stroke()
    }
}

@MainActor
final class Bubble {
    private(set) var panel: NSPanel = {
        let window = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        window.level = .popUpMenu
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = true
        window.hasShadow = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        return window
    }()

    func show(_ text: String, selection: CGRect, pointer: CGPoint, selectionOnly: Bool = false, waiting: Bool = false, failed: Bool = false) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        let maxWidth = min(420, screen.visibleFrame.width - 32)
        let view = BubbleBody(text: text, selectionOnly: selectionOnly, waiting: waiting, failed: failed)
        let ideal = NSHostingView(rootView: view.fixedSize()).fittingSize.width
        let host = NSHostingView(rootView: view.frame(width: min(maxWidth, ceil(ideal)), alignment: .leading).fixedSize(horizontal: false, vertical: true))
        let size = host.fittingSize
        let rect = Placement.frame(size: size, selection: selection, pointer: pointer, screen: screen.visibleFrame)
        let surface = BubbleSurface(frame: CGRect(origin: .zero, size: rect.size))
        host.frame = CGRect(origin: .zero, size: size)
        if size.height > rect.height {
            let scroll = NSScrollView(frame: surface.bounds)
            scroll.drawsBackground = false
            scroll.wantsLayer = true
            scroll.layer?.cornerRadius = BubbleSurface.radius
            scroll.layer?.masksToBounds = true
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.scrollerStyle = .overlay
            scroll.documentView = host
            scroll.contentView.scroll(to: .zero)
            surface.addSubview(scroll)
            panel.ignoresMouseEvents = false
        } else {
            surface.addSubview(host)
            panel.ignoresMouseEvents = true
        }
        panel.setAccessibilityLabel(text)
        panel.contentView = surface
        panel.setFrame(rect, display: true)
        surface.displayIfNeeded()
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }

    func hide() {
        panel.orderOut(nil)
        panel.setAccessibilityLabel(nil)
        panel.contentView = nil
    }
}
