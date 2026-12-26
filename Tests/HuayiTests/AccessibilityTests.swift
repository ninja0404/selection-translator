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
    for mode in ["native", "web"] {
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
        try await Task.sleep(for: .milliseconds(250))
        let capture = await reader.read(pid: process.processIdentifier, point: point, manual: false, screen: frame)
        #expect(capture?.passage.selection == "port")
        #expect(capture?.passage.before.contains("ship") == true)
        #expect(capture?.passage.after.contains("sail") == true)
        let anchor = try #require(capture?.bounds)
        #expect(await reader.unchanged())
        let whitespace = CGPoint(x: anchor.maxX + 120, y: anchor.midY)
        let drag = await reader.read(pid: process.processIdentifier, point: whitespace, dragStart: point, manual: false, screen: frame)
        #expect(drag?.passage == capture?.passage, "Trailing whitespace in \(mode)")
        #expect(drag?.bounds == anchor)
        #expect(await reader.unchanged())
        if Weights.installed, let capture {
            let clipboard = NSPasteboard.general.changeCount
            let rect = Placement.flip(anchor, desktopTop: frame.maxY)
            let translation = try await engine.translate(capture.passage)
            bubble.show(translation, selection: rect, pointer: CGPoint(x: rect.midX, y: rect.midY))
            defer { bubble.hide() }
            #expect(bubble.panel.isVisible && bubble.panel.accessibilityLabel() == "港口")
            #expect(!bubble.panel.isKeyWindow && bubble.panel.ignoresMouseEvents)
            #expect(!bubble.panel.frame.intersects(rect))
            #expect(await reader.unchanged())
            #expect(clipboard == NSPasteboard.general.changeCount)
            print("\(mode) · \(capture.passage.selection) → \(translation)")
            if benchmark {
                var samples = [Duration]()
                for _ in 0..<20 {
                    let start = ContinuousClock.now
                    let current = await reader.read(pid: process.processIdentifier, point: point, manual: false, screen: frame)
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
