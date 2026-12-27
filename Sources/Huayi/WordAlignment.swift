import Foundation
import NaturalLanguage

struct WordAlignment: Sendable {
    struct Word: Sendable {
        let text: String
        let range: NSRange

        var possessor: String? {
            let lower = text.lowercased()
            if lower == "its" { return "it" }
            guard lower.hasSuffix("’s") || lower.hasSuffix("'s") else { return nil }
            return String(lower.dropLast(2))
        }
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
        originals = Self.terms(in: source)
        translated = Self.terms(in: translation)
    }

    private static func terms(in sentence: Word) -> [Word] {
        let text = sentence.text as NSString
        var words: [Word] = []
        for word in tokens(sentence.text, unit: .word, offset: sentence.range.location) {
            if let last = words.last, let first = word.text.first, first.isASCII,
               last.text.last?.isASCII == true {
                let gap = NSRange(location: last.range.upperBound - sentence.range.location,
                                  length: word.range.location - last.range.upperBound)
                let separator = text.substring(with: gap)
                if separator.isEmpty || separator == "." {
                    words[words.count - 1] = Word(text: last.text + separator + word.text, range: NSUnionRange(last.range, word.range))
                    continue
                }
            }
            words.append(word)
        }
        return words
    }

    static func tokens(_ text: String, unit: NLTokenUnit, offset: Int = 0) -> [Word] {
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
        return "【背景信息】\n\(marked)\n\(source)\n\n请结合背景信息将以下文本翻译为\(name)。\n【待翻译文本】\n\(word.text)"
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
        let possessives = originals.filter { $0.possessor == term.lowercased() }
        if possessives.count == 1 { return possessives[0].range }
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = source
        let matches = originals.filter { word in
            let start = String.Index(utf16Offset: word.range.location - sourceOffset, in: source)
            let lemma = tagger.tag(at: start, unit: .word, scheme: .lemma).0
            return lemma?.rawValue.caseInsensitiveCompare(term) == .orderedSame
        }
        return matches.count == 1 ? matches[0].range : nil
    }

    func repeatedMatches(for word: Word, term: String) -> [NSRange] {
        let matches = originals.indices.filter { originals[$0].text.caseInsensitiveCompare(term) == .orderedSame }
        guard (2...4).contains(matches.count), let index = translated.firstIndex(where: { $0.range == word.range }) else { return [] }
        let adjacent = matches.filter { candidate in
            [-1, 1].contains { delta in
                guard translated.indices.contains(index + delta), originals.indices.contains(candidate + delta) else { return false }
                let neighbor = translated[index + delta].text
                return neighbor.caseInsensitiveCompare(originals[candidate + delta].text) == .orderedSame && uniqueOriginal(neighbor) != nil
            }
        }
        if adjacent.count == 1 { return [originals[adjacent[0]].range] }
        guard translated.filter({ $0.text == word.text }).count >= matches.count else { return [] }
        return matches.map { originals[$0].range }
    }

    func passage(_ word: Word) -> Passage? {
        Passage(text: source, range: NSRange(location: word.range.location - sourceOffset, length: word.range.length))
    }

    func candidates(for term: String, at word: Word) -> [Word] {
        let kept = Set(translated.map { $0.text.lowercased() })
        let available = originals.filter { !kept.contains($0.text.lowercased()) }
        let stem = term.lowercased()
        let similar = available.filter {
            let text = $0.text.lowercased()
            return text == stem || (min(text.count, stem.count) >= 4 && (text.hasPrefix(stem) || stem.hasPrefix(text)))
        }
        if !similar.isEmpty { return similar }
        guard let index = translated.firstIndex(where: { $0.range == word.range }),
              let left = translated[..<index].reversed().lazy.compactMap({ uniqueOriginal($0.text) }).first,
              let right = translated[(index + 1)...].lazy.compactMap({ uniqueOriginal($0.text) }).first,
              left.upperBound < right.location else { return available }
        return available.filter { left.upperBound <= $0.range.location && $0.range.upperBound <= right.location }
    }
}

actor WordMatcher {
    private var resolved: [NSRange: [NSRange]] = [:]
    private var forward: [NSRange: String] = [:]

    func originals(for word: WordAlignment.Word, in sentence: WordAlignment, using engine: LocalTranslator?) async throws -> [NSRange] {
        try Task.checkCancellation()
        if let hit = resolved[word.range] { return hit }
        if let direct = sentence.directMatch(word) { return [direct] }
        guard let engine, let prompt = sentence.reversePrompt(for: word) else { return [] }
        let matches = try await resolve(word, in: sentence, engine: engine, prompt: prompt)
        try Task.checkCancellation()
        resolved[word.range] = matches
        return matches
    }

    private func resolve(_ word: WordAlignment.Word, in sentence: WordAlignment, engine: LocalTranslator, prompt: String) async throws -> [NSRange] {
        if word.text == "的", sentence.originals.contains(where: { $0.possessor != nil }),
           let noun = sentence.translated.first(where: { $0.range.upperBound == word.range.location && $0.text != "的" }) {
            let owner = try await originals(for: noun, in: sentence, using: engine)
            if owner.count == 1, sentence.originals.contains(where: { $0.range == owner[0] && $0.possessor != nil }) {
                return owner
            }
        }
        let term = try await engine.reverse(prompt)
        if let match = sentence.originalPhrase(term) { return [match] }
        let repeated = sentence.repeatedMatches(for: word, term: term)
        if !repeated.isEmpty { return repeated }
        let candidates = sentence.candidates(for: term, at: word)
        guard candidates.count <= 28, sentence.source.utf16.count <= 360 else { return [] }
        var matches = [NSRange]()
        for original in candidates {
            try Task.checkCancellation()
            if forward[original.range] == nil, let input = sentence.passage(original) {
                forward[original.range] = try await engine.translate(input)
            }
            if forward[original.range] == word.text { matches.append(original.range) }
        }
        return matches.count == 1 ? matches : []
    }
}
