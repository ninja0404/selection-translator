import Testing
import AppKit
@testable import Huayi

@Test func paragraphBoundaries() throws {
    let text = "Do not include me\n\n🧭 Read this.\nThe port is open.\nConnect to 8080.\nUnrelated."
    let passage = try #require(Passage(text: text, range: (text as NSString).range(of: "port")))
    #expect(passage.marked == "🧭 Read this.\nThe 【port】 is open.\nConnect to 8080.")
    #expect(Passage(text: text, range: NSRange(location: 20, length: 0)) == nil)
    #expect(Passage(text: text, range: NSRange(location: 200, length: 4)) == nil)
    #expect(Passage("word", before: String(repeating: "x", count: 701)).before.count == 600)
    let repeated = "The ship left port before the server opened port 443."
    let second = try #require(Passage(text: repeated, range: (repeated as NSString).range(of: "port", options: .backwards)))
    #expect(second.marked == "The ship left port before the server opened 【port】 443.")
}

@Test func filters() {
    for text in ["", "12.35%", "你好世界", "今天是好天气", "https://example.com/test", "/tmp/app", "getServerPort", "MAX_LEVEL", "x@y.com"] {
        #expect(!TextPolicy.accepts(Passage(text), manual: false), "\(text) should be ignored")
    }
    for text in ["Hello", "落ちる", "café", "안녕하세요", "مرحبا", "The server is listening on port 443."] {
        #expect(TextPolicy.accepts(Passage(text), manual: false), "\(text) should translate")
    }
    #expect(TextPolicy.accepts(Passage("手紙", after: "が届きました。"), manual: false))
    #expect(!TextPolicy.accepts(Passage("手紙"), manual: false))
    #expect(TextPolicy.accepts(Passage("getServerPort"), manual: true))
    #expect(!TextPolicy.accepts(Passage("word", before: "API_KEY=secret "), manual: true))
    #expect(!TextPolicy.accepts(Passage("sk-or-v1-" + String(repeating: "a", count: 60)), manual: true))
    #expect(!TextPolicy.accepts(Passage("middle", before: "sk-or-v1-abcd", after: "12345678"), manual: true))
    #expect(!TextPolicy.accepts(Passage("   "), manual: true))
    #expect(!TextPolicy.accepts(Passage(String(repeating: "a ", count: 1100)), manual: true))
}

@Test func automaticSelectionSkipsChineseEvenOnMultilingualPages() {
    let fragment = "先查看最新披露与机"
    let previous = "最近一批榜单已过期\n上次计算 2026-12-22 15:15\n可"
    let ignored = [
        Passage(fragment), Passage(fragment, before: previous, after: "会。"),
        Passage(fragment, before: "ランキング\n可", after: "会"),
        Passage(fragment, before: "可", after: "会。次のページに進む"),
        Passage("可先查看最新披露与机会。"), Passage("推荐、热门"), Passage("《最新公告》"),
        Passage("「查看详情」"), Passage("【提示】已过期"), Passage("已更新", before: "詳細はこちら\n"),
        Passage("查看", after: "最新披露与机会。日本語はこちら"),
        Passage("东京"), Passage("東京"), Passage("最新機会"), Passage("繁體中文，版本 2.1"),
        Passage("2026 年 12 月 22 日 15:15"), Passage("已过期 ✅"), Passage("先查看\u{200B}最新消息"),
        Passage("请打开 Google Chrome 并检查更新"), Passage("下载 PDF"), Passage("Wi-Fi 设置"),
        Passage("今日 BTC"), Passage("查看 GitHub Actions 日志"), Passage("使用 OpenRouter API")
    ]
    for passage in ignored {
        #expect(!TextPolicy.accepts(passage, manual: false), "\(passage.marked) should stay quiet")
        #expect(TextPolicy.accepts(passage, manual: true))
    }
}

