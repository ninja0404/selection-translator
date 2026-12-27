import Foundation
import NaturalLanguage

extension WordMatcher {
    var source: [WordAlignment.Word] { sentence.originals }
    var target: [WordAlignment.Word] { sentence.translated }

    func alignWord(_ i: Int) async throws -> WordMatch? {
        let word = target[i]
        guard sentence.source.utf16.count <= 360, sentence.translation.utf16.count <= 360,
              !source.isEmpty, target.count > 1 else {
            let hits = try await lexical(i)
            return hits.isEmpty ? nil : WordMatch(target: word.range, source: hits)
        }
        var literal = try await lexical(i, verifyCandidates: false)
        if sentence.sourceLanguage == .japanese {
            if let match = try await japanese(at: i, literal: literal) { return match }
            if literal.isEmpty, isPersonalPronoun(word.text) { return nil }
        }
        if sentence.sourceLanguage == .korean, literal.isEmpty, isPersonalPronoun(word.text),
           let scores = try await boundaries(for: i, reverse: true), let high = scores.max(),
           let index = scores.firstIndex(of: high), koreanPredicate(index) { return nil }
        if let match = try await construction(at: i, literal: literal) { return match }
        if word.text == "的", sentence.sourceLanguage == .english {
            literal.removeAll { range in
                guard let k = span(range)?.lowerBound else { return true }
                return classes[k] == .determiner
            }
            if literal.isEmpty { return nil }
        }
        if literal.isEmpty {
            if let match = try await attached(at: i) { return match }
            if sentence.sourceLanguage != .japanese, let match = try await reciprocal(at: i) { return match }
            if let phrase = try await adjacentProjection(at: i) { return phrase }
            literal = try await lexical(i)
            if let only = literal.first, let s = span(only), s.count == 1,
               [.determiner, .preposition].contains(classes[s.lowerBound]), word.text.count == 1, word.text != "一",
               sentence.sourceLanguage != .english, !["在", "从", "到", "对", "向", "由", "于"].contains(word.text) { literal = [] }
            if literal.isEmpty, sentence.sourceLanguage == .japanese, let match = try await reciprocal(at: i) { return match }
        }
        if literal.count > 1 {
            if let occurrence = try await occurrence(at: i, candidates: literal) {
                return link(i...i, occurrence...occurrence)
            }
        }
        if literal.count == 1, let s = span(literal[0]) {
            if s.count == 2, [.noun, .adjective, .number].contains(classes[s.upperBound]), isArticle(s.lowerBound) {
                return link(i...i, s.upperBound...s.upperBound)
            }
            if s.count == 1, let phrase = try await particleVerb(at: i, source: s.lowerBound) { return phrase }
        }
        if !literal.isEmpty { return WordMatch(target: word.range, source: literal) }
        if ["仅", "只", "也", "都", "并"].contains(word.text) { return nil }
        if let match = try await expanded(at: i) { return match }
        return try await compound(at: i)
    }

    private func particleVerb(at i: Int, source s: Int) async throws -> WordMatch? {
        guard sentence.sourceLanguage == .english, source.indices.contains(s + 1),
              target[i].text.count > 1 else { return nil }
        let next = source[s + 1].text.lowercased()
        if classes[s] == .preposition, classes[s + 1] == .preposition,
           connected(i - 1, i), let object = try await anchor(i - 1),
           let full = try await reverse(i - 1...i), full.lowerBound == s, full.upperBound == object.upperBound {
            return link(i...i, s...s + 1)
        }
        guard isVerb(s), classes[s + 1] == .particle || ["into","onto","out","off"].contains(next),
              try await projection(i, reverse: true, minimum: 3) == s...s + 1 else { return nil }
        return link(i...i, s...s + 1)
    }

