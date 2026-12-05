#if os(iOS)
import UIKit
import UniformTypeIdentifiers
import PhotosUI
#else
import Cocoa
#endif
import WebKit
#if os(iOS)
import Photos
#endif
import AVFoundation

/// Collega la pagina di ArnoStage al motore audio nativo, all'archivio dei file e al monitor HDMI.
final class Bridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = Bridge()
    static let base = URL(string: "arnostage://app/index.html")!
    /// Da qui l'app scarica in silenzio l'ultima versione della pagina (prova).
    static let remote = URL(string: "https://raw.githubusercontent.com/maarnone52-oss/Prove/main/arnostage/index.html")!
    static let local: URL = AppDirs.support.appendingPathComponent("index.html")

    static func updatePage() {
        var r = URLRequest(url: remote, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        URLSession.shared.dataTask(with: r) { d, resp, _ in
            guard let d = d, (resp as? HTTPURLResponse)?.statusCode == 200,
                  let t = String(data: d, encoding: .utf8), t.contains("ArnoStage"), t.contains("</html>") else { return }
            try? FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
            let old = try? Data(contentsOf: local)
            if old == d { return }
            try? d.write(to: local, options: .atomic)
            // avvisa la pagina aperta che c'è una versione nuova pronta
            var ver = ""
            if let r = t.range(of: "const VERSION='") { ver = String(t[r.upperBound...].prefix(while: { $0 != "'" })) }
            DispatchQueue.main.async { Bridge.shared.control?.evaluateJavaScript("window.arnoNewPage&&arnoNewPage('\(ver)')", completionHandler: nil) }
        }.resume()
    }

    var control: WKWebView?
    var monitorVC: MonitorVC?
    weak var webVC: WebVC?
    var monitorAttached = false

    func makeWebView() -> WKWebView {
        let c = WKWebViewConfiguration()
        #if os(iOS)
        c.allowsInlineMediaPlayback = true
        #endif
        c.mediaTypesRequiringUserActionForPlayback = []
        c.websiteDataStore = WKWebsiteDataStore.default()
        c.setURLSchemeHandler(PageScheme(), forURLScheme: "arnostage")
        c.userContentController.add(self, name: "mon")
        #if os(iOS)
        c.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "store")
        c.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "eng")
        #else
        // Catalina non ha le risposte dirette: la pagina riceve le risposte con window.__arnoReply
        c.userContentController.add(self, name: "q")
        c.userContentController.addUserScript(WKUserScript(source: Bridge.macShim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        #endif
        let w = WKWebView(frame: .zero, configuration: c)
        w.navigationDelegate = self
        w.uiDelegate = self
        #if os(iOS)
        w.isOpaque = false
        w.backgroundColor = .black
        w.scrollView.backgroundColor = .black
        w.scrollView.contentInsetAdjustmentBehavior = .never
        w.scrollView.bounces = false
        #else
        w.setValue(false, forKey: "drawsBackground")
        #endif
        w.load(URLRequest(url: Bridge.base))
        StageEngine.shared.onInterrupt = { [weak self] began, was in
            self?.control?.evaluateJavaScript("window.engInterrupted&&window.engInterrupted(\(began),\(was))", completionHandler: nil)
        }
        StageEngine.shared.onChange = { [weak self] in
            self?.control?.evaluateJavaScript("window.engChanged&&window.engChanged()", completionHandler: nil)
        }
        return w
    }

    // Monitor: {t:"show"/"state"/"black", ...}
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        #if os(macOS)
        if message.name == "q", let q = message.body as? [String: Any], let id = q["id"] as? Int, let name = q["h"] as? String, let m = q["m"] as? [String: Any] {
            handleOp(name, m) { [weak self] r, err in self?.macReply(id, r, err) }
            return
        }
        #endif
        guard message.name == "mon", let json = message.body as? String, let d = json.data(using: .utf8),
              let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
        if (m["t"] as? String) == "rect" { webVC?.preview.place(m); return }
        if (m["t"] as? String) == "tc" { webVC?.preview.setTC(m); return }
        if (m["t"] as? String) == "titles" {
            let it = (m["items"] as? [[String: Any]]) ?? []
            webVC?.preview.titles.set(it)
            monitorVC?.titles.set((m["hdmi"] as? Bool) == false ? [] : ((m["hitems"] as? [[String: Any]]) ?? it))
            return
        }
        if (m["t"] as? String) == "lock" { webVC?.locked = (m["on"] as? Bool) ?? false; return }
        VideoHub.shared.handle(m)
        #if os(macOS)
        if (m["t"] as? String) == "hdmi" { MacMonitor.update((m["on"] as? Bool) ?? true) }
        #endif
    }

    static var recPlayer: AVAudioPlayer?
    static func docDir(_ name: String) -> URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(MediaStore.safeName(name), isDirectory: true) }
    func handleOp(_ name: String, _ body: Any, _ replyHandler: @escaping (Any?, String?) -> Void) {
        guard let m = body as? [String: Any], let op = m["op"] as? String else { replyHandler(nil, "messaggio non valido"); return }
        if name == "eng" {
            StageEngine.shared.handle(m) { r in replyHandler(r, nil) }
            return
        }
        switch op {
        case "has":
            let ids = (m["ids"] as? [String]) ?? []
            replyHandler(ids.filter { MediaStore.has($0) }, nil)
        case "put":
            guard let id = m["id"] as? String, let b64 = m["b64"] as? String, let data = Data(base64Encoded: b64) else { replyHandler(nil, "dati non validi"); return }
            let seq = (m["seq"] as? Int) ?? 0, last = (m["last"] as? Bool) ?? false, ext = (m["ext"] as? String) ?? "wav"
            DispatchQueue.global(qos: .userInitiated).async {
                let ok = MediaStore.append(id: id, ext: ext, seq: seq, last: last, data: data)
                DispatchQueue.main.async {
                    if ok && last { VideoHub.shared.fileArrived(id) }
                    replyHandler(ok, ok ? nil : "scrittura non riuscita")
                }
            }
        case "export":   // crea il .zip del progetto e apre Condividi (AirDrop, Messaggi, File…)
            let name = MediaStore.safeName((m["name"] as? String) ?? "Progetto")
            let json = (m["json"] as? String) ?? "{}"
            let files = (m["files"] as? [[String: String]]) ?? []
            DispatchQueue.global(qos: .userInitiated).async {
                var last = Date.distantPast
                let url = ZipOut.make(name: name, json: json, files: files) { done, total, file in
                    let now = Date(); if now.timeIntervalSince(last) < 0.15 && done < total { return }; last = now
                    let f = file.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "'", with: "\\'")
                    DispatchQueue.main.async { self.control?.evaluateJavaScript("window.zipProg&&window.zipProg(\(done),\(total),'\(f)')", completionHandler: nil) }
                }
                DispatchQueue.main.async {
                    guard let url = url else { replyHandler(false, "zip non riuscito"); return }
                    switch (m["dest"] as? String) ?? "share" {
                    case "iphone":
                        let d = Bridge.docDir((m["folder"] as? String) ?? "Backup ArnoStage")
                        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                        let dst = d.appendingPathComponent(url.lastPathComponent)
                        try? FileManager.default.removeItem(at: dst)
                        if (try? FileManager.default.copyItem(at: url, to: dst)) == nil { replyHandler(false, "copia non riuscita"); return }
                        replyHandler(true, nil)
                    case "files": self.saveToFiles(url); replyHandler(true, nil)
                    default: self.share(url); replyHandler(true, nil)
                    }
                }
            }
        case "recplay":   // ascolta una registrazione dall'archivio (id vuoto = ferma)
            Bridge.recPlayer?.stop(); Bridge.recPlayer = nil
            if let id = m["id"] as? String, !id.isEmpty, let u = MediaStore.url(for: id) {
                Bridge.recPlayer = try? AVAudioPlayer(contentsOf: u); Bridge.recPlayer?.play()
            }
            replyHandler(true, nil)
        case "usage":   // memoria occupata dall'app
            let fm = FileManager.default
            func size(_ u: URL) -> Int64 {
                var t: Int64 = 0
                if let e = fm.enumerator(at: u, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey]) {
                    for case let f as URL in e {
                        let v = try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
                        t += Int64(v?.totalFileAllocatedSize ?? v?.fileSize ?? 0)
                    }
                }
                return t
            }
            var files: [String: Int64] = [:]
            if let l = try? fm.contentsOfDirectory(at: MediaStore.dir, includingPropertiesForKeys: [.fileSizeKey]) {
                for f in l { files[f.deletingPathExtension().lastPathComponent] = Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            }
            let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            var dsub: [String: Int64] = [:]
            if let l = try? fm.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil) { for f in l { dsub[f.lastPathComponent] = size(f) } }
            let lib = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            let free = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
            let cap = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity) ?? 0
            replyHandler(["files": files, "media": size(MediaStore.dir), "docs": dsub, "library": size(lib), "tmp": size(fm.temporaryDirectory),
                          "free": free, "cap": cap], nil)
        case "recpos":
            let pl = Bridge.recPlayer
            replyHandler(["t": pl?.currentTime ?? 0, "d": pl?.duration ?? 0, "playing": pl?.isPlaying ?? false], nil)
        case "recseek":
            if let pl = Bridge.recPlayer { pl.currentTime = max(0, min(pl.duration, (m["t"] as? NSNumber)?.doubleValue ?? 0)) }
            replyHandler(true, nil)
        case "recpause":
            if let pl = Bridge.recPlayer { if pl.isPlaying { pl.pause() } else { pl.play() } }
            replyHandler(true, nil)
        case "bkdir":   // cartella dei backup sul dispositivo (File › Sul mio iPhone › ArnoStage)
            let d = Bridge.docDir((m["folder"] as? String) ?? "Backup ArnoStage")
            if (m["create"] as? Bool) == true { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
            replyHandler(["exists": FileManager.default.fileExists(atPath: d.path)], nil)
        case "savephoto":   // salva un video dell'archivio nel rullino di Foto
            #if os(iOS)
            guard let id = m["id"] as? String, let src = MediaStore.url(for: id) else { replyHandler(["ok": false, "err": "file del video non trovato"], nil); return }
            let sz = ((try? FileManager.default.attributesOfItem(atPath: src.path))?[.size] as? NSNumber)?.intValue ?? 0
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ArnoStage-\(Int(Date().timeIntervalSince1970)).mp4")
            try? FileManager.default.removeItem(at: tmp); try? FileManager.default.copyItem(at: src, to: tmp)
            let comp = UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(tmp.path)
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { st in
                guard st == .authorized || st == .limited else { DispatchQueue.main.async { replyHandler(["ok": false, "err": "permesso Foto: \(st.rawValue)"], nil) }; return }
                func save(_ u: URL, _ then: @escaping (Bool, Error?) -> Void) {
                    PHPhotoLibrary.shared().performChanges({ _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: u) }) { ok, e in then(ok, e) }
                }
                func desc(_ e: Error?) -> String { e.map { ($0 as NSError).domain + " " + String(($0 as NSError).code) } ?? "?" }
                save(tmp) { ok, e in
                    if ok { try? FileManager.default.removeItem(at: tmp); DispatchQueue.main.async { replyHandler(["ok": true], nil) }; return }
                    // secondo tentativo: ricodifica semplice in .mov e riprova
                    let mov = FileManager.default.temporaryDirectory.appendingPathComponent("ArnoStage-\(Int(Date().timeIntervalSince1970)).mov")
                    try? FileManager.default.removeItem(at: mov)
                    guard let ex = AVAssetExportSession(asset: AVURLAsset(url: tmp), presetName: AVAssetExportPreset1920x1080) else {
                        DispatchQueue.main.async { replyHandler(["ok": false, "err": desc(e) + " · \(sz / 1024) KB · compatibile: \(comp)"], nil) }; return }
                    ex.outputURL = mov; ex.outputFileType = .mov
                    ex.exportAsynchronously {
                        let c2 = UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(mov.path)
                        save(mov) { ok2, e2 in
                            try? FileManager.default.removeItem(at: tmp); try? FileManager.default.removeItem(at: mov)
                            DispatchQueue.main.async { replyHandler(["ok": ok2, "err": ok2 ? "" : "1) " + desc(e) + " · \(sz / 1024) KB · compatibile: \(comp)  2) export \(ex.status.rawValue) " + desc(ex.error) + " · " + desc(e2) + " · compatibile: \(c2)"], nil) }
                        }
                    }
                }
            }
            #else
            replyHandler(["ok": false, "err": "solo iPhone/iPad"], nil)
            #endif
        case "copyout":   // copia un file dell'archivio in una cartella visibile nell'app File (es. Registrazioni ArnoStage)
            guard let id = m["id"] as? String, let src = MediaStore.url(for: id) else { replyHandler(false, nil); return }
            let dir = Self.docDir((m["folder"] as? String) ?? "Registrazioni ArnoStage")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let base = MediaStore.safeName((m["name"] as? String) ?? id)
            var dst = dir.appendingPathComponent(base + "." + src.pathExtension), n = 2
            while FileManager.default.fileExists(atPath: dst.path) { dst = dir.appendingPathComponent(base + " \(n)." + src.pathExtension); n += 1 }
            replyHandler((try? FileManager.default.copyItem(at: src, to: dst)) != nil, nil)
        case "sharefile":   // condivide un file dell'archivio (es. una registrazione) con un nome leggibile
            guard let id = m["id"] as? String, let src = MediaStore.url(for: id) else { replyHandler(false, nil); return }
            let name = MediaStore.safeName((m["name"] as? String) ?? id) + "." + src.pathExtension
            let dst = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: dst)
            if (try? FileManager.default.copyItem(at: src, to: dst)) == nil { replyHandler(false, nil); return }
            share(dst); replyHandler(true, nil)
        case "extract":   // estrae solo l'audio di un video in .m4a (per l'esportazione «solo audio»)
            guard let id = m["id"] as? String, let nid = m["nid"] as? String, let u = MediaStore.url(for: id) else { replyHandler(nil, "file mancante"); return }
            if let e = MediaStore.url(for: nid) {
                let sz = ((try? FileManager.default.attributesOfItem(atPath: e.path))?[.size] as? NSNumber)?.doubleValue ?? 0
                replyHandler(["ok": true, "size": sz], nil); return
            }
            guard let ex = AVAssetExportSession(asset: AVURLAsset(url: u), presetName: AVAssetExportPresetAppleM4A) else { replyHandler(nil, "estrazione non disponibile"); return }
            let out = MediaStore.dir.appendingPathComponent(MediaStore.safe(nid) + ".m4a.part")
            try? FileManager.default.removeItem(at: out)
            ex.outputURL = out; ex.outputFileType = .m4a
            ex.exportAsynchronously {
                DispatchQueue.main.async {
                    guard ex.status == .completed else { try? FileManager.default.removeItem(at: out); replyHandler(nil, ex.error?.localizedDescription ?? "estrazione non riuscita"); return }
                    let fin = MediaStore.dir.appendingPathComponent(MediaStore.safe(nid) + ".m4a")
                    try? FileManager.default.removeItem(at: fin)
                    try? FileManager.default.moveItem(at: out, to: fin)
                    let sz = ((try? FileManager.default.attributesOfItem(atPath: fin.path))?[.size] as? NSNumber)?.doubleValue ?? 0
                    replyHandler(["ok": true, "size": sz], nil)
                }
            }
        case "pickmusic":   // brani dalla libreria Musica (solo quelli scaricati e senza protezione)
            #if os(iOS)
            guard let vc = webVC else { replyHandler(nil, "nessuna finestra"); return }
            MusicPick.shared.pick(from: vc) { r in replyHandler(r, nil) }
            #else
            replyHandler(["ok": false], nil)
            #endif
        case "pickfiles":
            #if os(iOS)
            guard let vc = webVC else { replyHandler(nil, "nessuna finestra"); return }
            DirPick.shared.pickFiles(from: vc, types: (m["types"] as? String) ?? "audio", multi: (m["multi"] as? Bool) ?? true) { r in replyHandler(r, nil) }
            #else
            replyHandler(["ok": false, "web": true], nil)
            #endif
        case "promo":   // video di presentazione incluso nell'app (funziona senza internet)
            #if os(iOS)
            guard let vc = webVC, let u = Bundle.main.url(forResource: "promo", withExtension: "mp4") else { replyHandler(false, nil); return }
            let p = PromoVC(url: u, lang: (m["lang"] as? String) ?? "it", voice: (m["voice"] as? Bool) ?? true); p.modalPresentationStyle = .fullScreen
            var top: UIViewController = vc; while let q = top.presentedViewController { top = q }
            top.present(p, animated: true); replyHandler(true, nil)
            #else
            replyHandler(false, nil)
            #endif
        case "pickphotos":   // libreria Foto (video o immagini) con il selettore di iOS, senza il menu di sistema
            #if os(iOS)
            guard let vc = webVC else { replyHandler(nil, "nessuna finestra"); return }
            DirPick.shared.pickPhotos(from: vc, types: (m["types"] as? String) ?? "video", multi: (m["multi"] as? Bool) ?? false) { r in replyHandler(r, nil) }
            #else
            replyHandler(["ok": false, "web": true], nil)
            #endif
        case "pickdir":   // sceglie una cartella intera da File e ne copia i brani in una cartella temporanea
            guard let vc = webVC else { replyHandler(nil, "nessuna finestra"); return }
            DirPick.shared.pick(from: vc) { r in replyHandler(r, nil) }
        case "rd":        // legge un pezzo di un file copiato dalla cartella scelta
            guard let p = m["p"] as? String else { replyHandler(nil, "percorso mancante"); return }
            let off = (m["off"] as? Int) ?? 0, len = (m["len"] as? Int) ?? 0
            DispatchQueue.global(qos: .userInitiated).async {
                let u = DirPick.tmp.appendingPathComponent(p)
                var out: String? = nil
                if let h = try? FileHandle(forReadingFrom: u) {
                    try? h.seek(toOffset: UInt64(off))
                    out = h.readData(ofLength: len).base64EncodedString()
                    try? h.close()
                }
                DispatchQueue.main.async { replyHandler(out, out == nil ? "lettura non riuscita" : nil) }
            }
        case "inbox":     // pacchetto ricevuto (AirDrop, «Apri con ArnoStage») in attesa
            if let r = Inbox.pending { Inbox.pending = nil; replyHandler(r, nil) } else { replyHandler(nil, nil) }
        case "unzip":     // apre un pacchetto ArnoStage direttamente nell'archivio dell'app (senza passare dalla pagina)
            guard let p = m["p"] as? String else { replyHandler(nil, "percorso mancante"); return }
            DispatchQueue.global(qos: .userInitiated).async {
                var last = Date.distantPast
                let r = Unzip.project(DirPick.tmp.appendingPathComponent(p)) { done, total in
                    let now = Date(); if now.timeIntervalSince(last) < 0.2 && done < total { return }; last = now
                    DispatchQueue.main.async { self.control?.evaluateJavaScript("window.unzipProg&&window.unzipProg(\(done),\(total))", completionHandler: nil) }
                }
                DispatchQueue.main.async { replyHandler(r, nil) }
            }
        case "pastezip":   // incolla un .zip copiato (da File, iCloud, altre app)
            #if os(iOS)
            let provs = UIPasteboard.general.itemProviders
            guard let pv = provs.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.zip.identifier) || $0.hasItemConformingToTypeIdentifier("com.pkware.zip-archive") }) ?? provs.first(where: { ($0.suggestedName ?? "").lowercased().hasSuffix(".zip") }) else {
                if let s = UIPasteboard.general.string, s.lowercased().contains(".zip") { replyHandler(["ok": false, "why": "link"], nil) } else { replyHandler(["ok": false, "why": "none"], nil) }
                return }
            let tid = pv.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .zip) == true }) ?? UTType.zip.identifier
            pv.loadFileRepresentation(forTypeIdentifier: tid) { url, _ in
                guard let u = url else { DispatchQueue.main.async { replyHandler(["ok": false, "why": "read"], nil) }; return }
                let fm = FileManager.default
                let dir = DirPick.tmp.appendingPathComponent("inbox", isDirectory: true)
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                var nm = pv.suggestedName ?? u.deletingPathExtension().lastPathComponent
                if !nm.lowercased().hasSuffix(".zip") { nm += ".zip" }
                let dst = dir.appendingPathComponent(nm)
                try? fm.removeItem(at: dst)
                let ok = (try? fm.copyItem(at: u, to: dst)) != nil
                let sz = ((try? fm.attributesOfItem(atPath: dst.path))?[.size] as? NSNumber)?.intValue ?? 0
                DispatchQueue.main.async { replyHandler(ok ? ["ok": true, "p": "inbox/" + nm, "size": sz, "name": nm] : ["ok": false, "why": "read"], nil) }
            }
            #else
            replyHandler(["ok": false, "why": "none"], nil)
            #endif
        case "pickzip":   // sceglie un pacchetto .zip da File e lo mette nella cartella temporanea
            guard let vc = webVC else { replyHandler(nil, "nessuna finestra"); return }
            ZipPick.shared.pick(from: vc, folder: m["folder"] as? String) { r in replyHandler(r, nil) }
        case "rdclear":
            try? FileManager.default.removeItem(at: DirPick.tmp)
            replyHandler(true, nil)
        case "clean":   // libera spazio: temporanei e/o cartella Pacchetti
            let fm = FileManager.default
            if (m["tmp"] as? Bool) == true, let l = try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil) {
                for f in l { try? fm.removeItem(at: f) }
            }
            if (m["media"] as? Bool) == true { try? fm.removeItem(at: MediaStore.dir); try? fm.createDirectory(at: MediaStore.dir, withIntermediateDirectories: true) }
            if (m["pkg"] as? Bool) == true {
                let d = fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Pacchetti", isDirectory: true)
                try? fm.removeItem(at: d)
            }
            replyHandler(true, nil)
        case "del":
            if let id = m["id"] as? String { MediaStore.remove(id) }
            replyHandler(true, nil)
        default: replyHandler(nil, "operazione sconosciuta")
        }
    }

    #if os(iOS)
    /// «Salva in File»: finestra di sistema dove si sceglie (o si crea) la cartella, anche su iCloud Drive
    func saveToFiles(_ url: URL) {
        guard let vc = webVC else { return }
        let p = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        p.shouldShowFileExtensions = true
        vc.present(p, animated: true)
    }

    func share(_ url: URL) {
        guard let vc = webVC else { return }
        let a = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        // l'invio (AirDrop) di pacchetti grandi può durare minuti: l'app resta attiva finché la condivisione non è finita
        var bg = UIBackgroundTaskIdentifier.invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "condivisione") { UIApplication.shared.endBackgroundTask(bg); bg = .invalid }
        a.completionWithItemsHandler = { _, _, _, _ in if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid } }
        if let pop = a.popoverPresentationController { pop.sourceView = vc.view; pop.sourceRect = CGRect(x: vc.view.bounds.midX, y: 60, width: 1, height: 1) }
        var top: UIViewController = vc
        while let p = top.presentedViewController { top = p }
        top.present(a, animated: true)
    }
    #endif

    func notifyControl() {
        control?.evaluateJavaScript("window.nativeMonitor&&window.nativeMonitor(\(monitorAttached ? "true" : "false"))", completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        webView.evaluateJavaScript("window.nativeVer='\(v) (\(b))';window.nativeReady&&window.nativeReady()", completionHandler: nil)
        notifyControl()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    func monitorDidDisconnect() { monitorAttached = false; notifyControl() }
}

#if os(iOS)
extension Bridge: WKScriptMessageHandlerWithReply {
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        handleOp(message.name, message.body, replyHandler)
    }
}

