import AppKit
import SwiftUI
import WebKit

final class WebViewBridge: NSObject, ObservableObject {
    // 中文说明：bridge 只做两件事：
    // 1) 给 SwiftUI 持有 WKWebView 的引用，方便触发批量导入/切换净化模式。
    // 2) 把网页侧消息转发给上层（ContentView 决定怎么写入 SwiftData）。

    weak var webView: WKWebView?

    // 中文说明：净化模式不要依赖 window.__purelearn__ 是否已安装。
    // B站页面经常异步加载/替换 DOM，如果只调用一次 setCleanMode 很容易“没效果”。
    // 所以这里直接注入一段 JS：确保 <style> 存在 + 切换 html class。
    var cleanModeEnabled: Bool = true

    // 中文说明：用于 SwiftUI 做“加载遮罩”，避免净化样式注入前页面闪一下。
    @Published var isLoading: Bool = false
    @Published var isCleanApplied: Bool = false

    // 中文说明：如果注入失败（例如 DOM 尚不可写、head 不存在等），这里会抛出一个可观察的错误。
    // 上层可以选择自动降级到“原始页面模式”，避免卡在遮罩。
    @Published var cleanApplyFailure: String? = nil

    var onMessage: (([String: Any]) -> Void)?

    func setCleanMode(_ enabled: Bool) {
        cleanModeEnabled = enabled

        if !enabled {
            cleanApplyFailure = nil
        }

        let css = PureLearnScripts.css
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")

        // 关键：不依赖 __purelearn__，直接对 DOM 生效
        let js = """
            (function(enabled){
                try {
                    var doc = document;
                    if (enabled) {
                        var id = 'purelearn-style';
                        var el = doc.getElementById(id);
                        if (!el) {
                            el = doc.createElement('style');
                            el.id = id;
                            el.type = 'text/css';
                            el.appendChild(doc.createTextNode("\(css)"));
                            (doc.head || doc.documentElement).appendChild(el);
                        }
                    } else {
                        var el2 = doc.getElementById('purelearn-style');
                        if (el2 && el2.parentNode) { el2.parentNode.removeChild(el2); }
                    }
                } catch (e) {
                    // 静默：不影响播放
                }
            })(\(enabled ? "true" : "false"));
            """

        // 开启净化时：先注入，再检查 style 是否真的存在；失败则降级信号。
        // 关闭净化时：直接视为“可展示”。
        if enabled {
            isCleanApplied = false
            evaluate(js) { [weak self] error in
                guard let self else { return }
                if let error {
                    DispatchQueue.main.async {
                        self.cleanApplyFailure = "净化注入失败：\(error.localizedDescription)"
                        self.isCleanApplied = true
                    }
                    return
                }

                self.evaluate("!!document.getElementById('purelearn-style');") {
                    [weak self] verifyError in
                    guard let self else { return }
                    DispatchQueue.main.async {
                        if let verifyError {
                            self.cleanApplyFailure = "净化校验失败：\(verifyError.localizedDescription)"
                        }
                        self.isCleanApplied = true
                    }
                }
            }
        } else {
            isCleanApplied = true
            evaluate(js)
        }
    }

    func requestPages() {
        evaluate("window.__purelearn__ && window.__purelearn__.extractPages();")
    }

    func seek(to seconds: Double) {
        // 只在有 video 时生效；失败就静默，不影响播放。
        evaluate(
            "(function(){var v=document.querySelector('video'); if(v){v.currentTime=\(seconds);} })();"
        )
    }

    func getCurrentTime(completion: @escaping (Double) -> Void) {
        webView?.evaluateJavaScript(
            "(function(){var v=document.querySelector('video'); return v ? v.currentTime : 0; })();"
        ) {
            result, _ in
            let value: Double
            if let n = result as? Double {
                value = n
            } else if let n = result as? NSNumber {
                value = n.doubleValue
            } else {
                value = 0
            }
            DispatchQueue.main.async {
                completion(value)
            }
        }
    }

    func evaluate(_ js: String, completion: ((Error?) -> Void)? = nil) {
        webView?.evaluateJavaScript(js) { _, error in
            if let error {
                Log.web.debug("evaluateJavaScript error: \(String(describing: error))")
            }
            completion?(error)
        }
    }
}

struct PlayerWebView: NSViewRepresentable {
    let url: URL?
    let cleanModeEnabled: Bool
    let bridge: WebViewBridge

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()

        // 中文说明：强制桌面模式，避免落到移动端/内置浏览器降级页。
        config.defaultWebpagePreferences.preferredContentMode = .desktop

        let userContent = WKUserContentController()
        userContent.add(context.coordinator, name: "purelearn")