    private func reciprocal(at i: Int) async throws -> WordMatch? {
        guard let scores = try await boundaries(for: i, reverse: true),
              let high = scores.max(), let s = scores.firstIndex(of: high) else { return nil }
        if high >= 4, [.french, .spanish, .german].contains(sentence.sourceLanguage) {
            if classes[s] == .preposition, let phrase = try await projection(i, reverse: true, minimum: 5),
               phrase.count == 2, classes[phrase.upperBound] == .noun,
               let f = try await boundaries(for: s, reverse: false), f[i] == f.max(), f[i] >= 2 {
                return link(i...i, phrase)
            }
            if isVerb(s), source.indices.contains(s + 1), high - scores[s + 1] < 0.5,
               [.adverb, .adjective].contains(classes[s + 1]),
               try await projection(i, reverse: true, minimum: 4) == s...s + 1 { return link(i...i, s...s + 1) }
            if classes[s] == .noun, terms[i]?.lowercased().hasSuffix(" " + source[s].text.lowercased()) == true,
               try await projection(i, reverse: true, minimum: 4) == s...s { return link(i...i, s...s) }
            if classes[s] == .noun || classes[s] == .adjective,
               let range = try await projection(i, reverse: true, minimum: 5), range == s...s,
               let f = try await boundaries(for: s, reverse: false),
               (f[i] >= (f.max() ?? 0) - 1 || high >= 8 && isArticle(s - 1)) {
                return link(i...i, s...s)
            }
        }
        if high >= 2, [.french, .spanish, .german].contains(sentence.sourceLanguage), s > 0, isVerb(s), isVerb(s - 1),
           target[i].text.count > 1, let forward = try await boundaries(for: s, reverse: false),
           forward[i] == forward.max(), forward[i] >= -1.5,
           forward.indices.allSatisfy({ $0 == i || forward[i] - forward[$0] >= 3 }) {
            return link(i...i, s...s)
        }
        guard content(s) else { return nil }
        let pronoun = classes[s] == .pronoun && target[i].text.count > 1
        guard (high >= 1 || (pronoun && high > -0.5)), let forward = try await boundaries(for: s, reverse: false) else { return nil }
        if high < 3, !pronoun {
            guard sentence.sourceLanguage == .english, isVerb(s), target[i].text.count >= 2,
                  forward[i] >= 1.5, forward[i] == forward.max() else { return nil }
        }
        if high >= 4, classes[s] == .adjective, s > 0, ["is","are","was","were"].contains(source[s - 1].text.lowercased()),
           let auxiliary = try await boundaries(for: s - 1, reverse: false), auxiliary[i] == auxiliary.max(), auxiliary[i] >= 3 {
            return link(i...i, s - 1...s)
        }
        if pronoun, sentence.sourceLanguage != .english,
           let span = try await projection(i, reverse: true, minimum: 4), span.count > 1, isVerb(span.upperBound) {
            return link(i...i, span)
        }
        if high >= 5, sentence.sourceLanguage == .english, source.indices.contains(s + 2),
           classes[s + 1] == .pronoun, isVerb(s + 2), let term = terms[i], term.contains(" "),
           term.hasSuffix(" " + source[s].text), try await projection(i, reverse: true, minimum: 5) == s...s + 2 {
            return link(i...i, s...s + 2)
        }
        if high >= 6, let term = terms[i], term.hasSuffix(" " + source[s].text) { return link(i...i, s...s) }
        if forward[i] == forward.max(), forward[i] >= (pronoun ? 4 : 1) {
            guard high >= 5 || !(scores.indices.contains { $0 != s && high - scores[$0] < 1 }) else { return nil }
            if let phrase = try await particleVerb(at: i, source: s) { return phrase }
            if let range = try await projection(s, reverse: false, minimum: 1), range.lowerBound == i, range.count > 1,
               range.count <= 3, connected(i, range.upperBound), let end = try await anchor(range.upperBound), end.contains(s) {
                return link(range, s...s)
            }
            return link(i...i, s...s)
        }
        if high >= 5, target[i].text.count > 1, classes[s] == .adjective, forward[i] >= 0,
           forward[i] >= (forward.max() ?? 0) - 1, try await projection(i, reverse: true, minimum: 5) == s...s {
            return link(i...i, s...s)
        }
        if high >= 5, target[i].text.count > 1, let projected = try await projection(s, reverse: false, minimum: 0),
           projected.contains(i), projected.count <= 5,
           (projected.upperBound == i || projected.lowerBound == i), connected(projected.lowerBound, projected.upperBound) {
            if sentence.sourceLanguage == .korean, let range = try await projection(i, reverse: true, minimum: 5) {
                return link(i...i, range)
            }
            return link(i...i, s...s)
        }
        return nil
    }

