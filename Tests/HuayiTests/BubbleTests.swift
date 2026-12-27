import AppKit
import Testing
@testable import Huayi

@Test func rejectPageSizedWordBounds() {
    let range = NSRange(location: 4, length: 5)
    #expect(Placement.fitsWord(CGRect(x: 965, y: 683, width: 44, height: 18), range: range))
    #expect(!Placement.fitsWord(.zero, range: range))
    #expect(!Placement.fitsWord(CGRect(x: 56, y: 655, width: 1672, height: 315903), range: range))
    #expect(!Placement.fitsWord(CGRect(x: 50, y: 83, width: 486, height: 18), range: range))
}

@Test @MainActor func wrappedWordHighlightsOnlyItsTwoLineFragments() async throws {
    _ = NSApplication.shared
    let text = "解説"
    let rows = [CGRect(x: 585, y: 320, width: 14, height: 17), CGRect(x: 190, y: 300, width: 14, height: 17)]
    let hover = WordHover(source: text, translation: "讲解", engine: nil) { range in
        range.length == 1 ? rows[range.location] : rows[0].union(rows[1])
    }
    let view = HoverText(text: "讲解", short: true, hover: hover)
    hover.move(to: 0, in: view)
    let deadline = ContinuousClock.now + .milliseconds(400)
    while hover.overlays.count < 2 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    let frames = hover.overlays.filter(\.isVisible).map { $0.frame.insetBy(dx: 2, dy: 1) }
    #expect(frames == rows)
    hover.cancel()
    #expect(hover.overlays.isEmpty)
}

@Test @MainActor func copyIsAvailableOnlyOnTranslatedText() throws {
    _ = NSApplication.shared
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let bubble = Bubble(pasteboard: board)
    defer { bubble.hide() }
    let rect = CGRect(x: 250, y: 368, width: 30, height: 18)
    let before = NSPasteboard.general.changeCount
    func button() -> NSButton? { bubble.panel.contentView?.subviews.compactMap { $0 as? NSButton }.first }
    for long in [false, true] {
        let result = long ? String(repeating: "服务器打开端口 443。\n第二行 ✨\n", count: 48) : "端口"
        bubble.show(result, selection: rect, pointer: rect.origin, selectionOnly: true)
        #expect(!bubble.panel.ignoresMouseEvents)
        let copy = try #require(button())
        #expect(copy.accessibilityLabel() == "复制译文")
        #expect(copy.acceptsFirstMouse(for: nil))
        if long {
            let scroll = try #require(bubble.panel.contentView?.subviews.first as? NSScrollView)
            let position = copy.frame
            scroll.contentView.scroll(to: NSPoint(x: 0, y: 100))
            #expect(scroll.documentVisibleRect.minY > 0)
            #expect(copy.frame == position && copy.enclosingScrollView == nil)
        }
        #expect(copy.sendAction(copy.action, to: copy.target))
        #expect(board.string(forType: .string) == result)
        #expect(copy.accessibilityLabel() == "已复制")
        #expect(bubble.panel.isVisible)
        #expect(!bubble.panel.isKeyWindow)
    }
    bubble.show("翻译中…", selection: rect, pointer: rect.origin, waiting: true)
    #expect(bubble.panel.ignoresMouseEvents && button() == nil)
    bubble.show("请求失败", selection: rect, pointer: rect.origin, failed: true)
    #expect(bubble.panel.ignoresMouseEvents && button() == nil)
    #expect(NSPasteboard.general.changeCount == before)
}

@MainActor func translationView(_ root: NSView?) -> HoverText? {
    if let view = root as? HoverText { return view }
    for child in root?.subviews ?? [] {
        if let view = translationView(child) { return view }
    }
    return nil
}

@MainActor func moveInside(_ view: HoverText, to index: Int) throws {
    for y in stride(from: Int(view.visibleRect.minY) + 5, to: Int(view.visibleRect.maxY), by: 8) {
        for x in stride(from: 1, to: Int(view.bounds.width), by: 2) {
            let local = CGPoint(x: x, y: y)
            if view.character(at: local) == index {
                let event = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(local, to: nil),
                                                          modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
                                                          context: nil, eventNumber: 1, clickCount: 0, pressure: 0))
                view.mouseMoved(with: event)
                return
            }
        }
    }
    Issue.record("没有命中字符 \(index) · \(view.bounds) · \(view.visibleRect)")
}