@Test func foreignSelectionsKeepTheirOwnLanguage() {
    let foreign = [
        Passage("banked resets", before: "请问 ", after: " 是什么？"),
        Passage("Chrome", before: "打开 ", after: " 浏览器"), Passage("The label is 中文."),
        Passage("Please choose 简体中文 in the settings."), Passage("日本語を学ぶ"), Passage("한국어"),
        Passage("次の更新。"), Passage("大韓民國의 역사"), Passage("understand", before: "《", after: "》"),
        Passage("手紙", before: "彼から", after: "が届きました。"),
        Passage("東京", before: "明日は", after: "。"), Passage("駅", after: "に着いた。"),
        Passage("手紙", before: "「", after: "」を読みました。")
    ]
    for passage in foreign {
        #expect(TextPolicy.accepts(passage, manual: false), "\(passage.marked) should translate")
    }
}

@Test func wordsInPathsInChineseProse() throws {
    let folder = "/Users/reader/workspace/"
    let sentence = "已清理临时目录（\(folder)api-asset-redesign、\(folder)web-asset-redesign、\(folder)web-markets-align）。"
    for word in ["redesign", "asset", "align", "workspace"] {
        let range = (sentence as NSString).range(of: word, options: .backwards)
        let passage = try #require(Passage(text: sentence, range: range))
        #expect(passage.selection == word)
        #expect(TextPolicy.accepts(passage, manual: false))
        #expect(passage.before.contains("已清理") && passage.after.contains("）。"))
        #expect(!passage.marked.contains(folder))
    }
    let embedded = Passage("layout", before: "目录 ~/projects/mobile/settings_", after: "_preview.swift 已更新")
    #expect(TextPolicy.accepts(embedded, manual: false))
    #expect(!embedded.marked.contains("projects/"))
    let ordinary = Passage("worktree", before: "临时 ", after: " 位于 \(folder)web-asset-redesign。")
    #expect(TextPolicy.accepts(ordinary, manual: false))
    #expect(!ordinary.marked.contains(folder))
    #expect(Passage("redesign", before: folder + "web-asset-") == Passage("redesign"))
    #expect(!TextPolicy.accepts(Passage("临时目录", after: "位于 \(folder)web-asset-redesign。"), manual: false))
    #expect(!TextPolicy.accepts(Passage(folder + "web-asset-redesign"), manual: false))
    #expect(!TextPolicy.accepts(Passage(sentence), manual: false))
}

@Test func pathWordsDoNotBypassCredentialChecks() {
    let prefix = "/Users/reader/workspace/cache/"
    for passage in [
        Passage("middle", before: prefix + "sk-or-v1-abcd-", after: "-12345678"),
        Passage("middle", before: prefix + "ghp_example_", after: "_12345678"),
        Passage("middle", before: "API_KEY=" + prefix + "web-"),
        Passage("middle", before: prefix + String(repeating: "x", count: 40) + "-"),
        Passage("middle", before: prefix + "path-", after: " " + String(repeating: "Y", count: 44)),
        Passage("middle", before: "https://example.org/downloads/" + String(repeating: "a", count: 30) + "/"),
        Passage("middle", before: String(repeating: "a", count: 30) + "/abcd/xyz-"),
        Passage("middle", before: prefix + "verylongopaque", after: "content")
    ] {
        #expect(!TextPolicy.accepts(passage, manual: false))
        #expect(!TextPolicy.accepts(passage, manual: true))
    }
}

