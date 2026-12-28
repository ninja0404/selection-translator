@preconcurrency import ApplicationServices
import AppKit
import OSLog

struct Capture: Sendable {
    let passage: Passage
    let bounds: CGRect?
    var screenWords: [NSRange: CGRect]?
}

enum Access {
    enum Scope {
        case none, limited, all
    }

    static func scope(check: (String?) -> Bool = { allowed($0) }) -> Scope {
        if #available(macOS 27.3, *) {
            if check(kAXTrustedCheckTargetAllApplications as String) { return .all }
            return check(nil) ? .limited : .none
        }
        return check(nil) ? .all : .none
    }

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

    func element(_ name: String, _ argument: CFTypeRef? = nil) -> AXUIElement? {
        guard let object = value(name, argument), CFGetTypeID(object) == AXUIElementGetTypeID() else { return nil }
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
    private static let probeTimeout: Float = 0.095
    private var tracked: AXUIElement?
    private var trackedRange: NSRange?
    private var trackedMarker: AXTextMarkerRange?
    private var trackedText: String?
    private var wordMarkers: [AXTextMarker] = []
    private var endpoints: (anchor: AXUIElement?, hit: AXUIElement?) = (nil, nil)
    private var wordViewport = CGRect.zero
    private var recognition: (frame: CGRect, task: Task<[NSRange: CGRect], Error>)?

    static func matches(_ bounds: CGRect, at point: CGPoint, dragStart: CGPoint?) -> Bool {
        let nearby = bounds.insetBy(dx: -32, dy: -24)
        if nearby.contains(point) { return true }
        let rows = nearby.minY..<nearby.maxY
        guard let start = dragStart, rows.contains(start.y) else { return false }
        if rows.contains(point.y) {
            return point.x < bounds.minX ? start.x >= bounds.minX : start.x <= bounds.maxX
        }
        // Chrome can snap a drag in the surrounding whitespace to the entire line.
        let dx = point.x - start.x
        let dy = point.y - start.y
        guard abs(dx) > abs(dy) else { return false }
        let fraction = (bounds.midX - start.x) / dx
        return (0...1).contains(fraction) && rows.contains(start.y + fraction * dy)
    }

    private enum Reading {
        case selected(Capture), outside, empty, unavailable, noTextInterface
    }

    func read(pid: pid_t, point: CGPoint, dragStart: CGPoint? = nil, manual: Bool, screen: CGRect,
              retryAt: ContinuousClock.Instant? = nil, allowScreen: Bool = false) async throws -> Capture? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        func inspect() -> Reading? {
            guard !Task.isCancelled else { return nil }
            reset()
            return scan(app, point: point, dragStart: dragStart, manual: manual, screen: screen)
        }
        guard var reading = inspect() else { return nil }
        if let retryAt {
            do { try await Task.sleep(until: retryAt, clock: .continuous) } catch { return nil }
            if case .selected(let capture) = reading {
                if await unchanged() { return capture }
                Self.log.debug("selection: initial selection changed")
            }
            Self.log.debug("selection: checking again after settling")
            guard let settled = inspect() else { return nil }
            reading = settled
        }
        switch reading {
        case .selected(let capture): return capture
        case .outside: return nil
        case .empty where retryAt == nil: return nil
        case .unavailable, .empty, .noTextInterface:
            Self.log.debug("selection: waiting for accessibility tree")
            do { try await Task.sleep(for: .milliseconds(retryAt == nil ? 75 : 160)) } catch { return nil }
            guard let settled = inspect() else { return nil }
            if case .selected(let capture) = settled { return capture }
            guard case .noTextInterface = reading, case .noTextInterface = settled,
                  allowScreen, let dragStart, !Task.isCancelled else { return nil }
            Self.log.debug("selection: checking screen highlight")
            let capture = try await ScreenText.highlighted(pid: pid, start: dragStart, end: point, screen: screen)
            if capture != nil { Self.log.debug("selection: verified screen highlight") }
            return capture
        }
    }

    private func scan(_ app: AXUIElement, point: CGPoint, dragStart: CGPoint?, manual: Bool, screen: CGRect) -> Reading? {
        let focused = app.element(kAXFocusedUIElementAttribute)
        guard !Task.isCancelled else { return nil }
        var hit: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit)
        guard !Task.isCancelled else { return nil }
        var anchor: AXUIElement?
        if let dragStart {
            AXUIElementCopyElementAtPosition(app, Float(dragStart.x), Float(dragStart.y), &anchor)
        }
        var nodes = [AXUIElement]()
        var pages = [AXUIElement]()
        var hasTextInterface = false
        for start in [hit, anchor, focused].compactMap({ $0 }) {
            var current: AXUIElement? = start
            for _ in 0..<24 {
                guard let node = current, !Task.isCancelled else { break }
                if nodes.contains(where: { CFEqual($0, node) }) { break }
                AXUIElementSetMessagingTimeout(node, Self.probeTimeout)
                let role = node.value(kAXRoleAttribute) as? String
                if role == kAXWindowRole || role == kAXApplicationRole { break }
                if node.value(kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole ||
                    node.value("AXProtectedContent") as? Bool == true ||
                    (!manual && (role == kAXTextFieldRole || role == kAXComboBoxRole)) {
                    Self.log.debug("selection: excluded field")
                    return nil
                }
                if role == "AXWebArea" { pages.append(node) }
                if role == kAXTextAreaRole || role == kAXTextFieldRole || role == kAXComboBoxRole {
                    hasTextInterface = true
                }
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
            if let range, range.length > 1800 {
                Self.log.debug("selection: range too long")
                return nil
            }
            if let ranges = node.value(kAXSelectedTextRangesAttribute) as? [Any], ranges.count > 1 {
                Self.log.debug("selection: multiple ranges")
                return nil
            }
            let mark = node.markerRange(kAXSelectedTextMarkerRangeAttribute)
            let selected = node.value(kAXSelectedTextAttribute) as? String
            if selected != nil || range != nil || mark != nil { hasTextInterface = true }
            let raw = selected.flatMap { $0.isEmpty ? nil : $0 }
            let text = raw ?? range.flatMap { node.string(in: $0) } ?? mark.flatMap { node.value(kAXStringForTextMarkerRangeParameterizedAttribute, $0) as? String }
            guard let text, !text.isEmpty else { continue }
            guard text.utf16.count <= 1800, !TextPolicy.isSensitive(text) else {
                Self.log.debug("selection: text excluded")
                return nil
            }
            if let best, best.passage.selection != Passage(text).selection { continue }
            var orderedMark = mark
            var rect = mark.flatMap { node.rect(kAXBoundsForTextMarkerRangeParameterizedAttribute, $0) }
            if let mark, (rect?.height ?? .infinity) > screen.height {
                let reversed = AXTextMarkerRangeCreate(nil, AXTextMarkerRangeCopyEndMarker(mark), AXTextMarkerRangeCopyStartMarker(mark))
                if let box = node.rect(kAXBoundsForTextMarkerRangeParameterizedAttribute, reversed), box.height <= screen.height,
                   node.value(kAXStringForTextMarkerRangeParameterizedAttribute, reversed) as? String == text {
                    orderedMark = reversed
                    rect = box
                }
            }
            if rect == nil { rect = range.flatMap(node.bounds) }
            // Chromium sometimes returns the entire document as a text marker's bounds.
            if let bounds = rect, bounds.height > screen.height, mark != nil {
                guard let line = visibleLine(text, in: [hit, anchor], viewport: screen) else {
                    outside = true
                    continue
                }
                rect = line.bounds
            }
            if let rect, !Self.matches(rect, at: point, dragStart: dragStart) {
                outside = true
                continue
            }
            let frame = node.element(kAXWindowAttribute)?.rect("AXFrame")
            let viewport = frame.map { screen.intersection($0) } ?? screen
            var passage = Passage(text)
            if let mark = orderedMark {
                passage = webPassage(node, text, mark, viewport)
            }
            if !passage.hasContext, let range, range.length > 0 {
                passage = rangedPassage(node, text, range, viewport)
            }
            if !passage.hasContext, let line = visibleLine(text, in: [hit, anchor], viewport: viewport) {
                passage = line.passage
            }
            if let best, !passage.hasContext && (best.bounds != nil || rect == nil) { continue }
            tracked = node
            trackedRange = range
            trackedMarker = mark
            trackedText = raw
            endpoints = (anchor, hit)
            wordViewport = viewport
            best = Capture(passage: passage, bounds: rect ?? best?.bounds)
            if passage.hasContext || pages.isEmpty { break }
        }
        if let best { return .selected(best) }
        guard !Task.isCancelled else { return nil }
        if outside {
            Self.log.debug("selection: bounds outside gesture")
            return .outside
        }
        if nodes.isEmpty { Self.log.debug("selection: no accessible element") }
        else { Self.log.debug("selection: empty range") }
        if !hasTextInterface, pages.isEmpty, status == .success || status == .notImplemented || status == .noValue {
            return .noTextInterface
        }
        return hit == nil && (status == .notImplemented || status == .cannotComplete) ? .unavailable : .empty
    }

    func unchanged(whileReading: Bool = false) async -> Bool {
        guard let node = tracked, !Task.isCancelled else { return false }
        if let matches = compareSelection(on: node) { return matches }
        let delays: [Duration] = whileReading
            ? [.zero, .milliseconds(450), .milliseconds(850)]
            : [.zero, .milliseconds(220)]
        for delay in delays {
            if delay > .zero {
                do { try await Task.sleep(for: delay) } catch { return false }
            }
            guard !Task.isCancelled, tracked === node else { return false }
            Self.log.debug("selection: validation unavailable, checking again")
            AXUIElementSetMessagingTimeout(node, 0.4)
            defer { AXUIElementSetMessagingTimeout(node, Self.probeTimeout) }
            if let matches = compareSelection(on: node) { return matches }
        }
        Self.log.debug("selection: validation still unavailable")
        return false
    }

    private func compareSelection(on node: AXUIElement) -> Bool? {
        if let trackedRange {
            guard let current = node.range(kAXSelectedTextRangeAttribute) else { return nil }
            if current != trackedRange { return false }
        }
        if let trackedText {
            guard let current = node.value(kAXSelectedTextAttribute) as? String else { return nil }
            return current == trackedText
        }
        if let trackedMarker {
            guard let current = node.markerRange(kAXSelectedTextMarkerRangeAttribute) else { return nil }
            return CFEqual(current, trackedMarker)
        }
        return trackedRange != nil
    }

    func bounds(for word: NSRange, in selection: String, screenPID: pid_t? = nil) async -> CGRect? {
        guard word.location >= 0, word.length > 0, word.location <= selection.utf16.count - word.length,
              let token = Range(word, in: selection), let node = tracked, compareSelection(on: node) == true else { return nil }
        let text = trackedText ?? trackedMarker.flatMap { node.value(kAXStringForTextMarkerRangeParameterizedAttribute, $0) as? String }
            ?? trackedRange.flatMap { node.string(in: $0) }
        guard let text, text.trimmingCharacters(in: .whitespacesAndNewlines) == selection,
              let start = text.range(of: selection)?.lowerBound else { return nil }
        let offset = start.utf16Offset(in: text) + word.location
        if let box = textBounds(on: node, word: word, offset: offset, text: text, expected: String(selection[token])) {
            return box
        }
        guard !Task.isCancelled, let pid = screenPID, let frame = wordRegion(for: selection),
              frame.width <= 1600, frame.height <= 600 else { return nil }
        if recognition?.frame != frame {
            recognition?.task.cancel()
            recognition = (frame, Task.detached(priority: .userInitiated) {
                let boxes = try await ScreenText.wordBoxes(pid: pid, region: frame, selection: selection)
                SelectionReader.log.debug("selection: local word positions \(boxes.count)")
                return boxes
            })
        }
        do {
            guard let boxes = try await recognition?.task.value,
                  !Task.isCancelled, tracked === node, compareSelection(on: node) == true,
                  wordRegion(for: selection) == frame else { return nil }
            return ScreenText.bounds(for: word, in: boxes)
        } catch {
            if !Task.isCancelled { Self.log.debug("selection: local word positions unavailable") }
            return nil
        }
    }

    func wordRegion(for selection: String) -> CGRect? {
        if let line = visibleLine(selection, in: [endpoints.hit, endpoints.anchor], viewport: wordViewport) { return line.bounds }
        guard let node = tracked, let mark = trackedMarker else { return nil }
        func leaf(_ marker: AXTextMarker) -> AXUIElement? {
            let item = node.element(kAXUIElementForTextMarkerParameterizedAttribute, marker)
            return item?.value(kAXRoleAttribute) as? String == kAXStaticTextRole ? item : nil
        }
        let start = leaf(AXTextMarkerRangeCopyStartMarker(mark)) ?? endpoints.anchor
        let end = leaf(AXTextMarkerRangeCopyEndMarker(mark)) ?? endpoints.hit
        guard let start, let end, let a = start.rect("AXFrame"), let b = end.rect("AXFrame") else { return nil }
        if CFEqual(start, end) { return visibleLine(selection, in: [start], viewport: wordViewport)?.bounds }
        func ancestors(_ leaf: AXUIElement) -> [AXUIElement] {
            var result = [leaf]
            while result.count < 7, let parent = result.last?.element(kAXParentAttribute),
                  parent.value(kAXRoleAttribute) as? String != "AXWebArea" {
                result.append(parent)
            }
            return result
        }
        let parents = ancestors(start)
        guard let block = ancestors(end).first(where: { item in parents.contains { CFEqual($0, item) } }),
              let column = block.rect("AXFrame") else { return nil }
        let rows = a.union(b)
        let region = CGRect(x: column.minX, y: rows.minY, width: column.width, height: rows.height)
        return wordViewport.contains(region) ? region : nil
    }

    private func textBounds(on node: AXUIElement, word: NSRange, offset: Int, text: String, expected: String) -> CGRect? {
        if let range = trackedRange, range.length == text.utf16.count {
            let slice = NSRange(location: range.location + offset, length: word.length)
            if node.string(in: slice) == expected, let box = node.bounds(slice), Placement.fitsWord(box, range: word) { return box }
        }
        guard let mark = trackedMarker, let part = Range(NSRange(location: offset, length: word.length), in: text) else { return nil }
        // Chromium's marker index can be relative to a single text node, even for a page-wide query.
        let right = text.distance(from: text.startIndex, to: part.upperBound)
        if wordMarkers.isEmpty {
            // A backwards selection can have valid bounds but report its trailing marker first.
            let start = AXTextMarkerRangeCopyStartMarker(mark)
            let end = AXTextMarkerRangeCopyEndMarker(mark)
            for (first, last) in [(start, end), (end, start)] {
                guard let next = node.marker(kAXNextTextMarkerForTextMarkerParameterizedAttribute, first) else { continue }
                let initial = AXTextMarkerRangeCreate(nil, first, next)
                guard node.value(kAXStringForTextMarkerRangeParameterizedAttribute, initial) as? String == String(text.prefix(1)) else { continue }
                let remaining = AXTextMarkerRangeCreate(nil, next, last)
                guard text.count == 1 || node.value(kAXStringForTextMarkerRangeParameterizedAttribute, remaining) as? String == String(text.dropFirst()) else { continue }
                wordMarkers = [first, next]
                break
            }
            guard wordMarkers.count == 2 else { return nil }
        }
        while wordMarkers.count <= right {
            guard let last = wordMarkers.last,
                  let next = node.marker(kAXNextTextMarkerForTextMarkerParameterizedAttribute, last),
                  !CFEqual(last, next) else { break }
            wordMarkers.append(next)
        }
        func prefix(through index: Int) -> String? {
            let span = AXTextMarkerRangeCreate(nil, wordMarkers[0], wordMarkers[index])
            return node.value(kAXStringForTextMarkerRangeParameterizedAttribute, span) as? String
        }
        let expectedPrefix = String(text[..<part.upperBound])
        var end = min(right, wordMarkers.count - 1)
        guard let actualPrefix = prefix(through: end) else { return nil }
        if actualPrefix != expectedPrefix {
            // WebKit can advance over a soft wrap and a space in a single marker step.
            end += right - actualPrefix.count
            guard wordMarkers.indices.contains(end), prefix(through: end) == expectedPrefix else { return nil }
        }
        func box(from start: AXTextMarker) -> CGRect? {
            let slice = AXTextMarkerRangeCreate(nil, start, wordMarkers[end])
            guard node.value(kAXStringForTextMarkerRangeParameterizedAttribute, slice) as? String == expected,
                  let box = node.rect(kAXBoundsForTextMarkerRangeParameterizedAttribute, slice),
                  Placement.fitsWord(box, range: word) else { return nil }
            return box
        }
        let start = end - text[part].count
        if start >= 0, let rect = box(from: wordMarkers[start]) { return rect }
        // At a link or code boundary Chrome may give the same position two different text markers.
        var startMarker = wordMarkers[end]
        for _ in text[part] {
            guard let previous = node.marker(kAXPreviousTextMarkerForTextMarkerParameterizedAttribute, startMarker) else { return nil }
            startMarker = previous
        }
        return box(from: startMarker)
    }

    func reset() {
        tracked = nil
        trackedRange = nil
        trackedText = nil
        trackedMarker = nil
        wordMarkers.removeAll()
        endpoints = (nil, nil)
        recognition?.task.cancel()
        recognition = nil
    }

    private func visibleLine(_ text: String, in endpoints: [AXUIElement?], viewport: CGRect) -> Capture? {
        for case let leaf? in endpoints {
            guard leaf.value(kAXRoleAttribute) as? String == kAXStaticTextRole,
                  let box = leaf.rect("AXFrame"), viewport.contains(box),
                  let line = leaf.value(kAXValueAttribute) as? String, line.utf16.count <= 2400,
                  let passage = Passage(unique: text, in: line) else { continue }
            return Capture(passage: passage, bounds: box)
        }
        return nil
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
