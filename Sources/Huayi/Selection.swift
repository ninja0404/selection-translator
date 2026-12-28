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
        self.before = Self.nearby(before + selection[..<start], reverse: true)
        self.after = Self.nearby(selection[end...] + after, reverse: false)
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

    static func isSensitive(_ text: String) -> Bool {
        text.range(of: #"(?i)(?:sk-(?:or-v1-)?[a-z0-9_-]{14,}|(?:gh[pousr]_|github_pat_|AKIA|xox[baprs]-)[a-z0-9_-]{12,}|-----BEGIN .{0,20}PRIVATE KEY|(?:password|passwd|secret|token|api[_ -]?key|密码|验证码)\s*["']?\s*[:=：]|bearer\s+[a-z0-9._-]{8,}|\b[a-z0-9+/_-]{40,}={0,2}\b)"#, options: .regularExpression) != nil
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
