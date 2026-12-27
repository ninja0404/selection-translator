import Foundation

extension WordMatcher {
    func japanese(at i: Int, literal: [NSRange]) async throws -> WordMatch? {
        let word = target[i].text
        if let function = japaneseFunction(at: i) { return function }
        if literal.isEmpty, isPersonalPronoun(word) { return nil }
        if let form = try await japaneseInflection(at: i, literal: literal) { return form }
        if connected(i, i + 1), ["把","将","坐","乘","用"].contains(word), let noun = try await anchor(i + 1) {
            let particle = ["把","将"].contains(word) ? "を" : "で"
            if source.indices.contains(noun.upperBound + 1), source[noun.upperBound + 1].text == particle {
                return link(i...i, noun.upperBound + 1...noun.upperBound + 1)
            }
        }
        if literal.isEmpty, ["可以","能","很"].contains(word), connected(i, i + 1),
           let full = try await reverse(i...i + 1), full.upperBound == verbEnding(full.lowerBound) {
            if try await anchor(i + 1)?.lowerBound == full.lowerBound { return link(i...i + 1, full) }
            if try await projection(i, reverse: true, minimum: 4) == full { return link(i...i + 1, full) }
        }
        if literal.count == 1, let s = span(literal[0]), s.count >= 3,
           source[s.upperBound].text == "に", source[s.upperBound - 1].text == "まで",
           connected(i, i + 1), ["之前","前","为止"].contains(target[i + 1].text) {
            return link(i...i, s.lowerBound...s.upperBound - 2)
        }
        if ["从", "到", "在", "向"].contains(word), connected(i, i + 1), let object = try await anchor(i + 1) {
            let particles = switch word {
            case "从": ["から", "より"]
            case "到": ["まで", "に", "へ"]
            case "向": ["に", "へ"]
            default: ["で", "に"]
            }
            for s in [object.upperBound, object.upperBound + 1] where source.indices.contains(s) && particles.contains(source[s].text) {
                return link(i...i, s...s)
            }
        }
        if literal.count == 1, let s = span(literal[0]), s.count == 2,
           connected(i - 1, i), ["从", "在", "到"].contains(target[i - 1].text),
           ["から", "で", "に", "まで"].contains(source[s.upperBound].text) {
            return link(i...i, s.lowerBound...s.lowerBound)
        }
        if word == "的", connected(i - 1, i + 1), let left = try await japaneseAnchor(i - 1), let right = try await anchor(i + 1) {
            let start = left.upperBound + 1
            let end = right.lowerBound - 1
            if start == right.lowerBound, source[left.upperBound].text.hasSuffix("い") {
                return link(i - 1...i, left)
            }
            if start <= end, end - start <= 2 {
                if source[start].text == "の", start == end { return link(i...i, start...end) }
                if source[end].text == "た" { return link(i - 1...i, left.lowerBound...end) }
                if ["を","に","へ","が"].contains(source[start].text), start < end {
                    if source[start].text == "に" { return link(i...i, start...end) }
                    var first = i - 1
                    if connected(i - 2, i), try await anchor(i - 2)?.contains(end) == true { first = i - 2 }
                    return link(first...i, left.lowerBound...end)
                }
            }
        }
        if word == "会", connected(i, i + 1), let s = try await anchor(i + 1, verify: false),
           s.count >= 2, source[s.upperBound].text == "ます" { return link(i...i + 1, s) }
        guard literal.isEmpty else { return nil }
        if word == "后", let clause = try await projection(i, reverse: true, minimum: 3),
           ["と","たら","から","あと","後"].contains(source[clause.upperBound].text) { return link(i...i, clause) }
        if word == "了" || word == "会" {
            let j = word == "了" ? i - 1 : i + 1
            if connected(i, j), let predicate = try await japaneseAnchor(j) {
                let end = verbEnding(predicate.upperBound)
                if end > predicate.upperBound { return link(min(i,j)...max(i,j), predicate.lowerBound...end) }
            }
        }
        if let verb = try await japanesePredicate(at: i) { return verb }
        if let predicate = try await japaneseAnchor(i), content(predicate.lowerBound) { return link(i...i, predicate) }
        return nil
    }

