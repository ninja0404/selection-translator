import Foundation

extension WordMatcher {
    struct MarkerRequest: Hashable {
        let index: Int
        let reverse: Bool
        let start: Int?
    }

    func boundaries(for index: Int, reverse: Bool, endFrom start: Int? = nil) async throws -> [Float]? {
        try Task.checkCancellation()
        let request = MarkerRequest(index: index, reverse: reverse, start: start)
        if let scores = markerScores[request] { return scores }
        let input = reverse ? sentence.translation : sentence.source
        let output = reverse ? sentence.source : sentence.translation
        let selections = reverse ? sentence.translated : sentence.originals
        guard selections.indices.contains(index) else { return nil }
        let word = selections[index]
        let words = reverse ? sentence.originals : sentence.translated
        if let start, !words.indices.contains(start) { return nil }
        let offset = reverse ? sentence.translationOffset : sentence.sourceOffset
        let base = reverse ? sentence.sourceOffset : sentence.translationOffset
        guard (1...64).contains(words.count), let engine, let language = reverse ? sentence.languageName : "简体中文",
              let range = Range(NSRange(location: word.range.location - offset, length: word.range.length), in: input),
              !input.contains("<b>"), !input.contains("</b>"), !output.contains("<b>"), !output.contains("</b>") else { return nil }
        let tagged = input.replacingCharacters(in: range, with: "<b>\(input[range])</b>")
        let prompt = "将以下文本翻译成\(language)，保留 HTML 标签，不要解释。\n\n" + tagged
        var reference = output
        if let start {
            reference.insert(contentsOf: "<b>", at: String.Index(utf16Offset: words[start].range.location - base, in: output))
        }
        let offsets = words.dropFirst(start ?? 0).map { word in
            let boundary = start == nil ? word.range.location : word.range.upperBound
            return output[..<String.Index(utf16Offset: boundary - base, in: output)].utf8.count + (start == nil ? 0 : 3)
        }
        guard let scores = try await engine.boundaryScores(prompt: prompt, reference: reference, byteOffsets: offsets,
                                                          closing: start != nil) else { return nil }
        try Task.checkCancellation()
        markerScores[request] = scores
        return scores
    }

    func projection(_ index: Int, reverse: Bool, minimum: Float) async throws -> ClosedRange<Int>? {
        guard let scores = try await boundaries(for: index, reverse: reverse),
              let high = scores.max(), high >= minimum, let start = scores.firstIndex(of: high),
              let ends = try await boundaries(for: index, reverse: reverse, endFrom: start),
              let best = ends.max(), best >= 1, let length = ends.lastIndex(of: best), length < 6 else { return nil }
        return start...start + length
    }
}