final class WebVC: UIViewController {
    let web: WKWebView
    let preview = PreviewView(frame: .zero)
    init(web: WKWebView) { self.web = web; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        web.frame = view.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(web)
        web.addSubview(preview)   // sopra la pagina, segue il riquadro del video
        Bridge.shared.webVC = self
    }
    /// blocco LIVE: i gesti dai bordi (per uscire dall'app o aprire il Centro di Controllo) chiedono un secondo trascinamento
    var locked = false {
        didSet {
            setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
            setNeedsUpdateOfHomeIndicatorAutoHidden()
            UIApplication.shared.isIdleTimerDisabled = locked
        }
    }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { locked ? .all : [] }
    override var prefersHomeIndicatorAutoHidden: Bool { locked }
}
#endif

/// Serve la pagina: copia scaricata se più recente, altrimenti quella inclusa nell'app.
final class PageScheme: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let fm = FileManager.default
        let bundled = Bundle.main.url(forResource: "index", withExtension: "html")
        func mdate(_ u: URL?) -> Date { guard let u = u, let a = try? fm.attributesOfItem(atPath: u.path) else { return .distantPast }; return (a[.modificationDate] as? Date) ?? .distantPast }
        let appDate = max(mdate(bundled), mdate(Bundle.main.executableURL))
        var data: Data? = nil
        if fm.fileExists(atPath: Bridge.local.path), mdate(Bridge.local) > appDate { data = try? Data(contentsOf: Bridge.local) }
        if data == nil, let b = bundled { data = try? Data(contentsOf: b) }
        let body = data ?? Data("<h1>Pagina mancante</h1>".utf8)
        let resp = HTTPURLResponse(url: task.request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                   headerFields: ["Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store"])!
        task.didReceive(resp); task.didReceive(body); task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

