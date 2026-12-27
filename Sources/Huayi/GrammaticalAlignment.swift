import Foundation
import NaturalLanguage

extension WordMatcher {
    func isVerb(_ s: Int) -> Bool { classes[s] == .verb }

    func construction(at i: Int, literal: [NSRange]) async throws -> WordMatch? {
        let term = target[i].text
        let english = sentence.sourceLanguage == .english
        if let match = try await preposition(at: i) { return match }
        if sentence.sourceLanguage == .korean, let match = try await koreanParticle(at: i, literal: literal) { return match }
        if [.spanish, .german, .french].contains(sentence.sourceLanguage), let match = try await inflectedPhrase(at: i, literal: literal) { return match }
        if !english, sentence.sourceLanguage != .japanese, literal.isEmpty, let match = try await nounPhrase(at: i) { return match }
        if literal.isEmpty || term == "一" || term == "最后" || (i > 0 && target[i - 1].text.hasPrefix("第")),
           let match = try await quantity(at: i) { return match }
        if english {
            if let match = try await duration(at: i) { return match }
            if let match = try await clause(at: i, literal: literal) { return match }
            if term == "的" || term == "所" { return try await modifier(at: i) }
            if literal.isEmpty, let match = try await splitPredicate(at: i) { return match }
        }
        if isDemonstrative(term), connected(i, i + 1) {
            if i > 0, !connected(i - 1, i) {
                for width in [2, 1] where i >= width && connected(i, i + width) {
                    if target[i - width..<i].map(\.text) == target[i + 1...i + width].map(\.text),
                       let s = try await anchor(i - 1), content(s.lowerBound) {
                        return link(i...i + width, s)
                    }
                }
            }
            guard let s = try await anchor(i + 1) else { return nil }
            if s.count >= 2, isArticle(s.lowerBound), classes[s.upperBound] == .noun {
                return link(i...i, s.lowerBound...s.lowerBound)
            }
            let prior = s.lowerBound - 1
            if prior >= 0, isArticle(prior) || ["that", "this"].contains(source[prior].text.lowercased()) {
                if literal.isEmpty || literal == [source[prior].range] { return link(i...i, prior...prior) }
                if let scores = try await boundaries(for: prior, reverse: false), scores[i] == scores.max(), scores[i] >= 2 {
                    return link(i...i, prior...prior)
                }
            }
            if literal.isEmpty, try await lexical(i + 1).count > 1 {
                let end = connected(i + 1, i + 2) && target[i + 1].text.count == 1 ? i + 2 : i + 1
                return link(i...end, s)
            }
        }
        if ["一直", "在", "会", "将", "正在", "已", "能"].contains(term),
           let phrase = try await auxiliary(at: i) { return phrase }
        if ["不", "到", "了", "动", "开", "出", "起"].contains(term) || connected(i, i + 1) && target[i + 1].text == "不" {
            for start in [i, i - 1, i - 2] where connected(start, start + 2) && target[start + 1].text == "不" {
                guard ["到", "了", "动", "开", "出", "起"].contains(target[start + 2].text) else { continue }
                if english, let v = try await anchor(start), v.lowerBound > 0, isVerb(v.lowerBound),
                   source[v.lowerBound - 1].text.lowercased().replacingOccurrences(of: "’", with: "'").hasSuffix("n't") {
                    return link(start...start + 2, v.lowerBound - 1...v.upperBound)
                }
                if english, let negation = source.firstIndex(where: { $0.text.lowercased() == "not" }),
                   try await projection(negation, reverse: false, minimum: 2) == start...start + 2 {
                    return link(start...start + 2, negation...negation)
                }
                if literal.isEmpty, let full = try await reverse(start...start + 2), full.count > 1 {
                    return link(start...start + 2, full)
                }
            }
        }
        guard literal.isEmpty else { return nil }
        if connected(i, i + 1), target[i + 1].text == "起来", let v = try await anchor(i + 1), isVerb(v.lowerBound) {
            return link(i...i + 1, v)
        }
        if term == "很", connected(i, i + 1), let adj = try await anchor(i + 1), classes[adj.lowerBound] == .adjective,
           let scores = try await boundaries(for: i, reverse: true), scores[adj.lowerBound] == scores.max() {
            return link(i...i + 1, adj)
        }
        return try await aspect(at: i)
    }

    private func isDemonstrative(_ term: String) -> Bool {
        if ["该", "这", "那", "此"].contains(term) { return true }
        return term.count == 2 && (term.hasPrefix("这") || term.hasPrefix("那")) &&
            Self.classifiers.contains(String(term.suffix(1)))
    }

    private static let classifiers = ["个", "位", "本", "把", "项", "种", "次", "名", "张", "家", "份", "趟", "班", "座"]

    func koreanPredicate(_ index: Int) -> Bool {
        index == source.indices.last && ["요", "다", "까"].contains(where: { source[index].text.hasSuffix($0) })
    }

