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
        return true
    }
}

/// Schermo dell'iPhone/iPad: l'app.
final class MainSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws); let vc = WebVC(); WebVC.shared = vc
        w.rootViewController = vc; w.makeKeyAndVisible(); window = w
    }
}

/// Schermo esterno (HDMI): grafici, valori, griglia e video, composti dalla pagina.
final class TVVC: UIViewController {
    static weak var shared: TVVC?
    let img = UIImageView()
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .black
        img.contentMode = .scaleAspectFit; img.frame = view.bounds; img.autoresizingMask = [.flexibleWidth, .flexibleHeight]; view.addSubview(img)
    }
}
final class MonitorSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws); let vc = TVVC(); TVVC.shared = vc
        w.rootViewController = vc; w.isHidden = false; window = w
        let sz = ws.screen.bounds.size
        WebVC.shared?.web.evaluateJavaScript("window.arnoTV&&arnoTV(true,\(Int(sz.width)),\(Int(sz.height)))", completionHandler: nil)
    }
    func sceneDidDisconnect(_ scene: UIScene) {
        window = nil; TVVC.shared = nil
        WebVC.shared?.web.evaluateJavaScript("window.arnoTV&&arnoTV(false)", completionHandler: nil)
    }
}

final class WebVC: UIViewController, WKUIDelegate, WKNavigationDelegate, UIScrollViewDelegate, WKScriptMessageHandler {
    static weak var shared: WebVC?
    // indirizzo sicuro fittizio: serve solo perché la pagina possa usare il microfono e ricordare la taratura
    static let base = URL(string: "https://maarnone52-oss.github.io/arnometer/")!
    var web: WKWebView!

