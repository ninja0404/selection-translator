import SwiftUI

typealias SourceLocator = @MainActor (NSRange) async -> CGRect?

@MainActor
final class WordHover {
    private let source: String
    private let translation: String
    private let engine: LocalTranslator?
    private let locate: SourceLocator
    private lazy var sentences = WordAlignment.sentences(source: source, translation: translation)
    private let matcher = WordMatcher()
    private var lookup: Task<Void, Never>?
    private(set) var active: NSRange?
    private weak var label: HoverText?
    private(set) var overlay: NSPanel?

    init(source: String, translation: String, engine: LocalTranslator?, locate: @escaping SourceLocator) {
        self.source = source
        self.translation = translation
        self.engine = engine
        self.locate = locate
    }

    func move(to index: Int?, in view: HoverText) {
        if let index, active?.contains(index) == true { return }
        clear()
        guard let index else { return }
        for sentence in sentences {
            guard let word = sentence.translated.first(where: { $0.range.contains(index) }) else { continue }
            active = word.range
            label = view
            lookup = Task { [weak self] in
                guard let self else { return }
                do {
                    guard let range = try await matcher.original(for: word, in: sentence, using: engine),
                          !Task.isCancelled, let rect = await locate(range), !Task.isCancelled,
                          Placement.fitsWord(rect, range: range),
                          NSScreen.screens.contains(where: { $0.frame.contains(rect) }) else { return }
                    label?.highlight(word.range)
                    show(rect)
                } catch is CancellationError {
                } catch {
                    SelectionReader.log.debug("bubble: word alignment unavailable")
                }
            }
            return
        }
    }

    func clear() {
        lookup?.cancel()
        lookup = nil
        label?.highlight(nil)
        label = nil
        active = nil
        if let overlay, overlay.isVisible { overlay.orderOut(nil) }
    }

    func cancel() {
        clear()
        overlay = nil
    }

    private func show(_ rect: CGRect) {
        let frame = rect.insetBy(dx: -2, dy: -1)
        if overlay == nil {
            let panel = NSPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            panel.level = .floating
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.hasShadow = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.animationBehavior = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            panel.contentView = SourceHighlight(frame: CGRect(origin: .zero, size: frame.size))
            overlay = panel
        }
        overlay?.setFrame(frame, display: true)
        overlay?.orderFrontRegardless()
    }
}

private final class SourceHighlight: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemYellow.withAlphaComponent(0.43).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        NSColor.systemOrange.setFill()
        NSBezierPath(roundedRect: CGRect(x: 1, y: 0, width: bounds.width - 2, height: 2), xRadius: 1, yRadius: 1).fill()
    }
}

struct TranslationLabel: NSViewRepresentable {
    let text: String
    let short: Bool
    let hover: WordHover?

    func makeNSView(context: Context) -> HoverText { HoverText(text: text, short: short, hover: hover) }
    func updateNSView(_ view: HoverText, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: HoverText, context: Context) -> CGSize? {
        nsView.measure(width: proposal.width)
    }
}

final class HoverText: NSView {
    private let storage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    private let container = NSTextContainer()
    private let hover: WordHover?
    private var selected: NSRange?

    init(text: String, short: Bool, hover: WordHover?) {
        self.hover = hover
        super.init(frame: .zero)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        storage.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: short ? 17 : 15, weight: short ? .medium : .regular),
            .foregroundColor: NSColor.labelColor, .paragraphStyle: style
        ]))
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue(text)
        if hover != nil {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited], owner: self))
        }
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    func measure(width: CGFloat?) -> CGSize {
        container.size = CGSize(width: max(1, width ?? 100_000), height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: container)
        let size = layoutManager.usedRect(for: container).size
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        if container.size.width != bounds.width { _ = measure(width: bounds.width) }
        let range = layoutManager.glyphRange(for: container)
        layoutManager.drawBackground(forGlyphRange: range, at: .zero)
        layoutManager.drawGlyphs(forGlyphRange: range, at: .zero)
    }

    func highlight(_ range: NSRange?) {
        if let selected { layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: selected) }
        selected = range
        if let range { layoutManager.addTemporaryAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.35), forCharacterRange: range) }
        needsDisplay = true
    }

    func character(at point: CGPoint) -> Int? {
        guard visibleRect.contains(point) else { return nil }
        if container.size.width != bounds.width { _ = measure(width: bounds.width) }
        let glyph = layoutManager.glyphIndex(for: point, in: container)
        guard glyph < layoutManager.numberOfGlyphs,
              layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(point) else { return nil }
        return layoutManager.characterIndexForGlyph(at: glyph)
    }

    override func mouseMoved(with event: NSEvent) {
        hover?.move(to: character(at: convert(event.locationInWindow, from: nil)), in: self)
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { hover?.clear() }
}
