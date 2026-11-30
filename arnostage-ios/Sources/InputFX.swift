import Foundation

// Effetti sulle tracce di ingresso (voce, chitarra…): filtro taglia-bassi, equalizzatore parametrico a 4 bande,
// compressore, delay e riverbero. Tutto calcolato dentro il motore audio, senza ritardi aggiunti.
// © 2026 Maurizio Arnone. Tutti i diritti riservati.

/// Filtro biquad (formule classiche RBJ).
struct Biquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var z1L: Float = 0, z2L: Float = 0, z1R: Float = 0, z2R: Float = 0
    @inline(__always) mutating func l(_ x: Float) -> Float { let y = b0 * x + z1L; z1L = b1 * x - a1 * y + z2L; z2L = b2 * x - a2 * y; return y }
    @inline(__always) mutating func r(_ x: Float) -> Float { let y = b0 * x + z1R; z1R = b1 * x - a1 * y + z2R; z2R = b2 * x - a2 * y; return y }
    enum Kind { case hp, lp, lowShelf, peak, highShelf }
    mutating func set(_ k: Kind, f: Double, gainDb: Double, q: Double, sr: Double) {
        let fr = max(10, min(f, sr * 0.45))
        let A = pow(10, gainDb / 40), w = 2 * Double.pi * fr / sr, c = cos(w), s = sin(w)
        let alpha = s / (2 * max(0.1, q))
        var B0 = 1.0, B1 = 0.0, B2 = 0.0, A0 = 1.0, A1 = 0.0, A2 = 0.0
        switch k {
        case .hp:
            B0 = (1 + c) / 2; B1 = -(1 + c); B2 = (1 + c) / 2; A0 = 1 + alpha; A1 = -2 * c; A2 = 1 - alpha
        case .lp:
            B0 = (1 - c) / 2; B1 = 1 - c; B2 = (1 - c) / 2; A0 = 1 + alpha; A1 = -2 * c; A2 = 1 - alpha
        case .peak:
            B0 = 1 + alpha * A; B1 = -2 * c; B2 = 1 - alpha * A; A0 = 1 + alpha / A; A1 = -2 * c; A2 = 1 - alpha / A
        case .lowShelf:
            let sq = 2 * sqrt(A) * alpha
            B0 = A * ((A + 1) - (A - 1) * c + sq); B1 = 2 * A * ((A - 1) - (A + 1) * c); B2 = A * ((A + 1) - (A - 1) * c - sq)
            A0 = (A + 1) + (A - 1) * c + sq; A1 = -2 * ((A - 1) + (A + 1) * c); A2 = (A + 1) + (A - 1) * c - sq
        case .highShelf:
            let sq = 2 * sqrt(A) * alpha
            B0 = A * ((A + 1) + (A - 1) * c + sq); B1 = -2 * A * ((A - 1) + (A + 1) * c); B2 = A * ((A + 1) + (A - 1) * c - sq)
            A0 = (A + 1) - (A - 1) * c + sq; A1 = 2 * ((A - 1) - (A + 1) * c); A2 = (A + 1) - (A - 1) * c - sq
        }
        b0 = Float(B0 / A0); b1 = Float(B1 / A0); b2 = Float(B2 / A0); a1 = Float(A1 / A0); a2 = Float(A2 / A0)
    }
}

/// Linea di ritardo con memoria preparata una volta sola (niente allocazioni durante l'audio).
final class DLine {
    let buf: UnsafeMutablePointer<Float>; let size: Int; var w = 0
    init(_ n: Int) { size = max(2, n); buf = .allocate(capacity: size); buf.initialize(repeating: 0, count: size) }
    deinit { buf.deallocate() }
    func clear() { buf.initialize(repeating: 0, count: size); w = 0 }
}

/// Riverbero tipo «Freeverb»: 8 filtri a pettine + 4 passa-tutto per canale.
final class Verb {
    private let combL: [DLine], combR: [DLine], apL: [DLine], apR: [DLine]
    private var stL = [Float](repeating: 0, count: 8), stR = [Float](repeating: 0, count: 8)
    var room: Float = 0.8, damp: Float = 0.3
    init(sr: Double) {
        let k = sr / 44100
        let cl = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617], al = [556, 441, 341, 225]
        combL = cl.map { DLine(Int(Double($0) * k)) }; combR = cl.map { DLine(Int(Double($0 + 23) * k)) }
        apL = al.map { DLine(Int(Double($0) * k)) }; apR = al.map { DLine(Int(Double($0 + 23) * k)) }
    }
    func clear() { (combL + combR + apL + apR).forEach { $0.clear() }; for i in 0..<8 { stL[i] = 0; stR[i] = 0 } }
    @inline(__always) private func comb(_ d: DLine, _ st: inout Float, _ x: Float) -> Float {
        let y = d.buf[d.w]; st = y * (1 - damp) + st * damp
        d.buf[d.w] = x + st * room; d.w += 1; if d.w >= d.size { d.w = 0 }; return y
    }
    @inline(__always) private func ap(_ d: DLine, _ x: Float) -> Float {
        let b = d.buf[d.w]; d.buf[d.w] = x + b * 0.5; d.w += 1; if d.w >= d.size { d.w = 0 }; return b - x
    }
    @inline(__always) func process(_ x: Float) -> (Float, Float) {
        let i = x * 0.015
        var l: Float = 0, r: Float = 0
        for c in 0..<8 { l += comb(combL[c], &stL[c], i); r += comb(combR[c], &stR[c], i) }
        for a in 0..<4 { l = ap(apL[a], l); r = ap(apR[a], r) }
        return (l, r)
    }
}

