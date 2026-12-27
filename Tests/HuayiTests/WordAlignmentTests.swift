import Foundation
import Testing
@testable import Huayi

@Test func glossaryKeepsIndividualWordOffsets() async throws {
    let original = "The plan changed. We prefer banked resets to daily resets."
    let translated = "方案变了。我们更喜欢可累积的重置次数，而非每日重置。"
    let sentence = try #require(WordAlignment.sentences(source: original, translation: translated).last)
    let matcher = WordMatcher(sentence, using: nil)
    for (word, source) in [("累积", "banked"), ("重置", "resets"), ("次数", "resets")] {
        let target = try #require(sentence.translated.first { $0.text == word })
        let match = try await matcher.match(for: target)
        #expect(match?.source == [(original as NSString).range(of: source)])
    }
    let daily = try #require(sentence.translated.last { $0.text == "重置" })
    #expect(try await matcher.match(for: daily) == nil)
}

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

@Test func inflectedWordsKeepExactOriginalRanges() {
    for (source, result, form, base) in [
        ("Los cambios se guardan automáticamente en la nube.", "更改会自动保存到云端。", "automáticamente", "automático"),
        ("Les enfants cherchent leur chat dans le jardin.", "孩子们在花园里找猫。", "cherchent", "chercher"),
        ("Hemos encontrado una forma más rápida.", "我们找到了一种更快的方法。", "encontrado", "encontrar"),
        ("Ich habe meine Schlüssel vergessen.", "我忘了带钥匙。", "habe", "haben")
    ] {
        let sentence = WordAlignment(source: source, translation: result)
        #expect(sentence.originalPhrase(base) == (source as NSString).range(of: form))
    }
}

@Test func alignmentRequiresEvidenceAndValidMarkerPositions() async throws {
    let pair = WordAlignment(source: "Open the TCP port.", translation: "打开 TCP 端口。")
    let matcher = WordMatcher(pair, using: nil)
    let literal = try #require(pair.translated.first { $0.text == "TCP" })
    let translated = try #require(pair.translated.first { $0.text == "端口" })
    #expect(try await matcher.match(for: literal)?.source == [(pair.source as NSString).range(of: "TCP")])
    #expect(try await matcher.match(for: translated) == nil)
    let marked = WordAlignment(source: "Use <b>bold</b> text.", translation: "使用粗体文字。")
    let guarded = WordMatcher(marked, using: LocalTranslator())
    #expect(try await guarded.boundaries(for: -1, reverse: false) == nil)
    #expect(try await guarded.boundaries(for: marked.translated.count, reverse: true) == nil)
    #expect(try await guarded.boundaries(for: 0, reverse: false, endFrom: marked.translated.count) == nil)
    #expect(try await guarded.boundaries(for: 0, reverse: true) == nil)
    #expect(try await guarded.boundaries(for: 0, reverse: false) == nil)
}

