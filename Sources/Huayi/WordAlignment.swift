import Foundation
import NaturalLanguage

struct WordAlignment: Sendable {
    struct Word: Sendable {
        let text: String
        let range: NSRange
    }

    let source: String
    let translation: String
    private let sourceOffset: Int
    private let translationOffset: Int
    let originals: [Word]
    let translated: [Word]

    static func sentences(source: String, translation: String) -> [Self] {
        let from = tokens(source, unit: .sentence)
        let to = tokens(translation, unit: .sentence)
        if from.count == to.count, from.count > 1 {
            return zip(from, to).map { Self(source: $0, translation: $1) }
        }
        return [Self(source: source, translation: translation)]
    }

    init(source: String, translation: String) {
        self.init(source: Word(text: source, range: NSRange(location: 0, length: source.utf16.count)),
                  translation: Word(text: translation, range: NSRange(location: 0, length: translation.utf16.count)))
    }

    private init(source: Word, translation: Word) {
        sourceOffset = source.range.location
        translationOffset = translation.range.location
        self.source = source.text
        self.translation = translation.text
        originals = Self.tokens(source.text, unit: .word, offset: source.range.location)
        translated = Self.tokens(translation.text, unit: .word, offset: translation.range.location)
    }

    private static func tokens(_ text: String, unit: NLTokenUnit, offset: Int = 0) -> [Word] {
        let tokenizer = NLTokenizer(unit: unit)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).compactMap {
            guard unit != .word || text[$0].contains(where: { $0.isNumber || $0.isLetter }) else { return nil }
            let range = NSRange($0, in: text)
            return Word(text: String(text[$0]), range: NSRange(location: offset + range.location, length: range.length))
        }
    }

    func directMatch(_ word: Word) -> NSRange? {
        if originals.count == 1 { return originals[0].range }
        return uniqueOriginal(word.text)
    }

    private func uniqueOriginal(_ term: String) -> NSRange? {
        let matches = originals.filter { $0.text.caseInsensitiveCompare(term) == .orderedSame }
        return matches.count == 1 ? matches[0].range : nil
    }

    func reversePrompt(for word: Word) -> String? {
        let local = NSRange(location: word.range.location - translationOffset, length: word.range.length)
        guard let language = NLLanguageRecognizer.dominantLanguage(for: source),
              let name = Locale(identifier: "zh-Hans").localizedString(forLanguageCode: language.rawValue),
              let position = Range(local, in: translation) else { return nil }
        let marked = translation.replacingCharacters(in: position, with: "【\(word.text)】")
        return "【背景信息】\n\(source)\n\(marked)\n\n请结合背景信息将以下文本翻译为\(name)，只输出原文中对应的单词或短语。\n【待翻译文本】\n\(word.text)"
    }

    func originalPhrase(_ term: String) -> NSRange? {
        guard !translated.contains(where: { $0.text.caseInsensitiveCompare(term) == .orderedSame }) else { return nil }
        if let literal = uniqueOriginal(term) { return literal }
        let phrase = Self.tokens(term, unit: .word)
        if phrase.count > 1, phrase.count <= 4, let match = source.range(of: term, options: .caseInsensitive),
           source.range(of: term, options: [.caseInsensitive, .backwards]) == match {
            let local = NSRange(match, in: source)
            let span = NSRange(location: sourceOffset + local.location, length: local.length)
            if originals.contains(where: { $0.range.location == span.location }),
               originals.contains(where: { $0.range.upperBound == span.upperBound }) { return span }
        }
        guard phrase.count == 1, !originals.contains(where: { $0.text.caseInsensitiveCompare(term) == .orderedSame }),
              NLLanguageRecognizer.dominantLanguage(for: source) == .english else { return nil }
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = source
        let matches = originals.filter { word in
            let start = String.Index(utf16Offset: word.range.location - sourceOffset, in: source)
            let lemma = tagger.tag(at: start, unit: .word, scheme: .lemma).0
            return lemma?.rawValue.caseInsensitiveCompare(term) == .orderedSame
        }
        return matches.count == 1 ? matches[0].range : nil
    }

    func passage(_ word: Word) -> Passage? {
        Passage(text: source, range: NSRange(location: word.range.location - sourceOffset, length: word.range.length))
    }

    func candidates(for term: String) -> [Word] {
        let kept = Set(translated.map { $0.text.lowercased() })
        let available = originals.filter { !kept.contains($0.text.lowercased()) }
        let stem = term.lowercased()
        let similar = available.filter {
            let text = $0.text.lowercased()
            return text == stem || (min(text.count, stem.count) >= 4 && (text.hasPrefix(stem) || stem.hasPrefix(text)))
        }
        return similar.isEmpty ? available : similar
    }
}

actor WordMatcher {
    private var resolved: [NSRange: NSRange] = [:]
    private var missing = Set<NSRange>()
    private var forward: [NSRange: String] = [:]

    func original(for word: WordAlignment.Word, in sentence: WordAlignment, using engine: LocalTranslator?) async throws -> NSRange? {
        try Task.checkCancellation()
        if let direct = resolved[word.range] ?? sentence.directMatch(word) { return direct }
        guard let engine, !missing.contains(word.range),
              sentence.translated.filter({ $0.text == word.text }).count == 1 else { return nil }
        guard let prompt = sentence.reversePrompt(for: word) else { return nil }
        let term = try await engine.reverse(prompt)
        if let match = sentence.originalPhrase(term) {
            resolved[word.range] = match
            return match
        }
        let candidates = sentence.candidates(for: term)
        guard candidates.count <= 28, sentence.source.utf16.count <= 360 else { return nil }
        var matches = [NSRange]()
        for original in candidates {
            try Task.checkCancellation()
            if forward[original.range] == nil, let input = sentence.passage(original) {
                forward[original.range] = try await engine.translate(input)
            }
            if forward[original.range] == word.text { matches.append(original.range) }
        }
        guard matches.count == 1 else { missing.insert(word.range); return nil }
        resolved[word.range] = matches[0]
        return matches[0]
    }
}
