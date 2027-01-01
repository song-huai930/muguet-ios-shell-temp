import UIKit
import WebKit

/// 去掉键盘上那条 ^ ∨ 完成 的输入辅助栏
enum NoAccessoryBar {
    static func apply(to webView: WKWebView) {
        guard let content = webView.scrollView.subviews.first(where: {
            String(describing: type(of: $0)).hasPrefix("WKContent")
        }), let base = object_getClass(content) else { return }
        let name = String(cString: class_getName(base))
        if name.hasSuffix("_NoBar") { return }
        let subName = name + "_NoBar"
        var sub: AnyClass? = NSClassFromString(subName)
        if sub == nil {
            sub = objc_allocateClassPair(base, subName, 0)
            guard let sub,
                  let method = class_getInstanceMethod(UIResponder.self, #selector(getter: UIResponder.inputAccessoryView))
            else { return }
            let block: @convention(block) (AnyObject) -> UIView? = { _ in nil }
            class_addMethod(sub, #selector(getter: UIResponder.inputAccessoryView),
                            imp_implementationWithBlock(block), method_getTypeEncoding(method))
            objc_registerClassPair(sub)
        }
        if let sub { object_setClass(content, sub) }
    }
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private var rootVC: ShellViewController?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let win = UIWindow(frame: UIScreen.main.bounds)
        let vc = ShellViewController()
        self.rootVC = vc
        win.rootViewController = vc
        win.makeKeyAndVisible()
        self.window = win
        return true
    }

    func application(
        _ app: UIApplication,
        open url: URL,
        options: [UIApplication.OpenURLOptionsKey: Any] = [:]
    ) -> Bool {
        rootVC?.handleIncomingURL(url)
        return true
    }
}

final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

