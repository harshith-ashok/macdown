import AppKit
import WebKit

@objc(MPPreviewControllerDelegate)
protocol PreviewControllerDelegate: AnyObject {
    /// A page finished loading (or failed to).
    func previewDidFinishLoading(_ preview: PreviewController)
    /// MathJax finished typesetting.
    func previewMathJaxDidFinish(_ preview: PreviewController)
    /// The user clicked a link. `url` is a `file` URL for local targets. Return true to let the
    /// preview go there (for example to a heading on the same page), false if the app handled it.
    @objc(preview:shouldNavigateToURL:)
    func preview(_ preview: PreviewController, shouldNavigateTo url: URL) -> Bool
    /// The page was scrolled by the user.
    func previewDidScroll(_ preview: PreviewController)
}

/// A web view that never accepts dropped files: dropping on it must not navigate away.
@objc(MPPreviewWebView)
final class PreviewWebView: WKWebView {
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { [] }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { false }
}

/// Owns the preview web view: loading, links, scrolling, zoom, printing.
///
/// The web view is created here, not in the nib, because a URL scheme handler
/// has to be set before a `WKWebView` exists.
@objc(MPPreviewController)
final class PreviewController: NSObject {
    @objc let webView: PreviewWebView
    @objc weak var delegate: PreviewControllerDelegate?

    @objc private(set) var isLoading = false
    /// Top of each heading and lone image, in page coordinates.
    @objc private(set) var headerLocations: [NSNumber] = []
    @objc private(set) var contentHeight: CGFloat = 0
    @objc private(set) var visibleHeight: CGFloat = 0
    @objc private(set) var scrollY: CGFloat = 0

    private var lastLoad: (html: String, base: URL?)?
    private var crashReloads = 0
    private static let messageName = "macdown"

    /// Creates the web view and puts it where `placeholder` is.
    @objc(initWithPlaceholder:delegate:)
    init(replacing placeholder: NSView, delegate: PreviewControllerDelegate?) {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(PreviewSchemeHandler(), forURLScheme: PreviewURL.scheme)
        configuration.websiteDataStore = .nonPersistent()   // No cache: edits to images must show.
        webView = PreviewWebView(frame: placeholder.frame, configuration: configuration)
        self.delegate = delegate
        super.init()

        configuration.userContentController.add(WeakScriptMessageHandler(self), name: PreviewController.messageName)
        installScripts()

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.autoresizingMask = placeholder.autoresizingMask
        placeholder.superview?.replaceSubview(placeholder, with: webView)
    }