    private func koreanParticle(at i: Int, literal: [NSRange]) async throws -> WordMatch? {
        let term = target[i].text
        if literal.isEmpty, term.count == 1, let clause = try await projection(i, reverse: true, minimum: 4),
           (2...3).contains(clause.count), ["을", "를"].contains(where: { source[clause.lowerBound].text.hasSuffix($0) }),
           koreanPredicate(clause.upperBound) {
            let predicate = clause.lowerBound + 1
            if let pair = try await projection(predicate, reverse: false, minimum: 1), pair.count == 2, pair.contains(i),
               try await reverse(pair) == clause { return link(pair, clause) }
        }
        let endings: [String: [String]] = ["如果": ["면", "다면"], "请": ["세요", "십시오", "주세요"]]
        if let suffixes = endings[term] {
            let hits = source.indices.filter { s in suffixes.contains(where: { source[s].text.hasSuffix($0) }) }
            if hits.count == 1, let s = hits.first { return link(i...i, s...s) }
        }
        if term == "都", let start = target.indices.prefix(i).last(where: { target[$0].text.hasPrefix("每") }),
           connected(start, i), let s = source.firstIndex(where: { $0.text.hasPrefix("매") }) { return link(i...i, s...s) }
        if let raw = terms[i], raw.count > 2,
           let particle = ["에서","으로","까지","에","을","를","이","가","의"].first(where: { raw.hasSuffix($0) }),
           let stem = sentence.originalPhrase(String(raw.dropLast(particle.count))), let s = span(stem),
           let scores = try await boundaries(for: i, reverse: true), scores[s.lowerBound] >= 4, scores[s.lowerBound] == scores.max() {
            return link(i...i, s)
        }
        if ["在", "从", "到"].contains(term), connected(i, i + 1), let noun = try await anchor(i + 1),
           ["에","에서","까지"].contains(where: { source[noun.upperBound].text.hasSuffix($0) }) {
            return link(i...i + 1, noun)
        }
        if term == "所以", i > 0, let scores = try await boundaries(for: i - 1, reverse: true),
           let high = scores.max(), high >= 5, let s = scores.firstIndex(of: high),
           source[s].text.hasSuffix("서") { return link(i...i, s...s) }
        if literal.isEmpty, !isPersonalPronoun(term), let last = source.indices.last, koreanPredicate(last),
           let predicate = try await projection(i, reverse: true, minimum: 5), predicate == last...last,
           let forward = try await boundaries(for: last, reverse: false), let peak = forward.max() {
            if forward[i] == peak || term.hasSuffix("会") && source[last].text.contains("겠") {
                return link(i...i, predicate)
            }
        }
        if ["去", "了"].contains(term) {
            let j = term == "去" ? i + 1 : i - 1
            if connected(i, j), let noun = try await anchor(j), source.indices.contains(noun.upperBound + 1),
               ["을", "를"].contains(where: { source[noun.upperBound].text.hasSuffix($0) }),
               ["했", "합", "하"].contains(where: { source[noun.upperBound + 1].text.hasPrefix($0) }) {
                return link(min(i, j)...max(i, j), noun.lowerBound...noun.upperBound + 1)
            }
        }
        return nil
    }