final class ShellViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private static let storeKey = "muguet.home.url"
    private var webView: WKWebView!
    private var setupCard: UIView?
    private var urlField: UITextField?
    private var retryOverlay: UIView?

    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let notifyGen = UINotificationFeedbackGenerator()

    override var preferredStatusBarStyle: UIStatusBarStyle { .default }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.96, green: 0.94, blue: 0.93, alpha: 1.0)
        lightImpact.prepare()
        mediumImpact.prepare()
        setupWebView()
        NoAccessoryBar.apply(to: webView)
        if let saved = savedHomeURL() {
            loadHome(saved)
        } else {
            showSetupCard(initial: "")
        }
    }

    private func savedHomeURL() -> URL? {
        guard let raw = UserDefaults.standard.string(forKey: Self.storeKey),
              let u = URL(string: raw), u.scheme != nil else { return nil }
        return u
    }

    private func setupWebView() {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.websiteDataStore = .default()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true

        let ucc = WKUserContentController()
        let proxy = WeakScriptHandler(self)
        ucc.add(proxy, name: "muguetHaptic")
        ucc.add(proxy, name: "muguetExport")
        ucc.add(proxy, name: "muguetConfig")

        let bridgeJS = """
        (function(){
          function postHaptic(style){
            try { window.webkit.messageHandlers.muguetHaptic.postMessage(style || "light"); } catch(_) {}
          }
          window.MuguetNative = {
            isNativeApp: true,
            haptic: postHaptic,
            resetServerURL: function(){
              try { window.webkit.messageHandlers.muguetConfig.postMessage("reset"); } catch(_) {}
            }
          };
          navigator.vibrate = function(ms){
            var d = Array.isArray(ms) ? (ms[0] || 15) : (ms || 15);
            postHaptic(d > 28 ? "medium" : "light");
            return true;
          };
          var lastTap = 0;
          document.addEventListener("pointerdown", function(e){
            var t = e.target && e.target.closest ? e.target.closest("button,[role=button],.msg-action,.mg-model-entry,.mg-ring-host,summary,.switch,label.toggle") : null;
            if (t) {
              var now = Date.now();
              if (now - lastTap > 45) { lastTap = now; postHaptic("light"); }
            }
          }, true);
          document.addEventListener("contextmenu", function(e){
            if (e.target && e.target.closest && e.target.closest(".msg,.chat-bubble,img")) postHaptic("medium");
          }, true);
          document.addEventListener("click", function(e){
            var a = e.target && e.target.closest ? e.target.closest("a[download]") : null;
            if (!a) return;
            var href = a.getAttribute("href") || "";
            var name = a.getAttribute("download") || ("muguet-backup-" + Date.now() + ".json");
            if (href.indexOf("blob:") === 0 || href.indexOf("data:") === 0) {
              e.preventDefault();
              fetch(href).then(function(r){ return r.blob(); }).then(function(b){
                var fr = new FileReader();
                fr.onload = function(){
                  var s = String(fr.result || "");
                  var idx = s.indexOf(",");
                  var b64 = idx >= 0 ? s.slice(idx + 1) : s;
                  window.webkit.messageHandlers.muguetExport.postMessage({ name: name, b64: b64 });
                };
                fr.readAsDataURL(b);
              }).catch(function(){});
            }
          }, true);
        })();
        """
        ucc.addUserScript(WKUserScript(source: bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        cfg.userContentController = ucc

        let wv = WKWebView(frame: view.bounds, configuration: cfg)
        wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        wv.isOpaque = false
        wv.backgroundColor = view.backgroundColor
        wv.scrollView.backgroundColor = view.backgroundColor
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        wv.scrollView.bounces = false
        wv.allowsBackForwardNavigationGestures = false
        wv.navigationDelegate = self
        wv.uiDelegate = self
        if #available(iOS 16.4, *) {
            wv.isInspectable = true
        }
        view.addSubview(wv)
        self.webView = wv
    }

    private func loadHome(_ url: URL) {
        retryOverlay?.removeFromSuperview()
        retryOverlay = nil
        setupCard?.removeFromSuperview()
        setupCard = nil
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        webView.load(req)
    }

    func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "muguet" else { return }
        let host = url.host?.lowercased() ?? ""
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if host == "reset" {
            showSetupCard(initial: UserDefaults.standard.string(forKey: Self.storeKey) ?? "")
            return
        }
        if let bind = comps?.queryItems?.first(where: { $0.name == "bind" })?.value,
           let target = normalizeInputURL(bind) {
            UserDefaults.standard.set(target.absoluteString, forKey: Self.storeKey)
            loadHome(target)
            return
        }
        if let path = comps?.queryItems?.first(where: { $0.name == "path" })?.value,
           let base = savedHomeURL(),
           let target = URL(string: path, relativeTo: base)?.absoluteURL {
            loadHome(target)
            return
        }
        if webView.url == nil, let saved = savedHomeURL() {
            loadHome(saved)
        }
    }

    private func normalizeInputURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "https://" + s
        }
        guard let u = URL(string: s), u.host != nil else { return nil }
        return u
    }

    private func showSetupCard(initial: String) {
        setupCard?.removeFromSuperview()
        let wrap = UIView(frame: view.bounds)
        wrap.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        wrap.backgroundColor = UIColor(red: 0.96, green: 0.94, blue: 0.93, alpha: 0.98)

        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = UIColor(white: 1.0, alpha: 0.88)
        card.layer.cornerRadius = 24
        card.layer.borderWidth = 1
        card.layer.borderColor = UIColor(white: 1.0, alpha: 0.95).cgColor
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.08
        card.layer.shadowRadius = 20
        card.layer.shadowOffset = CGSize(width: 0, height: 8)

        let title = UILabel()
        title.translatesAutoresizingMaskIntoConstraints = false
        title.text = "连接铃兰书房"
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        title.textColor = UIColor(red: 0.20, green: 0.16, blue: 0.20, alpha: 1.0)
        title.textAlignment = .center

        let sub = UILabel()
        sub.translatesAutoresizingMaskIntoConstraints = false
        sub.text = "首次启动请填入你的书房地址（仅保存在本机）"
        sub.font = .systemFont(ofSize: 13, weight: .regular)
        sub.textColor = UIColor(red: 0.45, green: 0.40, blue: 0.45, alpha: 1.0)
        title.numberOfLines = 1
        sub.textAlignment = .center
        sub.numberOfLines = 0

        let tf = UITextField()
        tf.translatesAutoresizingMaskIntoConstraints = false
        tf.placeholder = "https://example.com/muguet/"
        tf.text = initial
        tf.font = .systemFont(ofSize: 15)
        tf.textColor = UIColor(red: 0.18, green: 0.15, blue: 0.18, alpha: 1.0)
        tf.backgroundColor = UIColor(red: 0.97, green: 0.95, blue: 0.95, alpha: 1.0)
        tf.layer.cornerRadius = 14
        tf.autocapitalizationType = .none
        tf.autocorrectionType = .no
        tf.keyboardType = .URL
        tf.clearButtonMode = .whileEditing
        let pad = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 44))
        tf.leftView = pad
        tf.leftViewMode = .always
        self.urlField = tf

        let btn = UIButton(type: .system)
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.setTitle("进入书房", for: .normal)
        btn.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        btn.setTitleColor(.white, for: .normal)
        btn.backgroundColor = UIColor(red: 0.73, green: 0.54, blue: 0.65, alpha: 1.0)
        btn.layer.cornerRadius = 16
        btn.addTarget(self, action: #selector(confirmSetup), for: .touchUpInside)

        card.addSubview(title)
        card.addSubview(sub)
        card.addSubview(tf)
        card.addSubview(btn)
        wrap.addSubview(card)
        view.addSubview(wrap)
        self.setupCard = wrap

        NSLayoutConstraint.activate([
            card.centerYAnchor.constraint(equalTo: wrap.centerYAnchor, constant: -30),
            card.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 28),
            card.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -28),
            title.topAnchor.constraint(equalTo: card.topAnchor, constant: 26),
            title.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            title.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            sub.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            sub.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            sub.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            tf.topAnchor.constraint(equalTo: sub.bottomAnchor, constant: 18),
            tf.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            tf.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            tf.heightAnchor.constraint(equalToConstant: 46),
            btn.topAnchor.constraint(equalTo: tf.bottomAnchor, constant: 18),
            btn.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            btn.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            btn.heightAnchor.constraint(equalToConstant: 48),
            btn.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -24)
        ])
    }

    @objc private func confirmSetup() {
        guard let raw = urlField?.text, let u = normalizeInputURL(raw) else {
            notifyGen.notificationOccurred(.warning)
            return
        }
        mediumImpact.impactOccurred()
        UserDefaults.standard.set(u.absoluteString, forKey: Self.storeKey)
        urlField?.resignFirstResponder()
        loadHome(u)
    }

    private func showRetryOverlay(message: String) {
        retryOverlay?.removeFromSuperview()
        let box = UIView(frame: view.bounds)
        box.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        box.backgroundColor = UIColor(red: 0.96, green: 0.94, blue: 0.93, alpha: 0.96)

        let lbl = UILabel()
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.text = "连接暂时中断\n\(message)"
        lbl.numberOfLines = 0
        lbl.textAlignment = .center
        lbl.font = .systemFont(ofSize: 14)
        lbl.textColor = UIColor(red: 0.35, green: 0.30, blue: 0.35, alpha: 1.0)

        let retryBtn = UIButton(type: .system)
        retryBtn.translatesAutoresizingMaskIntoConstraints = false
        retryBtn.setTitle("点击重试", for: .normal)
        retryBtn.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        retryBtn.setTitleColor(.white, for: .normal)
        retryBtn.backgroundColor = UIColor(red: 0.73, green: 0.54, blue: 0.65, alpha: 1.0)
        retryBtn.layer.cornerRadius = 15
        retryBtn.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        let resetBtn = UIButton(type: .system)
        resetBtn.translatesAutoresizingMaskIntoConstraints = false
        resetBtn.setTitle("修改书房地址", for: .normal)
        resetBtn.titleLabel?.font = .systemFont(ofSize: 13)
        resetBtn.setTitleColor(UIColor(red: 0.50, green: 0.43, blue: 0.48, alpha: 1.0), for: .normal)
        resetBtn.addTarget(self, action: #selector(editURLTapped), for: .touchUpInside)

        box.addSubview(lbl)
        box.addSubview(retryBtn)
        box.addSubview(resetBtn)
        view.addSubview(box)
        self.retryOverlay = box

        NSLayoutConstraint.activate([
            lbl.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            lbl.centerYAnchor.constraint(equalTo: box.centerYAnchor, constant: -36),
            lbl.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 32),
            lbl.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -32),
            retryBtn.topAnchor.constraint(equalTo: lbl.bottomAnchor, constant: 18),
            retryBtn.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            retryBtn.widthAnchor.constraint(equalToConstant: 140),
            retryBtn.heightAnchor.constraint(equalToConstant: 44),
            resetBtn.topAnchor.constraint(equalTo: retryBtn.bottomAnchor, constant: 12),
            resetBtn.centerXAnchor.constraint(equalTo: box.centerXAnchor)
        ])
    }

    @objc private func retryTapped() {
        lightImpact.impactOccurred()
        if let saved = savedHomeURL() { loadHome(saved) }
    }

    @objc private func editURLTapped() {
        showSetupCard(initial: UserDefaults.standard.string(forKey: Self.storeKey) ?? "")
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "muguetHaptic" {
            let s = (message.body as? String) ?? "light"
            switch s {
            case "heavy": UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            case "medium": mediumImpact.impactOccurred()
            case "success": notifyGen.notificationOccurred(.success)
            default: lightImpact.impactOccurred()
            }
        } else if message.name == "muguetConfig" {
            showSetupCard(initial: UserDefaults.standard.string(forKey: Self.storeKey) ?? "")
        } else if message.name == "muguetExport", let dict = message.body as? [String: Any],
                  let name = dict["name"] as? String, let b64 = dict["b64"] as? String,
                  let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) {
            let safeName = (name as NSString).lastPathComponent
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(safeName.isEmpty ? "export.json" : safeName)
            try? data.write(to: tmp)
            let av = UIActivityViewController(activityItems: [tmp], applicationActivities: nil)
            if let pop = av.popoverPresentationController {
                pop.sourceView = view
                pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            }
            present(av, animated: true)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        NoAccessoryBar.apply(to: webView)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let ns = error as NSError
        if ns.code == NSURLErrorCancelled { return }
        if webView.url == nil {
            showRetryOverlay(message: error.localizedDescription)
        }
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        if let homeHost = savedHomeURL()?.host, origin.host == homeHost {
            decisionHandler(.grant)
        } else {
            decisionHandler(.prompt)
        }
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            if url.host == savedHomeURL()?.host {
                webView.load(navigationAction.request)
            } else {
                UIApplication.shared.open(url)
            }
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let ac = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        present(ac, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let ac = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        ac.addAction(UIAlertAction(title: "确认", style: .default) { _ in completionHandler(true) })
        present(ac, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        let ac = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        ac.addTextField { $0.text = defaultText }
        ac.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
        ac.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler(ac.textFields?.first?.text) })
        present(ac, animated: true)
    }
}
