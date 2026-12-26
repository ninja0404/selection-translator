@preconcurrency import ApplicationServices
import AppKit
import OSLog

struct Capture: Sendable {
    let passage: Passage
    let bounds: CGRect?
}

enum Access {
    static func allowed(_ bundleID: String? = nil, ask: Bool = false) -> Bool {
        var options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: ask]
        if #available(macOS 27.3, *), let bundleID {
            options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = bundleID
        }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}

private extension AXUIElement {
    func value(_ name: String, _ argument: CFTypeRef? = nil) -> CFTypeRef? {
        if Task.isCancelled { return nil }
        var result: CFTypeRef?
        let error: AXError
        if let argument {
            error = AXUIElementCopyParameterizedAttributeValue(self, name as CFString, argument, &result)
        } else {
            error = AXUIElementCopyAttributeValue(self, name as CFString, &result)
        }
        return error == .success ? result : nil
    }

    func element(_ name: String) -> AXUIElement? {
        guard let object = value(name), CFGetTypeID(object) == AXUIElementGetTypeID() else { return nil }
        return (object as! AXUIElement)
    }

    func range(_ name: String) -> NSRange? {
        var range = CFRange()
        guard let object = value(name), CFGetTypeID(object) == AXValueGetTypeID(),
              AXValueGetValue(object as! AXValue, .cfRange, &range),
              range.location >= 0, range.length >= 0, range.location <= Int.max - range.length else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    func rect(_ name: String, _ argument: CFTypeRef? = nil) -> CGRect? {
        guard let object = value(name, argument) else { return nil }
        var rect = CGRect.zero
        if CFGetTypeID(object) == AXValueGetTypeID() {
            guard AXValueGetValue(object as! AXValue, .cgRect, &rect) else { return nil }
        } else if let boxed = object as? NSValue, String(cString: boxed.objCType).hasPrefix("{CGRect") {
            rect = boxed.rectValue
        }
        return rect.isEmpty || rect.isInfinite || rect.isNull ? nil : rect
    }

    func markerRange(_ name: String, _ argument: AXTextMarker? = nil) -> AXTextMarkerRange? {
        guard let ref = value(name, argument), CFGetTypeID(ref) == AXTextMarkerRangeGetTypeID() else { return nil }
        return (ref as! AXTextMarkerRange)
    }

    func marker(_ name: String, _ argument: AXTextMarker) -> AXTextMarker? {
        guard let ref = value(name, argument), CFGetTypeID(ref) == AXTextMarkerGetTypeID() else { return nil }
        return (ref as! AXTextMarker)
    }

    func string(in range: NSRange) -> String? {
        guard range.length > 0, let text = value(kAXStringForRangeParameterizedAttribute, range.ax) as? String,
              !text.isEmpty else { return nil }
        return text
    }

    func bounds(_ range: NSRange) -> CGRect? {
        rect(kAXBoundsForRangeParameterizedAttribute, range.ax)
    }
}

private extension NSRange {
    var ax: AXValue? {
        var r = CFRange(location: location, length: length)
        return AXValueCreate(.cfRange, &r)
    }
}

actor SelectionReader {
    static let log = Logger(subsystem: "io.github.ninja0404.huayi", category: "Selection")
    private var tracked: AXUIElement?
    private var trackedRange: NSRange?
    private var trackedMarker: AXTextMarkerRange?
    private var trackedText: String?

    static func matches(_ bounds: CGRect, at point: CGPoint, dragStart: CGPoint?) -> Bool {
        let nearby = bounds.insetBy(dx: -32, dy: -24)
        if nearby.contains(point) { return true }
        guard let dragStart, nearby.contains(dragStart),
              (nearby.minY..<nearby.maxY).contains(point.y) else { return false }
        return point.x < bounds.minX ? dragStart.x >= bounds.minX : dragStart.x <= bounds.maxX
    }

    func read(pid: pid_t, point: CGPoint, dragStart: CGPoint? = nil, manual: Bool, screen: CGRect,
              retryAt: ContinuousClock.Instant? = nil) async -> Capture? {
        guard !Task.isCancelled else { return nil }
        reset()
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        var focused = app.element(kAXFocusedUIElementAttribute)
        var hit: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit)
        // WebKit can initialize its accessibility tree lazily on the first hit test.
        if retryAt == nil && hit == nil && (status == .notImplemented || status == .cannotComplete) {
            try? await Task.sleep(for: .milliseconds(75))
            guard !Task.isCancelled else { return nil }
            focused = app.element(kAXFocusedUIElementAttribute)
            AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit)
        }
        var nodes = [AXUIElement]()
        var pages = [AXUIElement]()
        for start in [hit, focused].compactMap({ $0 }) {
            var current: AXUIElement? = start
            for _ in 0..<9 {
                guard let node = current, !Task.isCancelled else { break }
                if nodes.contains(where: { CFEqual($0, node) }) { break }
                AXUIElementSetMessagingTimeout(node, 0.095)
                let role = node.value(kAXRoleAttribute) as? String
                if role == kAXWindowRole || role == kAXApplicationRole { break }
                if node.value(kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole ||
                    node.value("AXProtectedContent") as? Bool == true { return nil }
                if !manual && (role == kAXTextFieldRole || role == kAXComboBoxRole) { return nil }
                if role == "AXWebArea" { pages.append(node) }
                nodes.append(node)
                current = node.element(kAXParentAttribute)
            }
        }

        let ordered = pages + nodes.filter { node in !pages.contains(where: { CFEqual($0, node) }) }
        var best: Capture?
        var outside = false
        for node in ordered {
            if Task.isCancelled { return nil }
            let range = node.range(kAXSelectedTextRangeAttribute)
            if let range, range.length > 1800 { return nil }
            if let ranges = node.value(kAXSelectedTextRangesAttribute) as? [Any], ranges.count > 1 { return nil }
            let mark = node.markerRange(kAXSelectedTextMarkerRangeAttribute)
            let raw = (node.value(kAXSelectedTextAttribute) as? String).flatMap { $0.isEmpty ? nil : $0 }
            let text = raw ?? range.flatMap { node.string(in: $0) } ?? mark.flatMap { node.value(kAXStringForTextMarkerRangeParameterizedAttribute, $0) as? String }
            guard let text, !text.isEmpty else { continue }
            guard text.utf16.count <= 1800, !TextPolicy.isSensitive(text) else { return nil }
            if let best, best.passage.selection != Passage(text).selection { continue }
            let rect = mark.flatMap { node.rect(kAXBoundsForTextMarkerRangeParameterizedAttribute, $0) } ?? range.flatMap(node.bounds)
            if let rect, !Self.matches(rect, at: point, dragStart: dragStart) {
                outside = true
                continue
            }
            let frame = node.element(kAXWindowAttribute)?.rect("AXFrame")
            let viewport = frame.map { screen.intersection($0) } ?? screen
            var passage = Passage(text)
            if let mark {
                passage = webPassage(node, text, mark, viewport)
            }
            if !passage.hasContext, let range, range.length > 0 {
                passage = rangedPassage(node, text, range, viewport)
            }
            if !passage.hasContext, let leaf = hit,
               leaf.value(kAXRoleAttribute) as? String == kAXStaticTextRole,
               let box = leaf.rect("AXFrame"), viewport.contains(box),
               let line = leaf.value(kAXValueAttribute) as? String, line.utf16.count <= 2400,
               let exact = Passage(unique: text, in: line) {
                passage = exact
            }
            if let best, !passage.hasContext && (best.bounds != nil || rect == nil) { continue }
            tracked = node
            trackedRange = range
            trackedMarker = mark
            trackedText = raw
            best = Capture(passage: passage, bounds: rect ?? best?.bounds)
            if passage.hasContext || pages.isEmpty { break }
        }
        if let best { return best }
        guard !Task.isCancelled else { return nil }
        if outside { Self.log.debug("selection: bounds outside gesture") }
        else if nodes.isEmpty { Self.log.debug("selection: no accessible element") }
        else { Self.log.debug("selection: empty range") }
        guard let retryAt else { return nil }
        Self.log.debug("selection: checking again after settling")
        try? await Task.sleep(until: retryAt, clock: .continuous)
        guard !Task.isCancelled else { return nil }
        return await read(pid: pid, point: point, dragStart: dragStart, manual: manual, screen: screen)
    }