    private func inflectedPhrase(at i: Int, literal: [NSRange]) async throws -> WordMatch? {
        let term = target[i].text
        if literal.isEmpty, isPersonalPronoun(term), connected(i, i + 1),
           let full = try await reverse(i...i + 1), full.count == 2, classes[full.lowerBound] == .determiner,
           !isArticle(full.lowerBound), try await anchor(i + 1)?.lowerBound == full.upperBound {
            return link(i...i, full.lowerBound...full.lowerBound)
        }
        if sentence.sourceLanguage == .spanish, literal.isEmpty, ["我", "我们"].contains(term),
           let predicate = try await projection(i, reverse: true, minimum: -2), predicate.count == 1, isVerb(predicate.lowerBound) {
            let verb = source[predicate.lowerBound].text.lowercased()
            if term == "我们" ? verb.hasSuffix("mos") : ["o", "é", "í"].contains(where: { verb.hasSuffix($0) }) {
                return link(i...i, predicate)
            }
        }
        if term == "在", connected(i, i + 1), let next = try await anchor(i + 1),
           classes[next.lowerBound] == .pronoun, try await reverse(i...i + 1) == next { return link(i...i + 1, next) }
        if ["时","时候"].contains(term), connected(i - 1, i), let group = try await reverse(i - 1...i), group.count == 2,
           classes[group.lowerBound] == .preposition, isVerb(group.upperBound) { return link(i - 1...i, group) }
        if literal.isEmpty, connected(i - 1, i), target[i - 1].text.contains(where: \.isNumber) || target[i - 1].text == "两",
           let group = try await reverse(i - 1...i), group.count == 2,
           classes[group.lowerBound] == .number, classes[group.upperBound] == .noun,
           try await anchor(i - 1)?.lowerBound == group.lowerBound { return link(i...i, group.upperBound...group.upperBound) }
        if literal.isEmpty, connected(i, i + 2), target[i + 1].text.contains(where: \.isNumber) || target[i + 1].text == "两",
           let group = try await reverse(i...i + 1), group.count == 3,
           classes[group.lowerBound] == .preposition, classes[group.lowerBound + 1] == .number,
           classes[group.upperBound] == .noun, try await anchor(i + 1)?.lowerBound == group.lowerBound + 1 {
            return link(i...i, group.lowerBound...group.lowerBound)
        }
        if literal.isEmpty, term == "了", connected(i - 1, i), let adj = try await anchor(i - 1),
           classes[adj.upperBound] == .adjective, try await reverse(i - 1...i) == adj { return link(i - 1...i, adj) }
        if literal.isEmpty, let end = source.indices.last, classes[end] == .adjective,
           let start = target.indices.prefix(i + 1).suffix(3).last(where: { ["没", "不"].contains(target[$0].text) }),
           connected(start, i), let adj = try await projection(start, reverse: true, minimum: 4), adj == end...end,
           let forward = try await boundaries(for: end, reverse: false), forward[start] == forward.max(),
           try await projection(i, reverse: true, minimum: -1) == adj { return link(start...i, adj) }
        if ["一", "个", "种", "位", "张"].contains(term) {
            let start = term == "一" ? i : i - 1
            if connected(start, start + 1), target[start].text == "一", Self.classifiers.contains(target[start + 1].text),
               let pair = try await reverse(start...start + 1), pair.count == 1, isArticle(pair.lowerBound) {
                return link(start...start + 1, pair)
            }
        }
        if term == "们", connected(i - 1, i), let left = try await anchor(i - 1),
           classes[left.upperBound] == .noun { return link(i - 1...i, left.upperBound...left.upperBound) }
        let possessive = term == "的" ? i - 1 : i
        if connected(possessive, possessive + 2), target[possessive + 1].text == "的",
           let owner = try await anchor(possessive), classes[owner.upperBound] == .determiner,
           !isArticle(owner.upperBound), let noun = try await anchor(possessive + 2),
           noun.lowerBound == owner.upperBound + 1 {
            return link(possessive...possessive + 1, owner)
        }
        if ["后", "之后", "前", "之前"].contains(term), connected(i - 1, i) {
            if let full = try await reverse(i - 1...i), classes[full.lowerBound] == .preposition {
                return link(i...i, full.lowerBound...full.lowerBound)
            }
            if let s = try await anchor(i - 1), s.lowerBound >= 2,
               classes[s.lowerBound - 1] == .number, classes[s.lowerBound - 2] == .preposition {
                return link(i...i, s.lowerBound - 2...s.lowerBound - 2)
            }
        }
        if let start = target.indices.prefix(i + 1).suffix(5).last(where: { target[$0].text == "把" }),
           connected(start, max(start + 2, i)), let noun = try await anchor(start + 1), classes[noun.upperBound] == .noun,
           let reverse = try await projection(start, reverse: true, minimum: 3), reverse.count == 1,
           isVerb(reverse.lowerBound), (1...2).contains(noun.upperBound - reverse.lowerBound),
           let forward = try await projection(reverse.lowerBound, reverse: false, minimum: -1),
           forward.lowerBound == start + 2, i == start || i == start + 2 || term == "了" && forward.contains(i) {
            return link(i...i, reverse)
        }
        return nil
    }

    private func nounPhrase(at i: Int) async throws -> WordMatch? {
        guard let scores = try await boundaries(for: i, reverse: true), let peak = scores.max(), peak >= 3,
              let s = scores.firstIndex(of: peak) else { return nil }
        let first = classes[s] == .noun ? s - 1 : s
        if first > 0, classes[first] == .adjective, classes[first - 1] == .determiner,
           let projected = try await projection(first, reverse: false, minimum: 2) {
            if projected.contains(i) { return link(projected, first...first) }
            if connected(i, projected.lowerBound), projected.lowerBound == i + 1,
               try await projection(i, reverse: true, minimum: 3)?.contains(first) == true {
                return link(i...i, first - 1...first)
            }
            if target[i].text == "一", connected(i, projected.lowerBound), projected.lowerBound == i + 2 {
                return link(i...i, first - 1...first - 1)
            }
        }
        if classes[s] == .noun, s >= 2, classes[s - 1] == .determiner, classes[s - 2] == .adjective,
           let range = try await projection(i, reverse: true, minimum: 4), range.lowerBound == s,
           scores[s - 2] >= 3, range.count >= 3 {
            if target[i].text.first == "每" { return link(i...i, s - 2...range.upperBound) }
            if target[i].text.allSatisfy(\.isNumber), connected(i, i + 1), try await anchor(i + 1)?.contains(s) == true {
                return link(i...i + 1, s - 2...s)
            }
        }
        return nil
    }