@Test func noPaidRouting() throws {
    let network = Passage("port", before: "The ", after: " is open.\nThe server is listening.")
    #expect(throws: TranslationError.self) { try Router.request(for: network, key: "", model: .gemma26) }
    for model in FreeModel.allCases {
        let request = try Router.request(for: network, key: "sk-or-unit-test", model: model)
        let payload = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: payload) as? [String:Any])
        #expect(request.url?.host == "openrouter.ai")
        #expect((body["model"] as? String)?.hasSuffix(":free") == true)
        #expect(body["models"] == nil && body["plugins"] == nil && body["tools"] == nil)
        let provider = try #require(body["provider"] as? [String:Any])
        #expect(provider["allow_fallbacks"] as? Bool == false)
        #expect(provider["max_price"] as? [String:Int] == ["prompt": 0, "completion": 0, "request": 0])
        let content = try #require((body["messages"] as? [[String:String]])?.last?["content"])
        #expect(try JSONDecoder().decode(Passage.self, from: Data(content.utf8)) == network)
    }
    for code in [401, 402, 403, 404, 429, 503] {
        #expect(throws: TranslationError.self) { try Router.parse(Data(), status: code) }
    }
    let valid = #"{"choices":[{"finish_reason":"stop","message":{"content":"端口"}}]}"#
    #expect(try Router.parse(Data(valid.utf8), status: 200) == "端口")
    #expect(throws: TranslationError.self) { try Router.parse(Data(valid.replacingOccurrences(of: "stop", with: "length").utf8), status: 200) }
}

@Test @MainActor func dragObservesOnlyPressAndRelease() {
    let events: [NSEvent.EventTypeMask] = [.leftMouseDown] + Array(repeating: .leftMouseDragged, count: 1_000) + [.leftMouseUp]
    let observed = events.filter { Coordinator.globalEvents.contains($0) }
    #expect(observed.count == 2)
    #expect(observed.first == .leftMouseDown && observed.last == .leftMouseUp)
    #expect(!Coordinator.globalEvents.contains(.mouseMoved))
}

@Test @MainActor func dragSurvivesClickToActivate() {
    _ = NSApplication.shared
    let controller = Coordinator(Preferences())
    defer { controller.cancel() }
    let start = CGPoint(x: 519, y: 550)
    let moved = CGPoint(x: 552, y: 550)
    let end = CGPoint(x: 1132, y: 550)
    controller.beginSelection(at: start)
    controller.applicationActivated(pressedAt: moved)
    #expect(controller.dragOrigin(endingAt: end) == start)
    #expect(controller.dragOrigin(endingAt: end) == nil)

    controller.applicationActivated(pressedAt: moved)
    #expect(controller.dragOrigin(endingAt: start) == moved)
    controller.beginSelection(at: start)
    controller.cancel()
    #expect(controller.dragOrigin(endingAt: end) == nil)
    controller.beginSelection(at: start)
    #expect(controller.dragOrigin(endingAt: CGPoint(x: 521, y: 550)) == nil)
    controller.beginSelection(at: start)
    #expect(controller.dragOrigin(endingAt: CGPoint(x: 522, y: 550)) == start)
}

@Test func sentenceSelectionInTrailingWhitespace() {
    let bounds = CGRect(x: 519, y: 540, width: 421, height: 22)
    let start = CGPoint(x: 519, y: 550)
    let end = CGPoint(x: 940, y: 550)
    let whitespace = CGPoint(x: 1132, y: 550)
    #expect(SelectionReader.matches(bounds, at: end, dragStart: nil))
    #expect(SelectionReader.matches(bounds, at: CGPoint(x: 972, y: 550), dragStart: start))
    #expect(SelectionReader.matches(bounds, at: whitespace, dragStart: start))
    #expect(SelectionReader.matches(bounds, at: CGPoint(x: 438, y: 550), dragStart: end))
    #expect(!SelectionReader.matches(bounds, at: whitespace, dragStart: nil))
    #expect(!SelectionReader.matches(bounds, at: whitespace, dragStart: CGPoint(x: 1072, y: 550)))
    #expect(!SelectionReader.matches(bounds, at: whitespace, dragStart: CGPoint(x: 956, y: 550)))
    #expect(!SelectionReader.matches(bounds, at: CGPoint(x: 438, y: 550), dragStart: CGPoint(x: 500, y: 550)))
    #expect(!SelectionReader.matches(bounds, at: CGPoint(x: 1132, y: 704), dragStart: start))
}

