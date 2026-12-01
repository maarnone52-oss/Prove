import AVFoundation

// «Start» parlato prima del brano: «one … two … one, two, three, four» con le bacchette,
// al tempo e con la misura ricavati dal click. Le parole sono generate dalla voce del sistema.
// © 2026 Maurizio Arnone. Tutti i diritti riservati.
final class CountIn {
    static let shared = CountIn()
    private let synth = AVSpeechSynthesizer()
    private var cache: [String: [Float]] = [:]
    private var cacheSR = 0.0
    private var cacheVoice = "-"
    var voiceId = ""
    static let names = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]

    /// prepara (una volta sola) le parole alla frequenza del motore
    private func words(_ list: [String], sr: Double, done: @escaping ([String: [Float]]) -> Void) {
        if cacheSR != sr || cacheVoice != voiceId { cache = [:]; cacheSR = sr; cacheVoice = voiceId }
        guard let w = list.first(where: { cache[$0] == nil }) else { done(cache); return }
        render(w, sr) { f in self.cache[w] = f; self.words(list, sr: sr, done: done) }
    }

    private func render(_ w: String, _ sr: Double, _ cb: @escaping ([Float]) -> Void) {
        let u = AVSpeechUtterance(string: w)
        u.voice = (voiceId.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: voiceId)) ?? AVSpeechSynthesisVoice(language: "en-US")
        u.rate = 0.56; u.preUtteranceDelay = 0; u.postUtteranceDelay = 0
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 1, interleaved: false)!
        var out: [Float] = []
        var finished = false
        let q = DispatchQueue(label: "countin")
        let finish = { q.sync { if finished { return }; finished = true; let r = CountIn.trim(out); DispatchQueue.main.async { cb(r) } } }
        synth.write(u) { buf in
            guard let pcm = buf as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 { finish(); return }
            guard let conv = AVAudioConverter(from: pcm.format, to: fmt) else { return }
            let cap = AVAudioFrameCount(Double(pcm.frameLength) * sr / pcm.format.sampleRate + 256)
            guard let ob = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: cap) else { return }
            var given = false
            _ = conv.convert(to: ob, error: nil) { _, st in
                if given { st.pointee = .noDataNow; return nil }
                given = true; st.pointee = .haveData; return pcm
            }
            if let p = ob.floatChannelData?[0] { let a = Array(UnsafeBufferPointer(start: p, count: Int(ob.frameLength))); q.sync { out.append(contentsOf: a) } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { finish() }   // sicurezza: non resta mai in attesa
    }

    /// toglie il silenzio prima e dopo la parola
    private static func trim(_ a: [Float]) -> [Float] {
        guard let s = a.firstIndex(where: { abs($0) > 0.02 }), let e = a.lastIndex(where: { abs($0) > 0.01 }), e > s else { return a }
        return Array(a[s...e])
    }

    /// colpo di bacchette (legno), sintetizzato
    private static func stick(_ sr: Double) -> [Float] {
        let n = Int(sr * 0.06)
        var seed: UInt32 = 12345
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t: Double = Double(i) / sr
            seed = seed &* 1664525 &+ 1013904223
            let noise: Float = Float(Int32(bitPattern: seed)) / Float(Int32.max)
            let a1: Double = sin(2 * Double.pi * 1750 * t) * exp(-t / 0.018)
            let a2: Double = 0.6 * sin(2 * Double.pi * 3100 * t) * exp(-t / 0.01)
            let env: Float = Float(exp(-t / 0.004))
            out[i] = noise * env * 0.6 + Float(a1 + a2) * 0.55
        }
        return out
    }

    /// voci inglesi del sistema: fino a 3 femminili e 3 maschili
    static func voices() -> [[String: String]] {
        let fem: Set<String> = ["Samantha", "Karen", "Moira", "Tessa", "Fiona", "Victoria", "Allison", "Ava", "Susan", "Zoe", "Nicky", "Kate", "Serena", "Martha", "Catherine", "Veena", "Kathy", "Vicki"]
        let mal: Set<String> = ["Daniel", "Aaron", "Fred", "Arthur", "Alex", "Tom", "Oliver", "Gordon", "Rishi", "Evan", "Nathan", "Reed", "Lee", "Ralph", "Bruce", "Junior"]
        var f: [[String: String]] = [], m: [[String: String]] = []
        var seen = Set<String>()
        let all = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
            .sorted { $0.quality.rawValue != $1.quality.rawValue ? $0.quality.rawValue > $1.quality.rawValue : $0.language == "en-US" && $1.language != "en-US" }
        for v in all {
            let base = v.name.components(separatedBy: " ").first ?? v.name
            if seen.contains(base) { continue }
            var g = ""
            if v.gender == .female || (v.gender == .unspecified && fem.contains(base)) { g = "f" }
            if v.gender == .male || (v.gender == .unspecified && mal.contains(base)) { g = "m" }
            let item = ["id": v.identifier, "name": v.name + " (" + v.language.replacingOccurrences(of: "en-", with: "") + ")", "g": g]
            if g == "f" && f.count < 3 { f.append(item); seen.insert(base) }
            if g == "m" && m.count < 3 { m.append(item); seen.insert(base) }
        }
        return f + m
    }

    /// due battute di start: nella prima «one» e «two», nella seconda tutti i movimenti
    func make(bpm: Double, beats: Int, sr: Double, done: @escaping (StageEngine.Track) -> Void) {
        let n = max(1, min(9, beats))
        words(Array(CountIn.names.prefix(n)), sr: sr) { W in
            let beat = 60 / bpm
            let total = Int(sr * beat * Double(n * 2))
            var buf = [Float](repeating: 0, count: total)
            let st = CountIn.stick(sr)
            func put(_ src: [Float], _ at: Int, _ maxLen: Int, _ g: Float) {
                let len = min(src.count, maxLen), fade = min(len, Int(sr * 0.012))
                for i in 0..<len where at + i < total {
                    var v = src[i] * g
                    if i > len - fade { v *= Float(len - i) / Float(fade) }
                    buf[at + i] += v
                }
            }
            let bl = Int(sr * beat)
            var marks: [(Int, String)] = [(0, "one")]
            if n > 1 { marks.append((n / 2, "two")) }
            for b in 0..<n { marks.append((n + b, CountIn.names[b])) }
            for (b, w) in marks {
                let at = b * bl
                put(st, at, st.count, 0.32)
                if let s = W[w] {
                    let pk = s.map { abs($0) }.max() ?? 1
                    put(s, at, Int(Double(bl) * 0.92), 0.5 / max(pk, 0.05))
                }
            }
            let data = UnsafeMutablePointer<Int16>.allocate(capacity: total)
            for i in 0..<total { data[i] = Int16(max(-1, min(1, buf[i])) * 32767) }
            done(StageEngine.Track(sr: sr, ch: 1, frames: total, data: data))
        }
    }
}