    private func modifier(at i: Int) async throws -> WordMatch? {
        let start = target[i].text == "所" ? i : i - 2
        if connected(start, start + 2), target[start].text == "所", target[start + 2].text == "的",
           let s = try await anchor(start + 1), content(s.lowerBound) { return link(start...start + 2, s) }
        guard target[i].text == "的", connected(i - 1, i) else { return nil }
        if connected(i, i + 1), let right = try await anchor(i + 1, verify: false),
           classes[right.lowerBound] == .noun, let group = try await reverse(i - 1...i),
           group.upperBound + 1 == right.lowerBound, isArticle(group.lowerBound), group.count == 2,
           [.adjective, .verb].contains(classes[group.upperBound]) {
            return link(i...i, group.upperBound...group.upperBound)
        }
        if connected(i - 2, i), let full = try await reverse(i - 2...i), full.count == 2,
           classes[full.lowerBound] == .preposition, classes[full.upperBound] == .number {
            return link(i - 2...i, full)
        }
        guard let left = try await anchor(i - 1) else { return nil }
        let head = left.lowerBound
        if source[head].text.lowercased() == "her", head > 0, isVerb(head - 1), connected(i - 2, i),
           let verb = try await anchor(i - 2), verb.contains(head - 1), connected(i, i + 1),
           ["那", "这", "该"].contains(target[i + 1].text) { return link(i - 2...i, head - 1...head) }
        if source[head].possessor != nil, classes[head] != .pronoun,
           source[head].text.lowercased() != "her" || source.indices.contains(head + 1) && [.adjective, .noun].contains(classes[head + 1]) {
            return link(i - 1...i, left)
        }
        if classes[head] == .preposition, left.count > 1, connected(i, i + 1), let right = try await anchor(i + 1),
           right.upperBound == head - 1 { return link(i - 1...i, left) }
        if classes[head] == .preposition, source.indices.contains(head + 1), classes[head + 1] == .preposition,
           connected(i, i + 1), let right = try await anchor(i + 1), right.upperBound == head - 1 {
            return link(i - 1...i, head...head + 1)
        }
        if connected(i, i + 1), let relative = source.indices.last(where: {
            $0 > 0 && $0 < head && ["that", "which", "who", "whom", "whose"].contains(source[$0].text.lowercased())
        }), let scores = try await boundaries(for: i + 1, reverse: true),
           scores[relative - 1] == scores.max(), scores[relative - 1] >= 3 { return link(i...i, relative...relative) }
        if [.adjective, .verb, .preposition].contains(classes[head]),
           try await reverse(i - 1...i) == left { return link(i - 1...i, left) }
        if connected(i, i + 1), let right = try await anchor(i + 1), (2...3).contains(right.lowerBound - left.upperBound),
           isVerb(left.upperBound + 1), let scores = try await boundaries(for: left.upperBound + 1, reverse: false),
           scores[i] == scores.max(), scores[i] > 3 { return link(i...i, left.upperBound + 1...left.upperBound + 1) }
        if isVerb(head), i == target.count - 1 { return link(i - 1...i, left) }
        for k in source.indices.prefix(head).suffix(3).reversed() where ["of", "in", "on"].contains(source[k].text.lowercased()) {
            if k + 1 == head { return link(i...i, k...k) }
            if let right = try await anchor(i + 1), right.upperBound < k && k - right.upperBound <= 2 {
                return link(i...i, k...k)
            }
            if connected(i - 2, i), let prior = try await anchor(i - 2), prior.lowerBound == k + 1 {
                return link(i...i, k...k)
            }
        }
        return nil
    }