@Test @MainActor func movingBetweenTranslatedWordsAndDismissing() async throws {
    _ = NSApplication.shared
    let bubble = Bubble()
    defer { bubble.hide() }
    let panel = bubble.panel
    let source = "TCP and HTTP"
    let result = "通过 TCP 和 HTTP 连接。"
    let rect = CGRect(x: 250, y: 380, width: 158, height: 22)
    let first = CGRect(x: 250, y: 380, width: 30, height: 22)
    let second = CGRect(x: 330, y: 380, width: 44, height: 22)
    let hover = WordHover(source: source, translation: result, engine: nil) { word in
        if (source as NSString).substring(with: word) == "TCP" {
            try? await Task.sleep(for: .milliseconds(80))
            return first
        }
        return second
    }
    bubble.show(result, selection: rect, pointer: rect.origin, hover: hover)
    panel.contentView?.layoutSubtreeIfNeeded()
    let text = try #require(translationView(panel.contentView))
    #expect(text.trackingAreas.contains { $0.options.contains([.mouseMoved, .activeAlways]) })
    let tcp = (result as NSString).range(of: "TCP")
    let http = (result as NSString).range(of: "HTTP")
    try moveInside(text, to: tcp.location)
    try await Task.sleep(for: .milliseconds(10))
    try moveInside(text, to: http.location)
    try await Task.sleep(for: .milliseconds(120))
    let overlay = try #require(hover.overlays.first)
    #expect(overlay.isVisible && overlay.ignoresMouseEvents && !overlay.isKeyWindow)
    #expect(overlay.frame.insetBy(dx: 2, dy: 1) == second)
    #expect(hover.active == http)
    #expect(!panel.isKeyWindow)
    if let folder = ProcessInfo.processInfo.environment["HUAYI_PREVIEW"], let surface = panel.contentView {
        let image = try #require(surface.bitmapImageRepForCachingDisplay(in: surface.bounds))
        surface.cacheDisplay(in: surface.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("translated.png"))
    }
    try moveInside(text, to: result.utf16.count - 1)
    #expect(!overlay.isVisible)
    try moveInside(text, to: tcp.location)
    try await Task.sleep(for: .milliseconds(115))
    #expect(overlay.isVisible && overlay.frame.insetBy(dx: 2, dy: 1) == first)
    hover.clear()
    #expect(!overlay.isVisible)
    try moveInside(text, to: tcp.location)
    bubble.hide()
    try await Task.sleep(for: .milliseconds(105))
    #expect(!overlay.isVisible && hover.overlays.isEmpty)
}


@Test(.enabled(if: Weights.installed)) @MainActor func repeatedWordsHighlightOnlyTheirOwnOccurrence() async throws {
    _ = NSApplication.shared
    let source = "The terminal opens another terminal."
    let result = "这个终端打开另一个终端。"
    let engine = LocalTranslator()
    let bubble = Bubble()
    defer { bubble.hide() }
    let rect = CGRect(x: 250, y: 380, width: 280, height: 20)
    let hover = WordHover(source: source, translation: result, engine: engine) { word in
        guard (source as NSString).substring(with: word) == "terminal" else { return nil }
        return CGRect(x: rect.minX + CGFloat(word.location) * 7, y: rect.minY, width: 56, height: 20)
    }
    bubble.show(result, selection: rect, pointer: rect.origin, hover: hover)
    bubble.panel.contentView?.layoutSubtreeIfNeeded()
    let view = try #require(translationView(bubble.panel.contentView))
    for option: NSString.CompareOptions in [[], .backwards, []] {
        let original = (source as NSString).range(of: "terminal", options: option)
        let expected = rect.minX + CGFloat(original.location) * 7
        try moveInside(view, to: (result as NSString).range(of: "终端", options: option).location)
        let deadline = ContinuousClock.now + .seconds(4)
        while hover.overlays.first?.isVisible != true && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let overlay = try #require(hover.overlays.first)
        #expect(hover.overlays.count == 1)
        #expect(overlay.isVisible && overlay.ignoresMouseEvents && !overlay.isKeyWindow)
        #expect(overlay.frame.insetBy(dx: 2, dy: 1).minX == expected)
    }
    try moveInside(view, to: result.utf16.count - 1)
    #expect(hover.overlays.allSatisfy { !$0.isVisible })
    await engine.unload()
}

@Test @MainActor func translatedTextTracksVisibleLinesAfterScroll() async throws {
    _ = NSApplication.shared
    let result = String(repeating: "连接到服务器后，请检查防火墙和网络设置。\n", count: 32) + "TCP 连接已成功建立。"
    let rect = CGRect(x: 360, y: 520, width: 130, height: 20)
    let bubble = Bubble()
    defer { bubble.hide() }
    let hover = WordHover(source: "Open TCP connections", translation: result, engine: nil) { range in
        range.location == 5 ? CGRect(x: rect.minX, y: rect.minY, width: 35, height: 20) : nil
    }
    bubble.show(result, selection: rect, pointer: rect.origin, hover: hover)
    let root = try #require(bubble.panel.contentView)
    root.layoutSubtreeIfNeeded()
    let scroll = try #require(root.subviews.first as? NSScrollView)
    let view = try #require(translationView(root))
    let target = (result as NSString).range(of: "TCP")
    scroll.contentView.scroll(to: CGPoint(x: 0, y: try #require(scroll.documentView).frame.height - scroll.contentSize.height))
    scroll.reflectScrolledClipView(scroll.contentView)
    #expect(view.character(at: CGPoint(x: 3, y: 5)) == nil)
    try moveInside(view, to: target.location)
    try await Task.sleep(for: .milliseconds(65))
    #expect(hover.active == target)
    #expect(hover.overlays.first?.isVisible == true)
    if let folder = ProcessInfo.processInfo.environment["HUAYI_PREVIEW"] {
        let image = try #require(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("scrolled.png"))
    }
}
