import AppKit
import WebKit

@MainActor final class Fixture: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    let window = NSWindow(contentRect: CGRect(x: 180, y: 200, width: 540, height: 180),
                          styleMask: [.titled], backing: .buffered, defer: false)
    let source = "The ship is waiting for clearance to dock.\nThe port is open.\nWe can sail."

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "划译 · 取词测试"
        if CommandLine.arguments.contains("web") {
            let view = WKWebView(frame: window.contentView!.bounds)
            view.navigationDelegate = self
            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
            view.loadHTMLString("""
              <html><body style="font: 18px -apple-system">
              <p>The ship is waiting for clearance to dock.</p>
              <p>The <span id="word">port</span> is open.</p>
              <p>We can sail.</p>
              </body></html>
              """, baseURL: nil)
        } else {
            let view = NSTextView(frame: window.contentView!.bounds)
            view.font = .systemFont(ofSize: 17)
            view.string = source
            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
            let range = (source as NSString).range(of: "port")
            view.setSelectedRange(range)
            ready(view.firstRect(forCharacterRange: range, actualRange: nil))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { exit(1) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("""
            const word = document.getElementById("word");
            window.getSelection().selectAllChildren(word);
            const rect = word.getBoundingClientRect();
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