@Test func dragAcrossListWhitespace() {
    let row = CGRect(x: 733, y: 691, width: 251, height: 18)
    let start = CGPoint(x: 733, y: 701)
    let diagonal = CGPoint(x: 1060, y: 743)
    let left = CGPoint(x: 692, y: 701)
    let right = CGPoint(x: 1100, y: 701)
    #expect(SelectionReader.matches(row, at: diagonal, dragStart: start))
    #expect(SelectionReader.matches(row, at: left, dragStart: right))
    #expect(SelectionReader.matches(row, at: right, dragStart: left))
    #expect(!SelectionReader.matches(row, at: diagonal, dragStart: nil))
    #expect(!SelectionReader.matches(row.offsetBy(dx: 0, dy: 124), at: diagonal, dragStart: start))
    #expect(!SelectionReader.matches(row, at: right, dragStart: CGPoint(x: 1000, y: 700)))
    #expect(!SelectionReader.matches(row, at: diagonal, dragStart: CGPoint(x: 900, y: 820)))
    #expect(!SelectionReader.matches(row, at: CGPoint(x: 863, y: 905), dragStart: CGPoint(x: 858, y: 701)))
}

@Test func placementOnExternalDisplay() {
    let screen = CGRect(x: -1440, y: 128, width: 1440, height: 900)
    for anchor in [CGPoint(x: -1432, y: 975), CGPoint(x: -10, y: 152), CGPoint(x: -980, y: 620)] {
        #expect(Placement.flip(Placement.flip(anchor, desktopTop: 930), desktopTop: 930) == anchor)
        let rect = CGRect(origin: anchor, size: CGSize(width: 32, height: 19))
        let frame = Placement.frame(size: CGSize(width: 231, height: 100), selection: rect, pointer: anchor, screen: screen)
        #expect(screen.contains(frame))
        #expect(!frame.intersects(rect))
        #expect(!frame.contains(anchor))
        #expect(Placement.flip(Placement.flip(rect, desktopTop: 930), desktopTop: 930) == rect)
    }
}