    /// Frees the script handler. Call when the window closes.
    @objc func tearDown() {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: PreviewController.messageName)
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }

    // MARK: Scripts

    /// What the page may know about the settings. Set before any page script runs.
    private var appliedSettings: String?

    private func settingsSource() -> String {
        let remote = ThemeService.shared.currentConfig().charts.vegaLiteRemoteData
        return "window.MacDownSettings = {vegaRemoteData: \(remote ? "true" : "false")};"
    }

    /// (Re)installs the scripts that run in every page. User scripts cannot be changed
    /// one by one, so all are replaced.
    private func installScripts() {
        let content = webView.configuration.userContentController
        let settings = settingsSource()
        content.removeAllUserScripts()
        content.addUserScript(WKUserScript(source: PreviewScripts.bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        content.addUserScript(WKUserScript(source: settings, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        content.addUserScript(WKUserScript(source: PreviewScripts.metrics, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        appliedSettings = settings
    }

    // MARK: Loading

    @objc func loadHTML(_ html: String, baseURL: URL?) {
        let settingsChanged = settingsSource() != appliedSettings
        if settingsChanged { installScripts() }
        applyAppearance()
        let previous = lastLoad
        let wasLoading = isLoading
        isLoading = true
        lastLoad = (html, baseURL)
        let rewritten = PreviewURL.rewrite(html: html)
        let page = PreviewPage(rewritten)
        defer { shown = page }
        // Only the text changed: swap the changed blocks, so nothing else is drawn
        // again. Reloading the page would flash its fonts and colours on every key.
        if let page = page, let shown = shown, !settingsChanged, !wasLoading,
           previous?.base == baseURL, page.canReplace(shown) {
            update(page, or: rewritten, baseURL: baseURL)
            return
        }
        load(rewritten, baseURL: baseURL)
    }

    /// The page on screen, or nil if the next load has to be complete.
    private var shown: PreviewPage?

    private func load(_ rewritten: String, baseURL: URL?) {
        let marked = rewritten.replacingOccurrences(of: PreviewPage.marker, with: "<script>\(PreviewScripts.mark)</script>")
        webView.loadHTMLString(marked, baseURL: baseURL.map(PreviewURL.baseURL(for:)))
    }

    private func update(_ page: PreviewPage, or rewritten: String, baseURL: URL?) {
        webView.callAsyncJavaScript(PreviewScripts.update, arguments: ["body": page.body, "title": page.title],
                                    in: nil, in: .page) { [weak self] result in
            guard let self = self else { return }
            if case .success(let done) = result, done as? Bool == true {
                self.finishLoading()
                // Math is set already; the document waits for this signal.
                self.delegate?.previewMathJaxDidFinish(self)
            } else {
                self.load(rewritten, baseURL: baseURL)
            }
        }
    }

    // MARK: Appearance

    /// Light or dark for the page. It follows the preview's theme, which can differ
    /// from the editor's, whose theme sets the window's appearance.
    static func appearance(preview: Theme?, editor: Theme?, system: NSAppearance?) -> NSAppearance? {
        switch preview?.appearance {
        case .light?: return NSAppearance(named: .aqua)
        case .dark?: return NSAppearance(named: .darkAqua)
        default:
            // Nil inherits the window's. Use the system's if the editor forces the window.
            return editor == nil || editor?.appearance == .both ? nil : system
        }
    }

    @objc func applyAppearance() {
        webView.appearance = Self.appearance(preview: ThemeService.shared.previewTheme(),
                                             editor: ThemeService.shared.editorTheme(),
                                             system: NSApp?.effectiveAppearance)
    }

    // MARK: Page control

    @objc(scrollToY:)
    func scroll(toY y: CGFloat) {
        let target = max(0, y)
        webView.evaluateJavaScript("window.scrollTo(0, \(String(format: "%.1f", target)));", completionHandler: nil)
    }

    @objc func clearSelection() {
        webView.evaluateJavaScript("window.getSelection().removeAllRanges();", completionHandler: nil)
    }

    /// The zoom that matches the editor's font, which paper keeps, and the View menu's scale.
    private var fontZoom: CGFloat = 1
    private var viewScale: CGFloat = 1

    @objc(setZoom:viewScale:)
    func setZoom(_ fontZoom: CGFloat, viewScale: CGFloat = 1) {
        guard fontZoom > 0, viewScale > 0 else { return }
        (self.fontZoom, self.viewScale) = (fontZoom, viewScale)
        applyZoom(fontZoom * viewScale)
    }

    private func applyZoom(_ zoom: CGFloat) {
        if abs(webView.pageZoom - zoom) > 0.001 { webView.pageZoom = zoom }
    }

    @objc func fetchTextCount(_ completion: @escaping (Int, Int, Int) -> Void) {
        webView.evaluateJavaScript("document.body ? document.body.innerText : ''") { result, _ in
            let count = TextCount(of: (result as? String) ?? "")
            completion(count.words, count.characters, count.charactersNoSpaces)
        }
    }

    @objc func fetchBackgroundColor(_ completion: @escaping (NSColor?) -> Void) {
        let script = """
        (function(){ function c(e){return e?getComputedStyle(e).backgroundColor:'';}
        var b=c(document.body); return (b && b!=='rgba(0, 0, 0, 0)' && b!=='transparent') ? b : c(document.documentElement); })()
        """
        webView.evaluateJavaScript(script) { result, _ in completion(CSSColor.parse((result as? String) ?? "")) }
    }

    /// Makes the page ready for paper: light colours whatever the window shows, and
    /// light copies of diagrams that were drawn dark. Call `finishPrinting` afterwards.
    @objc func prepareForPrinting(_ completion: @escaping () -> Void) {
        prepareForPrinting(attemptsLeft: 100, completion)
    }

    private func prepareForPrinting(attemptsLeft: Int, _ completion: @escaping () -> Void) {
        // A page still loading would be printed half drawn. Wait for it (10 s at most).
        if (isLoading || webView.isLoading) && attemptsLeft > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self = self else { return completion() }
                self.prepareForPrinting(attemptsLeft: attemptsLeft - 1, completion)
            }
            return
        }
        webView.appearance = NSAppearance(named: .aqua)
        applyZoom(fontZoom)   // Zooming the window must not change the pages.
        let script = PreviewScripts.keepTogether
            + "if (window.MacDownPrepareForPrint) { await window.MacDownPrepareForPrint(); } return true;"
        webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { _ in completion() }
    }

    @objc func finishPrinting() {
        applyAppearance()
        applyZoom(fontZoom * viewScale)
        webView.evaluateJavaScript(PreviewScripts.releaseKept, completionHandler: nil)
    }

    @objc(printOperationWithPrintInfo:)
    func printOperation(with info: NSPrintInfo) -> NSPrintOperation {
        let operation = webView.printOperation(with: info)
        // WebKit needs a frame for the page it prints.
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let height = info.paperSize.height - info.topMargin - info.bottomMargin
        operation.view?.frame = NSRect(x: 0, y: 0, width: max(width, 100), height: max(height, 100))
        return operation
    }
}

// MARK: - Navigation

extension PreviewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.navigationType == .linkActivated, let url = action.request.url else {
            return decisionHandler(.allow)
        }
        let allow = delegate?.preview(self, shouldNavigateTo: PreviewURL.fileURL(for: url)) ?? true
        // A link that opens a new window (target=_blank) is handled by the delegate; never open it here.
        decisionHandler(allow && action.targetFrame != nil ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finishLoading() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finishLoading() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finishLoading() }

    private func finishLoading() {
        isLoading = false
        crashReloads = 0
        delegate?.previewDidFinishLoading(self)
    }

    /// The web content process can be killed by the system (memory pressure). Show the page again.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let last = lastLoad, crashReloads < 3 else { return }
        crashReloads += 1
        shown = nil
        loadHTML(last.html, baseURL: last.base)
    }
}

extension PreviewController: WKUIDelegate {
    /// `target=_blank` links: let the app decide, never open a window.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            _ = delegate?.preview(self, shouldNavigateTo: PreviewURL.fileURL(for: url))
        }
        return nil
    }
}

