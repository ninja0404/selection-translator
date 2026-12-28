import Testing
import AppKit
@testable import Huayi

@Test(.enabled(if: ProcessInfo.processInfo.environment["HUAYI_AX_TESTS"] == "1"))
@MainActor func readNativeAndWebSelection() async throws {
    final class FixtureLocator {}
    let executable = Bundle(for: FixtureLocator.self).bundleURL
        .deletingLastPathComponent().appending(path: "ReadingFixture")
    _ = NSApplication.shared
    let engine = LocalTranslator()
    let bubble = Bubble()
    let frame = NSScreen.screens[0].frame
    let benchmark = ProcessInfo.processInfo.environment["HUAYI_BENCHMARK"] == "1"
    for mode in ["privateWindow", "painted", "chineseWeb", "pathWeb", "sentence", "sentenceWeb", "sentenceReverseWeb", "wrappedWeb", "native", "web", "delayed", "delayedWeb", "partialWeb", "lateWeb", "clearedWeb", "deselected"] {
        let process = Process()
        let output = Pipe()
        process.standardOutput = output
        process.executableURL = executable
        process.arguments = [mode]
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let point = try JSONDecoder().decode(CGPoint.self, from: data)
        let reader = SelectionReader()
        if mode == "privateWindow" || mode == "painted" {
            try await Task.sleep(for: .milliseconds(300))
            let left = CGPoint(x: point.x - 68, y: point.y)
            let right = CGPoint(x: point.x + 68, y: point.y)
            #expect(try await reader.read(pid: process.processIdentifier, point: right, dragStart: left,
                                          manual: false, screen: frame) == nil)
            if mode == "privateWindow" {
                await #expect(throws: ScreenText.UnsharedWindow.self) {
                    try await reader.read(pid: process.processIdentifier, point: right, dragStart: left,
                                          manual: false, screen: frame, allowScreen: true)
                }
                let region = CGRect(x: left.x, y: left.y - 11, width: right.x - left.x, height: 22)
                let existing = try await ScreenText.read(pid: process.processIdentifier, region: region,
                                                         anchor: region, selection: "Meet me tomorrow")
                #expect(existing == Passage("Meet me tomorrow"))
                await #expect(throws: ScreenText.UnsharedWindow.self) {
                    try await ScreenText.read(pid: process.processIdentifier, region: region, anchor: nil, selection: nil)
                }
                continue
            }
            let capture = try #require(try await reader.read(pid: process.processIdentifier, point: right, dragStart: left,
                                                             manual: false, screen: frame, retryAt: .now + .milliseconds(145),
                                                             allowScreen: true))
            #expect(capture.passage.selection == "Meet me tomorrow")
            #expect(capture.screenWords?.count == 3)
            #expect(capture.bounds?.contains(point) == true)
            continue
        }
        let delayed = mode != "native" && mode != "web" && mode != "wrappedWeb" && !mode.hasPrefix("sentence")
        let deadline = ContinuousClock.now + .milliseconds(145)
        try await Task.sleep(for: .milliseconds(delayed ? 25 : 250))
        let capture = try await reader.read(pid: process.processIdentifier, point: point, manual: false, screen: frame,
                                            retryAt: delayed ? deadline : nil)
        if mode == "clearedWeb" {
            #expect(capture == nil)
            #expect(await !reader.unchanged())
            continue
        }
        if mode == "chineseWeb" {
            let passage = try #require(capture?.passage)
            #expect(passage.selection == "先查看最新披露与机")
            #expect(passage.after.hasPrefix("会。"))
            #expect(!TextPolicy.accepts(passage, manual: false))
            #expect(TextPolicy.accepts(passage, manual: true))
            continue
        }
        if mode == "pathWeb" {
            let passage = try #require(capture?.passage)
            let anchor = try #require(capture?.bounds)
            #expect(passage.selection == "redesign")
            #expect(anchor.contains(point))
            #expect(passage.before.contains("已清理"))
            try #require(TextPolicy.accepts(passage, manual: false))
            if Weights.installed {
                let translation = try await engine.translate(passage)
                let rect = Placement.flip(anchor, desktopTop: frame.maxY)
                bubble.show(translation, selection: rect, pointer: CGPoint(x: rect.midX, y: rect.midY))
                defer { bubble.hide() }
                print("\(mode) · \(passage.selection) → \(translation)")
                #expect(translation.contains("设计") || translation.contains("改版"))
                #expect(bubble.panel.isVisible && bubble.panel.accessibilityLabel() == translation)
                #expect(!bubble.panel.isKeyWindow && !bubble.panel.frame.intersects(rect))
                #expect(await reader.unchanged())
            }
            continue
        }
        if mode == "wrappedWeb" {
            let source = try #require(capture?.passage.selection)
            let first = try #require(await reader.bounds(for: (source as NSString).range(of: "banked"), in: source))
            let last = try #require(await reader.bounds(for: (source as NSString).range(of: "tokens"), in: source))
            #expect(first.contains(point) && last.minY > first.maxY)
            #expect(last.width > 15 && last.width < 100)
            #expect(await reader.unchanged())
            continue
        }
        if mode.hasPrefix("sentence") {
            let source = try #require(capture?.passage.selection, "Missing selection in \(mode)")
            try #require(source == "The ship left port before the server opened port 443.")
            let first = (source as NSString).range(of: "port")
            let second = (source as NSString).range(of: "port", options: .backwards)
            let a = try #require(await reader.bounds(for: first, in: source))
            let b = try #require(await reader.bounds(for: second, in: source))
            #expect(a.maxX < b.minX)
            #expect(a.width > 10 && b.width > 10)
            if mode.hasSuffix("Web") {
                #expect(a.contains(point))
                let region = try #require(await reader.wordRegion(for: source))
                #expect(region.contains(CGPoint(x: a.midX, y: a.midY)))
                #expect(region.contains(CGPoint(x: b.midX, y: b.midY)))
            }
            if Weights.installed {
                let clipboard = NSPasteboard.general.changeCount
                let translation = "该船在服务器开启端口 443 之前离开了港口。"
                let hover = WordHover(source: source, translation: translation, engine: engine) { range in
                    guard let box = await reader.bounds(for: range, in: source) else { return nil }
                    return Placement.flip(box, desktopTop: frame.maxY)
                }
                let rect = Placement.flip(a.union(b), desktopTop: frame.maxY)
                bubble.show(translation, selection: rect, pointer: rect.origin, hover: hover)
                defer { bubble.hide() }
                bubble.panel.contentView?.layoutSubtreeIfNeeded()
                let view = try #require(translationView(bubble.panel.contentView))
                for (term, box) in [("港口", a), ("端口", b), ("港口", a)] {
                    try moveInside(view, to: (translation as NSString).range(of: term).location)
                    let deadline = ContinuousClock.now + .seconds(3)
                    while !hover.overlays.contains(where: \.isVisible), ContinuousClock.now < deadline {
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    let visible = hover.overlays.filter(\.isVisible)
                    #expect(visible.count == 1)
                    let overlay = try #require(visible.first)
                    let expected = Placement.flip(box, desktopTop: frame.maxY)
                    let observed = overlay.frame.insetBy(dx: 2, dy: 1)
                    #expect(abs(observed.midX - expected.midX) <= 1 && abs(observed.midY - expected.midY) <= 1)
                    #expect(abs(observed.width - expected.width) <= 2)
                    #expect(!overlay.isKeyWindow && overlay.ignoresMouseEvents)
                    #expect(await reader.unchanged())
                }
                try moveInside(view, to: translation.utf16.count - 1)
                #expect(hover.overlays.allSatisfy { !$0.isVisible })
                #expect(NSPasteboard.general.changeCount == clipboard)
                print("\(mode) · 两个 port 均定位到正确词框")
            }
            #expect(await reader.unchanged())
            #expect(await reader.bounds(for: first, in: "different text") == nil)
            #expect(await reader.bounds(for: NSRange(location: -1, length: 4), in: source) == nil)
            await reader.reset()
            #expect(await reader.bounds(for: first, in: source) == nil)
            continue
        }
        #expect(capture?.passage.selection == "port")
        #expect(capture?.passage.before.contains("ship") == true)
        #expect(capture?.passage.after.contains("sail") == true)
        let anchor = try #require(capture?.bounds)
        #expect(await reader.unchanged())
        if mode == "deselected" {
            try await Task.sleep(for: .milliseconds(750))
            #expect(await !reader.unchanged(whileReading: true))
            continue
        }
        let whitespace = CGPoint(x: anchor.maxX + 120, y: anchor.midY)
        let drag = try await reader.read(pid: process.processIdentifier, point: whitespace, dragStart: point, manual: false, screen: frame)
        #expect(drag?.passage == capture?.passage, "Trailing whitespace in \(mode)")
        #expect(drag?.bounds == anchor)
        #expect(await reader.unchanged())
        if mode == "native" {
            for (whileReading, pause) in [(false, 640), (true, 1450)] {
                try #require(process.suspend())
                let resume = Task {
                    try? await Task.sleep(for: .milliseconds(pause))
                    return process.resume()
                }
                let stillSelected = await reader.unchanged(whileReading: whileReading)
                #expect(await resume.value)
                #expect(stillSelected)
                #expect(await reader.unchanged())
            }
            let obsolete = Task {
                try await reader.read(pid: process.processIdentifier, point: whitespace, manual: false,
                                      screen: frame, retryAt: .now + .milliseconds(200))
            }
            try await Task.sleep(for: .milliseconds(40))
            obsolete.cancel()
            let latest = try await reader.read(pid: process.processIdentifier, point: point, manual: false, screen: frame)
            #expect(try await obsolete.value == nil)
            #expect(latest?.passage == capture?.passage)
            #expect(await reader.unchanged())
        }
        if Weights.installed, let capture {
            let clipboard = NSPasteboard.general.changeCount
            let rect = Placement.flip(anchor, desktopTop: frame.maxY)
            let translation = try await engine.translate(capture.passage)
            bubble.show(translation, selection: rect, pointer: CGPoint(x: rect.midX, y: rect.midY))
            defer { bubble.hide() }
            #expect(bubble.panel.isVisible && bubble.panel.accessibilityLabel() == "港口")
            #expect(!bubble.panel.isKeyWindow && !bubble.panel.ignoresMouseEvents)
            #expect(!bubble.panel.frame.intersects(rect))
            #expect(await reader.unchanged())
            #expect(clipboard == NSPasteboard.general.changeCount)
            print("\(mode) · \(capture.passage.selection) → \(translation)")
            if benchmark && !delayed {
                var samples = [Duration]()
                for _ in 0..<20 {
                    let start = ContinuousClock.now
                    let current = try await reader.read(pid: process.processIdentifier, point: point, manual: false, screen: frame)
                    let passage = try #require(current?.passage)
                    #expect(passage == capture.passage)
                    #expect(await reader.unchanged())
                    let result = try await engine.translate(passage)
                    #expect(result == translation)
                    bubble.show(result, selection: rect, pointer: CGPoint(x: rect.midX, y: rect.midY))
                    samples.append(start.duration(to: .now))
                }
                samples.sort()
                print("\(mode) · 取词、推理及浮窗 · 20 次热运行 · P50 \(samples[9]) · P95 \(samples[18])")
            }
        }
    }
}