@Test func localOCR() throws {
    let size = CGSize(width: 860, height: 120)
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 860, pixelsHigh: 120,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSColor.white.setFill()
    CGRect(origin: .zero, size: size).fill()
    ("The port is open." as NSString).draw(at: CGPoint(x: 20, y: 34), withAttributes: [
        .font: NSFont.systemFont(ofSize: 42), .foregroundColor: NSColor.black])
    NSGraphicsContext.restoreGraphicsState()
    let lines = try ScreenText.recognize(#require(bitmap.cgImage), crop: CGRect(origin: .zero, size: size))
    let line = try #require(lines.first(where: { $0.text.contains("port") }))
    let input = ScreenText.augment("port", at: line.rect, lines: lines)
    #expect(input.before.contains("The") && input.after.contains("open"))
    #expect(!ScreenText.augment("port", at: line.rect, lines: [line,line]).hasContext)
    let source = "The port is open."
    let boxes = try ScreenText.wordBoxes(in: source, lines: lines)
    let port = try #require(boxes[(source as NSString).range(of: "port")])
    #expect(port.intersects(line.rect) && port.width < line.rect.width / 2)
    #expect(try ScreenText.wordBoxes(in: "port", lines: [line, line]).isEmpty)
    #expect(try ScreenText.wordBoxes(in: "The port is closed", lines: lines).isEmpty)
    let wrapped = source + "\n" + source
    let repeated = try ScreenText.wordBoxes(in: wrapped, lines: [line, line])
    #expect(repeated[(wrapped as NSString).range(of: "port", options: .backwards)] == port)
    let partial = try ScreenText.wordBoxes(in: "The port is open for ships", lines: [line])
    #expect(partial[(source as NSString).range(of: "port")] == port)
    #expect(partial[NSRange(location: 21, length: 5)] == nil)
    #expect(try ScreenText.wordBoxes(in: "The port is open for ships", lines: [line, line]).isEmpty)
}

@Test func inlineFilenameUsesOneHighlightOnTheSameLine() {
    let file = NSRange(location: 10, length: 9)
    let name = NSRange(location: 10, length: 6)
    let ext = NSRange(location: 17, length: 2)
    let first = CGRect(x: 20, y: 30, width: 46, height: 14)
    let second = CGRect(x: 70, y: 31, width: 18, height: 12)
    #expect(ScreenText.bounds(for: file, in: [name: first, ext: second]) == first.union(second))
    #expect(ScreenText.bounds(for: file, in: [name: first]) == nil)
    #expect(ScreenText.bounds(for: file, in: [name: first, ext: second.offsetBy(dx: -50, dy: 22)]) == nil)
}

@Test @MainActor func bubbleBoundsAndCancellation() async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let state = Preferences(defaults: defaults)
    let controller = Coordinator(state)
    let rect = CGRect(x: 250, y: 368, width: 30, height: 18)
    defer { controller.cancel() }
    let bubble = controller.bubble
    let before = NSPasteboard.general.changeCount
    let focus = NSApp.keyWindow
    bubble.show("端口", selection: rect, pointer: rect.origin)
    #expect(bubble.panel.isVisible)
    #expect(!bubble.panel.ignoresMouseEvents)
    #expect(!bubble.panel.isKeyWindow)
    #expect(NSApp.keyWindow === focus)
    #expect((48...100).contains(bubble.panel.frame.width))
    #expect((32...68).contains(bubble.panel.frame.height))
    bubble.show(String(repeating: "我在这里阅读文章。", count: 28), selection: rect, pointer: rect.origin)
    #expect(bubble.panel.frame.width <= 460)
    #expect(bubble.panel.frame.height > 100)
    #expect(before == NSPasteboard.general.changeCount)
    controller.cancel()
    #expect(!bubble.panel.isVisible)
    state.engine = .router
    #expect(!state.permits("com.apple.Safari", manual: true))
    state.engine = .local
    #expect(!state.permits("com.apple.Terminal", manual: false))
    #expect(!state.permits("com.1password.1password", manual: true))
    state.excluded["com.apple.Safari"] = "Safari"
    #expect(!state.permits("com.apple.Safari", manual: true))
}

@Test @MainActor func newDragSuppressesPreviousProgress() async {
    _ = NSApplication.shared
    let controller = Coordinator(Preferences())
    defer { controller.cancel() }
    let rect = CGRect(x: 250, y: 368, width: 30, height: 18)
    controller.bubble.show("端口", selection: rect, pointer: rect.origin)
    let previous = controller.scheduleProgress(rect: rect, pointer: rect.origin)
    controller.beginSelection(at: rect.origin)
    #expect(!controller.bubble.panel.isVisible)
    await previous.value
    #expect(!controller.bubble.panel.isVisible)
}

@Test @MainActor func scrollDismissesOnlyAfterNetMovement() {
    _ = NSApplication.shared
    let controller = Coordinator(Preferences())
    defer { controller.cancel() }
    let anchor = CGRect(x: 250, y: 368, width: 30, height: 18)
    let bubble = controller.bubble
    bubble.show("端口", selection: anchor, pointer: anchor.origin)
    for _ in 0..<8 {
        controller.scroll(x: 0, y: 9, precise: true)
        controller.scroll(x: 0, y: -9, precise: true)
    }
    controller.scroll(x: 0, y: 31, precise: true)
    #expect(bubble.panel.isVisible)
    controller.scroll(x: 0, y: 1, precise: true)
    #expect(!bubble.panel.isVisible)

    bubble.show("港口", selection: anchor, pointer: anchor.origin)
    controller.scroll(x: 0, y: -1, precise: false)
    #expect(bubble.panel.isVisible)
    controller.cancel()
    bubble.show("端口", selection: anchor, pointer: anchor.origin)
    controller.scroll(x: 0, y: -1, precise: false)
    #expect(bubble.panel.isVisible)
    controller.scroll(x: 0, y: -1, precise: false)
    #expect(!bubble.panel.isVisible)

    bubble.show("端口", selection: anchor, pointer: anchor.origin)
    controller.scroll(x: -32, y: 0, precise: true)
    #expect(!bubble.panel.isVisible)
}

