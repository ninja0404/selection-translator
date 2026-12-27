import Foundation

struct TranslationTerm: Equatable {
    let source: String
    let parts: [String]
    private let range: NSRange
    private let wording: String
    var target: String { parts.joined() }

    private static let allowances = [
        "reset": "重置机会", "resets": "重置次数", "credits": "额度", "points": "积分",
        "requests": "请求次数", "attempts": "尝试次数",
        "messages": "消息额度", "uses": "使用次数"
    ]
    private static let recipients = [
        "me": "我", "us": "我们", "you": "你", "them": "他们", "users": "用户", "players": "玩家", "customers": "客户"
    ]

    static func guide(_ selection: String, with terms: [Self]) -> (text: String, glossary: String) {
        guard !terms.isEmpty else { return (selection, "") }
        let text = NSMutableString(string: selection)
        // Only expand the matched occurrences. A global hint for a homonym can change unrelated words.
        for term in terms.sorted(by: { $0.range.location > $1.range.location }) where term.wording != term.source {
            text.replaceCharacters(in: term.range, with: term.wording)
        }
        var lines = [String]()
        for term in terms {
            let line = "\(term.wording) 翻译成 \(term.target)\n"
            if !lines.contains(line) { lines.append(line) }
        }
        return (text as String, "参考下面的翻译：\n" + lines.joined())
    }

    static func selected(in input: Passage) -> [Self] {
        let selected = input.selection.lowercased()
        guard selected.contains("bank") || selected.contains("token") ||
              (allowances[selected] != nil && input.before.localizedCaseInsensitiveContains("banked")) else { return [] }
        let text = input.before + input.selection + input.after
        let range = NSRange(location: input.before.utf16.count, length: input.selection.utf16.count)
        var terms = [Self]()
        @discardableResult func include(_ original: Substring, _ parts: String..., as wording: String? = nil) -> Bool {
            let span = NSRange(original.startIndex..<original.endIndex, in: text)
            guard NSIntersectionRange(span, range) == span else { return false }
            let local = NSRange(location: span.location - range.location, length: span.length)
            guard !terms.contains(where: { NSIntersectionRange($0.range, local).length > 0 }) else { return false }
            terms.append(Self(source: String(original), parts: parts, range: local, wording: wording ?? String(original)))
            return true
        }

        let modelTokens = isModelUsage(input.selection) ?? isModelUsage(text) ?? false
        func allowance(_ noun: Substring) -> String? {
            let key = noun.lowercased()
            return key == "tokens" && modelTokens ? "token" : allowances[key]
        }

        for match in text.matches(of: #/(?i)\b(bank|banked|banking)\s+((?:(?:the|my|your|our|their|these|those|all|unused|remaining|extra|leftover|spare|\d+)\s+){0,3})([a-z]+)\b(?!\s+tokens?\b)/#) {
            guard let resource = allowance(match.3) else { continue }
            let prefix = text[..<match.range.lowerBound]
            let verb = match.1.lowercased()
            let offer = prefix.firstMatch(of: #/(?i)\b((?:give|gives|giving|gave|given)\s+([a-z]+))\s+$/#)
            let active = prefix.contains(#/(?i)\b(?:we|they|i|you|he|she|to|can|could|will|should|must)\s+$/#)
            if !match.2.isEmpty || (offer == nil && active) {
                let action = switch verb {
                case "banking": "accumulating"
                case "banked": "saved up"
                default: "accumulate"
                }
                include(match.1, verb == "banked" ? "攒下" : "累积", as: action)
                continue
            }
            guard verb == "banked" else { continue }
            let saved = prefix.contains(#/(?i)\b(?:my|your|their|our|his|her|those|these|\d+)\s+$/#)
            let modifier = saved ? "已累积的" : "可累积的"
            let noun = saved && match.3.lowercased() == "resets" ? "重置机会" : resource
            let wording = saved ? "saved-up" : "rollover"
            if !include(match.0, modifier, noun, as: "\(wording) \(match.3)") {
                include(match.1, modifier, as: wording)
                include(match.3, noun)
            } else if let offer, let recipient = recipients[offer.2.lowercased()] {
                include(offer.1, "为\(recipient)提供")
            }
        }
        for match in text.matches(of: #/(?i)\b([a-z]+)\s+(?:(?:can|could|may|will|must|should)\s+)?(?:be|been|are|were|is|was)\s+(banked)\b/#) {
            if allowance(match.1) != nil { include(match.2, "累积", as: "saved up") }
        }
        if modelTokens {
            for match in text.matches(of: #/(?i)\btokens?\b/#) { include(match.0, "token") }
        }
        return terms
    }

    private static func isModelUsage(_ text: String) -> Bool? {
        if text.contains(#/(?i)\b(?:crypto|blockchain|wallets?|on-chain|NFTs?|ERC[- ]?20|Ethereum|Solana|staking|airdrops?|OAuth|(?:access|refresh|auth|authentication|reset|security|session)\s+tokens?)\b/#) { return false }
        if text.contains(#/(?i)\b(?:LLMs?|GPT|AI|language models?|context window|token (?:usage|limits?|budget)|banked\s+(?:resets?|requests|messages))\b/#) { return true }
        return nil
    }
}
