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
    let sourceLanguage: NLLanguage?
    let sourceOffset: Int
    let translationOffset: Int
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

    func glossaryMatches() -> [NSRange: NSRange] {
        var matches: [NSRange: NSRange] = [:]
        for term in TranslationTerm.selected(in: Passage(source)) {
            guard let span = originalPhrase(term.source) else { continue }
            let words = originals.filter { span.contains($0.range.location) }
            let hits = translation.ranges(of: term.target)
            guard words.count == term.parts.count, hits.count == 1 else { continue }
            var offset = translationOffset + NSRange(hits[0], in: translation).location
            for (original, part) in zip(words, term.parts) {
                let end = offset + part.utf16.count
                for word in translated where word.range.location >= offset && word.range.upperBound <= end {
                    matches[word.range] = original.range
                }
                offset = end
            }
        }
        return matches
    }

    private func uniqueOriginal(_ term: String) -> NSRange? {
        let matches = originals.filter { $0.text.caseInsensitiveCompare(term) == .orderedSame }
        return matches.count == 1 ? matches[0].range : nil
    }

    var languageName: String? {
        sourceLanguage.flatMap { Locale(identifier: "zh-Hans").localizedString(forLanguageCode: $0.rawValue) }
    }

    func lexicalClasses() -> [NLTag?] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = source
        return originals.map {
            let start = String.Index(utf16Offset: $0.range.location - sourceOffset, in: source)
            return tagger.tag(at: start, unit: .word, scheme: .lexicalClass).0
        }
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
        if (phrase.count > 1 || sourceLanguage == .japanese), (1...4).contains(phrase.count),
           let match = source.range(of: term, options: .caseInsensitive),
           source.range(of: term, options: [.caseInsensitive, .backwards]) == match {
            let local = NSRange(match, in: source)
            let span = NSRange(location: sourceOffset + local.location, length: local.length)
            if originals.contains(where: { $0.range.location == span.location }),
               originals.contains(where: { $0.range.upperBound == span.upperBound }) { return span }
        }
        guard phrase.count == 1, !originals.contains(where: { $0.text.caseInsensitiveCompare(term) == .orderedSame }),
              let language = sourceLanguage, [.english, .spanish, .german, .french].contains(language) else { return nil }
        if language == .english {
            let possessives = originals.filter { $0.possessor == term.lowercased() }
            if possessives.count == 1 { return possessives[0].range }
        }
        if language == .spanish {
            let base = term.lowercased()
            let feminine = base.hasSuffix("o") ? String(base.dropLast()) + "a" : base
            if let adverb = uniqueOriginal(feminine + "mente") { return adverb }
        }
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = source
        tagger.setLanguage(language, range: source.startIndex..<source.endIndex)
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

struct WordMatch: Sendable {
    let target: NSRange
    let source: [NSRange]
}