    private func adjacentProjection(at i: Int) async throws -> WordMatch? {
        let term = target[i].text
        guard !isPersonalPronoun(term),
              !["但", "将", "把", "仅", "也", "所", "了", "会", "的", "是", "不", "在", "该", "都", "已", "于", "可以"].contains(term) else { return nil }
        if sentence.sourceLanguage == .english, ["并", "而", "及", "和"].contains(term),
           let scores = try await boundaries(for: i, reverse: true) {
            for s in source.indices where classes[s] == .conjunction && scores[s] > 1 {
                if let forward = try await boundaries(for: s, reverse: false), forward[i] == forward.max(), forward[i] > 1 {
                    return link(i...i, s...s)
                }
            }
        }
        guard sentence.sourceLanguage != .japanese, sentence.sourceLanguage != .korean,
              let scores = try await boundaries(for: i, reverse: true), let peak = scores.max(), let best = scores.firstIndex(of: peak) else { return nil }
        if classes[best] == .number || term.contains(where: \.isNumber) { return nil }
        if peak > 0, peak < 3, sentence.sourceLanguage == .english, isVerb(best),
           let forward = try await boundaries(for: best, reverse: false), forward[i] == forward.max(), forward[i] >= 0.5,
           connected(i - 1, i), let left = try await anchor(i - 1, verify: false), left.upperBound == best - 1 {
            return link(i...i, best...best)
        }
        if peak >= -2, peak < 2, term.count > 1, sentence.sourceLanguage == .english {
            for s in source.indices where isVerb(s) && scores[s] >= peak - 0.5 && scores[s] >= -2 {
                if let f = try await boundaries(for: s, reverse: false), f[i] == f.max(), f[i] >= 3 {
                    return link(i...i, s...s)
                }
            }
        }
        for j in [i - 1, i + 1] where connected(i, j) {
            guard let neighbor = try await anchor(j, verify: false), neighbor.count == 1,
                  content(neighbor.lowerBound), classes[neighbor.lowerBound] != .pronoun else { continue }
            let s = neighbor.lowerBound
            if best != s, peak >= 3, content(best) { continue }
            if abs(s - best) <= 2, let forward = try await projection(s, reverse: false, minimum: 1),
               forward.contains(i), forward.contains(j), forward.count <= 3, connected(forward.lowerBound, forward.upperBound),
               forward.lowerBound == j || forward.upperBound == j { return link(forward, neighbor) }
        }
        return nil
    }

    func link(_ translated: ClosedRange<Int>, _ originals: ClosedRange<Int>) -> WordMatch {
        WordMatch(target: NSUnionRange(target[translated.lowerBound].range, target[translated.upperBound].range),
                  source: [NSUnionRange(source[originals.lowerBound].range, source[originals.upperBound].range)])
    }

    func span(_ range: NSRange) -> ClosedRange<Int>? {
        guard let first = source.firstIndex(where: { $0.range.location == range.location }),
              let last = source.firstIndex(where: { $0.range.upperBound == range.upperBound }), first <= last else { return nil }
        return first...last
    }

    func connected(_ i: Int, _ j: Int) -> Bool {
        guard target.indices.contains(i), target.indices.contains(j) else { return false }
        return (min(i,j)..<max(i,j)).allSatisfy { target[$0].range.upperBound == target[$0 + 1].range.location }
    }

    func content(_ index: Int) -> Bool {
        let word = source[index].text
        switch sentence.sourceLanguage {
        case .japanese:
            return !["を","は","へ","で","が","に","の","と","から","も","た","まし","ます","です","し","れ","さ","て","か"].contains(word)
        default: return ![.preposition,.determiner,.particle,.conjunction].contains(classes[index])
                && !["is","are","be","was","were"].contains(word.lowercased())
        }
    }

    func isArticle(_ i: Int) -> Bool {
        guard source.indices.contains(i) else { return false }
        let token = source[i].text.lowercased()
        switch sentence.sourceLanguage {
        case .french: return ["le","la","les","un","une","des"].contains(token)
        case .spanish: return ["el","la","los","las","un","una","unos","unas"].contains(token)
        case .german: return ["der","die","das","den","dem","des","ein","eine","einen","einem","einer","eines"].contains(token)
        default: return ["the","a","an"].contains(token)
        }
    }

    func isPersonalPronoun(_ word: String) -> Bool {
        ["我", "我们", "你", "你们", "您", "他", "她", "他们", "她们"].contains(word)
    }

    func anchor(_ i: Int, verify: Bool = true) async throws -> ClosedRange<Int>? {
        let ranges = try await lexical(i, verifyCandidates: verify)
        if ranges.count == 1 { return span(ranges[0]) }
        if ranges.count > 1, let index = try await occurrence(at: i, candidates: ranges) { return index...index }
        return nil
    }

