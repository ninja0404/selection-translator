import Foundation
import NaturalLanguage

struct WordAlignment: Sendable {
    struct Word: Sendable {
        let text: String
        let range: NSRange

        var possessor: String? {
            let lower = text.lowercased()
            switch lower {
            case "my": return "i"
            case "your": return "you"
            case "its": return "it"
            case "our": return "we"
            case "their": return "they"
            case "his": return "he"
            case "her": return "she"
            default: break
            }
            guard lower.hasSuffix("’s") || lower.hasSuffix("'s") else { return nil }
            return String(lower.dropLast(2))
        }
    }

    let source: String
    let translation: String
    private let sourceLanguage: NLLanguage?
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
        sourceLanguage = NLLanguageRecognizer.dominantLanguage(for: source.text)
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
                let breakHyphen = separator == "\u{2010}" || separator == "\u{00AD}"
                if separator.isEmpty || separator == "." || breakHyphen {
                    let joined = last.text + (breakHyphen ? "" : separator) + word.text
                    words[words.count - 1] = Word(text: joined, range: NSUnionRange(last.range, word.range))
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
        let literal = originals.filter { $0.text == word.text }
        if literal.count == 1 { return literal[0].range }
        return uniqueOriginal(word.text)
    }

    private func uniqueOriginal(_ term: String) -> NSRange? {
        let matches = originals.filter { $0.text.caseInsensitiveCompare(term) == .orderedSame }
        return matches.count == 1 ? matches[0].range : nil
    }

    var languageName: String? {
        sourceLanguage.flatMap { Locale(identifier: "zh-Hans").localizedString(forLanguageCode: $0.rawValue) }
    }