actor WordMatcher {
    let sentence: WordAlignment
    let engine: LocalTranslator?
    lazy var classes = sentence.lexicalClasses()
    private lazy var glossary = sentence.glossaryMatches()
    var markerScores: [MarkerRequest: [Float]] = [:]
    var terms: [Int: String] = [:]
    var phrases: [NSRange: String] = [:]
    private var proposals: [Int: [NSRange]] = [:]
    private var matches: [Int: WordMatch] = [:]
    private var missed: Set<Int> = []
    private var resolved: [NSRange: [NSRange]] = [:]
    private var forward: [NSRange: String] = [:]
    private var incomplete: Set<NSRange> = []

    init(_ sentence: WordAlignment, using engine: LocalTranslator?) {
        self.sentence = sentence
        self.engine = engine
    }

    func match(for word: WordAlignment.Word) async throws -> WordMatch? {
        try Task.checkCancellation()
        guard let index = sentence.translated.firstIndex(where: { $0.range == word.range }) else { return nil }
        if let direct = sentence.directMatch(word) ?? glossary[word.range] { return WordMatch(target: word.range, source: [direct]) }
        guard engine != nil, !missed.contains(index) else { return nil }
        if let hit = matches[index] { return hit }
        let result = try await alignWord(index)
        try Task.checkCancellation()
        if let result { matches[index] = result } else { missed.insert(index) }
        return result
    }

    func lexical(_ index: Int, verifyCandidates: Bool = true) async throws -> [NSRange] {
        try Task.checkCancellation()
        guard sentence.translated.indices.contains(index) else { return [] }
        let word = sentence.translated[index]
        if let direct = sentence.directMatch(word) ?? glossary[word.range] { return [direct] }
        guard let engine, let prompt = sentence.reversePrompt(for: word) else { return [] }
        if proposals[index] == nil {
            do {
                proposals[index] = try await resolve(index, engine: engine, prompt: prompt)
            } catch is LocalTranslator.IncompleteOutput {
                proposals[index] = []
            }
        }
        let proposed = proposals[index] ?? []
        guard verifyCandidates, proposed.isEmpty, let term = terms[index],
              sentence.source.utf16.count <= 360 else { return proposed }
        if let hit = resolved[word.range] { return hit }
        let (candidates, peak) = try await shortlist(index, term: term)
        let matches = try await verify(candidates, peak: peak, term: term, word: word, engine: engine)
        try Task.checkCancellation()
        resolved[word.range] = matches
        return matches
    }

    private func shortlist(_ index: Int, term: String) async throws -> ([WordAlignment.Word], NSRange?) {
        let groups = sentence.candidates(for: term, at: target[index])
        let options = groups.flatMap { $0 }
        if groups.count == 1, options.count <= 4 { return (options, nil) }
        guard let scores = try await boundaries(for: index, reverse: true) else { return (Array(options.prefix(5)), nil) }
        let candidates = Set(options.map(\.range))
        let preferred = Set(groups.first?.map(\.range) ?? [])
        let ranked = source.indices.filter { candidates.contains(source[$0].range) }.sorted { left, right in
            let lhs = scores[left] + (preferred.contains(source[left].range) ? 2 : 0)
            let rhs = scores[right] + (preferred.contains(source[right].range) ? 2 : 0)
            return lhs > rhs
        }
        var peak: NSRange?
        if let best = ranked.first, scores[best] >= 3,
           scores.indices.allSatisfy({ $0 == best || scores[best] - scores[$0] >= 2 }) {
            peak = source[best].range
        }
        return (ranked.prefix(5).map { source[$0] }, peak)
    }

    private func resolve(_ index: Int, engine: LocalTranslator, prompt: String) async throws -> [NSRange] {
        let word = sentence.translated[index]
        let term = try await engine.alignmentTerm(prompt)
        terms[index] = term
        if sentence.translated.contains(where: { $0.range.location == word.range.upperBound && $0.text == "的" }) {
            let owners = sentence.originals.filter { $0.possessor == term.lowercased() }
            if owners.count == 1, let pos = span(owners[0].range)?.lowerBound, classes[pos] != .pronoun { return [owners[0].range] }
        }
        if let match = sentence.originalPhrase(term) { return [match] }
        let occurrences = source.indices.filter { source[$0].text.caseInsensitiveCompare(term) == .orderedSame }
        if occurrences.count > 1, target.filter({ $0.text == word.text }).count < occurrences.count,
           let scores = try await boundaries(for: index, reverse: true), let peak = scores.max(), peak >= 3,
           let hit = scores.firstIndex(of: peak), occurrences.contains(hit),
           occurrences.allSatisfy({ $0 == hit || peak - scores[$0] >= 2 }) {
            return [source[hit].range]
        }
        if sentence.sourceLanguage == .english {
            let parts = term.split(separator: " ")
            if parts.count == 2, ["to", "for", "with", "on", "of", "over", "up", "off", "out"].contains(parts[1].lowercased()),
               let hit = sentence.originalPhrase(String(parts[0])), let s = span(hit)?.lowerBound, isVerb(s),
               let scores = try await boundaries(for: index, reverse: true) {
                if scores[s] == scores.max() { return [hit] }
                if scores[s] >= 0, try await projection(s, reverse: false, minimum: 2)?.contains(index) == true {
                    return [hit]
                }
            }
        }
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
        return []
    }

    private func verify(_ candidates: [WordAlignment.Word], peak: NSRange?, term: String, word: WordAlignment.Word,
                        engine: LocalTranslator) async throws -> [NSRange] {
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
            if let phrase = forward[original.range], sentence.covers(word, with: phrase) {
                if phrase == word.text, peak == original.range { return [original.range] }
                matches.append(original)
            }
        }
        if !repeatedTerm {
            if sentence.sourceLanguage == .japanese, word.text.count > 1 {
                matches.removeAll { ["た","まし","ます","しれ","ませ","ん","さ","れ","て"].contains($0.text) }
            }
            if matches.contains(where: { forward[$0.range] == word.text }) {
                matches.removeAll { forward[$0.range] != word.text }
            }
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
