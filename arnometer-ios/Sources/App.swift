import UIKit
import WebKit
import AVFoundation

/// ARNOMETER per iPhone (definitiva): usa la pagina contenuta nell'app, senza internet, con il microfono senza elaborazioni.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let s = AVAudioSession.sharedInstance()
        // modo «misura»: niente filtri, niente regolazione automatica del volume; suono dall'altoparlante grande
        try? s.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try? s.setActive(true)
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = WebVC()
        window?.makeKeyAndVisible()
        return true
    }
}

final class WebVC: UIViewController, WKUIDelegate, WKNavigationDelegate, UIScrollViewDelegate {
    // indirizzo sicuro fittizio: serve solo perché la pagina possa usare il microfono e ricordare la taratura
    static let base = URL(string: "https://maarnone52-oss.github.io/arnometer/")!
    var web: WKWebView!

    override func loadView() {
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        web = WKWebView(frame: .zero, configuration: c)
        web.uiDelegate = self
        web.navigationDelegate = self
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 0.067, green: 0.078, blue: 0.094, alpha: 1)
        web.scrollView.backgroundColor = web.backgroundColor
        // nessuna funzione di sistema: niente zoom, scorrimento, rimbalzo o anteprime dei link
        let sv = web.scrollView
        sv.isScrollEnabled = false; sv.bounces = false; sv.delegate = self
        sv.minimumZoomScale = 1; sv.maximumZoomScale = 1; sv.pinchGestureRecognizer?.isEnabled = false
        sv.contentInsetAdjustmentBehavior = .never
        web.allowsLinkPreview = false
        web.allowsBackForwardNavigationGestures = false
        view = web
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        AVAudioSession.sharedInstance().requestRecordPermission { _ in
            DispatchQueue.main.async {
                if let u = Bundle.main.url(forResource: "index", withExtension: "html"), let h = try? String(contentsOf: u, encoding: .utf8) {
                    self.web.loadHTMLString(h.replacingOccurrences(of: "<span style=\"color:#f5a623;font-size:12px\">PROVA</span>", with: ""), baseURL: WebVC.base)
                }
            }
        }
    }

    // il microfono è già stato consentito all'app: non richiederlo di nuovo alla pagina
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.grant)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(a, animated: true)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { nil }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
}