    func reversePrompt(for word: Word) -> String? {
        let local = NSRange(location: word.range.location - translationOffset, length: word.range.length)
        guard let name = languageName, let position = Range(local, in: translation) else { return nil }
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
              sourceLanguage == .english else { return nil }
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

    func candidates(for term: String, at word: Word) -> [[Word]] {
        let kept = Set(translated.map(\.text))
        let available = originals.filter { !kept.contains($0.text) }
        let stem = term.lowercased()
        let similar = available.filter {
            let text = $0.text.lowercased()
            return text == stem || (min(text.count, stem.count) >= 4 && (text.hasPrefix(stem) || stem.hasPrefix(text)))
        }
        if !similar.isEmpty { return [similar] }
        guard sourceLanguage == .english else { return [available] }
        if let index = translated.firstIndex(where: { $0.range == word.range }),
           let left = translated[..<index].reversed().lazy.compactMap({ uniqueOriginal($0.text) }).first,
           let right = translated[(index + 1)...].lazy.compactMap({ uniqueOriginal($0.text) }).first,
           left.upperBound < right.location {
            let between = available.filter { left.upperBound <= $0.range.location && $0.range.upperBound <= right.location }
            if !between.isEmpty { return [between] }
        }
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = term
        tagger.setLanguage(.english, range: term.startIndex..<term.endIndex)
        let expected = tagger.tag(at: term.startIndex, unit: .word, scheme: .lexicalClass).0
        tagger.string = source
        var related: [Word] = []
        var others: [Word] = []
        var functionWords: [Word] = []
        for original in available {
            let start = String.Index(utf16Offset: original.range.location - sourceOffset, in: source)
            let tag = tagger.tag(at: start, unit: .word, scheme: .lexicalClass).0
            if tag == .determiner || tag == .preposition || tag == .conjunction {
                functionWords.append(original)
            } else if tag == expected && tag != nil {
                related.append(original)
            } else {
                others.append(original)
            }
        }
        return [related, others, functionWords].filter { !$0.isEmpty }
    }

    func covers(_ word: Word, with phrase: String) -> Bool {
        if phrase == word.text || (word.text.count >= 2 && phrase == word.text + "的") { return true }
        guard phrase.count <= 6, phrase.count > word.text.count, phrase.contains(word.text) else { return false }
        let start = word.range.location - translationOffset
        let end = start + word.range.length
        return translation.ranges(of: phrase).contains { match in
            let range = NSRange(match, in: translation)
            return range.location <= start && range.upperBound >= end
                && translated.contains { $0.range.location == range.location + translationOffset }
                && translated.contains { $0.range.upperBound == range.upperBound + translationOffset }
        }
    }
}

actor WordMatcher {
    private var resolved: [NSRange: [NSRange]] = [:]
    private var forward: [NSRange: String] = [:]
    private var incomplete: Set<NSRange> = []

    func originals(for word: WordAlignment.Word, in sentence: WordAlignment, using engine: LocalTranslator?) async throws -> [NSRange] {
        try Task.checkCancellation()
        if let hit = resolved[word.range] { return hit }
        if let direct = sentence.directMatch(word) { return [direct] }
        guard let engine, let prompt = sentence.reversePrompt(for: word) else { return [] }
        let matches: [NSRange]
        do {
            matches = try await resolve(word, in: sentence, engine: engine, prompt: prompt)
        } catch is LocalTranslator.IncompleteOutput {
            matches = []
        }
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
        let term = try await engine.alignmentTerm(prompt)
        if sentence.translated.contains(where: { $0.range.location == word.range.upperBound && $0.text == "的" }) {
            let owners = sentence.originals.filter { $0.possessor == term.lowercased() }
            if owners.count == 1 { return [owners[0].range] }
        }
        if let match = sentence.originalPhrase(term) { return [match] }
        let repeated = sentence.repeatedMatches(for: word, term: term)
        if repeated.count > 1, word.text.count == 1,
           let first = sentence.originals.first(where: { $0.range == repeated[0] }),
           let input = sentence.passage(first) {
            let phrase = try await align(input, translation: sentence.translation, engine: engine)
            if !sentence.covers(word, with: phrase) { return [] }
        }
        if !repeated.isEmpty { return repeated }
        guard sentence.source.utf16.count <= 360 else { return [] }
        let normalized = term == word.text || term.contains(where: \.isNumber)
        if normalized || word.text.count > 1, let language = sentence.languageName {
            let phrase = try await engine.alignmentTerm("请根据语境「\(sentence.source)」将下列词语翻译成\(language)，只输出原文中对应的词语，不要解释：\n\n\(word.text)")
            // A second guess at a single token still needs forward verification.
            if let match = sentence.originalPhrase(phrase),
               normalized || !sentence.originals.contains(where: { $0.range == match }) { return [match] }
        }
        var budget = 28
        for candidates in sentence.candidates(for: term, at: word) {
            guard candidates.count <= budget else { break }
            budget -= candidates.count
            let matches = try await verify(candidates, term: term, word: word, sentence: sentence, engine: engine)
            if !matches.isEmpty { return matches }
        }
        return []
    }

    private func verify(_ candidates: [WordAlignment.Word], term: String, word: WordAlignment.Word,
                        sentence: WordAlignment, engine: LocalTranslator) async throws -> [NSRange] {
        let repeatedTerm = candidates.count > 1 && candidates.allSatisfy { $0.text.caseInsensitiveCompare(term) == .orderedSame }
        var matches = [WordAlignment.Word]()
        for original in candidates {
            try Task.checkCancellation()
            guard let input = sentence.passage(original) else { continue }
            do {
                if repeatedTerm {
                    if try await engine.translate(input) == word.text { matches.append(original) }
                    continue
                }
                if incomplete.contains(original.range) { continue }
                if forward[original.range] == nil {
                    forward[original.range] = try await align(input, translation: sentence.translation, engine: engine)
                }
            } catch is LocalTranslator.IncompleteOutput {
                if !repeatedTerm { incomplete.insert(original.range) }
                continue
            }
            if let phrase = forward[original.range], sentence.covers(word, with: phrase) { matches.append(original) }
        }
        if !repeatedTerm, matches.contains(where: { forward[$0.range] == word.text }) {
            matches.removeAll { forward[$0.range] != word.text }
        }
        if matches.contains(where: { $0.text.count > 1 }) { matches.removeAll { $0.text.count == 1 } }
        if matches.count == 1 { return [matches[0].range] }
        if !repeatedTerm, (2...4).contains(matches.count), let first = matches.first,
           matches.allSatisfy({ $0.text == first.text }), let phrase = forward[first.range],
           matches.allSatisfy({ forward[$0.range] == phrase }),
           sentence.translation.ranges(of: phrase).count >= matches.count { return matches.map(\.range) }
        return []
    }

    private func align(_ input: Passage, translation: String, engine: LocalTranslator) async throws -> String {
        let prompt = "请根据语境「\(input.marked)」和译文「\(translation)」将下列词语翻译成中文，只输出对应的词语，不要解释：\n\n\(input.selection)"
        let phrase = try await engine.alignmentTerm(prompt)
        guard !translation.contains(phrase), Set(phrase).intersection(translation).count >= 2 else { return phrase }
        let extract = "原文：\(input.marked)\n译文：\(translation)\n\n请将以下文本翻译为简体中文，只输出译文中与【】内原文对应的部分，不要解释。\n\n\(input.selection)"
        let exact = try await engine.alignmentTerm(extract)
        return translation.contains(exact) ? exact : phrase
    }
}