@Test @MainActor func longTranslationKeepsSelectionInView() throws {
    _ = NSApplication.shared
    let screen = try #require(NSScreen.main).visibleFrame
    let rect = CGRect(x: screen.midX, y: screen.midY, width: 72, height: 20)
    let bubble = Bubble()
    defer { bubble.hide() }
    bubble.show(String(repeating: "选中的文字需要保留在视野中。", count: 95), selection: rect, pointer: rect.origin)
    let panel = bubble.panel
    #expect(!panel.frame.intersects(rect))
    #expect(screen.contains(panel.frame))
    #expect(panel.frame.height <= screen.height * 0.4)
    #expect(!panel.isKeyWindow && !panel.ignoresMouseEvents)
    let scroll = try #require(panel.contentView?.subviews.first as? NSScrollView)
    let document = try #require(scroll.documentView)
    #expect(document.bounds.height > scroll.contentSize.height)
    #expect(scroll.documentVisibleRect.minY < 1)
    bubble.show("端口", selection: rect, pointer: rect.origin)
    #expect(!panel.ignoresMouseEvents)
    #expect(panel.frame.height <= 68)
}

@Test @MainActor func transparentBubbleCorners() throws {
    _ = NSApplication.shared
    let bubble = Bubble()
    defer { bubble.hide() }
    let rect = CGRect(x: 250, y: 368, width: 72, height: 18)
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        bubble.panel.appearance = NSAppearance(named: appearance)
        bubble.show("驱动了", selection: rect, pointer: rect.origin, selectionOnly: true)
        let surface = try #require(bubble.panel.contentView)
        #expect((surface as? NSVisualEffectView)?.blendingMode != .behindWindow)
        surface.layoutSubtreeIfNeeded()
        let image = try #require(surface.bitmapImageRepForCachingDisplay(in: surface.bounds))
        surface.cacheDisplay(in: surface.bounds, to: image)
        for x in [1, image.pixelsWide - 2] {
            for y in [1, image.pixelsHigh - 2] {
                #expect(try #require(image.colorAt(x: x, y: y)).alphaComponent < 0.01)
            }
        }
        #expect(try #require(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2)).alphaComponent > 0.95)
        if let folder = ProcessInfo.processInfo.environment["HUAYI_PREVIEW"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(appearance.rawValue + ".png")
            try image.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}

@Test func verifyVisibleTextMatch() throws {
    let line = "Higgsfield MCP powered the generation of assets."
    let selected = try #require(Passage(unique: "powered", in: line))
    #expect(selected.marked == "Higgsfield MCP 【powered】 the generation of assets.")
    #expect(Passage(unique: "port", in: "A port on the port side") == nil)
    #expect(Passage(unique: "ana", in: "banana") == nil)
    #expect(Passage(unique: "missing", in: line) == nil)
}

@Test @MainActor func rememberScreenRecognitionPreference() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let initial = Preferences(defaults: defaults)
    #expect(!initial.wantsOCR && !initial.ocr)
    defaults.set(true, forKey: "ocr")
    let restored = Preferences(defaults: defaults)
    #expect(restored.wantsOCR)
    #expect(restored.ocr == restored.screenAllowed)
    restored.setOCR(false)
    #expect(!Preferences(defaults: defaults).wantsOCR)
}