/// Catena effetti di una striscia di ingresso.
final class FXChain {
    var on = false
    private var hpOn = false, eqOn = false, compOn = false, dlyOn = false, revOn = false
    private var hp = Biquad(), eq = [Biquad](repeating: Biquad(), count: 4)
    // compressore
    private var thr: Float = -18, ratio: Float = 3, makeup: Float = 1, att: Float = 0, rel: Float = 0, env: Float = 0
    // delay
    private let dl: DLine, dr: DLine; private var dlyN = 1, fb: Float = 0.3, dmix: Float = 0.2
    // riverbero
    private let verb: Verb; private var rmix: Float = 0.2
    private var rHP = Biquad(), rLP = Biquad()   // equalizzazione del solo riverbero
    private let sr: Double
    private(set) var gr: Float = 0   // riduzione del compressore (per un eventuale indicatore)

    init(sr: Double) {
        self.sr = sr
        dl = DLine(Int(sr * 2.0) + 8); dr = DLine(Int(sr * 2.0) + 8)
        verb = Verb(sr: sr)
    }
    private static func n(_ d: [String: Any]?, _ k: String, _ def: Double) -> Double { (d?[k] as? NSNumber)?.doubleValue ?? def }
    private static func b(_ d: [String: Any]?, _ k: String) -> Bool { (d?[k] as? Bool) ?? false }

    /// impostazioni dalla pagina: {on, hp:{on,f}, eq:{on,b:[{f,g,q}×4]}, comp:{on,thr,ratio,gain}, dly:{on,ms,fb,mix}, rev:{on,size,damp,mix}}
    func configure(_ fx: [String: Any]?) {
        on = FXChain.b(fx, "on")
        let h = fx?["hp"] as? [String: Any]; hpOn = FXChain.b(h, "on"); hp.set(.hp, f: FXChain.n(h, "f", 90), gainDb: 0, q: 0.707, sr: sr)
        let e = fx?["eq"] as? [String: Any]; eqOn = FXChain.b(e, "on")
        let bands = (e?["b"] as? [[String: Any]]) ?? []
        let defs: [(Double, Double)] = [(120, 0.7), (400, 1.0), (3000, 1.0), (9000, 0.7)]
        for i in 0..<4 {
            let bd: [String: Any]? = i < bands.count ? bands[i] : nil
            let kind: Biquad.Kind = i == 0 ? .lowShelf : i == 3 ? .highShelf : .peak
            eq[i].set(kind, f: FXChain.n(bd, "f", defs[i].0), gainDb: FXChain.n(bd, "g", 0), q: FXChain.n(bd, "q", defs[i].1), sr: sr)
        }
        let c = fx?["comp"] as? [String: Any]; compOn = FXChain.b(c, "on")
        thr = Float(FXChain.n(c, "thr", -18)); ratio = Float(max(1, FXChain.n(c, "ratio", 3)))
        makeup = Float(pow(10, FXChain.n(c, "gain", 3) / 20))
        att = Float(exp(-1 / (sr * 0.005))); rel = Float(exp(-1 / (sr * 0.12)))
        let d = fx?["dly"] as? [String: Any]; let wasD = dlyOn; dlyOn = FXChain.b(d, "on")
        dlyN = max(1, min(dl.size - 2, Int(sr * FXChain.n(d, "ms", 350) / 1000)))
        fb = Float(max(0, min(0.9, FXChain.n(d, "fb", 0.3)))); dmix = Float(max(0, min(1, FXChain.n(d, "mix", 0.2))))
        if dlyOn && !wasD { dl.clear(); dr.clear() }
        let r = fx?["rev"] as? [String: Any]; let wasR = revOn; revOn = FXChain.b(r, "on")
        verb.room = Float(0.7 + 0.28 * max(0, min(1, FXChain.n(r, "size", 0.6)))); verb.damp = Float(max(0, min(1, FXChain.n(r, "damp", 0.35))))
        rmix = Float(max(0, min(1, FXChain.n(r, "mix", 0.2))))
        rHP.set(.hp, f: FXChain.n(r, "lo", 150), gainDb: 0, q: 0.707, sr: sr)
        rLP.set(.lp, f: FXChain.n(r, "hi", 7000), gainDb: 0, q: 0.707, sr: sr)
        if revOn && !wasR { verb.clear() }
    }

    /// un campione (sinistro, destro) → (sinistro, destro). Per una sorgente mono si passa lo stesso valore due volte.
    @inline(__always) func process(_ inL: Float, _ inR: Float) -> (Float, Float) {
        var l = inL, r = inR
        if hpOn { l = hp.l(l); r = hp.r(r) }
        if eqOn { for i in 0..<4 { l = eq[i].l(l); r = eq[i].r(r) } }
        if compOn {
            let x = max(abs(l), abs(r))
            env = x > env ? att * env + (1 - att) * x : rel * env + (1 - rel) * x
            let db = 20 * log10(max(env, 1e-6))
            var g: Float = 1
            if db > thr { let red = (db - thr) * (1 - 1 / ratio); g = pow(10, -red / 20); gr = red } else { gr = 0 }
            g *= makeup; l *= g; r *= g
        }
        if dlyOn {
            var ri = dl.w - dlyN; if ri < 0 { ri += dl.size }
            let yl = dl.buf[ri], yr = dr.buf[ri]
            dl.buf[dl.w] = l + yr * fb; dr.buf[dr.w] = r + yl * fb   // ping-pong leggero tra i due lati
            dl.w += 1; if dl.w >= dl.size { dl.w = 0 }; dr.w = dl.w
            l += yl * dmix; r += yr * dmix
        }
        if revOn {
            var (vl, vr) = verb.process((l + r) * 0.5)
            vl = rLP.l(rHP.l(vl)); vr = rLP.r(rHP.r(vr))
            l += vl * rmix * 3; r += vr * rmix * 3
        }
        return (l, r)
    }
}