#if os(iOS)
extension Bridge: WKUIDelegate {
    private func topVC(_ w: WKWebView) -> UIViewController? {
        var vc = w.window?.rootViewController
        while let p = vc?.presentedViewController { vc = p }
        return vc
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard let vc = topVC(webView) else { completionHandler(); return }
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        vc.present(a, animated: true)
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard let vc = topVC(webView) else { completionHandler(false); return }
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Annulla", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        vc.present(a, animated: true)
    }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        guard let vc = topVC(webView) else { completionHandler(nil); return }
        let a = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        a.addTextField { $0.text = defaultText }
        a.addAction(UIAlertAction(title: "Annulla", style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(a.textFields?.first?.text) })
        vc.present(a, animated: true)
    }
}
#endif

/// Scrive un .zip «senza compressione» (i file audio/video sono già compressi o grandi): arnostage.json + media/.
enum ZipOut {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i); for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }; return c
    }
    static func crc(_ u: URL, _ step: (Int) -> Void = { _ in }) -> (UInt32, UInt64)? {
        guard let h = try? FileHandle(forReadingFrom: u) else { return nil }
        defer { try? h.close() }
        var c: UInt32 = 0xFFFFFFFF, n: UInt64 = 0
        while true {
            let d = h.readData(ofLength: 4 << 20); if d.isEmpty { break }
            n += UInt64(d.count); step(d.count)
            d.withUnsafeBytes { (p: UnsafeRawBufferPointer) in for b in p { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) } }
        }
        return (c ^ 0xFFFFFFFF, n)
    }
    static func make(name: String, json: String, files: [[String: String]], progress: (UInt64, UInt64, String) -> Void = { _, _, _ in }) -> URL? {
        // i pacchetti stanno in Documenti › Pacchetti (visibili anche nell'app File): più affidabili per AirDrop dei file temporanei
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Pacchetti", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let jsonURL = dir.appendingPathComponent("arnostage.json")
        guard (try? json.data(using: .utf8)!.write(to: jsonURL)) != nil else { return nil }
        var entries: [(String, URL)] = [("arnostage.json", jsonURL)]
        for f in files { if let id = f["id"], let path = f["path"], let u = MediaStore.url(for: id) { entries.append((path, u)) } }
        var total: UInt64 = 0
        for (_, u) in entries { total += UInt64(((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.uint64Value ?? 0) }
        total *= 2   // lettura per il controllo + scrittura
        var done: UInt64 = 0
        let out = dir.appendingPathComponent(name + ".arnostage.zip")
        FileManager.default.createFile(atPath: out.path, contents: nil)
        guard let w = try? FileHandle(forWritingTo: out) else { return nil }
        defer { try? w.close() }
        var central = Data(), off: UInt64 = 0, written = 0
        func le16(_ v: Int) -> Data { var x = UInt16(truncatingIfNeeded: v).littleEndian; return Data(bytes: &x, count: 2) }
        func le32(_ v: UInt64) -> Data { var x = UInt32(truncatingIfNeeded: v).littleEndian; return Data(bytes: &x, count: 4) }
        for (path, u) in entries {
            let fname = (path as NSString).lastPathComponent
            guard let (c, size) = crc(u, { done += UInt64($0); progress(done, total, fname) }) else { continue }
            if off > 0xFFFF_FFF0 || size > 0xFFFF_FFF0 { return nil }  // oltre 4 GB non supportato
            let nm = Data(path.utf8)
            var lh = Data(); lh += le32(0x04034b50); lh += le16(20); lh += le16(0x0800); lh += le16(0); lh += le16(0); lh += le16(0x21)
            lh += le32(UInt64(c)); lh += le32(size); lh += le32(size); lh += le16(nm.count); lh += le16(0); lh += nm
            w.write(lh)
            if let r = try? FileHandle(forReadingFrom: u) {
                while true { let d = r.readData(ofLength: 4 << 20); if d.isEmpty { break }; w.write(d); done += UInt64(d.count); progress(done, total, fname) }
                try? r.close()
            }
            var ch = Data(); ch += le32(0x02014b50); ch += le16(20); ch += le16(20); ch += le16(0x0800); ch += le16(0); ch += le16(0); ch += le16(0x21)
            ch += le32(UInt64(c)); ch += le32(size); ch += le32(size); ch += le16(nm.count); ch += le16(0); ch += le16(0); ch += le16(0); ch += le16(0)
            ch += le32(0); ch += le32(off); ch += nm
            central += ch
            off += UInt64(lh.count) + size
            written += 1
        }
        var end = Data(); end += le32(0x06054b50); end += le16(0); end += le16(0); end += le16(written); end += le16(written)
        end += le32(UInt64(central.count)); end += le32(off); end += le16(0)
        w.write(central); w.write(end)
        return out
    }
}


/// Selettore di una cartella intera (File di iOS): copia i file audio/video/zip in una cartella temporanea
final class DirPick: NSObject {
    static let shared = DirPick()
    static var tmp: URL { FileManager.default.temporaryDirectory.appendingPathComponent("dirpick", isDirectory: true) }
    fileprivate var done: (([String: Any]) -> Void)?
    private let exts: Set<String> = ["wav","aif","aiff","mp3","m4a","aac","caf","flac","mp4","mov","m4v","zip","json"]

    #if os(iOS)
    var filesMode = false
    /// sceglie uno o più file audio da File (senza il menu Foto/Fotocamera)
    func pickFiles(from vc: UIViewController, types: String = "audio", multi: Bool = true, done: @escaping ([String: Any]) -> Void) {
        self.done = done
        filesMode = true
        var ut: [UTType] = []
        for t in types.split(separator: ",") {
            switch t {
            case "audio": ut.append(.audio)
            case "video": ut += [.movie, .video, .mpeg4Movie, .quickTimeMovie]
            case "image": ut.append(.image)
            case "zip": ut.append(.zip)
            case "json": ut.append(.json)
            default: ut.append(.item)
            }
        }
        if ut.isEmpty { ut = [.item] }
        let p = UIDocumentPickerViewController(forOpeningContentTypes: ut, asCopy: true)
        p.delegate = self
        p.allowsMultipleSelection = multi
        var top: UIViewController = vc
        while let q = top.presentedViewController { top = q }
        top.present(p, animated: true)
    }
    func copyFiles(_ urls: [URL], _ cb: (([String: Any]) -> Void)?) {
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            try? fm.removeItem(at: DirPick.tmp)
            try? fm.createDirectory(at: DirPick.tmp, withIntermediateDirectories: true)
            var files: [[String: Any]] = []
            for u in urls {
                let acc = u.startAccessingSecurityScopedResource()
                let dst = DirPick.tmp.appendingPathComponent(u.lastPathComponent)
                try? fm.removeItem(at: dst)
                if (try? fm.copyItem(at: u, to: dst)) != nil, let sz = (try? fm.attributesOfItem(atPath: dst.path)[.size] as? NSNumber)?.intValue {
                    files.append(["p": u.lastPathComponent, "size": sz])
                }
                if acc { u.stopAccessingSecurityScopedResource() }
            }
            DispatchQueue.main.async { cb?(["ok": true, "name": "File", "files": files]) }
        }
    }
    func pick(from vc: UIViewController, done: @escaping ([String: Any]) -> Void) {
        self.done = done
        filesMode = false
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        p.delegate = self
        p.allowsMultipleSelection = false
        var top: UIViewController = vc
        while let q = top.presentedViewController { top = q }
        top.present(p, animated: true)
    }
    #endif
    func copyFolder(_ dir: URL, _ cb: (([String: Any]) -> Void)?) {
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            try? fm.removeItem(at: DirPick.tmp)
            try? fm.createDirectory(at: DirPick.tmp, withIntermediateDirectories: true)
            let acc = dir.startAccessingSecurityScopedResource()
            defer { if acc { dir.stopAccessingSecurityScopedResource() } }
            var files: [[String: Any]] = []
            let name = dir.lastPathComponent
            var coordErr: NSError?
            NSFileCoordinator().coordinate(readingItemAt: dir, options: [], error: &coordErr) { root in
                guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { return }
                let base = root.standardizedFileURL.path
                for case let u as URL in en {
                    guard (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                          self.exts.contains(u.pathExtension.lowercased()) else { continue }
                    var rel = u.standardizedFileURL.path
                    if rel.hasPrefix(base) { rel = String(rel.dropFirst(base.count)) }
                    rel = rel.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    let dst = DirPick.tmp.appendingPathComponent(name).appendingPathComponent(rel)
                    try? fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                    do { try fm.copyItem(at: u, to: dst) } catch { continue }
                    let sz = ((try? fm.attributesOfItem(atPath: dst.path))?[.size] as? NSNumber)?.intValue ?? 0
                    files.append(["p": name + "/" + rel, "size": sz])
                }
            }
            DispatchQueue.main.async { cb?(["ok": true, "name": name, "files": files]) }
        }
    }
}
#if os(iOS)
extension DirPick: PHPickerViewControllerDelegate {
    func pickPhotos(from vc: UIViewController, types: String, multi: Bool, done: @escaping ([String: Any]) -> Void) {
        self.done = done
        var c = PHPickerConfiguration()
        c.filter = types.contains("image") && types.contains("video") ? .any(of: [.videos, .images]) : (types.contains("image") ? .images : .videos)
        c.selectionLimit = multi ? 0 : 1
        c.preferredAssetRepresentationMode = .current
        let p = PHPickerViewController(configuration: c)
        p.delegate = self
        var top: UIViewController = vc
        while let q = top.presentedViewController { top = q }
        top.present(p, animated: true)
    }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let cb = done; done = nil
        guard !results.isEmpty else { cb?(["ok": false]); return }
        let fm = FileManager.default
        try? fm.removeItem(at: DirPick.tmp)
        try? fm.createDirectory(at: DirPick.tmp, withIntermediateDirectories: true)
        var files: [[String: Any]] = []
        let g = DispatchGroup(), lk = NSLock()
        for r in results {
            let ip = r.itemProvider
            let tid = ip.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .movie) == true } ?? ip.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
            guard let t = tid else { continue }
            g.enter()
            ip.loadFileRepresentation(forTypeIdentifier: t) { url, _ in
                defer { g.leave() }
                guard let url = url else { return }
                var name = url.lastPathComponent
                if let sn = ip.suggestedName, !sn.isEmpty { name = sn + "." + url.pathExtension }
                let dst = DirPick.tmp.appendingPathComponent(name)
                try? fm.removeItem(at: dst)
                if (try? fm.copyItem(at: url, to: dst)) != nil, let sz = (try? fm.attributesOfItem(atPath: dst.path)[.size] as? NSNumber)?.intValue {
                    lk.lock(); files.append(["p": name, "size": sz]); lk.unlock()
                }
            }
        }
        g.notify(queue: .main) { cb?(["ok": true, "name": "Foto", "files": files]) }
    }
}
extension DirPick: UIDocumentPickerDelegate {
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        done?(["ok": false]); done = nil
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let dir = urls.first else { done?(["ok": false]); done = nil; return }
        let cb = done; done = nil
        if filesMode { filesMode = false; copyFiles(urls, cb); return }
        copyFolder(dir, cb)
    }
}
#endif


