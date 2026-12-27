import AppKit
import NaturalLanguage
import ScreenCaptureKit
import Vision

enum ScreenText {
    struct Line {
        let candidate: VNRecognizedText
        let crop: CGRect
        let box: CGRect

        var text: String { candidate.string }
        var rect: CGRect { screenRect(box) }

        func screenRect(_ box: CGRect) -> CGRect {
            CGRect(x: crop.minX + box.minX * crop.width, y: crop.minY + (1 - box.maxY) * crop.height,
                   width: box.width * crop.width, height: box.height * crop.height)
        }
    }

    static func read(pid: pid_t, region: CGRect, anchor: CGRect?, selection: String?) async throws -> Passage {
        let lines = try await capture(pid: pid, region: region)
        if let selection, let anchor {
            return augment(selection, at: anchor, lines: lines)
        }
        guard !lines.isEmpty else { throw TranslationError("框选范围内未识别到文字") }
        return Passage(lines.map(\.text).joined(separator: "\n"))
    }

    private static func capture(pid: pid_t, region: CGRect, level: VNRequestTextRecognitionLevel = .accurate) async throws -> [Line] {
        try Task.checkCancellation()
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
        return try recognize(image, crop: crop, level: level)
    }

    static func recognize(_ image: CGImage, crop: CGRect, level: VNRequestTextRecognitionLevel = .accurate) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.recognitionLanguages = level == .fast ? ["en-US"] : ["en-US", "ja-JP", "zh-Hans"]
        request.automaticallyDetectsLanguage = level == .accurate
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.4 else { return nil }
            return Line(candidate: candidate, crop: crop, box: observation.boundingBox)
        }
    }

    static func wordBoxes(pid: pid_t, region: CGRect, selection: String) async throws -> [NSRange: CGRect] {
        let english = NLLanguageRecognizer.dominantLanguage(for: selection) == .english
        let lines = try await capture(pid: pid, region: region.insetBy(dx: -6, dy: -4), level: english ? .fast : .accurate)
        try Task.checkCancellation()
        return try wordBoxes(in: selection, lines: lines)
    }

    static func wordBoxes(in selection: String, lines: [Line]) throws -> [NSRange: CGRect] {
        let source = WordAlignment.tokens(selection, unit: .word)
        let found = lines.flatMap { line in
            WordAlignment.tokens(line.text, unit: .word).map { (line, $0) }
        }
        func key(_ word: WordAlignment.Word) -> String {
            word.text.replacingOccurrences(of: "’", with: "'").lowercased()
        }
        guard !source.isEmpty else { return [:] }
        let matches = found.map { key($0.1) }.ranges(of: source.map(key))
        guard matches.count == 1, let match = matches.first else { return [:] }
        var boxes = [NSRange: CGRect]()
        for (original, (line, word)) in zip(source, found[match]) {
            guard let range = Range(word.range, in: line.text),
                  let box = try line.candidate.boundingBox(for: range) else { continue }
            boxes[original.range] = line.screenRect(box.boundingBox).integral
        }
        return boxes
    }

    static func augment(_ selection: String, at anchor: CGRect, lines: [Line]) -> Passage {
        let matches = lines.enumerated().filter {
            $0.element.rect.intersects(anchor) && $0.element.text.contains(selection)
        }
        guard matches.count == 1, let index = matches.first?.offset else { return Passage(selection) }
        let center = lines[index]
        guard let line = Passage(unique: selection, in: center.text) else { return Passage(selection) }
        let nearby = lines.filter {
            $0.rect.maxX >= center.rect.minX && $0.rect.minX <= center.rect.maxX && abs($0.rect.midY - center.rect.midY) < 150
        }
        let preceding = nearby.filter { $0.rect.midY < center.rect.minY }.suffix(3).map(\.text)
        let following = nearby.filter { $0.rect.midY > center.rect.maxY }.prefix(3).map(\.text)
        return Passage(selection, before: (preceding + [line.before]).joined(separator: "\n"),
                       after: ([line.after] + following).joined(separator: "\n"))
    }
}