@Test func cancelledAlignmentDoesNotPoisonTheNextHover() async throws {
    let pair = WordAlignment(source: "Use HTTP.", translation: "使用 HTTP。")
    let matcher = WordMatcher(pair, using: nil)
    let word = try #require(pair.translated.last)
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await matcher.match(for: word)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(try await matcher.match(for: word)?.source == [(pair.source as NSString).range(of: "HTTP")])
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
        ("After the update, the dashboard no longer shows expired sessions.", "更新后，仪表盘不再显示已过期的会话。", ["仪表盘": "dashboard", "过期": "expired", "会话": "sessions"]),
        ("Drag the attachment from your inbox to the desktop.", "将附件从收件箱拖到桌面。", ["附件": "attachment", "收件箱": "inbox", "桌面": "desktop"]),
        ("設定を保存してから、アプリを再起動してください。", "请先保存设置，然后重启应用。", ["保存": "保存", "应用": "アプリ", "重启": "再起動"]),
        ("駅の窓口で切符を買いました。", "我在车站的售票窗口买了车票。", ["车站": "駅", "车票": "切符", "买": "買いました"]),
        ("검색 결과가 새 창에 표시됩니다.", "搜索结果会显示在新窗口中。", ["搜索": "검색", "结果": "결과가", "窗口": "창에"]),
        ("직원들이 도서관에서 책을 읽고 있습니다.", "员工们正在图书馆看书。", ["员工": "직원들이", "图书馆": "도서관에서", "看书": "책을 읽고 있습니다"]),
        ("Le navigateur bloque les fenêtres publicitaires.", "浏览器会拦截广告弹窗。", ["浏览器": "navigateur", "拦截": "bloque", "广告": "publicitaires"]),
        ("Elle a perdu son passeport dans le train.", "她在火车上弄丢了护照。", ["火车": "train", "护照": "passeport", "弄丢": "perdu"]),
        ("Der Server speichert keine Passwörter.", "服务器不保存密码。", ["服务器": "Server", "保存": "speichert", "密码": "Passwörter"]),
        ("Die Rechnung liegt auf dem Tisch neben dem Laptop.", "发票放在桌上的笔记本电脑旁边。", ["发票": "Rechnung", "桌上": "auf dem Tisch", "笔记本电脑": "Laptop"]),
        ("Los cambios se guardan automáticamente en la nube.", "更改会自动保存到云端。", ["更改": "cambios", "自动": "automáticamente", "云端": "nube"]),
        ("El tren llega a la estación a medianoche.", "火车午夜抵达车站。", ["火车": "tren", "抵达": "llega", "车站": "estación"]),
        ("My friend found a key. The key opened the gate.", "我的朋友找到了一把钥匙。钥匙打开了大门。", ["找到了": "found", "打开了": "opened"]),
        ("It is fast, modern, safe, and a joy to write.", "它运行速度快、现代、安全，而且写起来令人愉悦。", ["运行速度快": "fast", "写起来": "write"]),
        ("You can drag and drop files into this folder.", "你可以将文件拖放到这个文件夹中。", ["中": "into", "到": "into"]),
        ("The river flows quietly through the valley.", "河水静静地流过山谷。", ["河水": "river"]),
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
        let matchers = pairs.map { WordMatcher($0, using: model) }
        for (term, original) in targets {
            let span = (result as NSString).range(of: term)
            let expected = (source as NSString).range(of: original)
            try #require(span.location != NSNotFound && expected.location != NSNotFound)
            var covered = IndexSet()
            for (pair, matcher) in zip(pairs, matchers) {
                for word in pair.translated where NSIntersectionRange(span, word.range).length > 0 {
                    let ranges = try await matcher.match(for: word)?.source ?? []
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
    let ranges = try await WordMatcher(sentence, using: engine).match(for: word)?.source ?? []
    #expect(!ranges.contains(other.range))
    await engine.unload()
}

@Test(.enabled(if: Weights.installed)) func inlineCodeAndPossessiveInBrowserSentence() async throws {
    let source = "Added a start-up warning and a /status line when auto memory’s MEMORY.md is over its 200-line or 25KB load limit"
    let translation = "当自动记忆的 MEMORY.md 超过其 200 行或 25KB 加载限制时，增加了启动提示和 /status 行。"
    let sentence = WordAlignment(source: source, translation: translation)
    let engine = LocalTranslator()
    let matcher = WordMatcher(sentence, using: engine)
    let terms = ["当": "when", "自动": "auto", "记忆": "memory’s", "MEMORY.md": "MEMORY.md", "超过": "over",
                 "200": "200", "或": "or", "25KB": "25KB", "加载": "load", "限制": "limit", "时": "when",
                 "增加": "Added", "启动": "start", "提示": "warning", "和": "and", "status": "status",
                 "的": "memory’s", "其": "its", "了": "Added"]
    for (term, original) in terms {
        guard let word = sentence.translated.first(where: { $0.text == term }) else {
            Issue.record("缺少译词 \(term)")
            continue
        }
        let found = try await matcher.match(for: word)?.source ?? []
        let originalWord = try #require(sentence.originals.first { $0.text == original })
        #expect(found == [originalWord.range], "\(term)")
    }
    let rows = sentence.translated.filter { $0.text == "行" }
    try #require(rows.count == 2)
    for (word, options) in zip(rows, [NSString.CompareOptions.backwards, []]) {
        let found = try await matcher.match(for: word)?.source ?? []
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
        let matcher = WordMatcher(sentence, using: engine)
        for (term, original) in terms {
            let range = (result as NSString).range(of: term)
            let expected = (source as NSString).range(of: original, options: term == "端口" ? .backwards : [])
            let word = try #require(sentence.translated.first { $0.range == range })
            let found = try await matcher.match(for: word)?.source ?? []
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
    let matcher = WordMatcher(sentence, using: engine)
    let expected = ["提示": "notice", "终端": "terminal", "对话": "conversation", "恢复": "resume",
                    "桌面": "desktop", "应用": "app", "工作": "work"]
    try #require(sentence.originals.filter { $0.text == "terminal" }.count == 2)
    var count = 0
    var terminal = 0
    for word in sentence.translated {
        guard let original = expected[word.text] else { continue }
        let matches = try await matcher.match(for: word)?.source ?? []
        let ranges = sentence.originals.filter { $0.text == original }.map(\.range)
        if word.text == "终端" {
            #expect(matches == (terminal < 2 ? [ranges[terminal]] : ranges), "第 \(terminal + 1) 处终端")
            terminal += 1
        } else {
            #expect(matches == ranges, "\(word.text) · \(word.range.location)")
        }
        count += 1
    }
    #expect(count == 11 && terminal == 3)
    await engine.unload()
}
