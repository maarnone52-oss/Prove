import Cocoa
import WebKit
import AVFoundation
import CoreAudio
import AudioToolbox

// ARNOMETER per Mac (Catalina e successivi): stessa pagina dell'app iPhone, impaginazione iPhone,
// motore audio nativo (ingressi e uscite della scheda scelta). © 2026 Maurizio Arnone.

enum CA {
    static func prop<T>(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ v: inout T) -> Bool {
        var a = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMaster)
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr
    }
    static func name(_ id: AudioObjectID) -> String {
        var a = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMaster)
        var s: CFString = "" as CFString; var size = UInt32(MemoryLayout<CFString>.size)
        let r = withUnsafeMutablePointer(to: &s) { AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0) }
        return r == noErr ? s as String : "?"
    }
    static func channels(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Int {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: scope, mElement: kAudioObjectPropertyElementMaster)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16); defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return 0 }
        let l = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return l.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
    static func devices() -> [AudioDeviceID] {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMaster)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids)
        return ids
    }
    static func defaultDev(_ sel: AudioObjectPropertySelector) -> AudioDeviceID {
        var id = AudioDeviceID(0); _ = prop(AudioObjectID(kAudioObjectSystemObject), sel, kAudioObjectPropertyScopeGlobal, &id); return id
    }
    static func setDevice(_ node: AVAudioIONode, _ dev: AudioDeviceID) {
        guard dev != 0, let au = node.audioUnit else { return }
        var d = dev
        AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &d, UInt32(MemoryLayout<AudioDeviceID>.size))
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let vc = WebVC()
    func applicationDidFinishLaunching(_ n: Notification) {
        buildMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 430, height: 900),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "ARNOMETER"
        window.minSize = NSSize(width: 360, height: 380)
        window.backgroundColor = .black
        window.contentViewController = vc
        if let vf = NSScreen.main?.visibleFrame { window.setContentSize(NSSize(width: 430, height: min(932, vf.height - 30))) }
        window.center()
        window.setFrameAutosaveName("ArnometerMac")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    @objc func portrait() { resize(430, 932) }
    @objc func landscape() { resize(932, 430) }
    func resize(_ w: CGFloat, _ h: CGFloat) {
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1400, height: 900)
        window.setContentSize(NSSize(width: min(w, vf.width - 20), height: min(h, vf.height - 30))); window.center()
    }
    private func item(_ m: NSMenu, _ t: String, _ a: Selector?, _ k: String, _ tg: AnyObject? = nil, _ mods: NSEvent.ModifierFlags = [.command]) {
        let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; i.target = tg; m.addItem(i)
    }
    private func buildMenu() {
        let main = NSMenu()
        func top(_ t: String, _ f: (NSMenu) -> Void) -> NSMenu { let it = NSMenuItem(); let m = NSMenu(title: t); f(m); it.submenu = m; main.addItem(it); return m }
        _ = top("ARNOMETER") { m in
            item(m, "Informazioni su ARNOMETER", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "")
            m.addItem(.separator())
            item(m, "Nascondi ARNOMETER", #selector(NSApplication.hide(_:)), "h")
            item(m, "Esci da ARNOMETER", #selector(NSApplication.terminate(_:)), "q")
        }
        _ = top("Modifica") { m in
            item(m, "Taglia", #selector(NSText.cut(_:)), "x"); item(m, "Copia", #selector(NSText.copy(_:)), "c")
            item(m, "Incolla", #selector(NSText.paste(_:)), "v"); item(m, "Seleziona tutto", #selector(NSText.selectAll(_:)), "a")
        }
        let w = top("Finestra") { m in
            item(m, "Verticale (iPhone)", #selector(portrait), "1", self)
            item(m, "Orizzontale (iPhone)", #selector(landscape), "2", self)
            item(m, "Schermo intero", #selector(NSWindow.toggleFullScreen(_:)), "f", nil, [.command, .control])
            item(m, "Contrai", #selector(NSWindow.performMiniaturize(_:)), "m")
            m.addItem(.separator())
            item(m, "Ricarica", #selector(WebVC.reloadPage), "r", vc, [.command, .option])
        }
        NSApp.windowsMenu = w
        NSApp.mainMenu = main
    }
}

final class WebVC: NSViewController, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    static let base = URL(string: "https://maarnone52-oss.github.io/arnometer/")!
    var web: WKWebView!
    var inDev: AudioDeviceID = 0      // ingresso scelto (0 = quello di sistema)

    override func loadView() {
        let c = WKWebViewConfiguration()
        c.mediaTypesRequiringUserActionForPlayback = []
        c.userContentController.add(self, name: "mic")
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 430, height: 900), configuration: c)
        web.uiDelegate = self; web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = false
        web.setValue(false, forKey: "drawsBackground")
        view = web
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        inDev = CA.defaultDev(kAudioHardwarePropertyDefaultInputDevice)
        AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.loadPage(); self.status() } }
    }
    @objc func reloadPage() { nativeStop(); outStop(); loadPage() }
    func loadPage() {
        if let u = Bundle.main.url(forResource: "index", withExtension: "html"), let h = try? String(contentsOf: u, encoding: .utf8) {
            web.loadHTMLString(h.replacingOccurrences(of: "<span style=\"color:#f5a623;font-size:12px\">PROVA</span>", with: ""), baseURL: WebVC.base)
        }
    }
    func js(_ s: String) { web.evaluateJavaScript(s, completionHandler: nil) }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        js("window.arnoNativeMode&&arnoNativeMode(true)")
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        js("window.arnoVer&&arnoVer('\(v)')")
        sendMics()
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = message; a.addButton(withTitle: "OK"); a.runModal(); completionHandler()
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = message; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Annulla")
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = NSAlert(); a.messageText = prompt; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Annulla")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); f.stringValue = defaultText ?? ""; a.accessoryView = f
        completionHandler(a.runModal() == .alertFirstButtonReturn ? f.stringValue : nil)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { loadPage() }

    // --- elenco degli ingressi (microfono del Mac, schede audio) ---
    func sendMics() {
        var l: [[String: String]] = []
        for d in CA.devices() where CA.channels(d, kAudioDevicePropertyScopeInput) > 0 {
            let n = CA.channels(d, kAudioDevicePropertyScopeInput)
            l.append(["id": "mac|\(d)|", "label": CA.name(d) + (n > 1 ? " · \(n) ingressi" : "")])
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["list": l, "cur": "mac|\(inDev)|"]), let j = String(data: data, encoding: .utf8) else { return }
        js("window.arnoSetMics&&arnoSetMics(\(j))")
        let outs = CA.channels(outDev(), kAudioDevicePropertyScopeOutput)
        js("window.arnoOutInfo&&arnoOutInfo(\(max(2, outs)))")
    }
    /// uscita: la stessa scheda dell'ingresso se ha uscite, altrimenti l'uscita di sistema
    func outDev() -> AudioDeviceID {
        if inDev != 0, CA.channels(inDev, kAudioDevicePropertyScopeOutput) > 0 { return inDev }
        return CA.defaultDev(kAudioHardwarePropertyDefaultOutputDevice)
    }

    func userContentController(_ uc: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let id = m.body as? String else { return }
        if id == "nstart" { nativeStart(); return }
        if id == "nstop" { nativeStop(); return }
        if id == "reload" { reloadPage(); return }
        if id == "play" || id == "rec" { return }
        if id.hasPrefix("tv:") { return }
        if id.hasPrefix("share:") {
            let body = id.dropFirst(6); guard let bar = body.firstIndex(of: "|"), let d = Data(base64Encoded: String(body[body.index(after: bar)...])) else { return }
            let name = String(body[..<bar])
            let p = NSSavePanel(); p.nameFieldStringValue = (name.isEmpty ? "ARNOMETER" : name) + ".jpg"; p.allowedFileTypes = ["jpg"]
            if let w = view.window { p.beginSheetModal(for: w) { r in if r == .OK, let u = p.url { try? d.write(to: u) } } }
            return }
        if id.hasPrefix("out:") { outFeed(id); return }
        if id.hasPrefix("outmap:") { let v = id.dropFirst(7).split(separator: ",").compactMap { Int($0) }; if v.count == 2 { outA = v[0]; outB = v[1]; if outEngine != nil { outStart(outRate) } }; return }
        if id == "outoff" { if !monOn { outStop() }; return }
        if id == "mon:1" { monOn = true; if outEngine == nil, let r = engine?.inputNode.outputFormat(forBus: 0).sampleRate, r > 0 { outStart(r) }; return }
        if id == "mon:0" { monOn = false; oLock.lock(); mR = 0; mW = 0; oLock.unlock(); return }
        if id.hasPrefix("gain:") { let v = id.dropFirst(5).split(separator: ",").compactMap { Float($0) }; if v.count == 2 { gA = v[0]; gB = v[1] }; return }
        if id.hasPrefix("mong:") { if let v = Float(id.dropFirst(5)) { monG = v }; return }
        if id.hasPrefix("ch:") { let v = id.dropFirst(3).split(separator: ",").compactMap { Int($0) }; if v.count == 2 { chA = max(0, v[0]); chB = max(0, v[1]) }; return }
        if id.hasPrefix("mac|") {
            let p = id.components(separatedBy: "|")
            if p.count >= 2, let d = UInt32(p[1]) { inDev = d }
            nativeStop(); outStop(); chA = 0; chB = 1
            sendMics()
            js("window.arnoNativeMode&&arnoNativeMode(true); window.arnoMicChanged&&arnoMicChanged()")
        }
    }

    // --- ripresa nativa ---
    var engine: AVAudioEngine?
    var chA = 0, chB = 1
    var gA: Float = 1, gB: Float = 1, monG: Float = 1
    var outEngine: AVAudioEngine?, outA = 0, outB = 1, outRate: Double = 48000
    var oBuf = [Float](repeating: 0, count: 48000 * 4), oR = 0, oW = 0
    var monOn = false, mBuf = [Float](repeating: 0, count: 48000 * 2), mR = 0, mW = 0
    let oLock = NSLock()

    func outStop() { outEngine?.stop(); outEngine = nil }
    func outStart(_ rate: Double) {
        outStop(); outRate = rate
        let e = AVAudioEngine()
        CA.setDevice(e.outputNode, outDev())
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
        if n > 2 {
            var map = [NSNumber](repeating: -1, count: n)
            if outA < n { map[outA] = 0 }; if outB != outA && outB < n { map[outB] = 1 }
            e.outputNode.auAudioUnit.channelMap = map
        }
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
    func nativeStop() { if let e = engine { e.inputNode.removeTap(onBus: 0); e.stop() }; engine = nil; lastPk = 0 }
    var lastPk: Float = 0, pushes = 0
    func status(_ extra: String = "") {
        let a = AVCaptureDevice.authorizationStatus(for: .audio)
        let perm = a == .authorized ? "microfono consentito" : (a == .notDetermined ? "permesso non ancora chiesto" : "MICROFONO NEGATO")
        let db = lastPk > 0 ? String(format: "%.0f dB", 20 * log10(lastPk)) : "silenzio"
        view.window?.title = "ARNOMETER — \(CA.name(inDev)) · \(perm) · \(engine == nil ? "fermo" : "livello \(db)")" + extra
    }
    func askPermission() -> Bool {
        let a = AVCaptureDevice.authorizationStatus(for: .audio)
        if a == .authorized { return true }
        if a == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { if ok { self.nativeStart() } else { self.denied() } } }
            return false
        }
        denied(); return false
    }
    func denied() {
        js("arnoNativeStarted(0,0)")
        let al = NSAlert()
        al.messageText = "ARNOMETER non ha il permesso di usare il microfono"
        al.informativeText = "Apri Preferenze di Sistema > Sicurezza e Privacy > Privacy > Microfono e metti la spunta su ARNOMETER. Poi chiudi e riapri l'app."
        al.addButton(withTitle: "Apri Preferenze"); al.addButton(withTitle: "Annulla")
        if al.runModal() == .alertFirstButtonReturn, let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(u) }
        status()
    }
    func nativeStart() {
        nativeStop()
        guard askPermission() else { return }
        let e = AVAudioEngine(), inp = e.inputNode
        CA.setDevice(inp, inDev)
        let fmt = inp.outputFormat(forBus: 0)
        let ch = Int(fmt.channelCount), rate = fmt.sampleRate
        guard ch >= 1, rate > 0 else { js("arnoNativeStarted(0,0)"); status(" · l'ingresso non ha canali"); return }
        inp.installTap(onBus: 0, bufferSize: 4096, format: fmt) { [weak self] buf, _ in
            guard let fd = buf.floatChannelData, let me = self else { return }
            let n = Int(buf.frameLength)
            let ga = me.gA, gb = me.gB, mg = me.monG
            let ia = min(me.chA, ch - 1), ib = ch > 1 ? min(me.chB, ch - 1) : ia
            var d = Data(count: n * 4)
            d.withUnsafeMutableBytes { raw in
                let q = raw.bindMemory(to: Int16.self)
                for i in 0..<n {
                    let l = fd[ia][i] * ga, r = fd[ib][i] * gb
                    q[2*i] = Int16(max(-1, min(1, l)) * 32767); q[2*i+1] = Int16(max(-1, min(1, r)) * 32767)
                }
            }
            if me.monOn {
                me.oLock.lock(); let mcap = me.mBuf.count
                for i in 0..<n { me.mBuf[me.mW] = fd[ia][i] * ga * mg; me.mBuf[me.mW + 1] = fd[ib][i] * gb * mg; me.mW = (me.mW + 2) % mcap; if me.mW == me.mR { me.mR = (me.mR + 2) % mcap } }
                me.oLock.unlock()
                if me.outEngine == nil || me.outRate != rate { DispatchQueue.main.async { if me.monOn && (me.outEngine == nil || me.outRate != rate) { me.outStart(rate) } } }
            }
            var pk: Float = 0
            for i in 0..<n { pk = max(pk, abs(fd[ia][i])); pk = max(pk, abs(fd[ib][i])) }
            let b = d.base64EncodedString()
            DispatchQueue.main.async { me.js("arnoPush('\(b)',\(pk))"); me.lastPk = pk; me.pushes += 1; if me.pushes % 5 == 0 { me.status() } }
        }
        do { try e.start(); engine = e; js("arnoNativeStarted(\(rate),\(min(ch, 2)),\(ch))"); status(" · \(Int(rate)) Hz \(ch) can.") }
        catch { inp.removeTap(onBus: 0); js("arnoNativeStarted(0,0)"); status(" · errore avvio: \(error.localizedDescription)") }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