    private func japaneseFunction(at i: Int) -> WordMatch? {
        func unique(_ phrases: [String]) -> WordMatch? {
            let ranges = phrases.compactMap { text -> NSRange? in
                guard let first = sentence.source.range(of: text), first == sentence.source.range(of: text, options: .backwards) else { return nil }
                let range = NSRange(first, in: sentence.source)
                let result = NSRange(location: range.location + sentence.sourceOffset, length: range.length)
                return span(result) != nil ? result : nil
            }
            guard ranges.count == 1 else { return nil }
            return WordMatch(target: target[i].range, source: ranges)
        }
        let word = target[i].text
        switch word {
        case "请": return unique(["ください", "下さい"])
        case "因为": return unique(["ので", "ため"])
        case "所以" where target.prefix(i).contains(where: { $0.text == "因为" }): return unique(["ので", "ため"])
        case "如果": return unique(["場合", "なら"])
        case "不": return unique(["ない", "ず"])
        case "正在": return unique(["ている", "ています", "ていた"])
        case "吗" where i == target.count - 1, "的" where i == target.count - 1:
            if source.last?.text == "か" { return link(i...i, source.count - 1...source.count - 1) }
        case "就" where connected(i, i + 1) && target[i + 1].text == "会":
            return unique(["たら", "と"])
        case "可以" where source.last?.text == "か":
            return unique(["もいいです"])
        case "我们" where source.last?.text == "ましょう":
            return unique(["ましょう"])
        case "可能", "会":
            let first = word == "可能" ? i : i - 1
            if connected(first, first + 1), target[first].text == "可能", target[first + 1].text == "会",
               let modal = unique(["かもしれません", "かもしれない"]) {
                return WordMatch(target: NSUnionRange(target[first].range, target[first + 1].range), source: modal.source)
            }
        case "在", "的", "时候":
            let stop = word == "在" ? target.indices.dropFirst(i + 1).first(where: { target[$0].text == "时候" }) : (word == "的" ? i + 1 : i)
            if let stop, connected(i, stop), target[stop].text == "时候" {
                if word == "的", let modifier = unique(["うち", "時", "とき"]) { return modifier }
                return unique(["うちに", "時に", "ときに"])
            }
        case "开始" where target.prefix(i).contains(where: { $0.text == "从" }):
            if source.last?.text == "です" { return unique(["から"]) }
        case "并" where i > 0 && !connected(i - 1, i):
            let endings = source.indices.filter { s in
                guard ["し", "て", "で"].contains(source[s].text), source.indices.contains(s + 1) else { return false }
                let gap = source[s].range.upperBound - sentence.sourceOffset
                return (sentence.source as NSString).character(at: gap) == 0x3001
            }
            if endings.count == 1, let s = endings.first { return link(i...i, s...s) }
        default: break
        }
        if source.last?.text == "か", let s = source.firstIndex(where: { $0.text == "どの" }),
           source.indices.contains(s + 2), ["くらい", "ぐらい"].contains(source[s + 1].text),
           let q = target.firstIndex(where: { $0.text == "多" }), connected(q, q + 1) {
            if (q...min(q + 2, target.count - 1)).contains(i), connected(q, i) {
                return link(q...i, s...s + 1)
            }
            if i == q - 1, source.count == s + 5, source[s + 3].text == "ます" { return link(i...i, s + 2...s + 3) }
        }
        return nil
    }

    private func japaneseInflection(at i: Int, literal: [NSRange]) async throws -> WordMatch? {
        let word = target[i].text
        let preceding = ["了", "着", "过"].contains(word)
        let following = ["没有", "没"].contains(word)
        let repeated = target.indices.filter { target[$0].text == word }
        guard preceding || following || (repeated.count > 1 && word.count > 1) else { return nil }
        let j = preceding ? i - 1 : following ? i + 1 : i
        guard connected(i, j) else { return nil }
        let base: ClosedRange<Int>?
        if j == i { base = literal.first.flatMap(span) }
        else { base = try await anchor(j) }
        guard let base else { return nil }
        let heads = source.indices.filter { source[$0].text == source[base.lowerBound].text }
        let instances = target.indices.filter { target[$0].text == target[j].text }
        var s = base.lowerBound
        if heads.count == instances.count, heads.count > 1, let rank = instances.firstIndex(of: j),
           heads.allSatisfy({ verbEnding($0) > $0 }) { s = heads[rank] }
        let end = verbEnding(s)
        guard end > s else { return nil }
        if following, !source[s...end].contains(where: { ["ない", "ませ", "なかっ"].contains($0.text) }) { return nil }
        if j == i, heads.count != instances.count { return nil }
        return link(min(i, j)...max(i, j), s...end)
    }

