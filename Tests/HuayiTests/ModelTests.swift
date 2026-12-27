import Testing
import AppKit
@testable import Huayi

@Test func glossaryDependsOnTheSelectedWordsAndTheirUse() {
    for text in ["The bank resets its transfer limits.", "She banked her paycheck.", "The plane banked left.",
                 "Online banking messages are encrypted.", "The AI service rotates access tokens.", "The AI project burned tokens on-chain.",
                 "Unused password reset tokens expire.", "We banked reset tokens for authentication."] {
        #expect(TranslationTerm.selected(in: Passage(text)).isEmpty, "\(text)")
    }
    let input = Passage("banked", before: "🪙 We prefer ", after: " credits over coupons.")
    #expect(TranslationTerm.selected(in: input).map(\.target) == ["可累积的"])
    let padded = Passage(" banked ", before: "🪙 We prefer", after: "credits over coupons.")
    #expect(padded == input)
    #expect(TranslationTerm.selected(in: padded) == TranslationTerm.selected(in: input))
    #expect(TranslationTerm.selected(in: Passage("BANKED  RESETS")).map(\.target) == ["可累积的重置次数"])
    #expect(TranslationTerm.selected(in: Passage("tokens", before: "The LLM consumed ")).map(\.target) == ["token"])
    #expect(TranslationTerm.selected(in: Passage("daily", before: "Allow banked requests instead of ")).isEmpty)
}

@Test func usageHintsStayWithTheSelectedOccurrences() {
    let text = "🧭 The bank resets daily. We can bank unused credits or choose banked resets."
    let input = Passage(text, before: "We have 33 banked resets. ", after: "\n872 replies")
    let guided = TranslationTerm.guide(text, with: TranslationTerm.selected(in: input))
    #expect(guided.text == "🧭 The bank resets daily. We can accumulate unused credits or choose rollover resets.")
    #expect(!guided.glossary.contains("33") && !guided.glossary.contains("872"))
    #expect(input.selection == text)
}