/// Pacchetti .zip ricevuti da altre app: copiati nella cartella temporanea e passati alla pagina
enum Inbox {
    static var pending: [String: Any]?
    static func receive(_ url: URL) {
        let acc = url.startAccessingSecurityScopedResource()
        defer { if acc { url.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let dir = DirPick.tmp.appendingPathComponent("inbox", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = url.lastPathComponent
        let dst = dir.appendingPathComponent(name)
        try? fm.removeItem(at: dst)
        do { try fm.copyItem(at: url, to: dst) } catch { return }
        let sz = ((try? fm.attributesOfItem(atPath: dst.path))?[.size] as? NSNumber)?.intValue ?? 0
        let info: [String: Any] = ["p": "inbox/" + name, "size": sz, "name": name]
        pending = info
        let js = "window.inboxZip&&window.inboxZip('inbox/" + name.replacingOccurrences(of: "'", with: "\\'") + "',\(sz),'" + name.replacingOccurrences(of: "'", with: "\\'") + "')"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            guard pending != nil, let w = Bridge.shared.control else { return }
            w.evaluateJavaScript(js, completionHandler: nil)
        }
    }
}


/// Legge un pacchetto .zip «stored» (come quelli creati da ArnoStage) e copia i file media nell'archivio dell'app
enum Unzip {
    static func project(_ url: URL, progress: (UInt64, UInt64) -> Void) -> [String: Any] {
        guard let h = try? FileHandle(forReadingFrom: url) else { return ["ok": false, "err": "open"] }
        defer { try? h.close() }
        let size = h.seekToEndOfFile()
        let tailLen = min(size, 65558)
        try? h.seek(toOffset: size - tailLen)
        let tail = h.readData(ofLength: Int(tailLen))
        func u16(_ d: Data, _ i: Int) -> Int { Int(d[d.startIndex + i]) | Int(d[d.startIndex + i + 1]) << 8 }
        func u32(_ d: Data, _ i: Int) -> UInt64 { UInt64(u16(d, i)) | UInt64(u16(d, i + 2)) << 16 }
        var eocd = -1
        if tail.count >= 22 { var i = tail.count - 22; while i >= 0 { if u32(tail, i) == 0x06054b50 { eocd = i; break }; i -= 1 } }
        guard eocd >= 0 else { return ["ok": false, "err": "zip"] }
        let n = u16(tail, eocd + 10), cdSize = u32(tail, eocd + 12), cdOff = u32(tail, eocd + 16)
        try? h.seek(toOffset: cdOff)
        let cd = h.readData(ofLength: Int(cdSize))
        struct E { let name: String; let method: Int; let size: UInt64; let off: UInt64 }
        var list: [E] = []; var q = 0
        for _ in 0..<n {
            guard q + 46 <= cd.count, u32(cd, q) == 0x02014b50 else { break }
            let meth = u16(cd, q + 10), csz = u32(cd, q + 20), nl = u16(cd, q + 28), xl = u16(cd, q + 30), cl = u16(cd, q + 32), lo = u32(cd, q + 42)
            let nm = String(data: cd.subdata(in: (cd.startIndex + q + 46)..<(cd.startIndex + q + 46 + nl)), encoding: .utf8) ?? ""
            list.append(E(name: nm, method: meth, size: csz, off: lo)); q += 46 + nl + xl + cl
        }
        guard let je = list.first(where: { $0.name == "arnostage.json" }), je.method == 0 else { return ["ok": false, "err": "notproject"] }
        func dataStart(_ e: E) -> UInt64 { try? h.seek(toOffset: e.off); let lh = h.readData(ofLength: 30); guard lh.count == 30 else { return e.off }; return e.off + 30 + UInt64(u16(lh, 26)) + UInt64(u16(lh, 28)) }
        try? h.seek(toOffset: dataStart(je))
        let json = String(data: h.readData(ofLength: Int(je.size)), encoding: .utf8) ?? ""
        let media = list.filter { $0.name.hasPrefix("media/") && !$0.name.hasSuffix("/") }
        let total = media.reduce(UInt64(0)) { $0 + $1.size }
        var done: UInt64 = 0
        var got: [String: UInt64] = [:]; var bad: [String] = []
        for e in media {
            let fname = (e.name as NSString).lastPathComponent
            let id = (fname as NSString).deletingPathExtension, ext = (fname as NSString).pathExtension
            if e.method != 0 { bad.append(id); continue }
            if MediaStore.has(id) { got[id] = e.size; done += e.size; progress(done, total); continue }
            let part = MediaStore.dir.appendingPathComponent(MediaStore.safe(id) + ".part")
            try? FileManager.default.removeItem(at: part)
            FileManager.default.createFile(atPath: part.path, contents: nil)
            guard let w = try? FileHandle(forWritingTo: part) else { bad.append(id); continue }
            try? h.seek(toOffset: dataStart(e))
            var left = e.size
            while left > 0 {
                let d = h.readData(ofLength: Int(min(left, 4 << 20))); if d.isEmpty { break }
                w.write(d); left -= UInt64(d.count); done += UInt64(d.count); progress(done, total)
            }
            try? w.close()
            if left > 0 { try? FileManager.default.removeItem(at: part); bad.append(id); continue }
            let e2 = MediaStore.safe(ext).isEmpty ? "bin" : MediaStore.safe(ext).lowercased()
            try? FileManager.default.moveItem(at: part, to: MediaStore.dir.appendingPathComponent(MediaStore.safe(id) + "." + e2))
            got[id] = e.size
        }
        return ["ok": true, "json": json, "got": got, "bad": bad]
    }
}

#if os(iOS)
/// Selettore di un pacchetto .zip da File
final class ZipPick: NSObject, UIDocumentPickerDelegate {
    static let shared = ZipPick()
    private var done: (([String: Any]) -> Void)?
    func pick(from vc: UIViewController, folder: String? = nil, done: @escaping ([String: Any]) -> Void) {
        self.done = done
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.zip], asCopy: true)
        if let f = folder { let d = Bridge.docDir(f); if FileManager.default.fileExists(atPath: d.path) { p.directoryURL = d } }
        p.delegate = self
        var top: UIViewController = vc
        while let q = top.presentedViewController { top = q }
        top.present(p, animated: true)
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done?(["ok": false]); done = nil }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let u = urls.first else { done?(["ok": false]); done = nil; return }
        let cb = done; done = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let dir = DirPick.tmp.appendingPathComponent("inbox", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let dst = dir.appendingPathComponent(u.lastPathComponent)
            try? fm.removeItem(at: dst)
            var ok = (try? fm.moveItem(at: u, to: dst)) != nil
            if !ok { ok = (try? fm.copyItem(at: u, to: dst)) != nil }
            let sz = ((try? fm.attributesOfItem(atPath: dst.path))?[.size] as? NSNumber)?.intValue ?? 0
            DispatchQueue.main.async { cb?(ok ? ["ok": true, "p": "inbox/" + u.lastPathComponent, "size": sz, "name": u.lastPathComponent] : ["ok": false]) }
        }
    }
}
#endif

