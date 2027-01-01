import Cocoa
import WebKit

@MainActor
final class Player: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let home = URL(string: Bundle.main.object(forInfoDictionaryKey: "KikotoURL") as! String)!
    let checking = CommandLine.arguments.contains("--check")
    var window: NSWindow!
    var web: WKWebView!
    var retry: NSView?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1150, height: 780),
                          styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Kikoto"
        window.minSize = NSSize(width: 420, height: 430)
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.center()
        if !checking { window.setFrameAutosaveName("KikotoPlayer") }
        let bar = NSMenu()
        func menu(_ name: String, _ items: [(String, String, String)]) {
            let menu = NSMenu(title: name)
            bar.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = menu
            for (label, action, key) in items {
                let item = menu.addItem(withTitle: label, action: NSSelectorFromString(action), keyEquivalent: key)
                if responds(to: item.action) { item.target = self }
            }
        }
        menu("Kikoto", [("Kikotoを隠す","hide:","h"),("Kikotoを終了","terminate:","q")])
        menu("編集", [("取り消す","undo:","z"),("やり直す","redo:","Z"),("カット","cut:","x"),("コピー","copy:","c"),("ペースト","paste:","v"),("すべてを選択","selectAll:","a")])
        menu("表示", [("ライブラリに戻る","library","l"),("戻る","previous","["),("進む","nextPage","]"),("再読み込み","reloadPage","r"),("拡大","larger","+"),("縮小","smaller","-"),("実際のサイズ","actual","0"),("ブラウザで開く","browser","b")])
        menu("ウインドウ", [("最小化","performMiniaturize:","m"),("閉じる","performClose:","w")])
        NSApp.mainMenu = bar
        if !checking {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now()+25) { exit(2) }
        }
        library()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    @objc func previous() { web.goBack() }
    @objc func nextPage() { web.goForward() }
    @objc func larger() { web.pageZoom = min(2, web.pageZoom+0.1) }
    @objc func smaller() { web.pageZoom = max(0.6, web.pageZoom-0.1) }
    @objc func actual() { web.pageZoom = 1 }
    @objc func browser() { NSWorkspace.shared.open(web.url ?? home) }
    @objc func library() {
        retry?.removeFromSuperview()
        retry = nil
        web.load(URLRequest(url: home))
    }
    @objc func reloadPage() {
        if retry != nil || web.url == nil { library() } else { web.reloadFromOrigin() }
    }
    func failed(_ error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        if checking { print("Load error", (error as NSError).code); exit(3) }
        guard retry == nil else { return }
        let stack = NSStackView(views: [
            NSTextField(labelWithString: "NASに接続できません。Tailscaleの接続を確認してください。"),
            NSButton(title: "再接続", target: self, action: #selector(library))
        ])
        stack.orientation = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        web.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: web.centerXAnchor), stack.centerYAnchor.constraint(equalTo: web.centerYAnchor)])
        retry = stack
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { reloadPage() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if checking { checkPage() }
    }
    func checkPage() {
        web.evaluateJavaScript("document.querySelector('#root')?.innerText.length > 5 && !!document.querySelector('#root input, #root button')") { value, _ in
            if value as? Bool == true { print("Kikoto UI ready"); exit(0) }
            DispatchQueue.main.asyncAfter(deadline: .now()+0.5) { self.checkPage() }
        }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        let local = url.scheme == home.scheme && url.host == home.host && url.port == home.port
        if action.shouldPerformDownload && (local || url.scheme == "blob") { decisionHandler(.download); return }
        if local {
            if action.targetFrame == nil { web.load(action.request); decisionHandler(.cancel) }
            else { decisionHandler(.allow) }
        } else {
            if action.navigationType == .linkActivated && ["http","https"].contains(url.scheme) { NSWorkspace.shared.open(url) }
            decisionHandler(.cancel)
        }
    }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let attachment = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true
        decisionHandler(attachment || !response.canShowMIMEType ? .download : .allow)
    }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (suggestedFilename as NSString).lastPathComponent
        panel.beginSheetModal(for: window) { result in completionHandler(result == .OK ? panel.url : nil) }
    }
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.beginSheetModal(for: window) { result in completionHandler(result == .OK ? panel.urls : nil) }
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let dialog = NSAlert()
        dialog.messageText = message
        dialog.addButton(withTitle: "OK")
        dialog.addButton(withTitle: "キャンセル")
        dialog.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
    }
}
MainActor.assumeIsolated {
let app = NSApplication.shared
let player = Player()
app.setActivationPolicy(player.checking ? .accessory : .regular)
app.delegate = player
app.run()
}