    private func clause(at i: Int, literal: [NSRange]) async throws -> WordMatch? {
        let term = target[i].text
        if let start = target.indices.prefix(i + 1).suffix(6).last(where: { ["按", "按照", "如", "根据"].contains(target[$0].text) }),
           let end = target.indices.dropFirst(start + 3).prefix(4).first(where: { target[$0].text == "的" }),
           connected(start, end), i == start || i == end - 1 || i == end,
           let noun = try await anchor(start + 1), noun.lowerBound >= 4 {
            let p = noun.lowerBound - (isArticle(noun.lowerBound - 1) ? 2 : 1)
            if p >= 3, classes[p] == .preposition, isVerb(p - 1), classes[p - 2] == .pronoun,
               source[p - 3].text.lowercased() == "as", try await anchor(end - 2)?.lowerBound == p {
                if i == start { return link(i...i, p - 3...p - 3) }
                return link(end - 1...end, p - 2...p - 1)
            }
        }
        switch term {
        case "越", "就":
            if term == "就", literal.isEmpty, target.prefix(i).contains(where: { $0.text == "如果" }),
               let conditional = source.firstIndex(where: { $0.text.lowercased() == "if" }),
               connected(i, i + 1), let consequent = try await anchor(i + 1), isVerb(consequent.lowerBound),
               let scores = try await boundaries(for: i, reverse: true), scores[consequent.lowerBound] == scores.max() {
                return link(i...i, conditional...conditional)
            }
            let start = term == "就" ? i + 1 : i
            if connected(i, start + 1), target[start].text == "越", target.filter({ $0.text == "越" }).count == 2,
               let s = try await anchor(start + 1), s.lowerBound > 0, isArticle(s.lowerBound - 1) {
                return link(i...start + 1, s.lowerBound - 1...s.lowerBound)
            }
        case "将", "把":
            if term == "将", let modal = source.indices.first(where: { ["will", "shall"].contains(source[$0].text.lowercased()) }) {
                if literal == [source[modal].range] { return link(i...i, modal...modal) }
                if let scores = try await boundaries(for: i, reverse: true), scores[modal] == scores.max(), scores[modal] > 1 {
                    return link(i...i, modal...modal)
                }
            }
            if connected(i - 1, i), target[i - 1].text == "一" { return nil }
            if let match = try await frontedObject(at: i) { return match }
            if connected(i - 1, i), let left = try await anchor(i - 1), source.indices.contains(left.upperBound + 2),
               source[left.upperBound + 1].text.lowercased() == "to", isVerb(left.upperBound + 2),
               let scores = try await boundaries(for: left.upperBound + 1, reverse: false), scores[i] == scores.max(), scores[i] >= 2 {
                return link(i...i, left.upperBound + 1...left.upperBound + 2)
            }
            if term == "将", literal.isEmpty, connected(i, i + 2), let phrase = try await reverse(i + 1...i + 2),
               phrase.count == 1, isVerb(phrase.lowerBound), let scores = try await boundaries(for: phrase.lowerBound, reverse: false),
               scores[i] == scores.max(), scores[i] >= 1 { return link(i...i + 2, phrase) }
        case "以便", "以", "由":
            if term != "由", connected(i, i + 1), let s = try await anchor(i + 1), s.lowerBound > 0,
               isVerb(s.lowerBound), source[s.lowerBound - 1].text.lowercased() == "to" {
                return link(i...i, s.lowerBound - 1...s.lowerBound - 1)
            }
            if let scores = try await boundaries(for: i, reverse: true), let high = scores.max(), let s = scores.firstIndex(of: high) {
                if term == "由", high >= -1, s > 0, isVerb(s - 1), ["with", "by", "from"].contains(source[s].text.lowercased()) {
                    return link(i...i, s...s)
                }
                if term != "由", high >= 3, source[s].text.lowercased() == "to", source.indices.contains(s + 1),
                   isVerb(s + 1) || terms[i]?.lowercased().hasSuffix(" to") == true { return link(i...i, s...s) }
            }
        case "请":
            if literal.isEmpty, connected(i, i + 1), let verb = try await anchor(i + 1),
               isVerb(verb.lowerBound), let scores = try await boundaries(for: i, reverse: true),
               scores[verb.lowerBound] == scores.max(), scores[verb.lowerBound] > 3 { return link(i...i + 1, verb) }
        case "即", "可", "才", "会":
            let start = ["即","才"].contains(term) ? i : i - 1
            if connected(start, start + 2), ["即可", "才会"].contains(target[start].text + target[start + 1].text),
               let first = try await projection(start, reverse: true, minimum: -3), first.count == 1,
               let second = try await projection(start + 1, reverse: true, minimum: -1),
               second == first, isVerb(first.lowerBound) {
                let s = first.lowerBound
                if let f = try await boundaries(for: s, reverse: false), f[start] == f.max(), f[start + 1] == f.max(), f[start] >= 2 {
                    return link(start...start + 1, first)
                }
                if s > 0, source[s - 1].text.lowercased() == "to", try await reverse(start + 2...start + 3) == first {
                    return link(start...start + 3, s - 1...s)
                }
            }
        case "时":
            let links = source.indices.filter { ["when", "while", "as"].contains(source[$0].text.lowercased()) }
            if literal.isEmpty, links.count == 1, let s = links.first, let scores = try await boundaries(for: i, reverse: true),
               scores[s] > 1 || scores[s] == scores.max() && (classes[s] == .conjunction || !connected(i, i + 1)) {
                return link(i...i, s...s)
            }
        case "后", "之后":
            if i > 0, !connected(i, i + 1), let first = source.first,
               ["when", "after", "once"].contains(first.text.lowercased()),
               let left = try await anchor(i - 1), isVerb(left.lowerBound) { return link(i...i, 0...0) }
        case "对":
            if literal.isEmpty, let pos = target.indices.dropFirst(i + 1).prefix(5).first(where: { target[$0].text == "的" }),
               connected(i, pos + 1), let s = try await anchor(pos + 1), s.lowerBound > 0, classes[s.lowerBound] == .determiner,
               ["on", "for", "to"].contains(source[s.lowerBound - 1].text.lowercased()) {
                return link(i...i, s.lowerBound - 1...s.lowerBound - 1)
            }
        case "都":
            if literal.isEmpty, connected(i - 2, i), let q = try await anchor(i - 2),
               ["each", "both", "every", "all"].contains(source[q.lowerBound].text.lowercased()),
               let full = try await reverse(i - 2...i), full.lowerBound == q.lowerBound { return link(i...i, q) }
        case "是":
            if connected(i - 1, i), let left = try await anchor(i - 1),
               [.adverb, .conjunction].contains(classes[left.lowerBound]),
               !literal.contains(where: { $0.location >= source[left.upperBound].range.upperBound }),
               try await reverse(i - 1...i) == left { return link(i - 1...i, left) }
        case "得", "起":
            if term == "起", connected(i - 1, i), let left = try await anchor(i - 1), isVerb(left.lowerBound),
               left.lowerBound > 0, source[left.lowerBound - 1].text.lowercased() == "to" {
                return link(i - 1...i, left)
            }
            if connected(i - 1, i), let left = try await anchor(i - 1), isVerb(left.lowerBound),
               connected(i, i + 1), let full = try await reverse(i - 1...i + 1),
               full.contains(left.lowerBound), full.count > 1 { return link(i - 1...i + 1, full) }
        default: break
        }
        return nil
    }

