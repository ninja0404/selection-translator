import AppKit
import Carbon.HIToolbox

extension ScreenText {
    static func highlighted(pid: pid_t, start: CGPoint, end: CGPoint, screen: CGRect) async throws -> Capture? {
        guard !IsSecureEventInputEnabled(), screen.contains(start), screen.contains(end),
              hypot(start.x - end.x, start.y - end.y) >= 6 else { return nil }
        let drag = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                          width: abs(start.x - end.x), height: abs(start.y - end.y))
        guard drag.width <= 1400, drag.height <= 300 else { return nil }
        let margin = drag.height > 10 ? max(84, (760 - drag.width) / 2) : 120
        let region = drag.insetBy(dx: -margin, dy: -35).intersection(screen)
        let (image, crop) = try await snapshot(pid: pid, region: region)
        guard crop.contains(start), crop.contains(end), !IsSecureEventInputEnabled() else { return nil }
        return try highlighted(in: image, crop: crop, start: start, end: end)
    }

    static func highlighted(in image: CGImage, crop: CGRect, start: CGPoint, end: CGPoint) throws -> Capture? {
        let bands = Highlight.bands(in: image, crop: crop, start: start, end: end)
        guard !bands.isEmpty else { return nil }
        var selected = [Line]()
        for band in bands {
            try Task.checkCancellation()
            // Keep the exact horizontal selection, but leave room for strokes that extend above or below it.
            let area = bands.count == 1 ? band.insetBy(dx: 0, dy: -2).intersection(crop) : band
            let pixels = area.offsetBy(dx: -crop.minX, dy: -crop.minY)
                .applying(CGAffineTransform(scaleX: CGFloat(image.width) / crop.width, y: CGFloat(image.height) / crop.height))
            guard let part = image.cropping(to: pixels) else { return nil }
            let lines = try recognize(part, crop: area).filter { (band.minY...band.maxY).contains($0.rect.midY) }
            let ink = lines.reduce(CGRect.null) { $0.union($1.rect) }
            guard !lines.isEmpty, ink.width >= band.width * 0.67, ink.height >= band.height * 0.36 else { return nil }
            selected.append(contentsOf: lines)
        }
        let bounds = bands.reduce(CGRect.null) { $0.union($1) }
        let text = selected.map(\.text).joined(separator: "\n")
        var passage = Passage(text)
        guard TextPolicy.accepts(passage, manual: true) else { return nil }
        if bands.count == 1, text.count <= 60 {
            try Task.checkCancellation()
            let row = try recognize(image, crop: crop).filter { $0.rect.intersects(bounds) }
            passage = augment(text, at: bounds, lines: row)
        }
        let boxes = try wordBoxes(in: passage.selection, lines: selected)
        return Capture(passage: passage, bounds: bounds, screenWords: boxes)
    }
}

private enum Highlight {
    private static func similar(_ a: UInt32, _ b: UInt32, tolerance: Int = 6) -> Bool {
        if a == b { return true }
        return abs(Int(a & 255) - Int(b & 255)) <= tolerance &&
            abs(Int((a >> 8) & 255) - Int((b >> 8) & 255)) <= tolerance &&
            abs(Int((a >> 16) & 255) - Int((b >> 16) & 255)) <= tolerance
    }

    struct Band {
        let rect: CGRect
        let color: UInt32
        let topEdge: Bool
        let bottomEdge: Bool
    }

