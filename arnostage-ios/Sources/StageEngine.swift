import Foundation
import AVFoundation
#if os(iOS)
import UIKit
#endif

/// Motore audio di ArnoStage: suona insieme tutte le tracce del brano (base stereo, click, ecc.),
/// ognuna con volume, panorama, muto e uscita della scheda audio scelti dal mixer della pagina.
/// Gli ingressi della scheda possono andare in uscita (per suonare sulle basi).
final class StageEngine {
    static let shared = StageEngine()

    /// Una traccia decodificata: campioni a 16 bit interlacciati (1 o 2 canali).
    final class Track {
        let sr: Double, ch: Int, frames: Int
        let data: UnsafeMutablePointer<Int16>
        init(sr: Double, ch: Int, frames: Int, data: UnsafeMutablePointer<Int16>) { self.sr = sr; self.ch = ch; self.frames = frames; self.data = data }
        deinit { data.deallocate() }
        var duration: Double { sr > 0 ? Double(frames) / sr : 0 }
    }

    /// Una striscia del mixer pronta per il thread audio.
    private final class Voice {
        let tr: Track
        var gL: Float = 1, gR: Float = 1, out = 0, st = true
        var rec = true  // va nella registrazione (no click e start)
        var off = 0.0   // ritardo in secondi (audio del video spostato col sync)
        init(_ t: Track) { tr = t }
    }

    private var tracks: [String: Track] = [:]
    private var waiting: [String: [(Any?) -> Void]] = [:]
    private var voices: [Voice] = []
    private var stripIds: [String] = []

    private var engine = AVAudioEngine()
    private var engineUsedInput = false
    private var source: AVAudioNode?
    private var sink: AVAudioNode?
    private(set) var channels = 2
    private var hwRate = 48000.0
    private var observing = false
    private var needRebuild = false
    private var lastRebuild = Date.distantPast
    private var rebuildPending = false
    var onChange: (() -> Void)?
    /// interruzione iniziata (true, stava suonando) o finita (false)
    var onInterrupt: ((Bool, Bool) -> Void)?