@Test(.enabled(if: Weights.installed)) func accumulatedUsageAndFinancialTerms() async throws {
    let engine = LocalTranslator()
    let quota = "I'd prefer banked resets instead of daily resets. We shouldn't have to burn tokens before the next reset."
    for passage in [Passage(quota), Passage(quota, after: "\n872 replies"), Passage("banked resets"),
                    Passage("I wish we could bank our unused credits."), Passage("Can we bank these resets instead?"),
                    Passage("banked", before: "Unused requests can be ", after: " for the next billing period.")] {
        let result = try await engine.translate(passage)
        #expect(["累计", "结转", "累积", "攒", "留到", "保留", "存起来"].contains(where: result.contains), "\(result)")
        #expect(!["银行", "代币", "872", "回复"].contains(where: result.contains), "\(result)")
        if passage.selection == quota { #expect(result.contains("重置") && result.contains("token"), "\(result)") }
    }
    let financial = try await engine.translate(Passage("The bank resets its daily transfer limit at midnight."))
    #expect(financial.contains("银行") && financial.contains("转账"))
    let mixed = try await engine.translate(Passage("The bank resets each user's transfer limit. We also have 3 banked resets."))
    #expect(mixed.contains("银行") && mixed.contains("转账") && mixed.contains("3") && mixed.contains("累积"), "\(mixed)")
    let contrast = try await engine.translate(Passage("Our bank resets its limits monthly. We can bank unused resets."))
    #expect(contrast.contains("银行") && contrast.contains("每月") && contrast.contains("累积"), "\(contrast)")
    await engine.unload()
}

@Test(.enabled(if: Weights.installed)) func contextNeverExtendsTheSelection() async throws {
    let engine = LocalTranslator()
    let post = "The entire team has been working on this project for weeks. Thanks to everyone who helped."
    for after in [" 729 replies, 19 reposts", " 6 more days until the next reset.", "\n38 comments"] {
        let result = try await engine.translate(Passage(post, after: after))
        #expect(result.contains("团队") && result.contains("帮助"))
        #expect(result.rangeOfCharacter(from: .decimalDigits) == nil)
        #expect(!result.contains("回复") && !result.contains("重置") && !result.contains("评论"))
    }
    let message = "We received 37 replies yesterday. The total number of replies is now 38."
    let result = try await engine.translate(Passage(message, before: "812 views\n", after: " 943 likes"))
    #expect(result.contains("37") && result.contains("38"))
    #expect(!result.contains("812") && !result.contains("943"))
    await engine.unload()
}

@Test(.enabled(if: Weights.installed)) func localExamples() async throws {
    let engine = LocalTranslator()
    let sentence = "The port is still open, and we need to make sure it stays that way."
    let server = try await engine.translate(Passage(sentence, before: "The server accepts TCP connections.\n"))
    let harbor = try await engine.translate(Passage(sentence, after: "\nThe ship awaits permission to dock."))
    #expect(server.contains("端口") && !server.contains("TCP"))
    #expect(harbor.contains("港口") && !harbor.contains("船"))
    let examples: [(Passage, [String])] = [
        (try #require(Passage(text: Example.harbor.text, range: Example.harbor.range)), ["港口"]),
        (try #require(Passage(text: Example.server.text, range: Example.server.range)), ["端口"]),
        (try #require(Passage(text: Example.japanese.text, range: Example.japanese.range)), ["崩溃", "闪退"]),
        (Passage("port", before: "The ship is waiting for clearance to dock.\nThe ", after: " is open."), ["港口"]),
        (Passage("port", before: "The ", after: " is open.\nThe server is accepting TCP connections on 8080."), ["端口"]),
        (Passage("port", before: "The ship left ", after: " before the server opened port 443."), ["港口"]),
        (Passage("port", before: "The ship left port before the server opened ", after: " 443."), ["端口"]),
        (Passage("手紙", before: "彼から", after: "が届きました。"), ["信件","信","来信"]),
        (Passage("bank", before: "We paddled the canoe to the river ", after: "."), ["河岸","岸","岸边"]),
        (Passage("bank", before: "I need to deposit a check at the ", after: "."), ["银行"]),
        (Passage("charge", before: "The phone battery is dead. It will not ", after: "."), ["充电"]),
        (Passage("charge", before: "Will the restaurant ", after: " a service fee?"), ["收费", "收取"]),
        (Passage("結構です", before: "袋をお付けしましょうか？\nいえ、", after: "。"), ["不用了", "不需要", "不必了"]),
        (Passage("結構です", before: "この金額でよろしいですか？\nはい、これで", after: "。"), ["可以了", "可以", "没问题"]),
        (Passage("powered", before: "Higgsfield MCP ", after: " the generation of assets."), ["驱动", "驱动了", "支持", "赋能", "助力"]),
        (Passage("powered", before: "The battery ", after: " the car."), ["供电", "提供动力", "驱动"]),
        (Passage("powered", before: "The V8 engine ", after: " the entire interactive website."), ["驱动", "驱动了"]),
        (Passage("drop me a line", before: "When you get to Tokyo, ", after: " so I know you arrived safely."), ["给我发消息", "给我发个消息", "给我写信"]),
        (Passage("Claude Code changelog", before: "GETTING STARTED", after: "Copy page"), ["Claude Code 更新日志", "Claude Code 更新记录", "Claude Code 变更日志"]),
        (Passage("Claude Code changelog", before: "GETTING STARTED"), ["Claude Code 更新日志", "Claude Code 更新记录", "Claude Code 变更日志"])
    ]
    for (sample, expected) in examples {
        let start = ContinuousClock.now
        let result = try await engine.translate(sample)
        print("\(sample.selection) → \(result)  \(start.duration(to: .now))")
        #expect(expected.contains(result))
    }
    await engine.unload()
}

@Test(.enabled(if: Weights.installed)) @MainActor func lastSelectionWins() async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let prefs = Preferences(defaults: defaults)
    let controller = Coordinator(prefs)
    defer { controller.cancel() }
    prefs.engine = .local
    let rect = CGRect(x: 250, y: 368, width: 30, height: 18)
    for example in [Example.server, .harbor] {
        controller.example(try #require(Passage(text: example.text, range: example.range)), rect: rect)
        try await Task.sleep(for: .milliseconds(18))
    }
    let deadline = ContinuousClock.now + .seconds(15)
    let panel = controller.bubble.panel
    while panel.accessibilityLabel() != "港口" && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(35))
    }
    try #require(panel.isVisible && panel.accessibilityLabel() == "港口")
    try await Task.sleep(for: .seconds(10))
    #expect(panel.isVisible && panel.accessibilityLabel() == "港口")
    controller.example(try #require(Passage(text: Example.server.text, range: Example.server.range)), rect: rect)
    controller.cancel()
    try await Task.sleep(for: .milliseconds(380))
    #expect(!panel.isVisible)
}