    func unchanged() -> Bool {
        guard let node = tracked else { return false }
        if let trackedRange, node.range(kAXSelectedTextRangeAttribute) != trackedRange { return false }
        if let trackedText { return node.value(kAXSelectedTextAttribute) as? String == trackedText }
        if let trackedMarker {
            guard let current = node.markerRange(kAXSelectedTextMarkerRangeAttribute) else { return false }
            return CFEqual(current, trackedMarker)
        }
        return trackedRange != nil
    }

    func reset() {
        tracked = nil
        trackedRange = nil
        trackedText = nil
        trackedMarker = nil
    }

    private func rangedPassage(_ node: AXUIElement, _ text: String, _ range: NSRange, _ viewport: CGRect) -> Passage {
        let visible = node.range(kAXVisibleCharacterRangeAttribute)
        let count = (node.value(kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue
        let start = max(visible?.location ?? 0, range.location - 680)
        let end = min(visible?.upperBound ?? count ?? range.upperBound, range.upperBound + 680)
        guard start <= range.location, end >= range.upperBound else { return Passage(text) }
        var permitted = NSRange(location: start, length: end - start)
        if visible == nil {
            // Only include complete slices whose bounds are inside the visible window.
            permitted = range
            for backwards in [true, false] {
                for _ in 0..<6 {
                    let edge = backwards ? permitted.location : permitted.upperBound
                    let length = min(100, backwards ? edge - start : end - edge)
                    guard length > 0 else { break }
                    let slice = NSRange(location: backwards ? edge-length : edge, length: length)
                    guard let bounds = node.bounds(slice), viewport.contains(bounds) else { break }
                    permitted = NSUnionRange(permitted, slice)
                }
            }
        }
        let local = NSRange(location: range.location - permitted.location, length: range.length)
        guard let content = node.string(in: permitted) ?? shortValue(node, permitted, count),
              let passage = Passage(text: content, range: local), passage.selection == Passage(text).selection else { return Passage(text) }
        return passage
    }

    private func shortValue(_ node: AXUIElement, _ range: NSRange, _ count: Int?) -> String? {
        guard let count, count <= 3200, let value = node.value(kAXValueAttribute) as? String,
              let match = Range(range, in: value) else { return nil }
        return String(value[match])
    }

    private func webPassage(_ node: AXUIElement, _ text: String, _ mark: AXTextMarkerRange, _ viewport: CGRect) -> Passage {
        guard node.value(kAXStringForTextMarkerRangeParameterizedAttribute, mark) as? String == text else { return Passage(text) }
        func nearby(_ start: AXTextMarker, backwards: Bool, lines: Bool = false) -> String {
            var edge = start
            var result = ""
            for _ in 0..<2 {
                let move: String
                if lines {
                    move = backwards ? kAXPreviousLineStartTextMarkerForTextMarkerParameterizedAttribute : kAXNextLineEndTextMarkerForTextMarkerParameterizedAttribute
                } else {
                    move = backwards ? kAXPreviousParagraphStartTextMarkerForTextMarkerParameterizedAttribute : kAXNextParagraphEndTextMarkerForTextMarkerParameterizedAttribute
                }
                guard let next = node.marker(move, edge), !CFEqual(next, edge) else { break }
                let slice = AXTextMarkerRangeCreate(nil, backwards ? next : edge, backwards ? edge : next)
                guard let bounds = node.rect(kAXBoundsForTextMarkerRangeParameterizedAttribute, slice), viewport.contains(bounds),
                      let string = node.value(kAXStringForTextMarkerRangeParameterizedAttribute, slice) as? String else { break }
                result = backwards ? string + result : result + string
                edge = next
                if result.utf16.count >= 600 { break }
            }
            if result.isEmpty && !lines { return nearby(start, backwards: backwards, lines: true) }
            return result
        }
        return Passage(text, before: nearby(AXTextMarkerRangeCopyStartMarker(mark), backwards: true),
                       after: nearby(AXTextMarkerRangeCopyEndMarker(mark), backwards: false))
    }
}
