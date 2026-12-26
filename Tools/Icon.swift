import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let side = base * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(side)/1024, y: CGFloat(side)/1024)
        let tile = NSBezierPath(roundedRect: CGRect(x: 82, y: 82, width: 860, height: 860), xRadius: 203, yRadius: 203)
        let teal = NSColor(srgbRed: 0.06, green: 0.72, blue: 0.71, alpha: 1)
        let navy = NSColor(srgbRed: 0.03, green: 0.24, blue: 0.68, alpha: 1)
        NSGradient(starting: teal, ending: navy)!.draw(in: tile, angle: -62)
        let white = NSBezierPath(roundedRect: CGRect(x: 184, y: 351, width: 491, height: 422), xRadius: 109, yRadius: 109)
        white.move(to: CGPoint(x: 281, y: 365))
        white.line(to: CGPoint(x: 281, y: 255))
        white.line(to: CGPoint(x: 423, y: 365))
        white.close()
        NSColor.white.setFill()
        white.fill()
        ("A" as NSString).draw(at: CGPoint(x: 252, y: 347), withAttributes: [.font: NSFont.systemFont(ofSize: 343, weight: .bold), .foregroundColor: navy])
        let bubble = NSBezierPath(roundedRect: CGRect(x: 488, y: 244, width: 371, height: 370), xRadius: 102, yRadius: 102)
        NSGradient(starting: NSColor(srgbRed: 0.19, green: 0.79, blue: 0.76, alpha: 1), ending: teal)!.draw(in: bubble, angle: -60)
        ("文" as NSString).draw(at: CGPoint(x: 538, y: 267), withAttributes: [.font: NSFont.systemFont(ofSize: 270, weight: .bold), .foregroundColor: NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(base)x\(base)" + (scale == 1 ? "" : "@2x") + ".png"
        try image.representation(using: .png, properties: [:])!.write(to: folder.appending(path: file))
    }
}