    private func verbEnding(_ start: Int) -> Int {
        var end = start
        if source.indices.contains(start + 2), ["て", "で"].contains(source[start + 1].text),
           ["い", "いる", "いまし"].contains(source[start + 2].text) { end = start + 2 }
        while source.indices.contains(end + 1), ["さ","れ","し","ます","まし","た","ませ","ん","ない","なかっ"].contains(source[end + 1].text),
              end - start < 6 {
            end += 1
        }
        return end
    }

    private func japanesePredicate(at i: Int) async throws -> WordMatch? {
        guard let scores = try await boundaries(for: i, reverse: true), let peak = scores.max(),
              let s = scores.firstIndex(of: peak) else { return nil }
        if source[s].text == "を", connected(i, i + 2), let term = terms[i], term.hasSuffix("する"),
           let noun = try await anchor(i + 2, verify: false), source.indices.contains(noun.upperBound + 2),
           source[noun.upperBound + 1].text == "を",
           let span = try await projection(i + 2, reverse: true, minimum: 2),
           span.lowerBound == noun.lowerBound, span.upperBound == noun.upperBound + 2 {
            return link(i...i, span.upperBound...span.upperBound)
        }
        if connected(i, i + 1), let object = try await anchor(i + 1),
           source.indices.contains(object.upperBound + 2), ["を", "に", "へ"].contains(source[object.upperBound + 1].text) {
            let verb = object.upperBound + 2
            if (s == object.lowerBound && peak >= 3 || s == verb && peak >= 1),
               let forward = try await boundaries(for: verb, reverse: false),
               forward[i] == forward.max() && forward[i] >= 1 || terms[i]?.hasPrefix(source[verb].text) == true {
                return link(i...i, verb...verb)
            }
        }
        if peak >= 3, target[i].text.count > 1, source.indices.contains(s + 2),
           source[s + 1].text == "が", let forward = try await boundaries(for: s + 2, reverse: false),
           forward[i] == forward.max(), forward[i] >= 2 || peak >= 6 && forward[i] > -1 {
            return link(i...i, s...s + 2)
        }
        if connected(i - 1, i), let prior = try await japaneseAnchor(i - 1) {
            let at = prior.upperBound
            if source.indices.contains(at + 2), source[at + 1].text == "て", verbEnding(at + 2) > at + 2,
               let forward = try await boundaries(for: at, reverse: false), forward[i] >= 3, abs(forward[i] - forward[i - 1]) < 0.1 {
                return link(i - 1...i, at...verbEnding(at + 2))
            }
            if at > 1, source[at - 1].text == "を", at == s, peak >= 1, target[i].text.count >= 2,
               ["こちら","そちら","あちら","ここ","そこ","あそこ"].contains(source[at - 2].text),
               terms[i]?.hasPrefix("ここ") == true || terms[i]?.hasPrefix("そこ") == true {
                return link(i...i, at - 2...at - 2)
            }
        }
        return nil
    }

    private func japaneseAnchor(_ i: Int) async throws -> ClosedRange<Int>? {
        if let exact = try await anchor(i, verify: false), content(exact.lowerBound) { return exact }
        guard let scores = try await boundaries(for: i, reverse: true), let high = scores.max(),
              let start = scores.firstIndex(of: high), var term = terms[i], let initial = term.first, !initial.isASCII else { return nil }
        if let particle = term.lastIndex(of: "を") { term = String(term[term.index(after: particle)...]) }
        if high >= 5, content(start) {
            if verbEnding(start) > start, connected(i, i + 1), target[i + 1].text == "了" { return start...start }
            if let hit = try await boundaries(for: start, reverse: false), hit[i] == hit.max(), hit[i] >= 1 { return start...start }
        }
        let choices = source.indices.filter { s in
            guard scores[s] >= 3, content(s) else { return false }
            let common = term.commonPrefix(with: source[s].text)
            return common.count >= 2 || (common.count == 1 && common.unicodeScalars.allSatisfy { $0.properties.isIdeographic })
        }
        if choices.count == 1, let start = choices.first { return start...start }
        if let exact = try await anchor(i), exact.count == 1, content(exact.lowerBound) { return exact }
        return nil
    }
}