    static func bands(in image: CGImage, crop: CGRect, start: CGPoint, end: CGPoint) -> [CGRect] {
        let w = image.width, h = image.height
        guard w > 4, h > 4, !crop.isEmpty,
              let bitmap = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
              let data = bitmap.data else { return [] }
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        defer { withExtendedLifetime(bitmap) {} }
        let pixels = data.assumingMemoryBound(to: UInt32.self)
        let sx = crop.width / CGFloat(w), sy = crop.height / CGFloat(h)
        var spans: [Range<Int>: ClosedRange<Int>] = [:]
        // Flat strips above and below the glyphs share the same two sharp edges, even on a colored message.
        for y in 0..<h {
            if Task.isCancelled { return [] }
            var left = 0
            for x in 1..<w where !similar(pixels[y * w + x], pixels[y * w + left]) {
                let color = pixels[y * w + left]
                defer { left = x }
                guard left > 0, CGFloat(x - left) * sx >= 5 else { continue }
                let r = (color >> 16) & 255, g = (color >> 8) & 255, b = color & 255
                guard max(r, g, b) - min(r, g, b) > 10 else { continue }
                let span = left..<x
                spans[span] = (spans[span]?.lowerBound ?? y)...y
            }
        }
        let bands = spans.compactMap { span, strips -> Band? in
            var rows = strips
            let color = pixels[strips.lowerBound * w + span.lowerBound]
            let clipped = CGFloat(strips.count) * sy < 9
            let tolerance = clipped ? 16 : 6
            if clipped {
                // Descenders can cover the lower strip. Follow both sharp sides through the ink and any subtle shadow.
                guard abs(start.y - end.y) <= 9, CGFloat(strips.count) * sy >= 2 else { return nil }
                func continues(_ y: Int) -> Bool {
                    let left = y * w + span.lowerBound, right = y * w + span.upperBound - 1
                    return similar(pixels[left], color, tolerance: tolerance) && similar(pixels[left], pixels[right]) &&
                        !similar(pixels[left - 1], pixels[left]) && !similar(pixels[right + 1], pixels[right])
                }
                var top = strips.lowerBound, bottom = strips.upperBound
                while top > 0 && continues(top - 1) { top -= 1 }
                while bottom + 1 < h && continues(bottom + 1) { bottom += 1 }
                rows = top...bottom
            }
            guard rows.lowerBound > 0, rows.upperBound + 1 < h,
                  similar(color, pixels[rows.upperBound * w + span.lowerBound], tolerance: tolerance) else { return nil }
            let rect = CGRect(x: crop.minX + CGFloat(span.lowerBound) * sx, y: crop.minY + CGFloat(rows.lowerBound) * sy,
                              width: CGFloat(span.count) * sx, height: CGFloat(rows.count) * sy)
            guard rect.height >= 9, rect.height <= abs(start.y - end.y) + 44,
                  rect.maxY >= min(start.y, end.y) - 5, rect.minY <= max(start.y, end.y) + 5 else { return nil }
            func edge(_ y: Int) -> Bool {
                span.count(where: { !similar(pixels[y * w + $0], color) }) * 2 > span.count
            }
            let top = edge(rows.lowerBound - 1), bottom = edge(rows.upperBound + 1)
            guard top || bottom else { return nil }
            let sides = rows.count { y in
                !similar(pixels[y * w + span.lowerBound - 1], color) && !similar(pixels[y * w + span.upperBound], color)
            }
            guard sides * 3 >= rows.count * 2 else { return nil }
            guard rows.allSatisfy({ y in
                span.count(where: { similar(pixels[y * w + $0], color, tolerance: tolerance) }) * 5 >= span.count
            }) else { return nil }
            return Band(rect: rect, color: color, topEdge: top, bottomEdge: bottom)
        }.sorted { $0.rect.minY < $1.rect.minY }
        let single = bands.filter {
            let rect = $0.rect
            let row = (rect.minY - 6)...(rect.maxY + 6)
            guard $0.topEdge, $0.bottomEdge, row.contains(start.y), row.contains(end.y) else { return false }
            let inset = min(20, rect.width / 3)
            if start.x < end.x {
                return start.x >= rect.minX - 20 && start.x <= rect.minX + inset && end.x >= rect.maxX - inset
            }
            return start.x <= rect.maxX + 20 && start.x >= rect.maxX - inset && end.x <= rect.minX + inset
        }
        if single.count == 1 { return [single[0].rect] }
        guard single.isEmpty, abs(start.y - end.y) > 9 else { return [] }
        let (a, b) = start.y < end.y ? (start, end) : (end, start)
        let wrapped = bands.filter { $0.rect.maxY >= a.y && $0.rect.minY <= b.y }
        guard (2...12).contains(wrapped.count), let first = wrapped.first, let last = wrapped.last,
              first.topEdge, last.bottomEdge, abs(a.x - first.rect.minX) <= 20, abs(b.x - last.rect.maxX) <= 20,
              first.rect.insetBy(dx: -20, dy: -5).contains(a), last.rect.insetBy(dx: -20, dy: -5).contains(b),
              wrapped.allSatisfy({ similar($0.color, first.color) }) else { return [] }
        for (above, below) in zip(wrapped, wrapped.dropFirst()) {
            guard (-1...10).contains(below.rect.minY - above.rect.maxY) else { return [] }
        }
        return wrapped.map(\.rect)
    }
}
