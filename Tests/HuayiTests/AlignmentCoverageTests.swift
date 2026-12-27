import Foundation
import Testing
@testable import Huayi

private struct AlignmentScore {
    var total = 0
    var matched = 0
    var correct = 0

    var coverage: Double { total > 0 ? Double(correct) / Double(total) : 0 }
    var precision: Double { matched > 0 ? Double(correct) / Double(matched) : 0 }

    mutating func record(_ answer: String?, accepted: Substring) -> Bool {
        total += 1
        guard let answer else { return false }
        matched += 1
        guard accepted.split(separator: ",").contains(Substring(answer)) else { return false }
        correct += 1
        return true
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["HUAYI_ALIGNMENT_TESTS"] == "1"))
func alignmentCoverage() async throws {
    try #require(Weights.installed)
    let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("AlignmentSamples.tsv")
    let samples = try String(contentsOf: path, encoding: .utf8).split(separator: "\n")
    let model = LocalTranslator()
    let benchmark = ProcessInfo.processInfo.environment["HUAYI_BENCHMARK"] == "1"
    var firstHover = [Duration]()
    var groups = [String: AlignmentScore]()
    var regression = AlignmentScore()
    for sample in samples {
        let fields = sample.components(separatedBy: "\t")
        try #require(fields.count == 4)
        let pairs = WordAlignment.sentences(source: fields[1], translation: fields[2])
        let originals = pairs.flatMap(\.originals)
        var expected = fields[3].split(separator: " ").makeIterator()
        for pair in pairs {
            let matcher = WordMatcher(pair, using: model)
            for word in pair.translated {
                let next = expected.next()
                let token = try #require(next)
                let label = token.split(separator: "=")
                try #require(label.count == 2 && label[0] == word.text, "分词变化 \(fields[2])")
                let match = try await matcher.match(for: word)
                if benchmark, fields[0] == "baseline" {
                    let fresh = WordMatcher(pair, using: model)
                    let start = ContinuousClock.now
                    let uncached = try await fresh.match(for: word)
                    firstHover.append(start.duration(to: .now))
                    #expect(uncached?.source == match?.source && uncached?.target == match?.target,
                            "孤立悬停与顺序悬停不同 \(word.text) · \(word.range.location)")
                }
                let prediction = try match.map { match in
                    #expect(NSIntersectionRange(match.target, word.range) == word.range)
                    return try match.source.map { span in
                        let start = try #require(originals.firstIndex { $0.range.location == span.location })
                        let end = try #require(originals.firstIndex { $0.range.upperBound == span.upperBound })
                        return start == end ? "\(start)" : "\(start)-\(end)"
                    }.joined(separator: "+")
                }
                let correct = groups[fields[0], default: AlignmentScore()].record(prediction, accepted: label[1])
                if let prediction, !correct {
                    print("\(fields[0]) 对应偏差 · \(fields[1]) · \(token) · 实际 \(prediction)")
                }
            }
        }
        let leftover = expected.next()
        #expect(leftover == nil)
    }
    await model.unload()
    if !firstHover.isEmpty {
        firstHover.sort()
        print("首次悬停 · \(firstHover.count) 个位置 · P50 \(firstHover[(firstHover.count - 1) / 2]) · P95 \(firstHover[(firstHover.count * 95 - 1) / 100])")
    }
    for name in ["baseline", "holdout", "extra", "unseen"] {
        let score = try #require(groups[name])
        regression.total += score.total
        regression.correct += score.correct
        regression.matched += score.matched
    }
    for (group, score) in groups.sorted(by: { $0.key < $1.key }) + [("regression", regression)] {
        print("\(group) · \(score.correct) 对准 · \(score.matched - score.correct) 误亮 · \(score.total - score.matched) 未亮 · \(score.total) 个位置")
    }
    let baseline = try #require(groups["baseline"])
    #expect(baseline.total == 232 && baseline.coverage >= 0.95)
    #expect(regression.total == 950 && regression.coverage >= 0.95 && regression.precision >= 0.95)
    let evaluation = try #require(groups["evaluation"])
    #expect(evaluation.total == 208 && evaluation.coverage >= 0.95 && evaluation.precision >= 0.95)
    let confirmation = try #require(groups["confirmation"])
    #expect(confirmation.total == 187 && confirmation.coverage >= 0.95 && confirmation.precision >= 0.95)
}
