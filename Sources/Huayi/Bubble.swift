import SwiftUI

enum Placement {
    static func flip(_ rect: CGRect, desktopTop: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: desktopTop - rect.maxY, width: rect.width, height: rect.height)
    }

    static func frame(size: CGSize, selection: CGRect, pointer: CGPoint, screen: CGRect) -> CGRect {
        let safe = screen.insetBy(dx: 10, dy: 10)
        let w = min(size.width, safe.width)
        let h = min(size.height, safe.height)
        let x = min(max(safe.minX, (selection.width > 430 ? pointer.x : selection.midX) - w/2), safe.maxX - w)
        let below = min(selection.minY - 10, pointer.y - 15) - h
        let above = max(selection.maxY + 10, pointer.y + 18)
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
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if waiting { ProgressView().controlSize(.small) }
            if failed { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange) }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: text)
                    .font(.system(size: waiting || failed ? 13 : 16, weight: text.count <= 12 ? .medium : .regular))
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                if selectionOnly && !failed && !waiting {
                    Text("仅选区").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 10)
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
        let maxWidth = min(460, screen.visibleFrame.width - 32)
        let view = BubbleBody(text: text, selectionOnly: selectionOnly, waiting: waiting, failed: failed)
        let ideal = NSHostingView(rootView: view.fixedSize()).fittingSize.width
        let host = NSHostingView(rootView: view.frame(width: min(maxWidth, ceil(ideal)), alignment: .leading).fixedSize(horizontal: false, vertical: true))
        let size = host.fittingSize
        let rect = Placement.frame(size: size, selection: selection, pointer: pointer, screen: screen.visibleFrame)
        let material = NSVisualEffectView(frame: CGRect(origin: .zero, size: rect.size))
        material.material = .popover
        material.state = .active
        material.blendingMode = .behindWindow
        material.wantsLayer = true
        material.layer?.cornerRadius = 14
        material.layer?.cornerCurve = .continuous
        material.layer?.masksToBounds = true
        material.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.33).cgColor
        material.layer?.borderWidth = 0.6
        host.frame = CGRect(origin: .zero, size: size)
        if size.height > rect.height {
            let scroll = NSScrollView(frame: material.bounds)
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.documentView = host
            material.addSubview(scroll)
            panel.ignoresMouseEvents = false
        } else {
            material.addSubview(host)
            panel.ignoresMouseEvents = true
        }
        panel.setAccessibilityLabel(text)
        panel.contentView = material
        panel.setFrame(rect, display: true)
        panel.invalidateShadow()
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
        panel.setAccessibilityLabel(nil)
        panel.contentView = nil
    }
}