    override func loadView() {
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        c.userContentController.add(self, name: "mic")
        web = WKWebView(frame: .zero, configuration: c)
        web.uiDelegate = self
        web.navigationDelegate = self
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.sendMics() }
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
        // dopo un'interruzione di iOS (chiamata, Siri, altra app audio, reset) il microfono riparte da solo
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let self = self, let t = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, t == AVAudioSession.InterruptionType.ended.rawValue else { return }
            try? AVAudioSession.sharedInstance().setActive(true)
            if self.engine != nil { self.nativeStart() }
            self.web.evaluateJavaScript("window.arnoResume&&arnoResume()", completionHandler: nil)
        }
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.web.evaluateJavaScript("window.arnoBackground&&arnoBackground()", completionHandler: nil)
            self.nativeStop()
        }
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            let ss = AVAudioSession.sharedInstance()
            try? ss.setCategory(.playAndRecord, mode: self.stereoMode ? .default : .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try? ss.setActive(true)
            self.web.evaluateJavaScript("window.arnoForeground&&arnoForeground()", completionHandler: nil)
        }
        nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: self.stereoMode ? .default : .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try? AVAudioSession.sharedInstance().setActive(true)
            if self.engine != nil { self.nativeStart() }
        }
        // niente lente d'ingrandimento, selezione o menu di sistema con la pressione lunga
        disableSystemGestures(in: web)
        AVAudioSession.sharedInstance().requestRecordPermission { _ in
            DispatchQueue.main.async {
                self.loadPage()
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

    // --- scelta del microfono (microfoni dell'iPhone, orientamento, schede USB) ---
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // nell'app il microfono lo apre sempre l'app (mono o stereo): la pagina non tocca più l'audio di iOS
        web.evaluateJavaScript("window.arnoNativeMode&&arnoNativeMode(true)", completionHandler: nil)
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        web.evaluateJavaScript("window.arnoVer&&arnoVer('\(v)')", completionHandler: nil)
        sendMics()
        disableSystemGestures(in: web)
        if TVVC.shared != nil, let sc = TVVC.shared?.view.window?.windowScene { let sz = sc.screen.bounds.size; web.evaluateJavaScript("window.arnoTV&&arnoTV(true,\(Int(sz.width)),\(Int(sz.height)))", completionHandler: nil) }
    }

    static func dsName(_ n: String) -> String {
        switch n.lowercased() { case "bottom": return "in basso"; case "front": return "frontale"; case "back": return "posteriore"; case "top": return "in alto"; default: return n }
    }
    static func ppName(_ p: AVAudioSession.PolarPattern) -> String {
        switch p { case .omnidirectional: return "omnidirezionale"; case .cardioid: return "cardioide"; case .subcardioid: return "subcardioide"; case AVAudioSession.PolarPattern(rawValue: "Hypercardioid"): return "ipercardioide"
        default: if #available(iOS 14.0, *), p == .stereo { return "stereo" }; return p.rawValue }
    }

    func micList() -> ([[String: String]], String) {
        let s = AVAudioSession.sharedInstance()
        var out: [[String: String]] = []
        let curPort = s.currentRoute.inputs.first
        var cur = ""
        for port in s.availableInputs ?? [] {
            if port.portType == .builtInMic, let dss = port.dataSources, !dss.isEmpty {
                for ds in dss {
                    var pps = ds.supportedPolarPatterns ?? []
                    if pps.isEmpty { pps = [.omnidirectional] }
                    // lo stereo iOS lo elenca solo in certe modalità: lo offriamo comunque per frontale/posteriore
                    if #available(iOS 14.0, *), !pps.contains(.stereo), let o = ds.orientation, o == .front || o == .back { pps.append(.stereo) }
                    var seen = Set<String>()
                    for pp in pps where seen.insert(WebVC.ppName(pp)).inserted {
                        let id = "\(port.uid)|\(ds.dataSourceID)|\(pp.rawValue)"
                        out.append(["id": id, "label": "iPhone \(WebVC.dsName(ds.dataSourceName)) · \(WebVC.ppName(pp))"])
                        if curPort?.uid == port.uid, port.selectedDataSource?.dataSourceID == ds.dataSourceID,
                           (ds.selectedPolarPattern ?? .omnidirectional) == pp { cur = id }
                    }
                }
            } else {
                let id = "\(port.uid)||"
                out.append(["id": id, "label": port.portType == .builtInMic ? "iPhone" : port.portName])
                if curPort?.uid == port.uid { cur = id }
            }
        }
        return (out, cur)
    }

    func sendMics() {
        let (l, cur) = micList()
        guard let d = try? JSONSerialization.data(withJSONObject: ["list": l, "cur": cur]), let j = String(data: d, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.arnoSetMics&&arnoSetMics(\(j))", completionHandler: nil)
        sendOutInfo()
    }

    func userContentController(_ uc: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let id = m.body as? String else { return }
        if id == "nstart" { nativeStart(); return }
        if id == "nstop" { nativeStop(); return }
        if id == "reload" { nativeStop(); outStop(); loadPage(); return }
        if id.hasPrefix("share:") { // foto dei grafici: condividi, salva in Foto o in File
            let body = id.dropFirst(6); guard let bar = body.firstIndex(of: "|") else { return }
            let name = String(body[..<bar]); guard let d = Data(base64Encoded: String(body[body.index(after: bar)...])) else { return }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent((name.isEmpty ? "ARNOMETER" : name) + ".jpg")
            try? d.write(to: url)
            let av = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            if let pop = av.popoverPresentationController { pop.sourceView = view; pop.sourceRect = CGRect(x: view.bounds.midX, y: 60, width: 1, height: 1) }
            present(av, animated: true); return }
        if id.hasPrefix("tv:") { // un fotogramma per lo schermo HDMI
            if let d = Data(base64Encoded: String(id.dropFirst(3))), let im = UIImage(data: d) { TVVC.shared?.img.image = im }
            return }
        if id.hasPrefix("out:") { outFeed(id); return }
        if id.hasPrefix("outmap:") { let v = id.dropFirst(7).split(separator: ",").compactMap { Int($0) }; if v.count == 2 { outA = v[0]; outB = v[1]; if outEngine != nil { outStart(outRate) } }; return }
        if id == "outoff" { if !monOn { outStop() }; return }
        if id == "mon:1" { monOn = true; if outEngine == nil, let r = engine?.inputNode.outputFormat(forBus: 0).sampleRate, r > 0 { outStart(r) }; return }
        if id == "mon:0" { monOn = false; oLock.lock(); mR = 0; mW = 0; oLock.unlock(); return }
        if id.hasPrefix("gain:") { let v = id.dropFirst(5).split(separator: ",").compactMap { Float($0) }; if v.count == 2 { gA = v[0]; gB = v[1] }; return }
        if id.hasPrefix("mong:") { if let v = Float(id.dropFirst(5)) { monG = v }; return }
        if id.hasPrefix("ch:") { // quali ingressi della scheda vanno a sinistra e a destra
            let v = id.dropFirst(3).split(separator: ",").compactMap { Int($0) }
            if v.count == 2 { chA = max(0, v[0]); chB = max(0, v[1]) }
            return }
        let ss = AVAudioSession.sharedInstance()
        if id == "play" { // riascolto: audio a volume pieno dall'altoparlante, tasti del volume attivi
            nativeStop(); try? ss.setCategory(.playback, mode: .default, options: []); try? ss.setActive(true); return }
        if id == "rec" { // misura: si torna al microfono
            if ss.category != .playAndRecord { try? ss.setCategory(.playAndRecord, mode: stereoMode ? .default : .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP]); try? ss.setActive(true) }
            return }
        nativeStop()
        applyMic(id, released: false)
    }

    func applyMic(_ id: String, released: Bool) {
        let p = id.components(separatedBy: "|")
        // per lo stereo la pagina deve prima chiudere il suo microfono, altrimenti iOS resta a un canale
        var isSt = false
        if #available(iOS 14.0, *), p.count == 3, p[2] == AVAudioSession.PolarPattern.stereo.rawValue { isSt = true }
        if isSt && !released {
            nativeStop()
            web.evaluateJavaScript("window.arnoReleaseMic&&arnoReleaseMic()") { _, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.applyMic(id, released: true) } }
            return
        }
        let s = AVAudioSession.sharedInstance()
        guard p.count == 3, let port = s.availableInputs?.first(where: { $0.uid == p[0] }) else { return }
        try? s.setPreferredInput(port)
        let n = NSNumber(value: Int(p[1]) ?? -1)
        if let ds = port.dataSources?.first(where: { $0.dataSourceID == n }) {
            var wantStereo = false
            if #available(iOS 14.0, *), p[2] == AVAudioSession.PolarPattern.stereo.rawValue { wantStereo = true }
            var err = ""
            stereoMode = wantStereo
            if wantStereo {
                // lo stereo dei microfoni interni non è permesso in modalità «misura»: si passa alla modalità normale (le elaborazioni restano spente il più possibile)
                // ripartenza pulita della sessione audio (la pagina ha già sospeso il suo audio)
                do { try s.setActive(false) } catch { err = "pausa: \(error.localizedDescription)" }
                try? s.setPreferredInputNumberOfChannels(2)
                try? s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
                try? s.setPreferredInput(port)
                if #available(iOS 14.0, *) { try? ds.setPreferredPolarPattern(.stereo) }
                try? port.setPreferredDataSource(ds)
                do { try s.setActive(true) } catch { err += " attiva: \(error.localizedDescription)" }
                do { try port.setPreferredDataSource(ds) } catch { err = "sorgente: \(error.localizedDescription)" }
                if #available(iOS 14.0, *) {
                    do { try ds.setPreferredPolarPattern(.stereo) } catch { err = "stereo: \(error.localizedDescription)" }
                    // il «canali = 1» rimasto dalla scelta mono va tolto: si chiedono 2 canali (anche se iOS
                    // ne dichiara ancora 1 finché lo stereo non è attivo) e si riprova appena è attivo
                    try? s.setPreferredInputNumberOfChannels(2)
                    try? s.setPreferredInput(port)
                    updateStereoOrientation()
                    for dly in [0.25, 0.7] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + dly) {
                            if s.inputNumberOfChannels < 2 { try? s.setPreferredInputNumberOfChannels(max(2, s.maximumInputNumberOfChannels)); self.updateStereoOrientation() }
                        }
                    }
                }
            } else {
                try? s.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
                try? s.setActive(true)
                if !p[2].isEmpty { try? ds.setPreferredPolarPattern(AVAudioSession.PolarPattern(rawValue: p[2])) }
                try? port.setPreferredDataSource(ds)
            }
            if wantStereo {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    let ch = s.inputNumberOfChannels
                    if ch < 2 && (self.engine?.inputNode.outputFormat(forBus: 0).channelCount ?? 0) < 2 {
                        let msg = "Questo iPhone/iPad non ha dato la ripresa stereo (canali: \(ch), massimo: \(s.maximumInputNumberOfChannels))." + (err.isEmpty ? "" : " Dettaglio: " + err)
                            + " [modo \(s.mode.rawValue), ingresso \(s.currentRoute.inputs.first?.portName ?? "-"), sorgente \(s.inputDataSource?.dataSourceName ?? "-"), schema \(s.inputDataSource?.selectedPolarPattern?.rawValue ?? "-")]"
                        self.web.evaluateJavaScript("(window.appAlert||alert)(\(String(reflecting: msg)))", completionHandler: nil)
                    }
                }
            }
        } else { try? s.setPreferredInputNumberOfChannels(max(1, s.maximumInputNumberOfChannels)) } // scheda audio: tutti i suoi ingressi
        DispatchQueue.main.asyncAfter(deadline: .now() + (isSt ? 1.0 : 0.3)) {
            // con la scheda USB collegata iOS a volte resta sulla scheda: si riprova spegnendo e riaccendendo l'audio
            let ss = AVAudioSession.sharedInstance()
            if ss.currentRoute.inputs.first?.uid != port.uid {
                self.nativeStop(); self.outStop()
                try? ss.setActive(false); try? ss.setPreferredInput(port); try? ss.setActive(true)
                if ss.currentRoute.inputs.first?.uid != port.uid {
                    let now = ss.currentRoute.inputs.first?.portName ?? "-"
                    self.web.evaluateJavaScript("(window.appAlert||alert)(\(String(reflecting: "iOS non ha permesso di passare a «\(port.portName)»: l'ingresso resta «\(now)». Scollega la scheda o scegli di nuovo il microfono."))", completionHandler: nil)
                }
            }
            // con 2 canali la ripresa la fa l'app (la pagina riceverebbe un solo canale)
            let st = AVAudioSession.sharedInstance().inputNumberOfChannels >= 2
            self.sendMics()
            self.web.evaluateJavaScript("window.arnoNativeMode&&arnoNativeMode(true); window.arnoMicChanged&&arnoMicChanged()", completionHandler: nil)
        }
    }

    // --- ripresa nativa a 2 canali, inviata alla pagina a blocchi ---
    var engine: AVAudioEngine?
    var stereoMode = false
    var chA = 0, chB = 1
    var gA: Float = 1, gB: Float = 1, monG: Float = 1   // sensibilità degli ingressi e volume dell'ascolto (dal mixer)
    // --- uscite della scheda: l'audio della pagina arriva qui e va sulle uscite scelte ---
    var outEngine: AVAudioEngine?, outA = 0, outB = 1, outRate: Double = 48000
    var oBuf = [Float](repeating: 0, count: 48000 * 4), oR = 0, oW = 0
    // ascolto dell'ingresso (come l'ARM di ArnoStage): il microfono/ingresso esce sulle uscite scelte
    var monOn = false, mBuf = [Float](repeating: 0, count: 48000 * 2), mR = 0, mW = 0
    let oLock = NSLock()
    func outStop() { outEngine?.stop(); outEngine = nil }
    func outStart(_ rate: Double) {
        outStop(); outRate = rate
        let ss = AVAudioSession.sharedInstance()
        try? ss.setPreferredOutputNumberOfChannels(ss.maximumOutputNumberOfChannels)
        let e = AVAudioEngine()
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return }
        let src = AVAudioSourceNode(format: fmt) { [weak self] _, _, frames, abl -> OSStatus in
            guard let self = self else { return noErr }
            let L = UnsafeMutableAudioBufferListPointer(abl)
            guard L.count >= 2, let p0 = L[0].mData?.assumingMemoryBound(to: Float.self), let p1 = L[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            self.oLock.lock(); let cap = self.oBuf.count, mcap = self.mBuf.count, mono = self.outA == self.outB
            for i in 0..<Int(frames) {
                var a: Float = 0, b: Float = 0
                if (self.oW - self.oR + cap) % cap >= 2 { a = self.oBuf[self.oR]; b = self.oBuf[self.oR + 1]; self.oR = (self.oR + 2) % cap }
                if self.monOn && (self.mW - self.mR + mcap) % mcap >= 2 { a += self.mBuf[self.mR]; b += self.mBuf[self.mR + 1]; self.mR = (self.mR + 2) % mcap }
                if mono { p0[i] = (a + b) * 0.5; p1[i] = 0 } else { p0[i] = a; p1[i] = b }
            }
            self.oLock.unlock(); return noErr
        }
        e.attach(src); e.connect(src, to: e.outputNode, format: fmt)
        let n = Int(e.outputNode.outputFormat(forBus: 0).channelCount)
        var map = [NSNumber](repeating: -1, count: max(n, 2))
        if outA < map.count { map[outA] = 0 }; if outB != outA && outB < map.count { map[outB] = 1 }
        e.outputNode.auAudioUnit.channelMap = map
        do { try e.start(); outEngine = e } catch { outEngine = nil }
    }
    func outFeed(_ msg: String) {
        let parts = msg.split(separator: ":", maxSplits: 2); guard parts.count == 3, let rate = Double(parts[1]), let d = Data(base64Encoded: String(parts[2])) else { return }
        if outEngine == nil || rate != outRate { outStart(rate) }
        d.withUnsafeBytes { raw in
            let q = raw.bindMemory(to: Int16.self); oLock.lock(); let cap = oBuf.count
            for i in 0..<q.count { oBuf[oW] = Float(q[i]) / 32767; oW = (oW + 1) % cap; if oW == oR { oR = (oR + 2) % cap } }
            oLock.unlock() }
    }
    func sendOutInfo() {
        let ss = AVAudioSession.sharedInstance()
        if ss.maximumOutputNumberOfChannels > 2 && ss.outputNumberOfChannels < ss.maximumOutputNumberOfChannels { try? ss.setPreferredOutputNumberOfChannels(ss.maximumOutputNumberOfChannels) }
        // come in ArnoStage: i canali veri li dice il motore audio (iOS li aggiorna con un attimo di ritardo)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            // (niente motore audio di prova qui: all'avvio faceva chiudere l'app)
            if ss.maximumOutputNumberOfChannels > 2 && ss.outputNumberOfChannels < ss.maximumOutputNumberOfChannels { try? ss.setPreferredOutputNumberOfChannels(ss.maximumOutputNumberOfChannels) }
            let n = max(ss.outputNumberOfChannels, ss.maximumOutputNumberOfChannels)
            self.web.evaluateJavaScript("window.arnoOutInfo&&arnoOutInfo(\(n))", completionHandler: nil)
        }
    }
    func nativeStop() { if let e = engine { e.inputNode.removeTap(onBus: 0); e.stop() }; engine = nil }
    var engObs: NSObjectProtocol?
    func nativeStart() {
        nativeStop()
        // la pagina, chiudendo il suo microfono, può far togliere a iOS la registrazione: la si riattiva qui
        let ss = AVAudioSession.sharedInstance()
        if ss.category != .playAndRecord { try? ss.setCategory(.playAndRecord, mode: ss.mode, options: [.defaultToSpeaker, .allowBluetoothA2DP]) }
        try? ss.setActive(true)
        let e = AVAudioEngine(), inp = e.inputNode, fmt = inp.outputFormat(forBus: 0)
        if let o = engObs { NotificationCenter.default.removeObserver(o) }
        engObs = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: .main) { [weak self] _ in
            guard let self = self, self.engine != nil else { return }
            self.nativeStart() }
        let ch = Int(fmt.channelCount), rate = fmt.sampleRate
        guard ch >= 1, rate > 0 else { web.evaluateJavaScript("arnoNativeStarted(0,0)", completionHandler: nil); return }
        inp.installTap(onBus: 0, bufferSize: 4096, format: fmt) { [weak self] buf, _ in
            guard let fd = buf.floatChannelData else { return }
            let n = Int(buf.frameLength)
            let ga = self?.gA ?? 1, gb = self?.gB ?? 1, mg = self?.monG ?? 1
            let ia = min(self?.chA ?? 0, ch - 1), ib = ch > 1 ? min(self?.chB ?? 1, ch - 1) : ia
            var d = Data(count: n * 4)
            d.withUnsafeMutableBytes { raw in
                let q = raw.bindMemory(to: Int16.self)
                for i in 0..<n {
                    let l = fd[ia][i] * ga, r = fd[ib][i] * gb
                    q[2*i] = Int16(max(-1, min(1, l)) * 32767); q[2*i+1] = Int16(max(-1, min(1, r)) * 32767)
                }
                if let me = self, me.monOn { // ascolto: l'ingresso va subito alle uscite
                    me.oLock.lock(); let mcap = me.mBuf.count
                    for i in 0..<n { me.mBuf[me.mW] = fd[ia][i] * ga * mg; me.mBuf[me.mW + 1] = fd[ib][i] * gb * mg; me.mW = (me.mW + 2) % mcap; if me.mW == me.mR { me.mR = (me.mR + 2) % mcap } }
                    me.oLock.unlock()
                    if me.outEngine == nil || me.outRate != rate { DispatchQueue.main.async { if me.monOn && (me.outEngine == nil || me.outRate != rate) { me.outStart(rate) } } }
                }
            }
            var pk: Float = 0
            for i in 0..<n { pk = max(pk, abs(fd[0][i])); if ch > 1 { pk = max(pk, abs(fd[1][i])) } }
            let b = d.base64EncodedString()
            DispatchQueue.main.async { self?.web.evaluateJavaScript("arnoPush('\(b)',\(pk))", completionHandler: nil) }
        }
        do { try e.start(); engine = e; web.evaluateJavaScript("arnoNativeStarted(\(rate),\(min(ch, 2)),\(ch))", completionHandler: nil) }
        catch { inp.removeTap(onBus: 0); web.evaluateJavaScript("arnoNativeStarted(0,0)", completionHandler: nil) }
    }

    func updateStereoOrientation() {
        guard #available(iOS 14.0, *) else { return }
        let o = view.window?.windowScene?.interfaceOrientation ?? .portrait
        let so: AVAudioSession.StereoOrientation
        switch o { case .landscapeLeft: so = .landscapeLeft; case .landscapeRight: so = .landscapeRight; case .portraitUpsideDown: so = .portraitUpsideDown; default: so = .portrait }
        try? AVAudioSession.sharedInstance().setPreferredInputOrientation(so)
    }
    override func viewWillTransition(to size: CGSize, with c: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: c)
        c.animate(alongsideTransition: nil) { _ in self.updateStereoOrientation() }
    }

    func disableSystemGestures(in v: UIView) {
        for g in v.gestureRecognizers ?? [] {
            let n = String(describing: type(of: g))
            if g is UILongPressGestureRecognizer || n.contains("TextSelection") || n.contains("Loupe") || n.contains("Highlight") { g.isEnabled = false }
        }
        if #available(iOS 13.0, *) { for i in v.interactions where String(describing: type(of: i)).contains("Loupe") || String(describing: type(of: i)).contains("TextInteraction") || i is UIContextMenuInteraction { v.removeInteraction(i) } }
        for s in v.subviews { disableSystemGestures(in: s) }
    }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); disableSystemGestures(in: web) }

    func loadPage() {
        if let u = Bundle.main.url(forResource: "index", withExtension: "html"), let h = try? String(contentsOf: u, encoding: .utf8) {
            web.loadHTMLString(h.replacingOccurrences(of: "<span style=\"color:#f5a623;font-size:12px\">PROVA</span>", with: ""), baseURL: WebVC.base)
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { nil }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Annulla", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .destructive) { _ in completionHandler(true) })
        present(a, animated: true)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
}
