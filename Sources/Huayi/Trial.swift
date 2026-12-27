import SwiftUI

enum Example: String, CaseIterable {
    case harbor = "航运"
    case server = "网络"
    case japanese = "日语"

    var text: String {
        switch self {
        case .server: "The port is open.\nThe server accepts TCP connections."
        case .harbor: "The port is open.\nThe ship is waiting for clearance to dock."
        case .japanese: "このアプリは頻繁に落ちる。\nアップデートしてから起動できない。"
        }
    }

    var range: NSRange { (text as NSString).range(of: self == .japanese ? "落ちる" : "port") }

    var accent: NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            switch self {
            case .harbor: return dark ? .systemMint : NSColor(srgbRed: 0, green: 0.42, blue: 0.45, alpha: 1)
            case .server: return dark ? .systemCyan : NSColor(srgbRed: 0.16, green: 0.32, blue: 0.75, alpha: 1)
            case .japanese: return dark ? NSColor(srgbRed: 1, green: 0.59, blue: 0.66, alpha: 1) : NSColor(srgbRed: 0.69, green: 0.15, blue: 0.28, alpha: 1)
            }
        }
    }
}

struct Trial: NSViewRepresentable {
    let example: Example
    let onTranslate: (Passage, CGRect, SourceLocator?) -> Void

    final class ReadingView: NSTextView {
        var target = NSRange()
        var translate: ((Passage, CGRect, SourceLocator?) -> Void)?

        override func mouseDown(with event: NSEvent) {
            super.mouseDown(with: event)
            let selected = selectedRange()
            if selected.length != 0 { translateRange(selected) }
            else if let point = window?.convertPoint(toScreen: event.locationInWindow),
                    firstRect(forCharacterRange: target, actualRange: nil).contains(point) { translateRange(target) }
        }

        override func keyDown(with event: NSEvent) {
            guard event.charactersIgnoringModifiers == "\r" else { super.keyDown(with: event); return }
            let selected = selectedRange()
            translateRange(selected.length == 0 ? target : selected)
        }

        override func accessibilityPerformPress() -> Bool {
            translateRange(target)
            return true
        }

        private func translateRange(_ selected: NSRange) {
            guard let input = Passage(text: string, range: selected), !input.selection.isEmpty else { return }
            let start = (string as NSString).range(of: input.selection, range: selected).location
            setSelectedRange(selected)
            translate?(input, firstRect(forCharacterRange: selected, actualRange: nil)) { [weak self] word in
                guard let self, window?.isVisible == true, selectedRange() == selected,
                      Passage(text: string, range: selected) == input else { return nil }
                return firstRect(forCharacterRange: NSRange(location: start + word.location, length: word.length), actualRange: nil)
            }
        }
    }

    func makeNSView(context: Context) -> ReadingView {
        let view = ReadingView()
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.isRichText = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
        view.setAccessibilityLabel("试读文本")
        view.setAccessibilityHelp("选中文字后按回车翻译，未选中时翻译划线词。")
        return view
    }

    func updateNSView(_ view: ReadingView, context: Context) {
        view.translate = onTranslate
        guard view.string != example.text else { return }
        let first = (example.text as NSString).range(of: "\n").location
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacing = 7
        let base = NSFont.systemFont(ofSize: example == .japanese ? 21 : 25, weight: .semibold)
        var headline = base
        if example != .japanese, let descriptor = base.fontDescriptor.withDesign(.serif),
           let serif = NSFont(descriptor: descriptor, size: base.pointSize) { headline = serif }
        let supporting = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .white.withAlphaComponent(0.82) : .black.withAlphaComponent(0.76)
        }
        let content = NSMutableAttributedString(string: example.text, attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: supporting,
            .paragraphStyle: paragraph
        ])
        content.addAttributes([.font: headline, .foregroundColor: NSColor.labelColor], range: NSRange(location: 0, length: first))
        content.addAttributes([.foregroundColor: example.accent, .cursor: NSCursor.pointingHand,
                               .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: example.accent],
                              range: example.range)
        view.target = example.range
        view.textStorage?.setAttributedString(content)
        view.setSelectedRange(NSRange(location: 0, length: 0))
    }
}