    private func auxiliary(at i: Int) async throws -> WordMatch? {
        guard sentence.sourceLanguage == .english, connected(i, i + 1) else { return nil }
        let term = target[i].text
        let k = term == "一直" && target[i + 1].text == "在" ? i + 2 : i + 1
        guard connected(i, k) else { return nil }
        let participles = ["is", "was", "are", "were", "am", "been", "has", "have", "had"]
        if term == "会", target[k].text == "在", let s = try await projection(i, reverse: true, minimum: 4),
           s.count == 1, let forward = try await boundaries(for: s.lowerBound, reverse: false),
           let best = forward.max(), best >= 3, let main = forward.firstIndex(of: best), main > k,
           try await anchor(main) == s { return link(i...i, s) }
        if term == "已", connected(i - 1, i), let subject = try await anchor(i - 1) {
            let first = subject.upperBound + 1
            if source.indices.contains(first + 1), ["has","have","had"].contains(source[first].text.lowercased()),
               isVerb(first + 1) { return link(i...i, first...first + 1) }
        }
        if term == "能", connected(i - 1, i), let subject = try await anchor(i - 1), let verb = try await anchor(k),
           verb.lowerBound == subject.upperBound + 1, isVerb(verb.lowerBound) { return link(i...k, verb) }
        guard source.contains(where: { participles.contains($0.text.lowercased()) }) else { return nil }
        var verb = try await anchor(k)
        var end = k
        if let index = verb?.lowerBound, classes[index] == .preposition, index > 0, isVerb(index - 1),
           let projected = try await projection(k, reverse: true, minimum: 3), projected == index - 1...index {
            verb = projected
        }
        if let index = verb?.lowerBound, classes[index] == .adverb,
           connected(i, k + 1), let next = try await anchor(k + 1), next.upperBound == index - 1 {
            end = k + 1
            verb = next
        }
        guard let s = verb, isVerb(s.lowerBound), s.lowerBound > 0, participles.contains(source[s.lowerBound - 1].text.lowercased()) else { return nil }
        var start = s.lowerBound - 1
        if start > 0, source[start].text.lowercased() == "been", ["has", "have", "had"].contains(source[start - 1].text.lowercased()) { start -= 1 }
        return link(i...end, start...s.upperBound)
    }

    private func aspect(at i: Int) async throws -> WordMatch? {
        let term = target[i].text
        if ["了", "着", "起来"].contains(term), connected(i - 1, i) {
            let k = ["在", "到"].contains(target[i - 1].text) ? i - 2 : i - 1
            if connected(k, i), let s = try await anchor(k), content(s.lowerBound),
               isVerb(s.lowerBound) || term == "起来" { return link(k...i, s) }
            if k >= 0, let scores = try await boundaries(for: k, reverse: true), let high = scores.max(), high >= 3,
               let v = scores.firstIndex(of: high), isVerb(v),
               let projected = try await projection(v, reverse: false, minimum: 1), projected == k...i { return link(projected, v...v) }
            if term == "了", i == target.count - 1, connected(i - 3, i), let full = try await reverse(i - 3...i),
               isVerb(full.lowerBound), let verb = try await anchor(i - 3), verb.lowerBound == full.lowerBound { return link(i - 3...i, full) }
        }
        guard ["会", "将", "正在", "已", "在", "一直"].contains(term), connected(i, i + 1) else { return nil }
        let k = term == "一直" && target[i + 1].text == "在" ? i + 2 : i + 1
        guard connected(i, k), let s = try await anchor(k) else { return nil }
        if term == "在" || term == "一直" { return nil }
        if isVerb(s.lowerBound) || ["不会", "无法"].contains(target[k].text) { return link(i...k, s) }
        if term == "将", s.count == 1, let full = try await reverse(i...k), full.lowerBound == s.lowerBound,
           full.count <= 3 { return link(i...k, full) }
        if classes[s.lowerBound] == .adverb, source.indices.contains(s.upperBound + 1), isVerb(s.upperBound + 1),
           connected(i, k + 1), try await anchor(k + 1)?.lowerBound == s.upperBound + 1 {
            return link(i...k + 1, s.lowerBound...s.upperBound + 1)
        }
        if term == "将", sentence.sourceLanguage != .english, let scores = try await boundaries(for: i, reverse: true),
           let best = scores.max(), best >= 5, let v = scores.firstIndex(of: best), isVerb(v) { return link(i...i, v...v) }
        return nil
    }

    private func duration(at i: Int) async throws -> WordMatch? {
        let word = target[i].text
        if word.count >= 2, word.first == "每", let term = terms[i]?.lowercased(), term.hasPrefix("every "),
           let span = sentence.originalPhrase("a " + term.dropFirst(6)), let s = self.span(span) {
            return link(i...i, s)
        }
        let start = word == "来" ? i - 2 : i
        if connected(start, start + 2), target[start].text == "多", target[start + 2].text == "来",
           let period = try await anchor(start + 1), period.lowerBound > 0, source[period.lowerBound - 1].text.lowercased() == "for" {
            return link(start...start + 2, period.lowerBound - 1...period.upperBound)
        }
        return nil
    }

