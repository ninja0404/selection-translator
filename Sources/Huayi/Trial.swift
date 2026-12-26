import SwiftUI

enum Example: String, CaseIterable {
    case server = "网络"
    case harbor = "航运"
    case japanese = "日语"

    var text: String {
        switch self {
        case .server: "The port is open.\nThe server is accepting TCP connections on 8080."
        case .harbor: "The ship is waiting for clearance to dock.\nThe port is open."
        case .japanese: "このアプリは頻繁に落ちる。\nアップデートしてから起動できない。"
        }
    }

    var range: NSRange { (text as NSString).range(of: self == .japanese ? "落ちる" : "port") }
}

struct Trial: NSViewRepresentable {
    let example: Example
    let onTranslate: (Passage, CGRect) -> Void

    final class ReadingView: NSTextView {
        var target = NSRange()
        var translate: ((Passage, CGRect) -> Void)?

        override func mouseDown(with event: NSEvent) {
            super.mouseDown(with: event)
            var selected = selectedRange()
            if selected.length == 0, NSLocationInRange(selected.location, target) {
                selected = target
                setSelectedRange(selected)
            }
            guard let input = Passage(text: string, range: selected) else { return }
            translate?(input, firstRect(forCharacterRange: selected, actualRange: nil))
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
        return view
    }

    func updateNSView(_ view: ReadingView, context: Context) {
        view.translate = onTranslate
        guard view.string != example.text else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        paragraph.paragraphSpacing = 6
        let content = NSMutableAttributedString(string: example.text, attributes: [
            .font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
        ])
        content.addAttributes([.foregroundColor: NSColor.controlAccentColor,
                               .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                               .underlineStyle: NSUnderlineStyle.single.rawValue], range: example.range)
        view.target = example.range
        view.textStorage?.setAttributedString(content)
    }
}
