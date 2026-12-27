import SwiftUI

typealias SourceLocator = @MainActor (NSRange) async -> CGRect?

@MainActor
final class WordHover {
    private let source: String
    private let translation: String
    private let engine: LocalTranslator?
    private let locate: SourceLocator
    private lazy var matchers = WordAlignment.sentences(source: source, translation: translation).map { WordMatcher($0, using: engine) }
    private var lookup: Task<Void, Never>?
    private(set) var active: NSRange?
    private weak var label: HoverText?
    private(set) var overlays: [NSPanel] = []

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
        for matcher in matchers {
            guard let word = matcher.sentence.translated.first(where: { $0.range.contains(index) }) else { continue }
            active = word.range
            label = view
            view.highlight(word.range, matched: false)
            lookup = Task { [weak self] in
                guard let self else { return }
                do {
                    guard let match = try await matcher.match(for: word), !Task.isCancelled else { return }
                    var boxes: [CGRect] = []
                    for range in match.source {
                        let fragments = try await fragments(of: range)
                        try Task.checkCancellation()
                        guard !fragments.isEmpty else { return }
                        boxes += fragments
                    }
                    guard !boxes.isEmpty else { return }
                    label?.highlight(match.target)
                    for (index, rect) in boxes.enumerated() { show(rect, at: index) }
                } catch is CancellationError {
                } catch {
                    SelectionReader.log.debug("bubble: word alignment unavailable")
                }
            }
            return
        }
    }

    private func fragments(of range: NSRange) async throws -> [CGRect] {
        func box(_ part: NSRange) async throws -> CGRect? {
            try Task.checkCancellation()
            guard let rect = await locate(part), Placement.fitsWord(rect, range: part),
                  NSScreen.screens.contains(where: { $0.frame.contains(rect) }) else { return nil }
            return rect
        }
        if let rect = try await box(range) { return [rect] }
        guard (2...48).contains(range.length), let span = Range(range, in: source),
              let first = source[span].indices.first, let last = source[span].indices.last, first < last,
              let head = try await box(NSRange(first..<source.index(after: first), in: source)),
              let tail = try await box(NSRange(last..<span.upperBound, in: source)),
              head.minY >= tail.maxY - 2, head.midY - tail.midY < max(head.height, tail.height) * 3 else { return [] }
        var rows = [head, tail]
        for index in source[span].indices.dropFirst().dropLast() where source[index].isLetter || source[index].isNumber {
            guard let part = try await box(NSRange(index..<source.index(after: index), in: source)),
                  let row = rows.firstIndex(where: { $0.minY <= part.midY && part.midY <= $0.maxY }) else { return [] }
            rows[row] = rows[row].union(part)
        }
        return rows.allSatisfy { Placement.fitsWord($0, range: range) } ? rows : []
    }

    func clear() {
        lookup?.cancel()
        lookup = nil
        label?.highlight(nil)
        label = nil
        active = nil
        for overlay in overlays where overlay.isVisible { overlay.orderOut(nil) }
    }

    func cancel() {
        clear()
        overlays.removeAll()
    }

    private func show(_ rect: CGRect, at index: Int) {
        let frame = rect.insetBy(dx: -2, dy: -1)
        if index == overlays.count {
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
            overlays.append(panel)
        }
        overlays[index].setFrame(frame, display: true)
        overlays[index].orderFrontRegardless()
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
    private var tracking: Task<Void, Never>?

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

    func highlight(_ range: NSRange?, matched: Bool = true) {
        if let selected { layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: selected) }
        selected = range
        if let range {
            let color = matched ? NSColor.systemYellow.withAlphaComponent(0.35) : NSColor.controlAccentColor.withAlphaComponent(0.15)
            layoutManager.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: range)
        }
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

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
        tracking?.cancel()
        tracking = Task { [weak self] in
            var previous = event.locationInWindow
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled, let self, let window, window.isVisible else { return }
                let position = window.mouseLocationOutsideOfEventStream
                guard position != previous else { continue }
                previous = position
                let local = convert(position, from: nil)
                guard visibleRect.contains(local) else { hover?.clear(); return }
                hover?.move(to: character(at: local), in: self)
            }
        }
    }

    override func mouseExited(with event: NSEvent) {
        tracking?.cancel()
        tracking = nil
        hover?.clear()
    }
}
