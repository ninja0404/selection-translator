import SwiftUI
import Testing
@testable import Huayi

@Test @MainActor func settingsLayout() throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let prefs = Preferences(defaults: defaults)
    let controller = Coordinator(prefs)
    defer { controller.cancel() }
    let folder = ProcessInfo.processInfo.environment["HUAYI_PREVIEW"]
    let logo = NSApp.applicationIconImage
    defer { NSApp.applicationIconImage = logo }
    if let path = ProcessInfo.processInfo.environment["HUAYI_PREVIEW_ICON"] {
        let icon: NSImage = try #require(NSImage(contentsOfFile: path))
        NSApp.applicationIconImage = icon
    }

    for scheme in [ColorScheme.light, .dark] {
        let name: NSAppearance.Name = scheme == .dark ? .darkAqua : .aqua
        let appearance = try #require(NSAppearance(named: name))
        func check<V: View>(_ view: V, _ filename: String) throws -> CGSize {
            let host = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = appearance
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let size = host.fittingSize
            #expect((300...570).contains(size.width))
            #expect((100...630).contains(size.height))
            if let folder {
                let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let url = URL(fileURLWithPath: folder).appendingPathComponent("\(filename)-\(scheme).png")
                try rep.representation(using: .png, properties: [:])?.write(to: url)
            }
            return size
        }
        prefs.engine = .local
        prefs.enabled = true
        let main = try check(Settings(prefs: prefs, controller: controller), "home")
        for pane in [SettingsPane.engine, .access, .exclusions] {
            _ = try check(SettingsDetail(prefs: prefs, pane: pane), "\(pane)")
        }
        for sample in Example.allCases {
            _ = try check(TrialCard(sample: .constant(sample), onTranslate: controller.example).frame(width: 500), "\(sample)")
        }
        prefs.engine = .router
        prefs.enabled = false
        let paused = try check(Settings(prefs: prefs, controller: controller), "paused")
        #expect(main == paused)
        _ = try check(SettingsDetail(prefs: prefs, pane: .engine), "router")
    }
}

@Test(arguments: [ColorScheme.light, .dark])
@MainActor func hoverFillsEntireSettingsRow(_ scheme: ColorScheme) throws {
    _ = NSApplication.shared
    for index in 0..<3 {
        let rows = VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { i in
                Button {} label: {
                    Text("设置").frame(width: 200, height: 62).contentShape(Rectangle())
                }.buttonStyle(SettingsRowStyle(hovered: i == index))
            }
        }.settingsSurface()
        let host = NSHostingView(rootView: rows.environment(\.colorScheme, scheme))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let folder = ProcessInfo.processInfo.environment["HUAYI_PREVIEW"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent("hover-\(scheme)-\(index).png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }
        let height = bitmap.pixelsHigh / 3
        func sample(x: Int, y: Int) throws -> CGFloat {
            let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            return color.redComponent
        }
        let middle = try sample(x: 12, y: index * height + height / 2)
        let normal = try sample(x: 12, y: ((index + 1) % 3) * height + height / 2)
        #expect(abs(middle - normal) > 0.01)
        for edge in [index, index + 1] where edge > 0 && edge < 3 {
            let y = edge * height + (edge == index ? 2 : -3)
            for x in [3, bitmap.pixelsWide - 4] {
                let corner = try sample(x: x, y: y)
                #expect(abs(corner - middle) < 0.01)
            }
        }
    }
}

@Test @MainActor func trialTextAndActivation() throws {
    _ = NSApplication.shared
    func readingView(in root: NSView) -> Trial.ReadingView? {
        if let trial = root as? Trial.ReadingView { return trial }
        for subview in root.subviews {
            if let child = readingView(in: subview) { return child }
        }
        return nil
    }
    for sample in Example.allCases {
        var captured: Passage?
        let view = Trial(example: sample) { text, _, _ in captured = text }.frame(width: 330, height: 64)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let reader = try #require(readingView(in: host))
        let text = try #require(reader.textStorage)
        let color = try #require(text.attribute(.foregroundColor, at: text.length - 1, effectiveRange: nil) as? NSColor)
        for name in [NSAppearance.Name.darkAqua, .aqua] {
            let appearance = try #require(NSAppearance(named: name))
            var resolved: NSColor?
            appearance.performAsCurrentDrawingAppearance { resolved = color.usingColorSpace(.sRGB) }
            let component = try #require(resolved).redComponent
            #expect(name == .darkAqua ? component > 0.8 : component < 0.2)
        }
        #expect(reader.accessibilityPerformPress())
        #expect(reader.selectedRange() == sample.range)
        #expect(captured == Passage(text: sample.text, range: sample.range))
    }
}