    private func attached(at i: Int) async throws -> WordMatch? {
        guard !["将","把","的","了","并","仅","会","该","都","是"].contains(target[i].text) else { return nil }
        for j in [i - 1, i + 1] where connected(i, j) {
            if ["在","于","从","到"].contains(target[i].text) && j < i { continue }
            let pair = min(i, j)...max(i, j)
            guard let full = try await reverse(pair), full.count == 1, content(full.lowerBound) else { continue }
            if let neighbor = try await anchor(j, verify: false), neighbor == full { return link(pair, full) }
            if let projected = try await projection(full.lowerBound, reverse: false, minimum: 2), projected == pair {
                return link(pair, full)
            }
        }
        return nil
    }

    func reverse(_ range: ClosedRange<Int>) async throws -> ClosedRange<Int>? {
        guard connected(range.lowerBound, range.upperBound), let engine else { return nil }
        let selection = NSUnionRange(target[range.lowerBound].range, target[range.upperBound].range)
        let local = NSRange(location: selection.location - sentence.translationOffset, length: selection.length)
        let phrase = WordAlignment.Word(text: (sentence.translation as NSString).substring(with: local), range: selection)
        guard let prompt = sentence.reversePrompt(for: phrase) else { return nil }
        if phrases[selection] == nil {
            do {
                phrases[selection] = try await engine.alignmentTerm(prompt)
            } catch is LocalTranslator.IncompleteOutput { return nil }
        }
        guard let term = phrases[selection], let match = sentence.originalPhrase(term.trimmingCharacters(in: .punctuationCharacters)) else { return nil }
        return span(match)
    }

    private func expanded(at i: Int) async throws -> WordMatch? {
        if connected(i, i + 1), let full = try await reverse(i...i + 1), let right = try await anchor(i + 1) {
            if full.lowerBound == right.lowerBound, full.upperBound > right.upperBound,
               let scores = try await boundaries(for: i, reverse: true), let high = scores.max(),
               let start = scores.firstIndex(of: high), full.contains(start), start > right.upperBound {
                return link(i...i, right.upperBound + 1...full.upperBound)
            }
            if full == right, let scores = try await boundaries(for: i, reverse: true), scores[full.lowerBound] == scores.max(),
               content(full.lowerBound), target[i].text.count > 1 {
                return link(i...i + 1, full)
            }
        }
        if connected(i - 1, i), let full = try await reverse(i - 1...i), full.count == 2,
           let left = try await anchor(i - 1), left == full.lowerBound...full.lowerBound, content(full.upperBound) {
            if isVerb(full.lowerBound), isVerb(full.upperBound) { return link(i...i, full.upperBound...full.upperBound) }
            if let scores = try await boundaries(for: full.upperBound, reverse: false),
               scores[i] == scores.max(), scores[i] >= 0 { return link(i...i, full.upperBound...full.upperBound) }
        }
        if connected(i - 1, i), let full = try await reverse(i - 1...i), full.count == 3,
           let left = try await anchor(i - 1), left.upperBound == full.lowerBound,
           classes[full.lowerBound + 1] == .determiner, classes[full.upperBound] == .noun {
            return link(i...i, full.lowerBound + 1...full.upperBound)
        }
        if connected(i, i + 1), let full = try await reverse(i...i + 1), full.count == 3,
           isVerb(full.lowerBound), source[full.lowerBound + 1].text.lowercased() == "to",
           let right = try await anchor(i + 1), right.lowerBound == full.upperBound {
            return link(i...i + 1, full)
        }
        if connected(i - 1, i + 1), let left = try await anchor(i - 1),
           let right = try await anchor(i + 1), (2...3).contains(right.lowerBound - left.upperBound),
           isVerb(left.upperBound + 1) {
            let verb = left.upperBound + 1
            if let scores = try await boundaries(for: verb, reverse: false), scores[i] >= 2,
               let best = scores.max(), best - scores[i] < 1, right.lowerBound == verb + 1 {
                return link(i - 1...i + 1, left.lowerBound...right.upperBound)
            }
            if right.lowerBound == verb + 2, isArticle(verb + 1), isVerb(left.upperBound) {
                return link(i...i, verb...verb)
            }
            if right.lowerBound == verb + 1, classes[right.lowerBound] == .determiner, isVerb(left.upperBound),
               try await reverse(i - 1...i)?.upperBound == verb { return link(i...i, verb...verb) }
        }
        if connected(i - 1, i + 1), let full = try await reverse(i - 1...i + 1),
           let left = try await anchor(i - 1), let right = try await anchor(i + 1),
           full.lowerBound == left.lowerBound, full.upperBound == right.upperBound,
           full.count > 1, left.upperBound < right.lowerBound {
            if right.lowerBound == left.upperBound + 1 {
                for (j, span) in [(i - 1, left), (i + 1, right)] where span.count == 1 {
                    if let phrase = try await projection(span.lowerBound, reverse: false, minimum: 0),
                       phrase.contains(i), phrase.contains(j), phrase.count == 2 { return link(phrase, span) }
                }
            }
            if connected(i + 1, i + 2), source.indices.contains(full.upperBound + 1),
               classes[full.upperBound + 1] == .preposition, try await anchor(i + 2)?.lowerBound == full.upperBound + 1 {
                return link(i - 1...i + 2, full.lowerBound...full.upperBound + 1)
            }
            return link(i - 1...i + 1, full)
        }
        return nil
    }