#if os(macOS)
extension Bridge {
    /// Sostituto di WKScriptMessageHandlerWithReply (non c'è su Catalina): stesso uso dalla pagina, con promesse.
    static let macShim = """
    (function(){var n=0,P={};window.__arnoReply=function(id,v,e){var p=P[id];if(!p)return;delete P[id];e?p[1](new Error(e)):p[0](v);};
    function H(h){return{postMessage:function(m){return new Promise(function(ok,ko){var id=++n;P[id]=[ok,ko];window.webkit.messageHandlers.q.postMessage({id:id,h:h,m:m});});}};}
    window.__arnoMH={eng:H('eng'),store:H('store'),mon:window.webkit.messageHandlers.mon};})();
    """
    func macReply(_ id: Int, _ r: Any?, _ err: String?) {
        var js = "window.__arnoReply(\(id),null,null)"
        let v: Any = r ?? NSNull()
        if let d = try? JSONSerialization.data(withJSONObject: [v], options: [.fragmentsAllowed]), let t = String(data: d, encoding: .utf8) {
            let e = err.map { "'" + $0.replacingOccurrences(of: "'", with: " ") + "'" } ?? "null"
            js = "window.__arnoReply(\(id),\(t)[0],\(e))"
        }
        control?.evaluateJavaScript(js, completionHandler: nil)
    }
}
#endif


