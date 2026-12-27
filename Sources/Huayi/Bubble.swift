import SwiftUI

enum Placement {
    static func flip(_ point: CGPoint, desktopTop: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: desktopTop - point.y)
    }

    static func flip(_ rect: CGRect, desktopTop: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: desktopTop - rect.maxY, width: rect.width, height: rect.height)
    }

    static func fitsWord(_ rect: CGRect, range: NSRange) -> Bool {
        range.length > 0 && rect.width > 0 && rect.height > 0 && rect.height <= 96 && rect.width <= rect.height * (CGFloat(range.length) + 1)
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
    let hover: WordHover?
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
                if waiting || failed {
                    Text(verbatim: text)
                        .font(.system(size: 13, weight: short ? .medium : .regular))
                        .lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                } else {
                    TranslationLabel(text: text, short: short, hover: hover)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if selectionOnly && !failed && !waiting {
                    Text("仅选区").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.leading, 13).padding(.trailing, waiting || failed ? 16 : 39).padding(.vertical, short ? 11 : 14)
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

private final class CopyButton: NSButton {
    private var reset: Task<Void, Never>?
    private let text: String
    private let board: NSPasteboard

    init(_ text: String, board: NSPasteboard) {
        self.text = text
        self.board = board
        super.init(frame: CGRect(x: 0, y: 0, width: 26, height: 26))
        imagePosition = .imageOnly
        bezelStyle = .accessoryBarAction
        showsBorderOnlyWhileMouseInside = true
        refusesFirstResponder = true
        target = self
        action = #selector(copyTranslation)
        displayIcon()
    }

    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func displayIcon(_ symbol: String = "doc.on.doc", label: String = "复制译文", color: NSColor = .secondaryLabelColor) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        contentTintColor = color
        toolTip = label
        setAccessibilityLabel(label)
    }

    @objc private func copyTranslation() {
        reset?.cancel()
        board.clearContents()
        if board.setString(text, forType: .string) {
            displayIcon("checkmark", label: "已复制", color: .systemGreen)
        } else {
            displayIcon("exclamationmark.triangle", label: "复制失败", color: .systemOrange)
        }
        reset = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1400))
            if !Task.isCancelled { self?.displayIcon() }
        }
    }
}

@MainActor
final class Bubble {
    private let pasteboard: NSPasteboard
    private(set) var hover: WordHover?

    init(pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    private(set) var panel: NSPanel = {
        let window = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        window.level = .popUpMenu
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = true
        window.becomesKeyOnlyIfNeeded = true
        window.acceptsMouseMovedEvents = true
        window.hasShadow = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        return window
    }()

    func show(_ text: String, selection: CGRect, pointer: CGPoint, selectionOnly: Bool = false, waiting: Bool = false, failed: Bool = false, hover: WordHover? = nil) {
        self.hover?.cancel()
        self.hover = hover
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        let maxWidth = min(420, screen.visibleFrame.width - 32)
        let view = BubbleBody(text: text, selectionOnly: selectionOnly, waiting: waiting, failed: failed, hover: hover)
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
        } else {
            surface.addSubview(host)
        }
        panel.ignoresMouseEvents = waiting || failed
        if !panel.ignoresMouseEvents {
            let button = CopyButton(text, board: pasteboard)
            button.setFrameOrigin(CGPoint(x: rect.width - 33, y: rect.height - 35))
            surface.addSubview(button)
        }
        panel.setAccessibilityLabel(text)
        panel.contentView = surface
        panel.setFrame(rect, display: true)
        surface.displayIfNeeded()
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }

    func hide() {
        hover?.cancel()
        hover = nil
        panel.orderOut(nil)
        panel.setAccessibilityLabel(nil)
        panel.contentView = nil
    }
}
