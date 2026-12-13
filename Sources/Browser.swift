import SwiftUI
import WebKit
import UniformTypeIdentifiers

struct Service: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var address: String
    var symbol = "globe"
    var hue = 0.64
    var zoom = 1.0
    var url: URL { URL(string: address)! }
    static func parse(_ text: String) -> URL? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !raw.hasPrefix("//"),
              let u = URL(string: raw.contains("://") ? raw : "https://" + raw),
              ["https","http"].contains(u.scheme?.lowercased() ?? ""),
              let host = u.host, !host.isEmpty, !host.contains("%"), u.user == nil, u.password == nil
        else { return nil }
        return u
    }
}

@MainActor class Browser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    var home: URL
    @Published private(set) var messages = 0
    var onMessages: ((Int, Bool) -> Void)?
    private var hasBaseline = false
    func setMessages(_ value: Int) {
        let newMessage = hasBaseline && value > messages
        hasBaseline = true
        guard messages != value else { return }
        messages = value
        onMessages?(value,newMessage)
    }
    func resetMessages() {
        setMessages(0)
        hasBaseline = false
    }
    @Published var icons = [URL]()
    let view: ImageWebView
    @Published var error: String?
    @Published var host = ""
    @Published var count = ""
    @Published var loading = false
    private var observers = [NSKeyValueObservation]()
    private var pendingTarget: WKWebView?
    private var downloads = [WKDownload]()
    private var imageDownloads = [ObjectIdentifier:(temp:URL,name:String)]()
    static func isImageDownload(_ response:URLResponse, name:String) -> Bool {
        let mime = response.mimeType?.lowercased()
        let ext = (name as NSString).pathExtension
        let type = mime.flatMap { UTType(mimeType:$0) } ?? UTType(filenameExtension:ext)
        if mime == "application/octet-stream" || mime == nil {
            return UTType(filenameExtension:ext)?.conforms(to:.image) == true
        }
        return type?.conforms(to:.image) == true || mime?.hasPrefix("image/") == true
    }
    init(_ s: Service, start: Bool = true) {
        home = s.url
        let config = WKWebViewConfiguration()
        let probe = MessageProbe()
        probe.install(config.userContentController)
        config.preferences.inactiveSchedulingPolicy = .throttle
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: s.id)
        view = ImageWebView(frame: .zero, configuration: config)
        super.init()
        view.siteID = s.id
        probe.browser = self
        view.allowsBackForwardNavigationGestures = true
        view.pageZoom = s.zoom
        view.navigationDelegate = self
        view.uiDelegate = self
        observers = [
            view.observe(\.url) { [weak self] w,_ in DispatchQueue.main.async {
                guard let self else { return }
                let domain = w.url?.host ?? ""
                if self.host != domain { self.host = domain }
            }},
            view.observe(\.isLoading) { [weak self] w,_ in DispatchQueue.main.async {
                guard let self, self.loading != w.isLoading else { return }
                self.loading = w.isLoading
            }},
            view.observe(\.title) { [weak self] w,_ in DispatchQueue.main.async {
                guard let self else { return }
                let unread = w.title?.firstMatch(of: /^\s*[\(\[]([0-9]+\+?)[\)\]]/).map { String($0.1) } ?? ""
                if self.count != unread { self.count = unread }
            }}
        ]
        if start { go(s.url) }
    }
    func go(_ url: URL) { if error != nil { error = nil }; view.load(URLRequest(url: url)) }
    func close() {
        onMessages = nil
        view.stopLoading()
        pendingTarget?.stopLoading()
        pendingTarget = nil
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        guard w === view, let page = w.url, page.host == home.host, page.port == home.port, page.scheme == home.scheme else { return }
        let script = """
        Array.from(document.querySelectorAll('link[rel][href]'))
          .filter(l => /^(apple-touch-icon(-precomposed)?|shortcut icon|icon)$/i.test(l.rel))
          .sort((a,b) => Number(b.rel.startsWith('apple')) - Number(a.rel.startsWith('apple')))
          .map(l => l.href).filter(u => u.startsWith('https://') && u.length < 2048).slice(0,8)
        """
        w.evaluateJavaScript(script, in:nil, in:.defaultClient) { [weak self] result in
            guard let self, self.view.url == page, case .success(let value) = result,
                  let links = value as? [String] else { return }
            let urls = links.compactMap { URL(string:$0) }
            if self.icons != urls { self.icons = urls }
        }
    }
    func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { if w === view, error != nil { error = nil } }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        let ns = e as NSError
        if ns.code == NSURLErrorCancelled || (ns.domain == WKError.errorDomain && ns.code == 102) { return }
        if w === view { error = e.localizedDescription }
        else if w === pendingTarget { pendingTarget = nil }
    }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { webView(w, didFailProvisionalNavigation:n, withError:e) }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { if w === view { w.reload() } else { webViewDidClose(w) } }
    func webView(_ w: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // Reuse the account's main view so Back leads to the original post.
        guard w === view else { return nil }
        if let url = action.request.url, url.scheme != "about" {
            if Self.isWebLink(url) { view.load(action.request) }
            return nil
        }
        // Some sites open a blank target first and assign its location later.
        // Keep it offscreen only until the destination is known.
        let target = WKWebView(frame:.zero,configuration:configuration)
        target.navigationDelegate = self
        target.uiDelegate = self
        pendingTarget = target
        return target
    }
    private static func isWebLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "https" || scheme == "http") && url.host != nil
    }
    func webViewDidClose(_ w: WKWebView) {
        if w === pendingTarget { pendingTarget = nil }
    }
    func webView(_ w: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.canChooseDirectories = parameters.allowsDirectories
        completionHandler(p.runModal() == .OK ? p.urls : nil)
    }
    func dialog(_ message: String, _ frame: WKFrameInfo, cancel: Bool = true) -> NSAlert {
        let a = NSAlert()
        a.messageText = frame.securityOrigin.host
        a.informativeText = message
        a.addButton(withTitle:"确定")
        if cancel { a.addButton(withTitle:"取消") }
        return a
    }
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        dialog(message,frame,cancel:false).runModal()
        completionHandler()
    }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(dialog(message,frame).runModal() == .alertFirstButtonReturn)
    }
    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = dialog(prompt,frame)
        let f = NSTextField(frame:NSRect(x:0,y:0,width:300,height:24))
        f.stringValue = defaultText ?? ""
        a.accessoryView = f
        completionHandler(a.runModal() == .alertFirstButtonReturn ? f.stringValue : nil)
    }
    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.request.url?.scheme?.lowercased() == "bitbrowser" {
            decisionHandler(.cancel)
            return
        }
        guard w !== view else {
            decisionHandler(action.shouldPerformDownload ? .download : .allow)
            return
        }
        guard w === pendingTarget, action.targetFrame?.isMainFrame == true, let url = action.request.url else {
            decisionHandler(.cancel)
            return
        }
        if url.absoluteString == "about:blank" { decisionHandler(.allow); return }
        let request = action.request
        decisionHandler(.cancel)
        pendingTarget = nil
        if Self.isWebLink(url) { view.load(request) }
    }
    func webView(_ w: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) { decisionHandler(response.canShowMIMEType ? .allow : .download) }
    func webView(_ w: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { downloads.append(download); download.delegate = self }
    func webView(_ w: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { downloads.append(download); download.delegate = self }
    func download(_ d: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        if Self.isImageDownload(response,name:suggestedFilename) {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            imageDownloads[ObjectIdentifier(d)] = (tmp,suggestedFilename)
            completionHandler(tmp)
            return
        }
        let p = NSSavePanel()
        p.nameFieldStringValue = suggestedFilename
        if p.runModal() == .OK { completionHandler(p.url) }
        else { downloads.removeAll { $0 === d }; completionHandler(nil) }
    }
    func downloadDidFinish(_ d: WKDownload) {
        downloads.removeAll { $0 === d }
        guard let image = imageDownloads.removeValue(forKey:ObjectIdentifier(d)) else { return }
        Task {
            defer { try? FileManager.default.removeItem(at:image.temp) }
            do {
                let jpeg = try await Task.detached {
                    try ImageFile.jpeg(Data(contentsOf:image.temp,options:.mappedIfSafe))
                }.value
                let panel = NSSavePanel()
                panel.directoryURL = view.mediaFolder
                panel.allowedContentTypes = [.jpeg]
                panel.nameFieldStringValue = (image.name as NSString).deletingPathExtension + ".jpg"
                guard panel.runModal() == .OK, let dest = panel.url else { return }
                if dest.pathExtension == "jpg" {
                    try jpeg.write(to:dest,options:.atomic)
                } else {
                    try jpeg.write(to:dest.deletingPathExtension().appendingPathExtension("jpg"),options:.withoutOverwriting)
                }
            } catch { NSAlert(error:error).runModal() }
        }
    }
    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) {
        downloads.removeAll { $0 === d }
        if let image = imageDownloads.removeValue(forKey:ObjectIdentifier(d)) {
            try? FileManager.default.removeItem(at:image.temp)
        }
        if (e as NSError).code != NSURLErrorCancelled { NSAlert(error:e).runModal() }
    }
}
struct WebPage: NSViewRepresentable {
    let browser: Browser
    func makeNSView(context: Context) -> WKWebView { browser.view }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
