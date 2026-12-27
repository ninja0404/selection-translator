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

@Test func literalIdentifierAndWrappedSpelling() throws {
    let code = WordAlignment(source: "Array returns a new array.", translation: "Array 返回一个新数组。")
    let name = try #require(code.translated.first)
    #expect(code.directMatch(name) == NSRange(location: 0, length: 5))
    let wrapped = "View the ex‐ample below."
    let sentence = WordAlignment(source: wrapped, translation: "查看下面的示例。")
    #expect(sentence.originalPhrase("example") == (wrapped as NSString).range(of: "ex‐ample"))
    #expect(sentence.originalPhrase("amp") == nil)

    let text = WordAlignment(source: "The network is unavailable.", translation: "网络不可用。")
    let last = try #require(text.translated.last)
    #expect(text.covers(last, with: "不可用"))
    #expect(!text.covers(last, with: "络不可用"))
    #expect(!text.covers(last, with: "网络"))
}

@Test(.enabled(if: Weights.installed)) func compoundTranslationsAcrossApplications() async throws {
    let model = LocalTranslator()
    for (source, result, targets) in [
        ("The browser won't load the page if the network is unavailable.", "如果网络不可用，浏览器将无法加载页面。", ["不可用": "unavailable"]),
        ("Please restart the server after installing the latest updates.", "请在安装最新更新后重启服务器。", ["最新": "latest"]),
        ("The train leaves the station at eight. The next train arrives at noon.", "火车八点离开车站。下一班火车中午到达。", ["八点": "eight", "下一班": "next"]),
        ("Swift is a general-purpose programming language that’s approachable for newcomers and powerful for experts.",
         "Swift是一种通用编程语言，对新手来说易于上手，对专家而言功能强大。", ["易于上手": "approachable", "功能强大": "powerful"]),
        ("Open the file, save your changes, and then close the window.", "打开文件，保存你的更改，然后关闭窗口。", ["你的": "your"]),
        ("You can save your work.", "你可以保存你的工作。", ["你的": "your"]),
        ("Use the new interpreter.", "使用新的解释器。", ["解释器": "interpreter"]),
        ("新しい端末で写真を編集できます。", "可以在新终端上编辑照片。", ["可以": "できます", "在": "で"]),
        ("このファイルは開けません。", "无法打开此文件。", ["打开": "開け"]),
        ("予約を確認してください。", "请确认预订。", ["确认": "確認"]),
        ("Visual Studio Codeを使って実際にプログラミングを行う手順を解説します。", "讲解使用Visual Studio Code进行实际编程的步骤。", ["使用": "使っ", "编程": "プログラミング"])
    ] {
        let pairs = WordAlignment.sentences(source: source, translation: result)
        let matcher = WordMatcher()
        for (term, original) in targets {
            let span = (result as NSString).range(of: term)
            let expected = (source as NSString).range(of: original)
            try #require(span.location != NSNotFound && expected.location != NSNotFound)
            var covered = IndexSet()
            for pair in pairs {
                for word in pair.translated where NSIntersectionRange(span, word.range).length > 0 {
                    let ranges = try await matcher.originals(for: word, in: pair, using: model)
                    #expect(ranges == [expected], "\(word.text) in \(term)")
                    covered.insert(integersIn: word.range.location..<word.range.upperBound)
                }
            }
            #expect(covered.contains(integersIn: span.location..<span.upperBound))
        }
    }
    await model.unload()
}

@Test(.enabled(if: Weights.installed)) func connectiveDoesNotStealAnUnrelatedSourceWord() async throws {
    let sentence = WordAlignment(
        source: "Swift is a general-purpose programming language that’s approachable for newcomers and powerful for experts.",
        translation: "Swift是一种通用编程语言，对新手来说易于上手，对专家而言功能强大。"
    )
    let word = try #require(sentence.translated.first { $0.text == "而言" })
    let other = try #require(sentence.originals.first { $0.text == "and" })
    let engine = LocalTranslator()
    let ranges = try await WordMatcher().originals(for: word, in: sentence, using: engine)
    #expect(!ranges.contains(other.range))
    await engine.unload()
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