    private func quantity(at i: Int) async throws -> WordMatch? {
        let term = target[i].text
        if term == "岁", connected(i - 1, i), let number = try await anchor(i - 1), classes[number.lowerBound] == .number {
            return link(i - 1...i, number)
        }
        if ["月", "日", "年", "点"].contains(term), connected(i - 1, i), target[i - 1].text.allSatisfy(\.isNumber),
           let range = try await reverse(i - 1...i), range.count == 1 { return link(i - 1...i, range) }
        if term.hasSuffix("点"), connected(i, i + 1), target[i + 1].text == "半",
           let time = try await reverse(i...i + 1), time.contains(where: { classes[$0] == .number }) {
            return link(i...i + 1, time)
        }
        let classifiers = Self.classifiers
        if classifiers.contains(term), connected(i, i + 1), let noun = try await anchor(i + 1, verify: false),
           (sentence.sourceLanguage == .japanese || (i > 0 && target[i - 1].text.hasPrefix("第"))),
           let scores = try await boundaries(for: i, reverse: true),
           scores[noun.lowerBound] == scores.max(), scores[noun.lowerBound] >= 4 { return link(i...i + 1, noun) }
        guard term == "一" || classifiers.contains(term) || ["上", "下", "最后"].contains(term) else { return nil }
        let start = term == "一" ? i : classifiers.contains(term) ? i - 1 : i + 1
        guard connected(start, start + 1), target[start].text == "一", classifiers.contains(target[start + 1].text) else { return nil }
        if connected(start - 1, start), ["上", "下", "最后"].contains(target[start - 1].text),
           let full = try await reverse(start - 1...start + 1) {
            let first = full.lowerBound + (classes[full.lowerBound] == .determiner ? 1 : 0)
            if full.contains(first), classes[first] == .adjective { return link(start - 1...start + 1, first...first) }
        }
        guard (start...start + 1).contains(i) else { return nil }
        if sentence.sourceLanguage == .japanese, connected(start, start + 2), let noun = try await anchor(start + 2),
           try await reverse(start...start + 2) == noun { return link(start...start + 2, noun) }
        if sentence.sourceLanguage == .japanese, connected(start, start + 3),
           let phrase = try await reverse(start...start + 3), let noun = try await anchor(start + 3),
           noun.upperBound == phrase.upperBound, phrase.count == 2 { return link(start...start + 3, phrase) }
        if sentence.sourceLanguage == .english {
            if connected(start - 1, start), let noun = try await anchor(start - 1), noun.lowerBound > 1,
               source[noun.lowerBound - 1].text.lowercased() == "single", isArticle(noun.lowerBound - 2) {
                return link(start - 1...start + 1, noun.lowerBound - 2...noun.upperBound)
            }
            let articles = source.indices.filter { ["a", "an", "one"].contains(source[$0].text.lowercased()) }
            if !articles.isEmpty {
                if let s = try await anchor(start + 2), articles.contains(s.lowerBound - 1) {
                    return link(start...start + 1, s.lowerBound - 1...s.lowerBound - 1)
                }
                let left = (connected(start - 1, start) && target[start - 1].text == "了") ? start - 2 : start - 1
                if let s = try await anchor(left), articles.contains(s.upperBound + 1) {
                    return link(start...start + 1, s.upperBound + 1...s.upperBound + 1)
                }
            }
        }
        return nil
    }

    private func splitPredicate(at i: Int) async throws -> WordMatch? {
        let term = target[i].text
        if term == "在", connected(i - 1, i), let verb = try await anchor(i - 1), isVerb(verb.lowerBound),
           let group = try await reverse(i - 1...i), group == verb { return link(i - 1...i, group) }
        if term.count > 1, let parts = terms[i]?.lowercased().split(separator: " "), parts.count >= 2, let recipient = parts.last,
           let root = sentence.originalPhrase(String(parts[0])), let v = span(root), isVerb(v.lowerBound),
           source.indices.contains(v.upperBound + 1), source[v.upperBound + 1].text.lowercased() == recipient,
           classes[v.upperBound + 1] == .pronoun, connected(i, i + 1),
           try await anchor(i + 1)?.lowerBound == v.upperBound + 1 { return link(i...i, v) }
        let verbs = source.indices.filter { s in
            source.indices.contains(s + 2) && isVerb(s) && classes[s + 1] == .particle && classes[s + 2] == .preposition
        }
        guard !verbs.isEmpty, let scores = try await boundaries(for: i, reverse: true), let peak = scores.max(),
              peak > -2, let s = scores.firstIndex(of: peak), verbs.contains(s),
              let forward = try await boundaries(for: s, reverse: false), let best = forward.max(),
              let start = forward.firstIndex(of: best), (0...2).contains(i - start), connected(start, i),
              let full = try await projection(start, reverse: true, minimum: 1), full == s...s + 2 else { return nil }
        return link(start...i, full)
    }

