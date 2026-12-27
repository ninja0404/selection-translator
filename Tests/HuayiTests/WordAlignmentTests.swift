import Foundation
import Testing
@testable import Huayi

@Test func matchingKeepsWholeWordsAndRejectsAmbiguousPositions() throws {
    let pair = WordAlignment(source: "🛳️ port and port", translation: "端口和港口")
    #expect(pair.originals.map(\.text) == ["port", "and", "port"])
    #expect(pair.originals.first?.range.location == 4)
    #expect(pair.originalPhrase("port") == nil)
    #expect(pair.originalPhrase("or") == nil)
    #expect(pair.originalPhrase("airport") == nil)
    let phrase = WordAlignment(source: "I went to the bank to deposit money.", translation: "我去银行存钱。")
    #expect(phrase.originalPhrase("deposit money") == (phrase.source as NSString).range(of: "deposit money"))
    #expect(phrase.originalPhrase("posit money") == nil)
}

@Test func alignmentKeepsSentenceOffsets() throws {
    let source = "The test is ready. Open TCP port 443."
    let result = "测试就绪。打开 TCP 端口 443。"
    let pairs = WordAlignment.sentences(source: source, translation: result)
    try #require(pairs.count == 2)
    let target = try #require(pairs[1].translated.first { $0.text == "TCP" })
    #expect(target.range == (result as NSString).range(of: "TCP"))
    #expect(pairs[1].directMatch(target) == (source as NSString).range(of: "TCP"))
    let single = WordAlignment(source: "port", translation: "港口")
    #expect(single.directMatch(try #require(single.translated.first)) == NSRange(location: 0, length: 4))
}

@Test(.enabled(if: Weights.installed)) func inlineCodeAndPossessiveInBrowserSentence() async throws {
    let source = "Added a start-up warning and a /status line when auto memory’s MEMORY.md is over its 200-line or 25KB load limit"
    let translation = "当自动记忆的 MEMORY.md 超过其 200 行或 25KB 加载限制时，增加了启动提示和 /status 行。"
    let sentence = WordAlignment(source: source, translation: translation)
    let engine = LocalTranslator()
    let matcher = WordMatcher()
    let terms = ["当": "when", "自动": "auto", "记忆": "memory’s", "MEMORY.md": "MEMORY.md", "超过": "over",
                 "200": "200", "或": "or", "25KB": "25KB", "加载": "load", "限制": "limit", "时": "when",
                 "增加": "Added", "启动": "start", "提示": "warning", "和": "and", "status": "status",
                 "的": "memory’s", "其": "its", "了": "Added"]
    for (term, original) in terms {
        guard let word = sentence.translated.first(where: { $0.text == term }) else {
            Issue.record("缺少译词 \(term)")
            continue
        }
        let found = try await matcher.originals(for: word, in: sentence, using: engine)
        let originalWord = try #require(sentence.originals.first { $0.text == original })
        #expect(found == [originalWord.range], "\(term)")
    }
    let rows = sentence.translated.filter { $0.text == "行" }
    try #require(rows.count == 2)
    for (word, options) in zip(rows, [NSString.CompareOptions.backwards, []]) {
        let found = try await matcher.originals(for: word, in: sentence, using: engine)
        #expect(found == [(source as NSString).range(of: "line", options: options)])
    }
    await engine.unload()
}

@Test(.enabled(if: Weights.installed)) func realWordAlignment() async throws {
    let engine = LocalTranslator()
    for (source, result, terms) in [
        ("Added horizontal scrolling with the mouse for wide tables and code blocks", "为宽表格和代码块添加了鼠标水平滚动功能。",
         ["鼠标": "mouse", "宽": "wide", "表格": "tables", "和": "and", "代码": "code", "块": "blocks", "水平": "horizontal", "滚动": "scrolling"]),
        ("The ship left port before the server opened port 443.", "该船在服务器开启端口 443 之前离开了港口。",
         ["船": "ship", "港口": "port", "端口": "port", "服务器": "server"]),
        ("このアプリは頻繁に落ちる。", "这个应用经常崩溃。", ["应用": "アプリ", "崩溃": "落ちる"]),
        ("Run claude --version to check your installed version.", "运行 claude --version 以检查已安装的版本。", ["运行": "Run", "检查": "check"])
    ] {
        let sentence = WordAlignment(source: source, translation: result)
        let matcher = WordMatcher()
        for (term, original) in terms {
            let range = (result as NSString).range(of: term)
            let expected = (source as NSString).range(of: original, options: term == "端口" ? .backwards : [])
            let word = try #require(sentence.translated.first { $0.range == range })
            let found = try await matcher.originals(for: word, in: sentence, using: engine)
            #expect(found == [expected], "\(term) · \(sentence.translated.map(\.text))")
        }
    }
    await engine.unload()
}

@Test(.enabled(if: Weights.installed)) func repeatedTermsInBrowserSentence() async throws {
    let noticeSource = "Added a notice when you resume a conversation in a terminal while it’s still open in the desktop app or another terminal, because the two can’t see each other’s work"
    let noticeTranslation = "新增提示：当您在终端中恢复对话时，而该对话在桌面应用或其他终端中仍处于打开状态，则会出现提示，因为这两个终端无法看到彼此的工作内容。"
    let engine = LocalTranslator()
    let sentence = WordAlignment(source: noticeSource, translation: noticeTranslation)
    let matcher = WordMatcher()
    let expected = ["提示": "notice", "终端": "terminal", "对话": "conversation", "恢复": "resume",
                    "桌面": "desktop", "应用": "app", "工作": "work"]
    var count = 0
    for word in sentence.translated {
        guard let original = expected[word.text] else { continue }
        let matches = try await matcher.originals(for: word, in: sentence, using: engine)
        let ranges = sentence.originals.filter { $0.text == original }.map(\.range)
        #expect(matches == ranges, "\(word.text) · \(word.range.location)")
        count += 1
    }
    #expect(count == 11)
    await engine.unload()
}
