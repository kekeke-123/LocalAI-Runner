import UIKit
import WebKit

/// 把模型写出来的 SVG / HTML 在本地渲染成 PNG。
/// 只用系统 WebKit，不联网、不加载远程资源。
enum ImageRender {

    static func wrap(source: String, width: Int, height: Int) -> String {
        let lower = source.lowercased()
        if lower.contains("<html") || lower.contains("<!doctype") {
            return source
        }

        let body: String
        if lower.contains("<svg") {
            body = source.replacingOccurrences(of: "<svg",
                                               with: "<svg preserveAspectRatio=\"xMidYMid meet\"",
                                               options: .caseInsensitive,
                                               range: source.range(of: "<svg", options: .caseInsensitive))
        } else {
            let escaped = source
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            body = "<pre style=\"font:13px -apple-system;color:#e8ecea;white-space:pre-wrap;padding:16px\">\(escaped)</pre>"
        }

        return """
        <!doctype html>
        <html><head><meta name="viewport" content="width=\(width), initial-scale=1">
        <style>
        html,body{margin:0;padding:0;width:100%;height:100%;background:transparent;overflow:hidden;}
        svg{display:block;width:100%;height:100%;}
        </style></head>
        <body>\(body)</body></html>
        """
    }

    /// 后台线程调用，内部切到主线程截图，同步等待结果
    static func snapshot(html: String, size: CGSize, timeout: TimeInterval = 9) -> UIImage? {
        var image: UIImage?
        let semaphore = DispatchSemaphore(value: 0)

        DispatchQueue.main.async {
            let configuration = WKWebViewConfiguration()
            configuration.defaultWebpagePreferences.allowsContentJavaScript = false
            let web = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
            web.isOpaque = false
            web.backgroundColor = .clear
            web.scrollView.isScrollEnabled = false
            web.scrollView.backgroundColor = .clear

            let session = SnapshotSession(web: web) { captured in
                image = captured
                semaphore.signal()
            }
            sessions.append(session)
            web.navigationDelegate = session
            web.loadHTMLString(html, baseURL: nil)

            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                session.capture()
            }
        }

        _ = semaphore.wait(timeout: .now() + timeout + 4)
        return image
    }

    private static var sessions: [SnapshotSession] = []

    fileprivate static func retire(_ session: SnapshotSession) {
        sessions.removeAll { $0 === session }
    }
}

private final class SnapshotSession: NSObject, WKNavigationDelegate {
    private let web: WKWebView
    private let completion: (UIImage?) -> Void
    private var done = false

    init(web: WKWebView, completion: @escaping (UIImage?) -> Void) {
        self.web = web
        self.completion = completion
        super.init()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // 给字体和布局一点时间
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
            self?.capture()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        capture()
    }

    func capture() {
        guard !done else { return }
        done = true
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(origin: .zero, size: web.bounds.size)
        web.takeSnapshot(with: configuration) { [weak self] image, _ in
            guard let self else { return }
            self.completion(image)
            ImageRender.retire(self)
        }
    }
}
