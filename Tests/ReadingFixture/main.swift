import AppKit
import WebKit

@MainActor final class PaintedMessage: NSView {
    let text = "Meet me tomorrow" as NSString
    let font = NSFont.systemFont(ofSize: 16)
    var highlight: CGRect {
        let size = text.size(withAttributes: [.font: font])
        return CGRect(x: 162, y: 74, width: ceil(size.width), height: 22)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        NSColor.systemGreen.withAlphaComponent(0.35).setFill()
        NSBezierPath(roundedRect: highlight.insetBy(dx: -12, dy: -9), xRadius: 7, yRadius: 7).fill()
        NSColor.systemTeal.withAlphaComponent(0.38).setFill()
        highlight.fill()
        text.draw(at: CGPoint(x: highlight.minX, y: highlight.minY + 1), withAttributes: [.font: font, .foregroundColor: NSColor.black])
    }
}

@MainActor final class Fixture: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    let mode = CommandLine.arguments.dropFirst().first ?? "native"
    let window = NSWindow(contentRect: CGRect(x: 180, y: 200, width: 540, height: 180),
                          styleMask: [.titled], backing: .buffered, defer: false)
    let sentence = " The ship left port before the server opened port 443."

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "划译 · 取词测试"
        if mode == "painted" || mode == "privateWindow" {
            if mode == "privateWindow" { window.sharingType = .none }
            let view = PaintedMessage(frame: window.contentView!.bounds)
            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            ready(window.convertToScreen(view.convert(view.highlight, to: nil)))
        } else if mode == "web" || mode.hasSuffix("Web") {
            let view = WKWebView(frame: window.contentView!.bounds)
            view.navigationDelegate = self
            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
            if mode == "chineseWeb" {
                view.loadHTMLString("""
                  <html><body style="font: 18px -apple-system">
                  <p>最近一批榜单已过期</p><p>可<span id="word">先查看最新披露与机</span>会。</p>
                  </body></html>
                  """, baseURL: nil)
                return
            }
            if mode == "pathWeb" {
                view.loadHTMLString("""
                  <html><body style="font: 16px -apple-system">
                  <p>清理确认</p>
                  <p>已清理临时目录（<code>/Users/reader/workspace/api-asset-redesign</code>、
                  <code id="word">/Users/reader/workspace/web-asset-redesign</code>）。</p>
                  </body></html>
                  """, baseURL: nil)
                return
            }
            if mode == "wrappedWeb" {
                view.loadHTMLString("""
                  <html><body style="font: 16px -apple-system">
                  <p id="word">We'd like to give users <b>banked</b> resets instead of daily ones. It should be possible to spend time with family without using all of the available tokens before the next reset.</p>
                  <p>872 replies</p></body></html>
                  """, baseURL: nil)
                return
            }
            view.loadHTMLString("""
              <html><body style="font: 18px -apple-system">
              <p>The ship is waiting for clearance to dock.</p>
              \(mode.hasPrefix("sentence") ? #"<p id="word"> The ship left <b>port</b> before the server opened <code>port</code> 443.</p>"# : #"<p>The <span id="word">port</span> is open.</p>"#)
              <p>We can sail.</p>
              </body></html>
              """, baseURL: nil)
        } else {
            let view = NSTextView(frame: window.contentView!.bounds)
            view.font = .systemFont(ofSize: 17)
            let selected = mode == "sentence" ? sentence : "port"
            view.string = mode == "sentence" ? "🛳️\n" + sentence : "The ship is waiting for clearance to dock.\nThe port is open.\nWe can sail."
            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
            let range = (view.string as NSString).range(of: selected)
            if mode == "delayed" {
                view.setSelectedRange(NSRange(location: range.location, length: 0))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                    view.setSelectedRange(range)
                }
            } else {
                view.setSelectedRange(range)
            }
            if mode == "deselected" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    view.setSelectedRange(NSRange(location: range.location, length: 0))
                }
            }
            ready(view.firstRect(forCharacterRange: range, actualRange: nil))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { exit(1) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let delay = mode == "lateWeb" ? 240 : 90
        webView.evaluateJavaScript("""
            const word = document.getElementById("word");
            const selection = window.getSelection();
            if (\(mode == "partialWeb")) selection.setBaseAndExtent(word.firstChild, 0, word.firstChild, 2);
            if (\(mode == "web" || mode == "clearedWeb")) selection.selectAllChildren(word);
            if (\(mode == "clearedWeb")) setTimeout(() => selection.removeAllRanges(), \(delay));
            else if (\(mode == "sentenceReverseWeb")) selection.setBaseAndExtent(word.lastChild, word.lastChild.length, word.firstChild, 1);
            else if (\(mode == "pathWeb")) {
                const path = word.firstChild;
                selection.setBaseAndExtent(path, path.data.lastIndexOf('-') + 1, path, path.length);
            } else if (\(mode != "web")) setTimeout(() => selection.selectAllChildren(word), \(delay));
            const rect = (\(mode == "pathWeb") ? selection.getRangeAt(0) : word.querySelector('b') || word).getBoundingClientRect();
            [rect.x,rect.y,rect.width,rect.height];
            """) { values, _ in
                guard let values = values as? [Double] else { exit(1) }
                let rect = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
                self.ready(self.window.convertToScreen(webView.convert(rect, to: nil)))
            }
    }

    func ready(_ rect: CGRect) {
        let point = CGPoint(x: rect.midX, y: NSScreen.screens[0].frame.maxY - rect.midY)
        FileHandle.standardOutput.write(try! JSONEncoder().encode(point))
        try? FileHandle.standardOutput.close()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Fixture()
app.delegate = delegate
app.run()