    private func occurrence(at i: Int, candidates: [NSRange]) async throws -> Int? {
        let indices = source.indices.filter { candidates.contains(source[$0].range) }
        let occurrences = target.indices.filter { target[$0].text == target[i].text }
        guard indices.count >= 2, occurrences.count >= indices.count else { return nil }
        if occurrences.count > indices.count, target[i].text.count > 1 {
            let prefix = target.prefix(i).suffix(3).map(\.text).joined()
            if ["两个","两种","两种不同的","多个","这些","上述","两者","所有","两位","这几"].contains(where: { prefix.hasSuffix($0) }) {
                return nil
            }
        }
        if let scores = try await boundaries(for: i, reverse: true),
           let best = scores.max(), best > 0, let index = scores.firstIndex(of: best), indices.contains(index),
           indices.allSatisfy({ $0 == index || best - scores[$0] >= 2 }) { return index }
        var assigned: [Int: Int] = [:]
        for candidate in indices {
            guard let scores = try await boundaries(for: candidate, reverse: false),
                  let best = occurrences.max(by: { scores[$0] < scores[$1] }),
                  scores[best] == scores.max(), occurrences.allSatisfy({ $0 == best || scores[best] - scores[$0] >= 2 }) else { continue }
            guard assigned[best] == nil else { return nil }
            assigned[best] = candidate
        }
        if assigned.count == indices.count {
            if let hit = assigned[i] { return hit }
            if let previous = occurrences.last(where: { $0 < i }), i - previous <= 4,
               let gap = (previous + 1...i).first(where: { !connected($0 - 1, $0) }),
               ["该","这","此"].contains(target[gap].text) { return assigned[previous] }
        }
        return nil
    }

    private func compound(at i: Int) async throws -> WordMatch? {
        if ["会","将","都","也","把","正在","很","了","着","所","仅"].contains(target[i].text) { return nil }
        for delta in [-1, 1, -2, 2, -3] {
            let k = i + delta
            guard connected(i, k), let anchor = try await anchor(k, verify: abs(delta) <= 2), anchor.count == 1, content(anchor.lowerBound) else { continue }
            let s = anchor.lowerBound
            guard let projected = try await projection(s, reverse: false, minimum: 0), projected.contains(k), projected.contains(i),
                  connected(projected.lowerBound, projected.upperBound) else { continue }
            if projected.count <= 3, projected.lowerBound == k || projected.upperBound == k,
               target[i].text != "的" || isVerb(s) && i == target.count - 1 {
                if projected.count == 3, i == projected.lowerBound + 1, let opposite = try await self.anchor(k + 2 * (i - k)),
                   opposite.lowerBound != s { continue }
                return link(projected, anchor)
            }
            if projected.count >= 3, projected.count <= 5 {
                for pivot in [i, i - 1] where projected.contains(pivot) && pivot != k {
                    guard let other = try await projection(pivot, reverse: true, minimum: 2), other.contains(s),
                          other.count >= 2, let edge = try await self.anchor(projected.upperBound),
                          other.contains(edge.lowerBound), edge != anchor else { continue }
                    return link(projected, other)
                }
            }
        }
        return nil
    }
}
