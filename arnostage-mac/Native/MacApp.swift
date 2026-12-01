import Cocoa
import WebKit
import AVFoundation
import CoreAudio
import AudioToolbox

// ArnoStage PROVA per Mac (Catalina e successivi) — stesso motore dell'app per iPhone e iPad.
// © 2026 Maurizio Arnone. Tutti i diritti riservati.


// MARK: - Applicazione e menu

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let vc = WebVC()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Bridge.updatePage()
        buildMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "ArnoStage PROVA"
        NSWindow.allowsAutomaticWindowTabbing = false
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 760, height: 520)
        window.backgroundColor = .black
        window.contentViewController = vc
        window.setContentSize(NSSize(width: 1280, height: 820))
        window.center()
        window.setFrameAutosaveName("ArnoStageMacWindow")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        MacMonitor.start()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        let u = URL(fileURLWithPath: filename)
        guard u.pathExtension.lowercased() == "zip" else { return false }
        Inbox.receive(u); return true
    }

    private func item(_ m: NSMenu, _ t: String, _ a: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = [.command], target: AnyObject? = nil) {
        let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; i.target = target; m.addItem(i)
    }
    private func top(_ main: NSMenu, _ t: String, _ fill: (NSMenu) -> Void) -> NSMenu {
        let it = NSMenuItem(); let m = NSMenu(title: t); fill(m); it.submenu = m; main.addItem(it); return m
    }
    private func buildMenu() {
        let main = NSMenu()
        _ = top(main, "ArnoStage") { m in
            item(m, "Informazioni su ArnoStage", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "")
            m.addItem(.separator())
            item(m, "Nascondi ArnoStage", #selector(NSApplication.hide(_:)), "h")
            m.addItem(.separator())
            item(m, "Esci da ArnoStage", #selector(NSApplication.terminate(_:)), "q")
        }
        _ = top(main, "Archivio") { m in
            item(m, "Ricarica l'app", #selector(WebVC.reloadPage), "r", target: vc)
            m.addItem(.separator())
            item(m, "Chiudi finestra", #selector(NSWindow.performClose(_:)), "w")
        }
        _ = top(main, "Modifica") { m in
            item(m, "Annulla", Selector(("undo:")), "z")
            item(m, "Ripeti", Selector(("redo:")), "z", [.command, .shift])
            m.addItem(.separator())
            item(m, "Taglia", #selector(NSText.cut(_:)), "x")
            item(m, "Copia", #selector(NSText.copy(_:)), "c")
            item(m, "Incolla", #selector(NSText.paste(_:)), "v")
            item(m, "Seleziona tutto", #selector(NSText.selectAll(_:)), "a")
        }
        _ = top(main, "Audio") { m in
            item(m, "Scegli la scheda audio di uscita…", #selector(MacAudio.MenuTarget.pick), "", target: MacAudio.menuTarget)
        }
        let w = top(main, "Finestra") { m in
            item(m, "Contrai", #selector(NSWindow.performMiniaturize(_:)), "m")
            item(m, "Zoom", #selector(NSWindow.performZoom(_:)), "")
            item(m, "Schermo intero", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
            m.addItem(.separator())
            item(m, "Mostra la finestra dell'uscita video", #selector(MacMonitor.MenuTarget.show), "", target: MacMonitor.menuTarget)
        }
        NSApp.windowsMenu = w
        NSApp.mainMenu = main
    }
}

// MARK: - Finestra principale: pagina + anteprima video sopra

final class FlippedView: NSView { override var isFlipped: Bool { true } }

final class WebVC: NSViewController {
    let web = Bridge.shared.makeWebView()
    let preview = PreviewView(frame: .zero)
    var locked = false
    override func loadView() {
        let v = FlippedView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820))
        v.wantsLayer = true; v.layer?.backgroundColor = NSColor.black.cgColor
        web.frame = v.bounds; web.autoresizingMask = [.width, .height]
        v.addSubview(web)
        v.addSubview(preview)
        view = v
        Bridge.shared.control = web
        Bridge.shared.webVC = self
    }
    @objc func reloadPage() { web.reload() }
}

/// Anteprima del video nel riquadro della pagina (stesso lettore del monitor), con time code e titoli.
final class PreviewView: NSView {
    private let pl: AVPlayerLayer
    private let box = NSView(frame: .zero)
    let titles = TitlesView(frame: .zero)
    private let tc = NSTextField(labelWithString: "")
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        pl = VideoHub.shared.makeLayer()
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = 10
        box.wantsLayer = true
        box.layer?.addSublayer(pl)
        addSubview(box)
        VideoHub.shared.previewLayer = pl
        addSubview(titles)
        tc.alignment = .center; tc.textColor = .white; tc.isHidden = true
        tc.shadow = { let s = NSShadow(); s.shadowColor = .black; s.shadowBlurRadius = 4; return s }()
        addSubview(tc)
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // i clic arrivano alla pagina sotto
    func place(_ m: [String: Any]) {
        let n: (String) -> CGFloat = { CGFloat((m[$0] as? NSNumber)?.doubleValue ?? 0) }
        let on = (m["on"] as? Bool) ?? false
        let clip = CGRect(x: n("cx"), y: n("cy"), width: n("cw"), height: n("ch"))
        let r = CGRect(x: n("x"), y: n("y"), width: n("w"), height: n("h"))
        isHidden = !on || clip.width < 4 || clip.height < 4
        CATransaction.begin(); CATransaction.setDisableActions(true)
        frame = clip
        let inner = r.offsetBy(dx: -clip.minX, dy: -clip.minY)
        box.frame = inner
        pl.frame = box.bounds
        titles.frame = inner
        layoutTC()
        CATransaction.commit()
    }
    func setTC(_ m: [String: Any]) {
        tc.isHidden = !((m["on"] as? Bool) ?? false)
        tc.textColor = ((m["red"] as? Bool) ?? false) ? NSColor(red: 1, green: 0.16, blue: 0.16, alpha: 1) : .white
        if let t = m["txt"] as? String { tc.stringValue = t }
        layoutTC()
    }
    private func layoutTC() {
        let h = max(14, min(bounds.height * 0.22, bounds.width * 0.11))
        tc.font = NSFont.monospacedDigitSystemFont(ofSize: h, weight: .heavy)
        tc.frame = CGRect(x: 0, y: (bounds.height - h * 1.25) / 2, width: bounds.width, height: h * 1.25)
    }
}

/// Titoli in sovrimpressione (titolatrice).
final class TitlesView: NSView {
    private var labels: [String: (NSTextField, [String: Any])] = [:]
    override var isFlipped: Bool { true }
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer?.masksToBounds = true }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    private static func color(_ h: String?) -> NSColor {
        guard var s = h, s.hasPrefix("#") else { return .white }
        s.removeFirst(); guard s.count == 6, let v = UInt32(s, radix: 16) else { return .white }
        return NSColor(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    private static func font(_ f: String?, _ size: CGFloat) -> NSFont {
        switch f ?? "system" {
        case "serif": return NSFont(name: "Georgia-Bold", size: size) ?? .boldSystemFont(ofSize: size)
        case "mono": return NSFont.monospacedSystemFont(ofSize: size, weight: .bold)
        case "rounded":
            let b = NSFont.systemFont(ofSize: size, weight: .heavy)
            if #available(macOS 11, *), let d = b.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: d, size: size) { return f }
            return b
        case "condensed": return NSFont(name: "AvenirNextCondensed-Heavy", size: size) ?? .boldSystemFont(ofSize: size)
        case "script": return NSFont(name: "SnellRoundhand-Black", size: size) ?? NSFont(name: "SnellRoundhand-Bold", size: size) ?? .systemFont(ofSize: size)
        case "light": return .systemFont(ofSize: size, weight: .light)
        default: return .systemFont(ofSize: size, weight: .heavy)
        }
    }
    func set(_ items: [[String: Any]]) {
        var keep = Set<String>()
        for it in items {
            guard let id = it["id"] as? String else { continue }
            keep.insert(id)
            if let (l, _) = labels[id] { labels[id] = (l, it); style(l, it); continue }
            let l = NSTextField(labelWithString: ""); l.wantsLayer = true; l.maximumNumberOfLines = 0
            addSubview(l); labels[id] = (l, it); style(l, it)
            if (it["fade"] as? Bool) ?? false { l.alphaValue = 0; NSAnimationContext.runAnimationGroup({ c in c.duration = 0.4; l.animator().alphaValue = 1 }) }
        }
        for (id, (l, it)) in labels where !keep.contains(id) {
            labels[id] = nil
            if (it["fade"] as? Bool) ?? false {
                NSAnimationContext.runAnimationGroup({ c in c.duration = 0.4; l.animator().alphaValue = 0 }, completionHandler: { l.removeFromSuperview() })
            } else { l.removeFromSuperview() }
        }
    }
    private func style(_ l: NSTextField, _ it: [String: Any]) {
        let h = max(bounds.height, 1)
        let size = h * CGFloat((it["size"] as? NSNumber)?.doubleValue ?? 8) / 100
        l.font = TitlesView.font(it["font"] as? String, size)
        l.textColor = TitlesView.color(it["color"] as? String)
        l.stringValue = it["text"] as? String ?? ""
        let al = it["align"] as? String ?? "center"
        l.alignment = al == "left" ? .left : al == "right" ? .right : .center
        let bg = it["bg"] as? String ?? "shadow"
        l.drawsBackground = bg == "box"; l.backgroundColor = NSColor.black.withAlphaComponent(0.6)
        l.shadow = bg == "shadow" ? { let s = NSShadow(); s.shadowColor = .black; s.shadowBlurRadius = size * 0.15; return s }() : nil
        l.preferredMaxLayoutWidth = bounds.width * 0.9
        var fit = l.sizeThatFits(NSSize(width: bounds.width * 0.9, height: .greatestFiniteMagnitude))
        if bg == "box" { fit.width += size * 0.6; fit.height += size * 0.2 }
        fit.width = min(fit.width, bounds.width * 0.96)
        var x: CGFloat = al == "left" ? bounds.width * 0.05 : al == "right" ? bounds.width * 0.95 - fit.width : (bounds.width - fit.width) / 2
        var y: CGFloat
        switch it["pos"] as? String ?? "bottom" {
        case "free":
            let px = CGFloat((it["px"] as? NSNumber)?.doubleValue ?? 50) / 100, py = CGFloat((it["py"] as? NSNumber)?.doubleValue ?? 50) / 100
            x = min(max(0, bounds.width * px - fit.width / 2), bounds.width - fit.width)
            y = min(max(0, h * py - fit.height / 2), h - fit.height)
        case "top": y = h * 0.06
        case "center": y = (h - fit.height) / 2
        case "third": y = h * 0.70 - fit.height / 2
        default: y = h * 0.94 - fit.height
        }
        l.frame = CGRect(x: x, y: y, width: fit.width, height: fit.height)
    }
    override func layout() { super.layout(); for (_, (l, it)) in labels { style(l, it) } }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); for (_, (l, it)) in labels { style(l, it) } }
}

// MARK: - Uscita video (secondo schermo / proiettore)

final class MonitorVC: NSViewController {
    private var pl: AVPlayerLayer!
    let titles = TitlesView(frame: .zero)
    override func loadView() {
        let v = FlippedView(frame: NSRect(x: 0, y: 0, width: 960, height: 540))
        v.wantsLayer = true; v.layer?.backgroundColor = NSColor.black.cgColor
        pl = VideoHub.shared.makeLayer()
        v.layer?.addSublayer(pl)
        VideoHub.shared.monitorLayer = pl
        VideoHub.shared.monitorEnabled = VideoHub.shared.monitorEnabled
        titles.autoresizingMask = [.width, .height]; titles.frame = v.bounds
        v.addSubview(titles)
        view = v
    }
    override func viewDidLayout() {
        super.viewDidLayout()
        CATransaction.begin(); CATransaction.setDisableActions(true); pl.frame = view.bounds; CATransaction.commit()
        titles.frame = view.bounds
    }
}

enum MacMonitor {
    static var window: NSWindow?
    static var wanted = true
    static let menuTarget = MenuTarget()
    final class MenuTarget: NSObject { @objc func show() { MacMonitor.open(force: true) } }

    static func start() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in place() }
        if NSScreen.screens.count > 1 { open(force: false) }
    }
    static func update(_ on: Bool) {
        wanted = on
        if on { if window == nil && NSScreen.screens.count > 1 { open(force: false) } }
    }
    /// Su un secondo schermo: a tutto schermo senza bordi. Con un solo schermo: una finestra normale da spostare.
    static func open(force: Bool) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 540), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "ArnoStage · uscita video"
            w.isReleasedWhenClosed = false
            w.backgroundColor = .black
            let vc = MonitorVC(); w.contentViewController = vc
            Bridge.shared.monitorVC = vc
            Bridge.shared.monitorAttached = true
            Bridge.shared.notifyControl()
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                window = nil; Bridge.shared.monitorVC = nil; Bridge.shared.monitorDidDisconnect()
            }
            window = w
        }
        place()
        window?.orderFront(nil)
    }
    static func place() {
        guard let w = window else { return }
        let main = NSApp.mainWindow?.screen ?? NSScreen.main
        if let other = NSScreen.screens.first(where: { $0 != main }) {
            w.styleMask = [.borderless]
            w.setFrame(other.frame, display: true)
            w.level = .normal
        } else if w.styleMask.contains(.borderless) {
            w.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            w.setFrame(NSRect(x: 80, y: 80, width: 960, height: 540), display: true)
        }
    }
}

// MARK: - Scheda audio di uscita (Core Audio)

enum MacAudio {
    struct Dev { let id: AudioDeviceID; let name: String; let uid: String; let outs: Int }
    static let menuTarget = MenuTarget()
    final class MenuTarget: NSObject { @objc func pick() { MacAudio.showPicker() } }

    private static func prop<T>(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ v: inout T) -> Bool {
        var a = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMaster)
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr
    }
    private static func string(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String {
        var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMaster)
        var n: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &n) == noErr, let v = n else { return "" }
        return v.takeRetainedValue() as String
    }
    private static func channels(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Int {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: scope, mElement: kAudioObjectPropertyElementMaster)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16); defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return 0 }
        let abl = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return abl.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
    static func devices() -> [Dev] {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMaster)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.map { Dev(id: $0, name: string($0, kAudioObjectPropertyName), uid: string($0, kAudioDevicePropertyDeviceUID), outs: channels($0, kAudioDevicePropertyScopeOutput)) }
    }
    static func outputs() -> [Dev] { devices().filter { $0.outs > 0 } }
    static func defaultOutput() -> AudioDeviceID {
        var id = AudioDeviceID(0)
        _ = prop(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, &id)
        return id
    }
    static func defaultInput() -> AudioDeviceID {
        var id = AudioDeviceID(0)
        _ = prop(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal, &id)
        return id
    }
    /// scheda scelta (ricordata per nome univoco), altrimenti quella di sistema
    static func chosen() -> Dev? {
        let list = outputs()
        if let uid = UserDefaults.standard.string(forKey: "outUID"), let d = list.first(where: { $0.uid == uid }) { return d }
        let def = defaultOutput()
        return list.first(where: { $0.id == def }) ?? list.first
    }
    static func current() -> Dev { chosen() ?? Dev(id: 0, name: "Mac", uid: "", outs: 2) }
    static func inputChannels() -> Int { channels(defaultInput(), kAudioDevicePropertyScopeInput) }
    static func inputName() -> String { string(defaultInput(), kAudioObjectPropertyName) }

    static func applyOutputDevice(_ engine: AVAudioEngine) {
        guard let d = chosen(), let au = engine.outputNode.audioUnit else { return }
        var cur = AudioDeviceID(0); var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioUnitGetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &cur, &size)
        if cur == d.id { return }
        if engine.isRunning { engine.stop() }
        var id = d.id
        AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
    }

    static func showPicker() {
        let menu = NSMenu(title: "Uscita audio")
        let cur = current().uid
        let sys = NSMenuItem(title: "Come il Mac (uscita di sistema)", action: #selector(Picker.choose(_:)), keyEquivalent: "")
        sys.target = Picker.shared; sys.representedObject = ""; sys.state = UserDefaults.standard.string(forKey: "outUID") == nil ? .on : .off
        menu.addItem(sys); menu.addItem(.separator())
        for d in outputs() {
            let i = NSMenuItem(title: "\(d.name)  ·  \(d.outs) uscite", action: #selector(Picker.choose(_:)), keyEquivalent: "")
            i.target = Picker.shared; i.representedObject = d.uid
            i.state = (UserDefaults.standard.string(forKey: "outUID") != nil && d.uid == cur) ? .on : .off
            menu.addItem(i)
        }
        let loc = NSEvent.mouseLocation
        menu.popUp(positioning: nil, at: loc, in: nil)
    }
    final class Picker: NSObject {
        static let shared = Picker()
        @objc func choose(_ sender: NSMenuItem) {
            let uid = sender.representedObject as? String ?? ""
            if uid.isEmpty { UserDefaults.standard.removeObject(forKey: "outUID") } else { UserDefaults.standard.set(uid, forKey: "outUID") }
            StageEngine.shared.rebuildOutput()
        }
    }
}

/// «Scegli dove esce l'audio» della pagina: sul Mac un elenco delle schede.
enum RoutePicker { static func show() { MacAudio.showPicker() } }

// MARK: - Avvisi, scelta dei file, condivisione

extension Bridge: WKUIDelegate {
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = message; a.addButton(withTitle: "OK"); a.runModal(); completionHandler()
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = message; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Annulla")
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = NSAlert(); a.messageText = prompt
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24)); f.stringValue = defaultText ?? ""; a.accessoryView = f
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Annulla")
        a.window.initialFirstResponder = f
        completionHandler(a.runModal() == .alertFirstButtonReturn ? f.stringValue : nil)
    }
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        if #available(macOS 10.14, *) { p.canChooseDirectories = parameters.allowsDirectories } else { p.canChooseDirectories = false }
        p.canChooseFiles = true
        p.begin { r in completionHandler(r == .OK ? p.urls : nil) }
    }

    /// Salva il backup dove si sceglie (si può creare una nuova cartella, anche su iCloud Drive)
    func saveToFiles(_ url: URL) {
        let p = NSSavePanel(); p.nameFieldStringValue = url.lastPathComponent; p.canCreateDirectories = true
        p.begin { r in
            guard r == .OK, let dst = p.url else { return }
            try? FileManager.default.removeItem(at: dst); try? FileManager.default.copyItem(at: url, to: dst)
            NSWorkspace.shared.activateFileViewerSelecting([dst])
        }
    }

    /// Pacchetto pronto: lo mostra nel Finder e apre la condivisione (AirDrop, Mail, Messaggi…).
    func share(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
        guard let v = webVC?.view else { return }
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: NSRect(x: v.bounds.midX, y: 60, width: 1, height: 1), of: v, preferredEdge: .minY)
    }
}