    private let lockP: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1); p.initialize(to: os_unfair_lock()); return p
    }()
    private func lock() { os_unfair_lock_lock(lockP) }
    private func unlock() { os_unfair_lock_unlock(lockP) }
    private let outs = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: 128)
    /// picchi per gli indicatori di livello (uno per striscia, più l'ingresso)
    private let peaks: UnsafeMutablePointer<Float> = { let p = UnsafeMutablePointer<Float>.allocate(capacity: 66); p.initialize(repeating: 0, count: 66); return p }()

    private var playing = false
    private var ended = false
    private var pos = 0.0                 // secondi
    private var length = 0.0
    private var master: Float = 1
    private var mono = false

    // Ingressi della scheda
    private(set) var inOn = false
    /// strisce degli ingressi (per suonare sulle basi): canali della scheda, volume, uscita
    private struct InStrip { var a = 0, b = -1, g: Float = 1, out = 0, st = true, mute = false }
    private var inStrips: [InStrip] = []
    private var fxs: [FXChain] = []
    private var countKey = ""
    private var recFile: AVAudioFile?
    private var recPaused = false
    private var recRate = 48000.0
    private let recQ = DispatchQueue(label: "arnostage.rec")

    private func installRecTap() {
        guard let src = source else { return }
        src.removeTap(onBus: 0)
        let fmt = src.outputFormat(forBus: 0)
        src.installTap(onBus: 0, bufferSize: 4096, format: fmt) { [weak self] buf, _ in self?.recWrite(buf) }
    }

    private var recOn = false
    private var recMarks: [(t: Double, id: String, vt: Double, play: Bool)] = []
    private var recAudioURL: URL?
    private var recTits: [(t: Double, items: [[String: Any]])] = []
    private let recL = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
    private let recR = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
    private let recRingN = 1 << 18
    private lazy var recRing: UnsafeMutablePointer<Float> = { let p = UnsafeMutablePointer<Float>.allocate(capacity: 2 << 18); p.initialize(repeating: 0, count: 2 << 18); return p }()
    private var recW = 0, recRd = 0

    /// thread audio: mette i campioni da registrare nell'anello
    private func recPush(_ n: Int) {
        var w = recW
        for f in 0..<n { let k = (w & (recRingN - 1)) * 2; recRing[k] = recL[f]; recRing[k + 1] = recR[f]; w += 1 }
        recW = w
    }

    /// chiamata dal «tap» (non dal thread audio): scrive nel file quello che è arrivato
    private func recWrite(_ buf: AVAudioPCMBuffer) {
        recQ.sync {
            let w = recW
            var avail = w - recRd
            if avail > recRingN { recRd = w - recRingN; avail = recRingN }
            guard avail > 0 else { return }
            guard let f = recFile, !recPaused else { recRd = w; return }
            guard let out = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(avail)), let o = out.floatChannelData else { recRd = w; return }
            out.frameLength = AVAudioFrameCount(avail)
            for i in 0..<avail { let k = ((recRd + i) & (recRingN - 1)) * 2; o[0][i] = recRing[k]; o[1][i] = recRing[k + 1] }
            recRd = w
            try? f.write(from: out)
        }
    }
    private var fxRate = 0.0
    private let maxIn = 32
    private var capCh = 0
    private var inChannels = 0
    private let ringSize = 16384
    private let rings = UnsafeMutablePointer<Float>.allocate(capacity: 16384 * 32)
    private var ringW = 0, ringR = 0
    private let ringLock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1); p.initialize(to: os_unfair_lock()); return p
    }()
    private let inPeaks: UnsafeMutablePointer<Float> = { let p = UnsafeMutablePointer<Float>.allocate(capacity: 32); p.initialize(repeating: 0, count: 32); return p }()
    private var mPeakL: Float = 0, mPeakR: Float = 0
    /// picchi prima del fader (per il LED del click: lampeggia anche con la traccia muta)
    private let raws: UnsafeMutablePointer<Float> = { let p = UnsafeMutablePointer<Float>.allocate(capacity: 66); p.initialize(repeating: 0, count: 66); return p }()
    private var sessionActive = false

    // MARK: - Scheda audio

    @discardableResult
    func prepare() -> Bool {
        #if os(iOS)
        let s = AVAudioSession.sharedInstance()
        if inOn {
            if s.category != .playAndRecord {
                try? s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers]); sessionActive = false
            }
        } else if s.category != .playback {
            try? s.setCategory(.playback, mode: .default, options: [.mixWithOthers]); sessionActive = false
        }
        if !sessionActive { try? s.setPreferredIOBufferDuration(0.005); try? s.setActive(true); sessionActive = true }
        if s.maximumOutputNumberOfChannels > 2 && s.outputNumberOfChannels < s.maximumOutputNumberOfChannels {
            try? s.setPreferredOutputNumberOfChannels(s.maximumOutputNumberOfChannels)
        }
        if inOn && s.maximumInputNumberOfChannels > 1 && s.inputNumberOfChannels < s.maximumInputNumberOfChannels {
            try? s.setPreferredInputNumberOfChannels(s.maximumInputNumberOfChannels)
        }
        #else
        MacAudio.applyOutputDevice(engine)
        #endif
        let hw = engine.outputNode.outputFormat(forBus: 0)
        let n = max(2, Int(hw.channelCount))
        let rate = hw.sampleRate > 0 ? hw.sampleRate : 48000
        if source != nil && n == channels && rate == hwRate && !needRebuild && (sink != nil) == inOn {
            if !engine.isRunning { try? engine.start() }
            return engine.isRunning
        }
        engine.stop()
        // spenti gli ingressi: un motore nuovo, così iOS libera il microfono (pallino arancione spento)
        if !inOn && engineUsedInput {
            if let old = source { engine.detach(old) }; if let old = sink { engine.detach(old) }
            source = nil; sink = nil; engine = AVAudioEngine(); engineUsedInput = false
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? AVAudioSession.sharedInstance().setActive(true); sessionActive = true
            #else
            MacAudio.applyOutputDevice(engine)
            #endif
        }
        if let old = source { engine.detach(old); source = nil }
        if let old = sink { engine.disconnectNodeInput(old); engine.detach(old); sink = nil }
        needRebuild = false
        channels = n; hwRate = rate
        let fmt: AVAudioFormat?
        if n <= 2 {
            fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(n))
        } else if let hwLayout = hw.channelLayout, hw.channelCount == AVAudioChannelCount(n) {
            // stesso schema di canali della scheda (come ARNOCLICK): niente uscite spostate
            fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: hwLayout)
        } else if let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(n)) {
            fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: layout)
        } else { fmt = nil }
        guard let format = fmt else { return false }
        let node = AVAudioSourceNode(format: format) { [unowned self] _, _, frameCount, abl -> OSStatus in
            self.render(Int(frameCount), UnsafeMutableAudioBufferListPointer(abl))
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.outputNode, format: format)
        source = node
        if recFile != nil { installRecTap() }
        inChannels = 0
        if inOn {
            let inFmt = engine.inputNode.outputFormat(forBus: 0)
            if inFmt.channelCount > 0 && inFmt.sampleRate > 0 {
                inChannels = Int(inFmt.channelCount)
                let sk = AVAudioSinkNode { [unowned self] _, frameCount, abl -> OSStatus in
                    self.capture(Int(frameCount), abl)
                    return noErr
                }
                engine.attach(sk)
                engine.connect(engine.inputNode, to: sk, format: inFmt)
                engineUsedInput = true
                sink = sk
            }
        }
        if !observing {
            observing = true
            NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] n in
                guard let self = self, (n.object as AnyObject?) === self.engine else { return }
                // caricatore, accessori USB ecc.: se uscite, ingressi e frequenza non cambiano basta ripartire subito (niente ricostruzione = niente vuoto lungo)
                let hw = self.engine.outputNode.outputFormat(forBus: 0)
                let sameOut = max(2, Int(hw.channelCount)) == self.channels && (hw.sampleRate <= 0 || hw.sampleRate == self.hwRate)
                let sameIn = !self.inOn || Int(self.engine.inputNode.inputFormat(forBus: 0).channelCount) == self.inChannels
                if sameOut && sameIn && self.source != nil {
                    if !self.engine.isRunning { self.engine.prepare(); try? self.engine.start() }
                    if self.engine.isRunning { self.onChange?(); return }
                }
                self.needRebuild = true
                if Date().timeIntervalSince(self.lastRebuild) < 0.4 {
                    if self.rebuildPending { return }
                    self.rebuildPending = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                        guard let self = self else { return }
                        self.rebuildPending = false; self.lastRebuild = Date()
                        self.prepare(); self.onChange?()
                    }
                    return
                }
                self.lastRebuild = Date()
                self.prepare(); self.onChange?()
            }
            #if os(iOS)
            // telefonate, sveglie, Siri: iOS interrompe l'audio; alla fine si riattiva tutto e si resta in pausa al punto giusto
            NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                guard let self = self, let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                if type == .began {
                    self.lock(); let was = self.playing; self.playing = false; self.unlock()
                    self.onInterrupt?(true, was)
                } else {
                    self.sessionActive = false; self.needRebuild = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        self.prepare()
                        self.onInterrupt?(false, false)
                    }
                }
            }
            NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self = self else { return }
                self.sessionActive = false; if !self.engine.isRunning { self.needRebuild = true }; self.prepare()
            }
            NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self = self else { return }
                self.lock(); self.playing = false; self.unlock()
                self.sessionActive = false; self.needRebuild = true; self.prepare(); self.onInterrupt?(false, false)
            }
            NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.onChange?()
            }
            #endif
        }
        engine.prepare()
        do { try engine.start() } catch { return false }
        return true
    }

    func info() -> [String: Any] {
        #if os(macOS)
        let d = MacAudio.current()
        return ["outs": MacAudio.outputs().map { $0.name }, "out": channels, "in": inOn ? inChannels : MacAudio.inputChannels(), "name": d.name, "inName": MacAudio.inputName(), "rate": hwRate, "inOn": inOn]
        #else
        let s = AVAudioSession.sharedInstance()
        let name = s.currentRoute.outputs.first?.portName ?? "iPhone"
        let inName = s.currentRoute.inputs.first?.portName ?? ""
        let ic = inOn ? max(inChannels, s.inputNumberOfChannels) : s.maximumInputNumberOfChannels
        let all = s.currentRoute.outputs.map { $0.portName }
        return ["outs": all, "out": channels, "in": ic, "name": name, "inName": inName, "rate": hwRate, "inOn": inOn]
        #endif
    }

    // MARK: - Decodifica (fuori dal thread principale)

    static func decode(url: URL) -> Track? {
        let asset = AVURLAsset(url: url)
        guard let at = asset.tracks(withMediaType: .audio).first else { return nil }
        var sr = 44100.0, ch = 2
        if let fd = at.formatDescriptions.first {
            let desc = fd as! CMAudioFormatDescription
            if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                if asbd.mSampleRate > 0 { sr = asbd.mSampleRate }
                ch = Int(asbd.mChannelsPerFrame) >= 2 ? 2 : 1
            }
        }
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                                       AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                                       AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: sr, AVNumberOfChannelsKey: ch]
        let out = AVAssetReaderTrackOutput(track: at, outputSettings: settings)
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { return nil }
        reader.add(out)
        guard reader.startReading() else { return nil }
        var buf = Data()
        let est = asset.duration.seconds
        if est.isFinite && est > 0 { buf.reserveCapacity(Int(est * sr) * ch * 2 + 4096) }
        while let sb = out.copyNextSampleBuffer() {
            if let bb = CMSampleBufferGetDataBuffer(sb) {
                let len = CMBlockBufferGetDataLength(bb)
                var chunk = Data(count: len)
                chunk.withUnsafeMutableBytes { p in _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: len, destination: p.baseAddress!) }
                buf.append(chunk)
            }
        }
        guard reader.status == .completed, buf.count >= ch * 2 else { return nil }
        let count = buf.count / 2
        let p = UnsafeMutablePointer<Int16>.allocate(capacity: count)
        buf.withUnsafeBytes { raw in
            if let b = raw.baseAddress { memcpy(p, b, count * 2) }
        }
        return Track(sr: sr, ch: ch, frames: count / ch, data: p)
    }

    // MARK: - Messaggi dalla pagina (thread principale); reply con il risultato

    func handle(_ m: [String: Any], reply: @escaping (Any?) -> Void) {
        let op = m["op"] as? String ?? ""
        let num: (String) -> Double = { (m[$0] as? NSNumber)?.doubleValue ?? 0 }
        switch op {
        case "info":
            prepare(); reply(info())
        case "picker":   // finestra di sistema per scegliere l'uscita audio (scheda, HDMI, iPhone…)
            RoutePicker.show(); reply(true)
        case "load":
            guard let id = m["id"] as? String else { reply(["ok": false]); return }
            if let t = tracks[id] { reply(["ok": true, "dur": t.duration, "ch": t.ch]); return }
            guard let u = MediaStore.url(for: id) else { reply(["ok": false, "err": "missing"]); return }
            // se la stessa traccia si sta già preparando (precaricamento), aspetta quella invece di rifarla
            if waiting[id] != nil { waiting[id]!.append(reply); return }
            waiting[id] = [reply]
            DispatchQueue.global(qos: .userInitiated).async {
                let t = StageEngine.decode(url: u)
                DispatchQueue.main.async {
                    let rs = self.waiting.removeValue(forKey: id) ?? []
                    guard let t = t else { rs.forEach { $0(["ok": false, "err": "decode"]) }; return }
                    self.tracks[id] = t
                    rs.forEach { $0(["ok": true, "dur": t.duration, "ch": t.ch]) }
                }
            }
        case "keep":   // libera la memoria delle tracce che non servono più
            let keep = Set((m["ids"] as? [String]) ?? [])
            let inUse = Set(stripIds)
            for k in tracks.keys where !keep.contains(k) && !inUse.contains(k) && k != "countin" { tracks[k] = nil }
            reply(true)
        case "countin":   // prepara lo start parlato (traccia «countin»)
            let bpm = max(30, min(300, num("bpm"))), beats = max(1, min(9, Int(num("beats"))))
            let sr = hwRate > 0 ? hwRate : 48000
            let voice = (m["voice"] as? String) ?? ""
            CountIn.shared.voiceId = voice
            let key = "\(Int(bpm * 100))-\(beats)-\(Int(sr))-\(voice)"
            if countKey == key, let t = tracks["countin"] { reply(["ok": true, "dur": t.duration]); return }
            CountIn.shared.make(bpm: bpm, beats: beats, sr: sr) { tr in
                self.tracks["countin"] = tr; self.countKey = key
                reply(["ok": true, "dur": tr.duration])
            }
        case "peaks":   // forma d'onda: n valori 0-255 (picco per tratto)
            guard let id = m["id"] as? String, let u = MediaStore.url(for: id) else { reply(["ok": false]); return }
            let n = max(16, min(2000, (m["n"] as? Int) ?? 300))
            DispatchQueue.global(qos: .utility).async {
                var out = [Int](repeating: 0, count: n)
                if let f = try? AVAudioFile(forReading: u), f.length > 0,
                   let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 65536) {
                    let total = Double(f.length), ch = Int(f.processingFormat.channelCount)
                    var at: Int64 = 0, pk = [Float](repeating: 0, count: n)
                    while at < f.length {
                        buf.frameLength = 0
                        guard (try? f.read(into: buf)) != nil, buf.frameLength > 0, let d = buf.floatChannelData else { break }
                        let len = Int(buf.frameLength)
                        for c in 0..<ch { let p = d[c]; var i = 0
                            while i < len { let k = min(n - 1, Int(Double(at + Int64(i)) / total * Double(n))); let v = abs(p[i]); if v > pk[k] { pk[k] = v }; i += 4 } }
                        at += Int64(len)
                    }
                    out = pk.map { Int(min(255, $0 * 255)) }
                }
                DispatchQueue.main.async { reply(["ok": true, "p": out]) }
            }
        case "voices":
            reply(CountIn.voices())
        case "voiceprev":
            CountIn.preview((m["voice"] as? String) ?? ""); reply(true)
        case "pvauth":
            CountIn.askPersonal { ok in reply(["ok": ok, "voices": CountIn.voices()]) }
        case "rec":   // registra il master (uscite 1-2) in un file .m4a
            let cmd = (m["cmd"] as? String) ?? ""
            switch cmd {
            case "start":
                guard let id = m["id"] as? String else { reply(["ok": false]); return }
                prepare()
                let rate = hwRate > 0 ? hwRate : 48000
                let url = MediaStore.dir.appendingPathComponent(id + ".m4a")
                try? FileManager.default.removeItem(at: url)
                var set: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256000]
                var f = try? AVAudioFile(forWriting: url, settings: set, commonFormat: .pcmFormatFloat32, interleaved: false)
                if f == nil { set[AVEncoderBitRateKey] = nil; f = try? AVAudioFile(forWriting: url, settings: set, commonFormat: .pcmFormatFloat32, interleaved: false) }
                guard let file = f else { reply(["ok": false]); return }
                _ = recRing
                recQ.sync { recFile = file; recPaused = false; recRate = rate; recRd = recW }
                recMarks = []; recTits = []; recAudioURL = url
                recOn = true
                installRecTap()
                reply(["ok": true])
            case "pause", "resume":
                recQ.sync { recPaused = cmd == "pause" }; reply(["ok": true])
            case "stop":
                recOn = false
                source?.removeTap(onBus: 0)
                var dur = 0.0
                recQ.sync { if let f = recFile { dur = Double(f.length) / recRate }; recFile = nil }
                let marks = recMarks; recMarks = []; let tits = recTits; recTits = []
                if (m["video"] as? Bool) == true, let vid = m["vid"] as? String, let au = recAudioURL, marks.contains(where: { !$0.id.isEmpty }) {
                    let out = MediaStore.dir.appendingPathComponent(MediaStore.safe(vid) + ".mp4")
                    RecVideo.build(audio: au, marks: marks, tits: tits, dur: dur, out: out) { ok in reply(["ok": true, "dur": dur, "video": ok, "verr": RecVideo.lastErr, "vinfo": RecVideo.info]) }
                } else { reply(["ok": true, "dur": dur, "video": false, "verr": "segni \(marks.count), con video \(marks.filter { !$0.id.isEmpty }.count), audio \(recAudioURL != nil)"]) }
            case "tit":   // titoli visibili sull'HDMI da questo momento della registrazione
                var t = 0.0
                recQ.sync { if let f = recFile { t = Double(f.length + Int64(max(0, recW - recRd))) / recRate } }
                recTits.append((t: t, items: (m["items"] as? [[String: Any]]) ?? []))
                reply(["ok": true])
            case "mark":   // il video che va sull'HDMI in questo momento della registrazione
                var t = 0.0
                recQ.sync { if let f = recFile { t = Double(f.length + Int64(max(0, recW - recRd))) / recRate } }
                recMarks.append((t: t, id: (m["vid"] as? String) ?? "", vt: (m["vt"] as? Double) ?? 0, play: (m["playing"] as? Bool) ?? false))
                reply(["ok": true])
            default: reply(["ok": false])
            }
        case "song":
            let list = (m["strips"] as? [[String: Any]]) ?? []
            var vs: [Voice] = [], ids: [String] = [], len = 0.0
            for s in list {
                guard let id = s["id"] as? String, let t = tracks[id] else { continue }
                let v = Voice(t); StageEngine.apply(v, s); vs.append(v); ids.append(id); len = max(len, t.duration + max(0, v.off))
            }
            prepare()
            lock()
            voices = vs; stripIds = ids; length = len
            playing = false; ended = false; pos = 0
            for i in 0..<66 { peaks[i] = 0 }
            unlock()
            reply(["ok": true, "dur": len, "n": vs.count])
        case "strip":
            let i = Int(num("i"))
            lock(); if i >= 0 && i < voices.count { StageEngine.apply(voices[i], m); length = voices.reduce(0) { max($0, $1.tr.duration + max(0, $1.off)) } }; unlock()
            reply(true)
        case "mono":
            lock(); mono = (m["on"] as? Bool) ?? false; unlock(); reply(true)
        case "master":
            lock(); master = Float(num("g")); unlock(); reply(true)
        case "play":
            prepare()
            lock()
            if m["from"] != nil { pos = max(-30, num("from")) }   // negativo = start (preroll) prima del brano
            if pos >= length { pos = 0 }
            playing = !voices.isEmpty; ended = false
            unlock()
            reply(true)
        case "stop":
            lock(); playing = false; unlock(); reply(true)
        case "seek":
            lock(); pos = max(0, min(num("t"), length)); ended = false; unlock(); reply(true)
        case "pos":
            lock()
            var pk: [Double] = []
            var rk: [Double] = []
            for i in 0..<voices.count { pk.append(Double(peaks[i])); peaks[i] = 0; if i < 66 { rk.append(Double(raws[i])); raws[i] = 0 } }
            var ipk: [Double] = []
            for i in 0..<min(32, inStrips.count) { ipk.append(Double(inPeaks[i])); inPeaks[i] = 0 }
            let ml = Double(mPeakL), mr = Double(mPeakR); mPeakL = 0; mPeakR = 0
            let r: [String: Any] = ["t": pos, "playing": playing, "ended": ended, "pk": pk, "ipk": ipk, "ml": ml, "mr": mr, "rk": rk]
            unlock()
            reply(r)
        case "inputs":
            let on = (m["on"] as? Bool) ?? false
            var list: [InStrip] = []
            for d in (m["list"] as? [[String: Any]]) ?? [] {
                let n: (String) -> Double = { (d[$0] as? NSNumber)?.doubleValue ?? 0 }
                list.append(InStrip(a: max(0, min(maxIn - 1, Int(n("a")))), b: min(maxIn - 1, Int(n("b"))), g: Float(n("gain")), out: max(0, Int(n("out"))),
                                    st: (d["om"] as? String) != "mono", mute: (d["mute"] as? Bool) ?? false))
            }
            // effetti: le catene restano (non si interrompono code di delay e riverbero), cambiano solo le regolazioni
            let fxList = ((m["list"] as? [[String: Any]]) ?? []).map { $0["fx"] as? [String: Any] }
            let rate = hwRate > 0 ? hwRate : 48000
            var chains = fxs
            if fxRate != rate { chains = []; fxRate = rate }
            while chains.count < fxList.count { chains.append(FXChain(sr: rate)) }
            for (i, f) in fxList.enumerated() { chains[i].configure(f) }
            os_unfair_lock_lock(ringLock); inStrips = list; fxs = chains; os_unfair_lock_unlock(ringLock)
            if on != inOn {
                inOn = on
                needRebuild = true
                os_unfair_lock_lock(ringLock); ringW = 0; ringR = 0; os_unfair_lock_unlock(ringLock)
                if on {
                    StageEngine.askMic { ok in
                        DispatchQueue.main.async {
                            if !ok { self.inOn = false }
                            self.prepare(); self.onChange?()
                            reply(["ok": ok])
                        }
                    }
                    return
                }
                prepare(); onChange?()
            }
            reply(["ok": true])
        default: reply(nil)
        }
    }

    /// scheda d'uscita cambiata (Mac): rifà il collegamento al dispositivo
    func rebuildOutput() { needRebuild = true; prepare(); onChange?() }

    static func askMic(_ done: @escaping (Bool) -> Void) {
        #if os(iOS)
        AVAudioSession.sharedInstance().requestRecordPermission(done)
        #else
        AVCaptureDevice.requestAccess(for: .audio, completionHandler: done)
        #endif
    }

    private static func apply(_ v: Voice, _ s: [String: Any]) {
        let g = Float((s["g"] as? NSNumber)?.doubleValue ?? 1)
        let pan = Float((s["pan"] as? NSNumber)?.doubleValue ?? 0)
        let mute = (s["mute"] as? Bool) ?? false
        let gg = mute ? 0 : g
        v.gL = gg * min(1, 1 - pan); v.gR = gg * min(1, 1 + pan)
        v.out = max(0, Int((s["out"] as? NSNumber)?.intValue ?? 0))
        v.st = (s["om"] as? String) != "mono"
        v.off = (s["off"] as? NSNumber)?.doubleValue ?? 0
        v.rec = (s["rec"] as? Bool) ?? true
    }

    // MARK: - Thread audio

    private func capture(_ n: Int, _ abl: UnsafePointer<AudioBufferList>) {
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: abl))
        let mask = ringSize - 1
        os_unfair_lock_lock(ringLock)
        var c = 0
        for b in list where c < maxIn {
            if let p = b.mData?.assumingMemoryBound(to: Float.self) {
                let base = rings + c * ringSize
                for i in 0..<n { base[(ringW + i) & mask] = p[i] }
            }
            c += 1
        }
        capCh = c
        ringW += n
        if ringW - ringR > ringSize { ringR = ringW - ringSize }
        os_unfair_lock_unlock(ringLock)
    }

    private func mixInputs(_ n: Int, _ nOut: Int) {
        guard inOn, sink != nil, os_unfair_lock_trylock(ringLock) else { return }
        defer { os_unfair_lock_unlock(ringLock) }
        var avail = ringW - ringR
        if avail > n * 3 { ringR = ringW - n; avail = n }   // il ritardo non deve crescere
        let k = min(n, avail)
        if k <= 0 || capCh == 0 { return }
        let mask = ringSize - 1
        for (si, s) in inStrips.enumerated() {
            let ca = min(s.a, capCh - 1), two = s.b >= 0 && s.b != s.a && s.b < capCh
            let ra = rings + ca * ringSize, rb = rings + (two ? s.b : ca) * ringSize
            let o0 = min(s.out, nOut - 1), o1 = min(s.out + 1, nOut - 1)
            let g = s.mute ? 0 : s.g
            var pk: Float = 0
            let fx: FXChain? = si < fxs.count && fxs[si].on ? fxs[si] : nil
            for f in 0..<k {
                let r = (ringR + f) & mask
                let xa = ra[r], xb = rb[r]
                let a = abs(xa) > abs(xb) ? abs(xa) : abs(xb); if a > pk { pk = a }
                var va = xa * g, vb = xb * g
                if let c = fx { (va, vb) = c.process(va, two ? vb : va) }
                if s.st && o1 != o0 { if mono { let mm = (va + vb) * 0.5; outs[o0][f] += mm; outs[o1][f] += mm } else { outs[o0][f] += va; outs[o1][f] += vb } }
                else { outs[o0][f] += (two || fx != nil) ? (va + vb) * 0.5 : va }
            }
            if si < 32 && pk > inPeaks[si] { inPeaks[si] = pk }
        }
        ringR += k
    }

    @inline(__always) private func sample(_ t: Track, _ p: Double, _ c: Int) -> Float {
        let i = Int(p)
        if i < 0 || i >= t.frames { return 0 }
        let f = Float(p - Double(i))
        let ch = c < t.ch ? c : t.ch - 1
        let a = Float(t.data[i * t.ch + ch])
        let b = i + 1 < t.frames ? Float(t.data[(i + 1) * t.ch + ch]) : a
        return (a + (b - a) * f) * (1.0 / 32768.0)
    }

    private func render(_ n: Int, _ bufs: UnsafeMutableAudioBufferListPointer) {
        var nOut = 0
        for b in bufs where nOut < 128 {
            guard let p = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let cnt = Int(b.mDataByteSize) / MemoryLayout<Float>.size
            p.initialize(repeating: 0, count: cnt)
            outs[nOut] = p; nOut += 1
        }
        guard nOut > 0 else { return }
        mixInputs(n, nOut)
        let rn = min(n, 8192), rOn = recOn
        if rOn {   // registrazione: ingressi (uscite 1-2) + tracce tranne click e start
            let r1 = min(1, nOut - 1)
            for f in 0..<rn { recL[f] = outs[0][f]; recR[f] = outs[r1][f] }
        }
        defer { if rOn { recPush(rn) } }
        guard os_unfair_lock_trylock(lockP) else { return }
        defer { os_unfair_lock_unlock(lockP) }
        guard playing else { return }
        let dt = 1.0 / hwRate
        let mg = master
        for (vi, v) in voices.enumerated() {
            let t = v.tr
            let o0 = min(v.out, nOut - 1), o1 = min(v.out + 1, nOut - 1)
            let stereo = v.st && o1 != o0
            var p = (pos - v.off) * t.sr
            let step = t.sr * dt
            var pk: Float = 0
            let gl = v.gL * mg, gr = v.gR * mg
            for f in 0..<n {
                let l = sample(t, p, 0), r = t.ch > 1 ? sample(t, p, 1) : l
                let a = abs(l) > abs(r) ? abs(l) : abs(r); if a > pk { pk = a }
                if stereo { if mono { let mm = (l * gl + r * gr) * 0.5; outs[o0][f] += mm; outs[o1][f] += mm } else { outs[o0][f] += l * gl; outs[o1][f] += r * gr } }
                else { outs[o0][f] += (l * gl + r * gr) * 0.5 }
                if rOn && v.rec && f < rn { if mono { let mm = (l * gl + r * gr) * 0.5; recL[f] += mm; recR[f] += mm } else { recL[f] += l * gl; recR[f] += r * gr } }
                p += step
            }
            let lv = pk * max(v.gL, v.gR) * mg
            if vi < 66 && lv > peaks[vi] { peaks[vi] = lv }
            if vi < 66 && pk > raws[vi] { raws[vi] = pk }
        }
        // VU master: uscite dispari = sinistra, pari = destra
        var pl: Float = 0, pr: Float = 0
        for c in 0..<nOut { let o = outs[c]; var m: Float = 0; for f in 0..<n { let a = abs(o[f]); if a > m { m = a } }; if c % 2 == 0 { if m > pl { pl = m } } else { if m > pr { pr = m } } }
        if nOut == 1 { pr = pl }
        if pl > mPeakL { mPeakL = pl }; if pr > mPeakR { mPeakR = pr }
        pos += Double(n) * dt
        if pos >= length { playing = false; ended = true; pos = length }
    }
}

