import AppKit
import ScreenCaptureKit
import Vision

enum ScreenText {
    struct Line {
        let text: String
        let rect: CGRect
    }

    static func read(pid: pid_t, region: CGRect, anchor: CGRect?, selection: String?) async throws -> Passage {
        guard CGPreflightScreenCaptureAccess() else { throw TranslationError("请先允许划译录屏") }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        let center = CGPoint(x: region.midX, y: region.midY)
        guard let display = content.displays.first(where: { $0.frame.contains(center) }),
              let window = content.windows.first(where: {
                  $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.contains(center)
              }) else { throw TranslationError("未定位到目标窗口") }
        let crop = display.frame.intersection(region).intersection(window.frame).integral
        guard crop.width > 4 && crop.height > 4 else { throw TranslationError("请框选更大的文字区域") }
        let filter = SCContentFilter(display: display, including: [window])
        let config = SCScreenshotConfiguration()
        config.sourceRect = crop.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = Int(crop.width * 2)
        config.height = Int(crop.height * 2)
        config.showsCursor = false
        config.includeChildWindows = false
        let shot = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config)
        guard let image = shot.sdrImage else { throw TranslationError("无法取得窗口图像") }
        try Task.checkCancellation()
        let lines = try recognize(image, crop: crop)
        if let selection, let anchor {
            return augment(selection, at: anchor, lines: lines)
        }
        guard !lines.isEmpty else { throw TranslationError("框选范围内未识别到文字") }
        return Passage(lines.map(\.text).joined(separator: "\n"))
    }

    static func recognize(_ image: CGImage, crop: CGRect) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US", "ja-JP", "zh-Hans"]
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.4 else { return nil }
            let box = observation.boundingBox
            return Line(text: candidate.string, rect: CGRect(x: crop.minX + box.minX * crop.width,
                        y: crop.minY + (1 - box.maxY) * crop.height, width: box.width * crop.width, height: box.height * crop.height))
        }
    }

    static func augment(_ selection: String, at anchor: CGRect, lines: [Line]) -> Passage {
        let matches = lines.enumerated().filter {
            $0.element.rect.intersects(anchor) && $0.element.text.contains(selection)
        }
        guard matches.count == 1, let index = matches.first?.offset else { return Passage(selection) }
        let center = lines[index]
        guard let range = center.text.range(of: selection),
              !center.text[range.upperBound...].contains(selection) else { return Passage(selection) }
        let nearby = lines.filter {
            $0.rect.maxX >= center.rect.minX && $0.rect.minX <= center.rect.maxX && abs($0.rect.midY - center.rect.midY) < 150
        }
        let preceding = nearby.filter { $0.rect.midY < center.rect.minY }.suffix(3).map(\.text)
        let following = nearby.filter { $0.rect.midY > center.rect.maxY }.prefix(3).map(\.text)
        return Passage(selection, before: (preceding + [String(center.text[..<range.lowerBound])]).joined(separator: "\n"),
                       after: ([String(center.text[range.upperBound...])] + following).joined(separator: "\n"))
    }
}