extension DirPick {
    func pick(from vc: NSViewController, done: @escaping ([String: Any]) -> Void) {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.message = "Scegli la cartella dei brani"
        p.begin { r in
            guard r == .OK, let u = p.url else { done(["ok": false]); return }
            self.copyFolder(u, done)
        }
    }
}

final class ZipPick: NSObject {
    static let shared = ZipPick()
    func pick(from vc: NSViewController, folder: String? = nil, done: @escaping ([String: Any]) -> Void) {
        let p = NSOpenPanel(); p.canChooseDirectories = false; p.allowsMultipleSelection = false; p.allowedFileTypes = ["zip"]
        if let f = folder { let d = Bridge.docDir(f); if FileManager.default.fileExists(atPath: d.path) { p.directoryURL = d } }
        p.begin { r in
            guard r == .OK, let u = p.url else { done(["ok": false]); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let fm = FileManager.default
                let dir = DirPick.tmp.appendingPathComponent("inbox", isDirectory: true)
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let dst = dir.appendingPathComponent(u.lastPathComponent)
                try? fm.removeItem(at: dst)
                let ok = (try? fm.copyItem(at: u, to: dst)) != nil
                let sz = ((try? fm.attributesOfItem(atPath: dst.path))?[.size] as? NSNumber)?.intValue ?? 0
                DispatchQueue.main.async { done(ok ? ["ok": true, "p": "inbox/" + u.lastPathComponent, "size": sz, "name": u.lastPathComponent] : ["ok": false]) }
            }
        }
    }
}