#if os(iOS)
import AVKit
/// Pulsante di sistema (invisibile) per scegliere dove esce l'audio.
enum RoutePicker {
    static let view: AVRoutePickerView = { let v = AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 1, height: 1)); v.alpha = 0.01; return v }()
    static func show() {
        if view.superview == nil, let host = Bridge.shared.control?.superview { host.addSubview(view) }
        for sub in view.subviews { if let b = sub as? UIButton { b.sendActions(for: .touchUpInside); return } }
    }
}
#endif


/// Crea l'MP4 della registrazione «video + audio»: il video che andava sull'HDMI, a tempo, con il master registrato.
enum RecVideo {
    static var lastErr = "", info = ""
    static func describe(_ u: URL) -> String {
        let a = AVURLAsset(url: u)
        var r = "leggibile \(a.isPlayable) · \(String(format: "%.1f", a.duration.seconds)) s"
        for t in a.tracks {
            for f in t.formatDescriptions {
                let d = f as! CMFormatDescription
                let c = CMFormatDescriptionGetMediaSubType(d)
                let cc = String(bytes: [UInt8((c >> 24) & 255), UInt8((c >> 16) & 255), UInt8((c >> 8) & 255), UInt8(c & 255)], encoding: .ascii) ?? "?"
                if t.mediaType == .video { r += " · video \(cc) \(Int(t.naturalSize.width))x\(Int(t.naturalSize.height))" }
                else if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(d)?.pointee { r += " · audio \(cc) \(Int(asbd.mSampleRate)) Hz \(asbd.mChannelsPerFrame) can." }
            }
        }
        return r
    }
    /// Un breve video nero (H.264) della misura richiesta.
    static func blackClip(_ size: CGSize) -> URL? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("arno-black-\(Int(size.width))x\(Int(size.height)).mov")
        if FileManager.default.fileExists(atPath: u.path) { return u }
        guard let w = try? AVAssetWriter(outputURL: u, fileType: .mov) else { return nil }
        let inp = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height)])
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: inp, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height)])
        guard w.canAdd(inp) else { return nil }
        w.add(inp); guard w.startWriting() else { return nil }
        w.startSession(atSourceTime: .zero)
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &pb)
        guard let b = pb else { return nil }
        CVPixelBufferLockBaseAddress(b, []); if let a = CVPixelBufferGetBaseAddress(b) { memset(a, 0, CVPixelBufferGetDataSize(b)) }; CVPixelBufferUnlockBaseAddress(b, [])
        for i in 0..<31 {
            while !inp.isReadyForMoreMediaData { usleep(2000) }
            ad.append(b, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        inp.markAsFinished()
        let sem = DispatchSemaphore(value: 0)
        w.finishWriting { sem.signal() }
        sem.wait()
        return w.status == .completed ? u : nil
    }

    static func build(audio: URL, marks: [(t: Double, id: String, vt: Double, play: Bool)], tits: [(t: Double, items: [[String: Any]])] = [], dur: Double, out: URL, done: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let comp = AVMutableComposition()
            let ts: Int32 = 600
            guard dur > 0.2, let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                  let aTrack = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { lastErr = "tracce"; DispatchQueue.main.async { done(false) }; return }
            let aAsset = AVURLAsset(url: audio)
            let total = CMTime(seconds: dur, preferredTimescale: ts)
            if let at = aAsset.tracks(withMediaType: .audio).first { try? aTrack.insertTimeRange(CMTimeRange(start: .zero, duration: min(total, aAsset.duration)), of: at, at: .zero) }
            var render = CGSize(width: 1920, height: 1080), gotSize = false
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vTrack)
            var assets: [String: AVAsset] = [:]
            var ms = marks.sorted { $0.t < $1.t }
            if ms.first.map({ $0.t > 0.01 }) ?? true { ms.insert((t: 0, id: "", vt: 0, play: false), at: 0) }
            for (i, mk) in ms.enumerated() {
                let a = max(0, min(dur, mk.t)), b = i + 1 < ms.count ? max(a, min(dur, ms[i + 1].t)) : dur
                let len = b - a
                guard len > 0.02 else { continue }
                let at = CMTime(seconds: a, preferredTimescale: ts), lenT = CMTime(seconds: len, preferredTimescale: ts)
                var placed = false
                if !mk.id.isEmpty, let u = MediaStore.url(for: mk.id) {
                    let asset = assets[mk.id] ?? AVURLAsset(url: u); assets[mk.id] = asset
                    if let st = asset.tracks(withMediaType: .video).first {
                        let ad = asset.duration.seconds
                        let sz = st.naturalSize.applying(st.preferredTransform)
                        let w = abs(sz.width), h = abs(sz.height)
                        if !gotSize && w > 0 && h > 0 { gotSize = true; let k = min(1, 1920 / w, 1080 / h); render = CGSize(width: (w * k / 2).rounded() * 2, height: (h * k / 2).rounded() * 2) }
                        let vt = max(0, mk.vt)
                        let ins = vTrack.timeRange.duration
                        if vt < ad - 0.05 {
                            let cur = vTrack.segments.isEmpty ? CMTime.zero : vTrack.timeRange.end
                            if cur < at { vTrack.insertEmptyTimeRange(CMTimeRange(start: cur, duration: at - cur)) } else if cur > at + CMTime(value: 1, timescale: 30) { continue }
                            if mk.play {
                                let use = min(len, ad - vt)
                                try? vTrack.insertTimeRange(CMTimeRange(start: CMTime(seconds: vt, preferredTimescale: ts), duration: CMTime(seconds: use, preferredTimescale: ts)), of: st, at: at)
                            } else {   // in pausa: fotogramma fermo
                                let one = CMTime(value: 1, timescale: 30)
                                try? vTrack.insertTimeRange(CMTimeRange(start: CMTime(seconds: vt, preferredTimescale: ts), duration: one), of: st, at: at)
                                vTrack.scaleTimeRange(CMTimeRange(start: at, duration: one), toDuration: lenT)
                            }
                            placed = vTrack.timeRange.duration > ins
                            if placed {
                                let sx = render.width / max(w, 1), sy = render.height / max(h, 1), k = min(sx, sy)
                                var tr = st.preferredTransform.concatenating(CGAffineTransform(scaleX: k, y: k))
                                let r = CGRect(x: 0, y: 0, width: st.naturalSize.width, height: st.naturalSize.height).applying(tr)
                                tr = tr.concatenating(CGAffineTransform(translationX: (render.width - r.width) / 2 - r.minX, y: (render.height - r.height) / 2 - r.minY))
                                layer.setTransform(tr, at: at)
                            }
                        }
                    }
                }
                _ = placed
            }
            let vEnd = vTrack.segments.isEmpty ? CMTime.zero : vTrack.timeRange.end
            if vEnd < total { vTrack.insertEmptyTimeRange(CMTimeRange(start: vEnd, duration: total - vEnd)) }
            if vTrack.timeRange.end > total { vTrack.removeTimeRange(CMTimeRange(start: total, duration: vTrack.timeRange.end - total)) }
            let layers = [layer]
            let vc = AVMutableVideoComposition()
            vc.renderSize = render
            vc.frameDuration = CMTime(value: 1, timescale: 30)
            let ins = AVMutableVideoCompositionInstruction()
            ins.timeRange = CMTimeRange(start: .zero, duration: comp.duration)
            ins.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
            ins.layerInstructions = layers
            vc.instructions = [ins]
            #if os(iOS)
            // titoli: un'immagine per ogni tratto, accesa solo nel suo intervallo
            let ts2 = tits.sorted { $0.t < $1.t }
            var spans: [(a: Double, b: Double, img: CGImage)] = []
            for (i, x) in ts2.enumerated() where !x.items.isEmpty {
                let a = max(0, min(dur, x.t)), b = i + 1 < ts2.count ? max(a, min(dur, ts2[i + 1].t)) : dur
                guard b - a > 0.03 else { continue }
                var img: CGImage?
                DispatchQueue.main.sync {
                    let v = TitlesView(frame: CGRect(origin: .zero, size: render)); v.backgroundColor = .clear
                    v.set(x.items); v.setNeedsLayout(); v.layoutIfNeeded()
                    let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
                    img = UIGraphicsImageRenderer(size: render, format: f).image { c in v.layer.render(in: c.cgContext) }.cgImage
                }
                if let im = img { spans.append((a: a, b: b, img: im)) }
            }
            if !spans.isEmpty {
                let parent = CALayer(), vl = CALayer(), ov = CALayer()
                parent.frame = CGRect(origin: .zero, size: render); vl.frame = parent.frame; ov.frame = parent.frame
                ov.isGeometryFlipped = true
                parent.addSublayer(vl); parent.addSublayer(ov)
                for sp in spans {
                    let l = CALayer(); l.frame = parent.frame; l.contents = sp.img; l.opacity = 0
                    let an = CABasicAnimation(keyPath: "opacity"); an.fromValue = 1; an.toValue = 1
                    an.beginTime = AVCoreAnimationBeginTimeAtZero + sp.a; an.duration = sp.b - sp.a
                    an.isRemovedOnCompletion = false; an.fillMode = .removed
                    l.add(an, forKey: "on"); ov.addSublayer(l)
                }
                vc.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: vl, in: parent)
            }
            #endif
            guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPreset1920x1080) else { lastErr = "export non disponibile"; DispatchQueue.main.async { done(false) }; return }
            try? FileManager.default.removeItem(at: out)
            ex.outputURL = out; ex.outputFileType = .mp4; ex.videoComposition = vc; ex.shouldOptimizeForNetworkUse = true
            ex.exportAsynchronously {
                let ok = ex.status == .completed
                info = "sorgente audio: " + describe(audio) + " | file: " + (ok ? describe(out) : "-")
                lastErr = ok ? "" : "export \(ex.status.rawValue): \((ex.error as NSError?).map { $0.domain + " " + String($0.code) + " " + $0.localizedDescription } ?? "?")"
                if !ok { try? FileManager.default.removeItem(at: out); NSLog("RecVideo: \(ex.error?.localizedDescription ?? "?")") }
                DispatchQueue.main.async { done(ok) }
            }
        }
    }
}
