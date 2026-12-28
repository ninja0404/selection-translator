import Foundation

struct Passage: Hashable, Codable, Sendable {
    let before: String
    let selection: String
    let after: String

    var hasContext: Bool { !before.isEmpty || !after.isEmpty }
    var marked: String { before + "【" + selection + "】" + after }

    init(_ selection: String, before: String = "", after: String = "") {
        let start = selection.firstIndex(where: { !$0.isWhitespace }) ?? selection.endIndex
        let end = selection.lastIndex(where: { !$0.isWhitespace }).map { selection.index(after: $0) } ?? start
        self.selection = String(selection[start..<end])
        let left = Self.nearby(before + selection[..<start], reverse: true)
        let right = Self.nearby(selection[end...] + after, reverse: false)
        (self.before, self.after) = Self.context(for: self.selection, before: left, after: right)
    }

    init?(unique selection: String, in line: String) {
        guard !selection.isEmpty, let range = line.range(of: selection),
              line.range(of: selection, options: .backwards) == range else { return nil }
        self.init(text: line, range: NSRange(range, in: line))
    }

    init?(text: String, range: NSRange) {
        guard range.length > 0, let range = Range(range, in: text) else { return nil }
        self.init(String(text[range]), before: String(text[..<range.lowerBound]), after: String(text[range.upperBound...]))
    }

    private static func context(for word: String, before: String, after: String) -> (String, String) {
        guard before.contains("/") || after.contains("/"), word.wholeMatch(of: #/\p{L}+/#) != nil else {
            return (before, after)
        }
        let text = before + word + after
        let selection = NSRange(location: before.utf16.count, length: word.utf16.count)
        guard let target = Range(selection, in: text), !TextPolicy.hasCredential(text) else { return (before, after) }

        // A path can resemble a long key. Only detach a complete word, never a fragment of an opaque token.
        let path = #/(?:~|\.\.?)?(?:/[A-Za-z][A-Za-z0-9._-]{0,31}){2,}/?/#
        let paths = text.matches(of: #/[A-Za-z0-9+/_=.~:@?%-]+/#).compactMap { token -> Range<String.Index>? in
            guard token.0.wholeMatch(of: path) != nil else { return nil }
            if token.range.overlaps(target), !token.0.matches(of: #/[a-zA-Z0-9]+/#).contains(where: { $0.range == target }) {
                return nil
            }
            return token.range
        }
        guard !paths.isEmpty else { return (before, after) }

        func clean(_ part: Substring) -> String {
            var rest = part
            var result = ""
            for path in paths {
                let overlap = path.clamped(to: rest.startIndex..<rest.endIndex)
                if overlap.isEmpty { continue }
                result += rest[..<overlap.lowerBound]
                rest = rest[overlap.upperBound...]
            }
            return result + rest
        }
        return (clean(text[..<target.lowerBound]), clean(text[target.upperBound...]))
    }

    private static func nearby(_ value: String, reverse: Bool) -> String {
        let normalized = value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        let lines = normalized.components(separatedBy: "\n")
        var fragments = [String]()
        for (index, part) in (reverse ? Array(lines.reversed()) : lines).enumerated() {
            if index > 0 && part.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if index > 0 && TextPolicy.isSensitive(part) { break }
            fragments.append(part)
            if fragments.count == 2 { break }
        }
        if reverse { return String(fragments.reversed().joined(separator: "\n").suffix(600)) }
        return String(fragments.joined(separator: "\n").prefix(600))
    }
}

enum TextPolicy {
    static let protectedApps = [
        "com.1password.", "com.agilebits.", "com.bitwarden.", "com.apple.passwords", "com.apple.keychainaccess",
        "com.dashlane.", "org.keepassxc.", "com.lastpass."
    ]
    static let manualApps = [
        "com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.", "com.github.wez.wezterm"
    ]

    fileprivate static func hasCredential(_ text: String) -> Bool {
        text.range(of: #"(?i)(?:sk-(?:or-v1-)?[a-z0-9_-]{14,}|(?:gh[pousr]_|github_pat_|AKIA|xox[baprs]-)[a-z0-9_-]{12,}|-----BEGIN .{0,20}PRIVATE KEY|(?:password|passwd|secret|token|api[_ -]?key|密码|验证码)\s*["']?\s*[:=：]|bearer\s+[a-z0-9._-]{8,})"#, options: .regularExpression) != nil
    }

    static func isSensitive(_ text: String) -> Bool {
        hasCredential(text) || text.range(of: #"(?i)\b[a-z0-9+/_-]{40,}={0,2}\b"#, options: .regularExpression) != nil
    }

    static func accepts(_ passage: Passage, manual: Bool) -> Bool {
        let text = passage.selection
        guard !text.isEmpty, text.utf16.count <= 1800, !isSensitive(text),
              !isSensitive(passage.before + text + passage.after),
              !text.contains("\u{0}"), !text.contains("<｜hy_") else { return false }
        if manual { return true }
        guard text.rangeOfCharacter(from: .letters) != nil else { return false }
        if text.range(of: #"(?i)^(?:https?://|www\.|file:|(?:~|\.\.?)?/)\S+$|^\S+@\S+\.\S+$|^[a-z0-9]*_[a-z0-9_]+$"#, options: .regularExpression) != nil { return false }
        if text.range(of: #"^[a-z]+[A-Z][A-Za-z0-9]*$"#, options: .regularExpression) != nil { return false }
        // Script extensions include punctuation shared by Chinese and Japanese, such as 。 and 、.
        guard text.contains(#/\p{sc=Han}/#) else { return true }
        if text.contains(#/[\p{sc=Hiragana}\p{sc=Katakana}\p{sc=Hangul}]/#) { return true }
        let otherWords = text.matches(of: #/[\p{L}--\p{sc=Han}]+/#).count
        if otherWords > 0 { return otherWords > text.matches(of: #/\p{sc=Han}/#).count }
        guard text.count < 12 else { return false }
        return passage.before.contains(#/[\p{sc=Hiragana}\p{sc=Katakana}][\p{Zs}\p{Ps}\p{Pi}]*\z/#) ||
            passage.after.contains(#/\A[\p{Zs}\p{Pe}\p{Pf}]*[\p{sc=Hiragana}\p{sc=Katakana}]/#)
    }
}

struct TranslationError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