        // 注入 CSS（通过 style 标签）+ 注入 JS
        // 关键点：CSS 只在 html.purelearn-clean 下生效；开关靠 JS 切 class。
        let css = PureLearnScripts.css
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")

        let js = PureLearnScripts.injectedJS
            .replacingOccurrences(of: "__PURELEARN_CSS__", with: css)

        // 关键：尽量早注入，便于抢先绑定 ended 监听（实现“播完暂停”拦截自动切集）。
        let script = WKUserScript(
            source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        userContent.addUserScript(script)

        config.userContentController = userContent

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator

        // 中文说明：B站偶尔会对“内置浏览器/奇怪UA”弹出“升级浏览器”的提示。
        // 这里显式指定一个现代 Safari UA，提升兼容性。
        // 备注：Safari 的 UA 里通常仍写 Intel，这是正常现象。
        webView.customUserAgent =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

        // 中文说明：开启可被 Safari Web Inspector 调试。
        // 你可以在 Safari 打开 Develop 菜单后，选择本 App 的页面进行检查。
        webView.isInspectable = true

        // 中文说明：右键“检查”——这里用 AppKit 的 context menu 实现，兼容性更好。
        // 备注：这会替换默认右键菜单；对 MVP 来说足够。
        let menu = NSMenu(title: "")
        let inspect = NSMenuItem(
            title: "检查（Safari Web Inspector）", action: #selector(Coordinator.showInspectorHelp),
            keyEquivalent: "")
        inspect.target = context.coordinator
        menu.addItem(inspect)
        webView.menu = menu

        bridge.webView = webView

        // 初始净化模式（即使脚本还没安装也能生效）
        bridge.cleanModeEnabled = cleanModeEnabled

        // 首次应用净化模式
        DispatchQueue.main.async {
            bridge.setCleanMode(cleanModeEnabled)
        }

        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        // 切换净化模式
        DispatchQueue.main.async {
            bridge.setCleanMode(cleanModeEnabled)
        }

        // 加载选中条目
        guard let url else { return }
        if nsView.url != url {
            Log.web.info("load url: \(url.absoluteString, privacy: .public)")
            nsView.load(URLRequest(url: url))
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(bridge: bridge)
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        private let bridge: WebViewBridge

        init(bridge: WebViewBridge) {
            self.bridge = bridge
        }

        @objc func showInspectorHelp() {
            // 关键 debug：把“怎么检查”说清楚，比到处加日志更有用。
            let alert = NSAlert()
            alert.messageText = "如何检查网页（Web Inspector）"
            alert.informativeText =
                "1) 打开 Safari → 设置/偏好设置 → 高级 → 勾选“在菜单栏中显示‘开发’菜单”。\n2) 回到 Safari 菜单栏：开发 → PureLearnBilibili → 选择当前页面。\n3) 即可像调试网页一样查看 Console/Network/DOM。"
            alert.addButton(withTitle: "知道了")
            alert.runModal()
        }

        func userContentController(
            _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
        ) {
            guard message.name == "purelearn" else { return }
            guard let body = message.body as? [String: Any] else {
                Log.web.debug("message body is not dict")
                return
            }
            bridge.onMessage?(body)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Log.web.debug("didFinish navigation")

            // 中文说明：页面加载完成后再补一次净化（应对 SPA/异步渲染）。
            bridge.setCleanMode(bridge.cleanModeEnabled)

            // 让遮罩稍微延迟消失，减少“刚加载完成立刻跳布局”的观感。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.bridge.isLoading = false
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!)
        {
            bridge.isLoading = true
            bridge.isCleanApplied = bridge.cleanModeEnabled ? false : true
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }

            // 只拦截主 frame 的跳转，子资源不在这里走。
            guard navigationAction.targetFrame?.isMainFrame ?? false else {
                decisionHandler(.allow)
                return
            }

            // 允许：B站主站/登录域名/静态资源域名。
            let host = (url.host ?? "").lowercased()
            let isAllowedHost = host.hasSuffix("bilibili.com") || host.hasSuffix("hdslb.com")

            // 允许非 http(s) 的内部 scheme（例如 about:blank）。
            let scheme = (url.scheme ?? "").lowercased()
            let isHTTP = scheme == "http" || scheme == "https"
            if !isHTTP {
                decisionHandler(.allow)
                return
            }

            if isAllowedHost {
                decisionHandler(.allow)
            } else {
                Log.web.info("blocked external nav: \(url.absoluteString, privacy: .public)")
                decisionHandler(.cancel)
            }
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            // 拦截 target=_blank 等新窗口：直接在当前 webView 打开（或取消）。
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                Log.web.debug("intercept new window: \(url.absoluteString, privacy: .public)")
                webView.load(URLRequest(url: url))
            }
            return nil
        }
    }
}
