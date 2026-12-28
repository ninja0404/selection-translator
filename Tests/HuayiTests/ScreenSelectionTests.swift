import AppKit
import Testing
@testable import Huayi

private let viewport = CGRect(x: -450, y: 52, width: 350, height: 130)

private func message(_ rows: [(String, CGRect)], highlight: NSColor?, extra: String = "", textInset: CGFloat = 3) throws -> CGImage {
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 700, pixelsHigh: 260,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0))
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSColor.white.setFill()
    CGRect(x: 0, y: 0, width: 700, height: 260).fill()
    NSColor(srgbRed: 0.61, green: 0.94, blue: 0.63, alpha: 1).setFill()
    NSBezierPath(roundedRect: CGRect(x: 56, y: 32, width: 574, height: 192), xRadius: 16, yRadius: 16).fill()
    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 28), .foregroundColor: NSColor.black]
    for (text, rect) in rows {
        let box = CGRect(x: rect.minX * 2, y: 260 - rect.maxY * 2, width: rect.width * 2, height: rect.height * 2)
        if let highlight {
            highlight.setFill()
            box.fill()
        }
        (text as NSString).draw(at: CGPoint(x: box.minX, y: box.minY + textInset), withAttributes: attributes)
        (extra as NSString).draw(at: CGPoint(x: box.maxX + 7, y: box.minY + 3), withAttributes: attributes)
    }
    return try #require(bitmap.cgImage)
}

@Test func screenSelectionRequiresAHighlightAtTheGesture() throws {
    let row = CGRect(x: 90, y: 44, width: 62, height: 20)
    let left = CGPoint(x: viewport.minX + row.minX - 3, y: viewport.minY + row.midY)
    let right = CGPoint(x: viewport.minX + row.maxX + 3, y: left.y + 2)
    let shade = NSColor(srgbRed: 0.44, green: 0.89, blue: 0.57, alpha: 1)
    let plain = try message([("see you!", row)], highlight: nil)
    #expect(try ScreenText.highlighted(in: plain, crop: viewport, start: left, end: right) == nil)
    let empty = try message([("", row)], highlight: shade)
    #expect(try ScreenText.highlighted(in: empty, crop: viewport, start: left, end: right) == nil)
    let selected = try message([("see you!", row)], highlight: shade)
    #expect(try ScreenText.highlighted(in: selected, crop: viewport, start: .zero, end: right) == nil)
    let capture = try #require(try ScreenText.highlighted(in: selected, crop: viewport, start: right, end: left))
    #expect(capture.passage.selection.lowercased() == "see you!")
    #expect(capture.bounds == row.offsetBy(dx: viewport.minX, dy: viewport.minY))
    #expect(capture.screenWords?.count == 2)
    let beyond = CGPoint(x: right.x + 37, y: right.y + 4)
    let before = CGPoint(x: left.x - 44, y: left.y - 5)
    #expect(try ScreenText.highlighted(in: selected, crop: viewport, start: left, end: beyond)?.bounds == capture.bounds)
    #expect(try ScreenText.highlighted(in: selected, crop: viewport, start: right, end: before)?.bounds == capture.bounds)
    #expect(try ScreenText.highlighted(in: selected, crop: viewport, start: before, end: beyond) == nil)
    #expect(try ScreenText.highlighted(in: selected, crop: viewport, start: left, end: before) == nil)
}

@Test func screenSelectionWithDescendersAtTheLowerEdge() throws {
    let row = CGRect(x: 90, y: 44, width: 61, height: 20)
    let left = CGPoint(x: viewport.minX + row.minX, y: viewport.minY + row.midY)
    let right = CGPoint(x: left.x + row.width, y: left.y)
    let blue = NSColor(srgbRed: 0.78, green: 0.84, blue: 0.92, alpha: 1)
    let selected = try message([("redesign", row)], highlight: blue, extra: "screen", textInset: -3)
    let capture = try #require(try ScreenText.highlighted(in: selected, crop: viewport, start: left, end: right))
    #expect(capture.passage.selection == "redesign")
    #expect(capture.bounds == row.offsetBy(dx: viewport.minX, dy: viewport.minY))
}

@Test func screenSelectionSeparatesContextAndWrappedLines() throws {
    let first = CGRect(x: 92, y: 30, width: 77, height: 20)
    let second = CGRect(x: 60, y: 52, width: 66, height: 20)
    let start = CGPoint(x: viewport.minX + first.minX, y: viewport.minY + first.midY)
    let end = CGPoint(x: viewport.minX + second.maxX, y: viewport.minY + second.midY)
    let blue = NSColor(srgbRed: 0.70, green: 0.85, blue: 0.99, alpha: 1)
    let one = try message([("The ship left", first)], highlight: blue, extra: "port today.")
    let partial = try #require(try ScreenText.highlighted(in: one, crop: viewport, start: start,
                                                        end: CGPoint(x: start.x + first.width, y: start.y)))
    #expect(partial.passage.selection == "The ship left")
    #expect(partial.passage.after.contains("port"))
    let lines = try message([("The ship left", first), ("yesterday", second)], highlight: blue)
    let wrapped = try #require(try ScreenText.highlighted(in: lines, crop: viewport, start: start, end: end))
    #expect(wrapped.passage.selection == "The ship left\nyesterday")
    #expect(wrapped.bounds == first.union(second).offsetBy(dx: viewport.minX, dy: viewport.minY))
}