// MARK: - Messages from the page

extension PreviewController: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "mathjax":
            delegate?.previewMathJaxDidFinish(self)
        case "metrics":
            headerLocations = (body["headers"] as? [Double] ?? []).map { NSNumber(value: $0) }
            contentHeight = CGFloat(body["height"] as? Double ?? 0)
            visibleHeight = CGFloat(body["visible"] as? Double ?? 0)
            scrollY = CGFloat(body["y"] as? Double ?? 0)
        case "scroll":
            scrollY = CGFloat(body["y"] as? Double ?? 0)
            delegate?.previewDidScroll(self)
        default: break
        }
    }
}

/// `WKUserContentController` keeps its handlers alive; this stops a retain cycle.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

// MARK: - Scripts

/// A rendered page, split so that a changed body can be swapped in.
struct PreviewPage {
    static let marker = "<!--macdown-scripts-->"
    /// Everything but the body's content and the title: styles and scripts.
    let frame: String
    let body: String
    let title: String

    init?(_ html: String) {
        guard let open = html.range(of: "<body>"),
              let close = html.range(of: Self.marker, options: .backwards),
              open.upperBound <= close.lowerBound else { return nil }
        var head = String(html[..<open.lowerBound])
        var title = ""
        if let start = head.range(of: "<title>"), let end = head.range(of: "</title>"), start.upperBound <= end.lowerBound {
            title = String(head[start.upperBound..<end.lowerBound])
            head.removeSubrange(start.lowerBound..<end.upperBound)
        }
        frame = head + html[close.upperBound...]
        body = String(html[open.upperBound..<close.lowerBound])
        self.title = title
    }

    /// Same styles and scripts, and no script in the text (inserted ones do not run).
    func canReplace(_ other: PreviewPage) -> Bool {
        frame == other.frame && body.range(of: "<script", options: .caseInsensitive) == nil
            && other.body.range(of: "<script", options: .caseInsensitive) == nil
    }
}

enum PreviewScripts {
    /// Remembers each block as it came from the renderer, before any script changes it.
    static let mark = """
    (function () {
      window.MacDownBlocks = [];
      Array.prototype.forEach.call(document.body.childNodes, function (n) {
        if (n.nodeName === 'SCRIPT' || !(n.nodeType === 1 || (n.nodeType === 3 && n.textContent.trim()))) { return; }
        n.macdownSource = n.nodeType === 1 ? n.outerHTML : n.textContent;
        window.MacDownBlocks.push(n);
      });
      window.MacDownReplaced = function (old, node) {
        if (old.macdownSource !== undefined) { node.macdownSource = old.macdownSource; window.MacDownBlocks.push(node); }
      };
    })();
    """