    private func frontedObject(at i: Int) async throws -> WordMatch? {
        guard connected(i, i + 2), let object = try await anchor(i + 1) else { return nil }
        if let phrase = try await projection(i, reverse: true, minimum: 4),
           phrase.count == 2, isVerb(phrase.upperBound), phrase.upperBound < object.lowerBound,
           ["have","has","had","will","would"].contains(source[phrase.lowerBound].text.lowercased()),
           try await anchor(i + 2, verify: false)?.lowerBound == phrase.upperBound { return link(i...i, phrase) }
        if let scores = try await boundaries(for: i, reverse: true), let peak = scores.max() {
            for s in source.indices.prefix(object.lowerBound) where isVerb(s) && scores[s] > 2 && scores[s] >= peak - 1 {
                guard source.indices.contains(s + 1), classes[s + 1] == .pronoun,
                      let forward = try await boundaries(for: s, reverse: false), forward[i] == forward.max(), forward[i] >= 2,
                      let recipient = target.indices.dropFirst(i + 2).prefix(8).first(where: { isPersonalPronoun(target[$0].text) }),
                      connected(i, recipient), try await anchor(recipient, verify: false)?.lowerBound == s + 1 else { continue }
                return link(i...i, s...s)
            }
        }
        var end = object.upperBound
        for j in (i + 2)...min(i + 6, target.count - 1) {
            guard connected(j - 1, j) else { return nil }
            if target[j].text == "的" { continue }
            guard let item = try await anchor(j) else { return nil }
            if item.upperBound < object.lowerBound {
                let gap = (item.upperBound + 1)..<object.lowerBound
                if (2...3).contains(gap.count), classes[gap.lowerBound] == .conjunction, isVerb(gap.lowerBound + 1),
                   gap.count == 2 || isArticle(gap.lowerBound + 2),
                   let scores = try await boundaries(for: gap.lowerBound + 1, reverse: false), scores[j] == scores.max(), scores[j] >= 2 {
                    return link(i...j, item.lowerBound...end)
                }
                guard isVerb(item.lowerBound), gap.count <= 1, gap.allSatisfy({ isArticle($0) }) else { return nil }
                return link(i...j, item.lowerBound...end)
            }
            guard item.lowerBound <= end + 1 else { return nil }
            end = max(end, item.upperBound)
        }
        return nil
    }

    private func preposition(at i: Int) async throws -> WordMatch? {
        let endings: [String: [String]] = ["在":["上","中","里","内","下","前","后","之前","之后","外","外面","时","时候"], "到":["中","里","上","内"],
                                            "从":["中","里","内"], "对":["而言","来说"], "除":["外","以外"]]
        let term = target[i].text
        guard endings[term] != nil || endings.values.contains(where: { $0.contains(term) }) else { return nil }
        let start: Int
        let stop: Int
        if let candidates = endings[term] {
            guard let end = target.indices.dropFirst(i + 2).prefix(6).first(where: { candidates.contains(target[$0].text) }) else { return nil }
            start = i
            stop = end
        } else {
            guard let begin = target.indices.prefix(i).reversed().dropFirst().prefix(6).first(where: {
                endings[target[$0].text]?.contains(term) == true
            }) else { return nil }
            start = begin
            stop = i
        }
        guard connected(start, stop) else { return nil }
        if target[start].text == "除", let s = try await anchor(start) { return link(i...i, s) }
        if sentence.sourceLanguage == .japanese, let noun = try await anchor(stop - 1) {
            let particle = noun.upperBound + 1
            if source.indices.contains(particle), ["に","で","へ"].contains(source[particle].text) { return link(i...i, particle...particle) }
        }
        if sentence.sourceLanguage != .english {
            if let full = try await reverse(start...stop), classes[full.lowerBound] == .preposition,
               let noun = try await anchor(start + 1), full.contains(noun.lowerBound) {
                if full.count == 2, noun == full.upperBound...full.upperBound {
                    return link(i...i, full.lowerBound...full.lowerBound)
                }
                return link(start...stop, full)
            }
            return nil
        }
        let alternatives: [String]
        switch target[stop].text {
        case "外", "外面": alternatives = ["outside"]
        case "前","之前": alternatives = ["before","until","by"]
        case "时","时候": alternatives = ["as","when","while","during"]
        case "后","之后": alternatives = ["after"]
        case "来说","而言": alternatives = ["for","to"]
        default:
            switch target[start].text {
            case "到": alternatives = ["into", "to", "onto"]
            case "从": alternatives = ["from"]
            default: alternatives = ["in", "on", "at", "over", "under", "within"]
            }
        }
        let candidates = source.indices.filter { alternatives.contains(source[$0].text.lowercased()) }
        guard !candidates.isEmpty else { return nil }
        if let noun = try await anchor(start + 1) {
            if let preposition = candidates.first(where: { $0 + 1 == noun.lowerBound ||
                ($0 + 2 == noun.lowerBound && (classes[$0 + 1] == .determiner || source[$0 + 1].text.lowercased() == "you"))
            }) { return link(i...i, preposition...preposition) }
        }
        if connected(start - 1, start), let verb = try await anchor(start - 1), candidates.contains(verb.upperBound + 1) {
            return link(i...i, verb.upperBound + 1...verb.upperBound + 1)
        }
        return nil
    }
}
