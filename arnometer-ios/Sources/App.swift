import UIKit
import WebKit
import AVFoundation

/// ARNOMETER per iPhone: apre la pagina di ARNOMETER (sempre aggiornata) con il microfono senza elaborazioni.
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

final class WebVC: UIViewController, WKUIDelegate, WKNavigationDelegate {
    static let remote = URL(string: "https://maarnone52-oss.github.io/Prove/arnometer/")!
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
        view = web
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        AVAudioSession.sharedInstance().requestRecordPermission { _ in
            DispatchQueue.main.async { self.web.load(URLRequest(url: WebVC.remote, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 15)) }
        }
    }

    // senza internet: usa la copia dentro l'app
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if let u = Bundle.main.url(forResource: "index", withExtension: "html") {
            webView.loadFileURL(u, allowingReadAccessTo: u.deletingLastPathComponent())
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

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
}