#if os(iOS)
import MediaPlayer
/// Sceglie brani dalla libreria Musica e li esporta in .m4a nella cartella temporanea (come una cartella scelta)
final class MusicPick: NSObject, MPMediaPickerControllerDelegate {
    static let shared = MusicPick()
    private var done: (([String: Any]) -> Void)?
    func pick(from vc: UIViewController, done: @escaping ([String: Any]) -> Void) {
        self.done = done
        MPMediaLibrary.requestAuthorization { st in
            DispatchQueue.main.async {
                guard st == .authorized else { done(["ok": false, "err": "denied"]); self.done = nil; return }
                let p = MPMediaPickerController(mediaTypes: .music)
                p.allowsPickingMultipleItems = true
                p.showsCloudItems = false
                p.delegate = self
                var top: UIViewController = vc
                while let q = top.presentedViewController { top = q }
                top.present(p, animated: true)
            }
        }
    }
    func mediaPickerDidCancel(_ mediaPicker: MPMediaPickerController) {
        mediaPicker.dismiss(animated: true); done?(["ok": false]); done = nil
    }
    func mediaPicker(_ mediaPicker: MPMediaPickerController, didPickMediaItems col: MPMediaItemCollection) {
        mediaPicker.dismiss(animated: true)
        let items = col.items
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            try? fm.removeItem(at: DirPick.tmp)
            try? fm.createDirectory(at: DirPick.tmp, withIntermediateDirectories: true)
            var files: [[String: Any]] = []
            var skipped = 0
            let g = DispatchGroup()
            for (i, it) in items.enumerated() {
                guard let u = it.assetURL else { skipped += 1; continue }
                let asset = AVURLAsset(url: u)
                guard let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { skipped += 1; continue }
                let title = MediaStore.safeName(it.title ?? "Brano \(i + 1)")
                let name = String(format: "%02d %@.m4a", i + 1, title)
                let out = DirPick.tmp.appendingPathComponent(name)
                ex.outputURL = out
                ex.outputFileType = .m4a
                g.enter()
                ex.exportAsynchronously {
                    if ex.status == .completed, let sz = (try? fm.attributesOfItem(atPath: out.path)[.size] as? NSNumber)?.intValue {
                        DispatchQueue.main.sync { files.append(["p": name, "size": sz]) }
                    } else { DispatchQueue.main.sync { skipped += 1 } }
                    g.leave()
                }
                g.wait()
            }
            files.sort { ($0["p"] as? String ?? "") < ($1["p"] as? String ?? "") }
            DispatchQueue.main.async { self.done?(["ok": true, "name": "Musica", "files": files, "skipped": skipped]); self.done = nil }
        }
    }
}
#endif