    /// Makes the body match `body`. Blocks that did not change are not touched, and
    /// the new ones are highlighted and typeset before the next paint.
    static let update = """
    if (!window.MacDownBlocks) { return false; }
    var body_ = document.body;
    function key(n) { return n.nodeType === 1 ? n.outerHTML : n.textContent; }
    // A script may have wrapped a block; the wrapper stands for it now.
    function top(n) { while (n && n.parentNode !== body_) { n = n.parentNode; } return n; }
    body_.querySelectorAll('.macdown-diagram-error, .macdown-print-only').forEach(function (n) { n.remove(); });
    var live = new Map();
    window.MacDownBlocks.forEach(function (n) {
      var outer = n.isConnected ? top(n) : null;
      if (!outer) { return; }
      var list = live.get(n.macdownSource) || [];
      if (list.indexOf(outer) < 0) { list.push(outer); }
      live.set(n.macdownSource, list);
    });
    var template = document.createElement('template');
    template.innerHTML = body;
    var fresh = [], blocks = [];
    var wanted = Array.prototype.filter.call(template.content.childNodes, function (n) {
      return n.nodeType === 1 || (n.nodeType === 3 && n.textContent.trim());
    }).map(function (n) {
      var source = key(n), list = live.get(source);
      var node = list && list.shift();
      if (!node) {
        node = document.importNode(n, true);
        fresh.push(node);
      }
      node.macdownSource = source;
      blocks.push(node);
      return node;
    });
    live.forEach(function (list) { list.forEach(function (n) { n.remove(); }); });
    window.MacDownBlocks = blocks;
    function following(n) {
      var s = n.nextSibling;
      while (s && s.nodeType === 3 && !s.textContent.trim()) { s = s.nextSibling; }
      return s;
    }
    var next = body_.querySelector(':scope > script');
    for (var i = wanted.length - 1; i >= 0; i--) {
      var node = wanted[i];
      if (node.parentNode !== body_ || following(node) !== next) { body_.insertBefore(node, next); }
      next = node;
    }
    var elements = fresh.filter(function (n) { return n.nodeType === 1; });
    var code = [];
    elements.forEach(function (n) {
      n.querySelectorAll('.task-list-item input').forEach(function (box) { box.disabled = true; });
      if (n.matches('pre')) { code.push.apply(code, n.querySelectorAll(':scope > code[class*="language-"]')); }
      code.push.apply(code, n.querySelectorAll('pre > code[class*="language-"]'));
    });
    if (window.MacDownDecorate) { window.MacDownDecorate(); }
    if (window.Prism) { code.forEach(function (c) { window.Prism.highlightElement(c); }); }
    if (window.MacDownMath) { window.MacDownMath(elements); }
    if (window.MacDownDrawDiagrams) { window.MacDownDrawDiagrams(); }
    document.title = title;
    window.dispatchEvent(new Event('resize'));
    return true;
    """

    /// Keeps a title on the same page as what it introduces. WebKit ignores
    /// `break-after: avoid`, so headings (and the short line above a code block or
    /// table) are boxed with the block that follows, and the box may not be split.
    static let keepTogether = """
        var isHeading = function (e) { return /^H[1-6]$/.test(e.tagName); };
        // Bottom up, so a code block claims its title before a heading does.
        Array.from(document.body.children).reverse().forEach(function (block) {
            if (isHeading(block) || block.parentNode !== document.body || block.offsetHeight > 600) { return; }
            var code = block.matches('table, pre') || !!block.querySelector('pre');
            var first = block, previous;
            while ((previous = first.previousElementSibling) &&
                   (isHeading(previous) || (code && previous.tagName === 'P' && previous.textContent.length < 200))) {
                first = previous;
            }
            if (first === block) { return; }
            var box = document.createElement('div');
            box.className = 'macdown-keep';
            document.body.insertBefore(box, first);
            while (box.nextSibling !== block) { box.appendChild(box.nextSibling); }
            box.appendChild(block);
        });

        """

    /// Undoes `keepTogether` once printing is over.
    static let releaseKept = """
        document.querySelectorAll('.macdown-keep').forEach(function (box) {
            box.replaceWith.apply(box, Array.from(box.childNodes));
        });
        """

    /// Gives the page the `MathJaxListener` object that `MathJax/init.js` calls when typesetting is done.
    static let bridge = """
    window.MathJaxListener = { invokeCallbackForKey_: function (key) {
      window.webkit.messageHandlers.macdown.postMessage({type: 'mathjax', key: String(key)});
    } };
    """

    /// Reports where headings are and how tall the page is, for scroll sync.
    /// Reports are merged: at most one every 50 ms.
    static let metrics = """
    (function () {
      var post = function (m) { window.webkit.messageHandlers.macdown.postMessage(m); };
      var pending = false, scrollPending = false;
      function report() {
        pending = false;
        var y = window.scrollY;
        var nodes = document.querySelectorAll('h1, h2, h3, h4, h5, h6, img:only-child');
        var tops = [];
        for (var i = 0; i < nodes.length; i++) { tops.push(nodes[i].getBoundingClientRect().top + y); }
        post({type: 'metrics', headers: tops, height: document.documentElement.scrollHeight,
              visible: window.innerHeight, y: y});
      }
      function schedule() { if (!pending) { pending = true; setTimeout(report, 50); } }
      window.addEventListener('load', schedule);
      window.addEventListener('resize', schedule);
      window.addEventListener('scroll', function () {
        // A timer, not requestAnimationFrame: hidden or covered windows do not run animation frames.
        if (!scrollPending) { scrollPending = true; setTimeout(function () {
          scrollPending = false; post({type: 'scroll', y: window.scrollY}); }, 50); }
      }, {passive: true});
      if (window.ResizeObserver) { new ResizeObserver(schedule).observe(document.documentElement); }
      schedule();
    })();
    """
}
