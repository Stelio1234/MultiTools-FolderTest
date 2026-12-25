import SwiftUI
import WebKit

/// Shows a creator's full Modrinth page text, which mixes Markdown and HTML.
struct DescriptionView: View {
    let markdown: String
    @State private var height: CGFloat = 200
    var body: some View {
        DescriptionWeb(markdown: markdown, height: $height).frame(height: height)
    }
}

private struct DescriptionWeb: UIViewRepresentable {
    let markdown: String
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeUIView(context: Context) -> WKWebView {
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.userContentController.add(WeakHandler(context.coordinator), name: "height")
        let view = WKWebView(frame: .zero, configuration: setup)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.navigationDelegate = context.coordinator
        context.coordinator.markdown = markdown
        view.loadHTMLString(Self.page, baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var markdown = ""
        @Binding var height: CGFloat
        init(height: Binding<CGFloat>) { _height = height }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.callAsyncJavaScript("show(text)", arguments: ["text": markdown], in: nil, in: .page, completionHandler: nil)
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let value = message.body as? Double, value > 0, abs(height - value) > 1 { height = min(value, 30_000) }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated else {
                return action.request.url?.scheme == "about" ? .allow : .cancel
            }
            if let url = action.request.url, url.scheme == "https" { await UIApplication.shared.open(url) }
            return .cancel
        }
    }

    /// The web view keeps its handler alive, so this avoids holding on to the page.
    private final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?
        init(_ target: WKScriptMessageHandler) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }

    private static let page: String = {
        func script(_ name: String) -> String {
            Bundle.main.url(forResource: name, withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        }
        // The text is cleaned before it's shown, and the page can only load pictures.
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: data:; style-src 'unsafe-inline'; script-src 'nonce-moddock'">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <style>
        body{margin:0;background:transparent;color:#d5d9dd;font:16px/1.55 -apple-system,Arial,sans-serif;overflow-wrap:anywhere;-webkit-text-size-adjust:none}
        #text{overflow:hidden}h1,h2,h3,h4{color:#fff;line-height:1.25;margin:1.2em 0 .5em}h1{font-size:22px}h2{font-size:20px}h3,h4{font-size:17px}
        #text>:first-child{margin-top:0}a{color:#4caf50}img{max-width:100%;height:auto;border-radius:8px}
        pre,code{background:#2c2c2c;border-radius:4px;font-size:14px}code{padding:2px 5px}pre{padding:12px;overflow-x:auto}pre code{padding:0}
        table{display:block;overflow-x:auto;border-collapse:collapse}td,th{border:1px solid #2c3137;padding:8px}
        blockquote{margin:0;padding:8px 14px;background:#1e1e1e;border-radius:8px}hr{border:0;border-top:1px solid #2c3137}ul,ol{padding-left:22px}
        summary{min-height:32px;color:#fff}
        </style></head><body><div id="text"></div>
        <script nonce="moddock">\(script("marked.umd"))</script>
        <script nonce="moddock">\(script("purify.min"))</script>
        <script nonce="moddock">
        const box = document.getElementById('text');
        function show(text) {
          box.innerHTML = DOMPurify.sanitize(marked.parse(text), {FORBID_TAGS: ['style', 'form', 'input', 'button', 'iframe'], FORBID_ATTR: ['style']});
        }
        new ResizeObserver(() => window.webkit.messageHandlers.height.postMessage(box.getBoundingClientRect().height)).observe(box);
        </script></body></html>
        """
    }()
}