#if os(iOS)
/// Video di presentazione a schermo intero: nessun comando sopra, tocco = pausa/riprendi, si chiude alla fine o con «Chiudi».
final class PromoVC: UIViewController {
    private let player: AVPlayer
    private let pl: AVPlayerLayer
    private let lang: String, voiceOn: Bool
    private let synth = AVSpeechSynthesizer()
    private var obs: Any?
    private var spoken = Set<Int>()
    // commento parlato: (secondo, testo) per lingua, una frase per scena
    private static let lines: [String: [(Double, String)]] = [
        "it": [(0.3, "ArnoStage. Basi, click e video, per suonare dal vivo."), (3.4, "Pad luminosi, pensati per il palco."), (6.8, "Le tue scalette, sempre pronte."), (10.2, "Multitraccia, con forme d'onda, mute e solo."), (13.6, "Un mixer completo, con uscite separate."), (16.8, "Effetti sugli ingressi."), (19.9, "ArnoStage, per iPhone e iPad.")],
        "en": [(0.3, "ArnoStage. Backing tracks, click and video, for playing live."), (3.4, "Glowing pads, made for the stage."), (6.8, "Your set lists, always ready."), (10.2, "Multitrack, with waveforms, mute and solo."), (13.6, "A full mixer, with separate outputs."), (16.8, "Effects on your inputs."), (19.9, "ArnoStage, for iPhone and iPad.")]]
    init(url: URL, lang: String = "it", voice: Bool = true) { player = AVPlayer(url: url); pl = AVPlayerLayer(player: player); self.lang = lang == "it" ? "it" : "en"; voiceOn = voice; super.init(nibName: nil, bundle: nil) }
    private func bestVoice() -> AVSpeechSynthesisVoice? {
        let code = lang == "it" ? "it-IT" : "en-US"
        let vs = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == code || $0.language.hasPrefix(lang) }
        return vs.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: code)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .black
        pl.videoGravity = .resizeAspect; view.layer.addSublayer(pl)
        let b = UIButton(type: .system); b.setTitle(Locale.preferredLanguages.first?.hasPrefix("it") == true ? "Chiudi" : "Close", for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold); b.tintColor = .white; b.backgroundColor = UIColor(white: 0.2, alpha: 0.85); b.layer.cornerRadius = 10
        b.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(b)
        NSLayoutConstraint.activate([b.centerXAnchor.constraint(equalTo: view.centerXAnchor), b.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8), b.widthAnchor.constraint(equalToConstant: 140), b.heightAnchor.constraint(equalToConstant: 42)])
        b.addTarget(self, action: #selector(close), for: .touchUpInside)
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggle)))
        NotificationCenter.default.addObserver(self, selector: #selector(close), name: .AVPlayerItemDidPlayToEndTime, object: player.currentItem)
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); pl.frame = view.bounds.inset(by: UIEdgeInsets(top: view.safeAreaInsets.top, left: 0, bottom: view.safeAreaInsets.bottom + 56, right: 0)) }
    override func viewDidAppear(_ a: Bool) {
        super.viewDidAppear(a); player.play()
        guard voiceOn, let L = PromoVC.lines[lang] else { return }
        let v = bestVoice()
        obs = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] t in
            guard let self = self, self.player.rate > 0 else { return }
            let s = t.seconds
            for (i, l) in L.enumerated() where !self.spoken.contains(i) && s >= l.0 && s < l.0 + 1.5 {
                self.spoken.insert(i); let u = AVSpeechUtterance(string: l.1); u.voice = v; u.rate = 0.5; u.volume = 1; self.synth.speak(u)
            }
        }
    }
    override func viewWillDisappear(_ a: Bool) { super.viewWillDisappear(a); synth.stopSpeaking(at: .immediate); if let o = obs { player.removeTimeObserver(o) } }
    @objc private func toggle() { if player.rate > 0 { player.pause(); synth.pauseSpeaking(at: .word) } else { player.play(); synth.continueSpeaking() } }
    @objc private func close() { player.pause(); dismiss(animated: true) }
}
#endif
