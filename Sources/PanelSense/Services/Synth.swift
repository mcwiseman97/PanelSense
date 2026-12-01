import AVFoundation
import os

/// Real-time procedural synthesis shared by every world.
/// One render callback mixes a pool of short voices (grains, bubbles, partial tones),
/// a few continuously-controlled noise beds, and a feedback-delay-network reverb.
/// All parameter changes are smoothed; the output is soft-limited.
final class Synth {
    nonisolated(unsafe) static var _shared: Synth?
    static var shared: Synth {
        if let s = _shared { return s }
        let s = Synth(sampleRate: 48000); _shared = s; return s
    }

    struct Voice {
        var kind: Int32 = 0        // 0 free, 1 grain, 2 bubble, 3 partials
        var age: Float = 0         // seconds
        var gain: Float = 0
        var attack: Float = 0.002
        var decay: Float = 0.1     // seconds (time constant)
        var send: Float = 0.2
        var panL: Float = 0.7, panR: Float = 0.7
        // filter (grain)
        var b0: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0, z1: Float = 0, z2: Float = 0
        var click: Float = 0, lastN: Float = 0
        // oscillators
        var f0: Float = 0, sweep: Float = 0
        var ph0: Float = 0, ph1: Float = 0, ph2: Float = 0, ph3: Float = 0
        var r0: Float = 1, r1: Float = 2, r2: Float = 3, r3: Float = 4
        var m0: Float = 1, m1: Float = 0, m2: Float = 0, m3: Float = 0
    }

    struct Bed {
        var gainT: Float = 0, gain: Float = 0
        var cutT: Float = 1000, cut: Float = 1000
        var q: Float = 0.7
        var type: Int32 = 0        // 0 bandpass, 1 lowpass, 2 highpass
        var send: Float = 0.15
        var b0: Float = 0, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
        var z1: Float = 0, z2: Float = 0
        var pink: Float = 0
    }

    struct KS {
        var active = false
        var len: Int32 = 0, idx: Int32 = 0
        var apA: Float = 0, apX: Float = 0, apY: Float = 0
        var decay: Float = 0.999, gain: Float = 0.1, send: Float = 0.5
        var panL: Float = 0.7, panR: Float = 0.7
        var age: Float = 0, life: Float = 5
        var damp: Float = 0.5
    }
    static let ksCount = 16
    static let ksCap = 2048
    private let ks: UnsafeMutablePointer<KS>
    private let ksBuf: UnsafeMutablePointer<Float>

    struct Cmd { var kind: Int32 = 0; var a: Float = 0, b: Float = 0, c: Float = 0, d: Float = 0, e: Float = 0, f: Float = 0, g: Float = 0 }

    static let maxVoices = 96
    static let bedCount = 4
    private static let queueCap = 512

    let sampleRate: Float
    private let voices: UnsafeMutablePointer<Voice>
    private let beds: UnsafeMutablePointer<Bed>
    private let queue: UnsafeMutablePointer<Cmd>
    private var qCount = 0
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var rng: UInt32 = 0x9E3779B9
    /// Per-world output scale, set by the active world.
    var worldGain: Float = 1
    /// Commands are dropped unless the engine is running and sound isn't suppressed (stops stray sounds queueing up).
    var enabled = false
    var suppressed = false
    /// Debug: peak output since last read.
    var peak: Float = 0
    var blocks = 0

    // FDN reverb
    private let N = 8
    private var delayBufs: [UnsafeMutablePointer<Float>] = []
    private var delayLens: [Int] = []
    private var delayPos: [Int] = []
    private var fbGain: [Float] = []
    private var lpState: [Float] = Array(repeating: 0, count: 8)
    private var ap1: UnsafeMutablePointer<Float>, ap2: UnsafeMutablePointer<Float>
    private var ap1Len = 0, ap2Len = 0, ap1Pos = 0, ap2Pos = 0
    private let signs: [Float] = [1, -1, 1, -1, -1, 1, -1, 1]
    private var dcIn: Float = 0, dcOut: Float = 0

    private(set) lazy var sourceNode: AVAudioSourceNode = {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 2)!
        return AVAudioSourceNode(format: fmt) { [unowned self] _, _, frames, abl in
            self.render(frames: Int(frames), abl: abl)
            return noErr
        }
    }()

    init(sampleRate: Double = 48000) {
        let sr = Float(sampleRate)
        self.sampleRate = sr
        voices = .allocate(capacity: Self.maxVoices)
        voices.initialize(repeating: Voice(), count: Self.maxVoices)
        ks = .allocate(capacity: Self.ksCount); ks.initialize(repeating: KS(), count: Self.ksCount)
        ksBuf = .allocate(capacity: Self.ksCount * Self.ksCap); ksBuf.initialize(repeating: 0, count: Self.ksCount * Self.ksCap)
        beds = .allocate(capacity: Self.bedCount)
        beds.initialize(repeating: Bed(), count: Self.bedCount)
        queue = .allocate(capacity: Self.queueCap)
        queue.initialize(repeating: Cmd(), count: Self.queueCap)
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        let base = [1031, 1327, 1523, 1789, 2017, 2251, 2503, 2777]
        let rt60: Float = 2.4
        for b in base {
            let len = max(64, Int(Float(b) * sr / 48000))
            delayLens.append(len)
            let p = UnsafeMutablePointer<Float>.allocate(capacity: len)
            p.initialize(repeating: 0, count: len)
            delayBufs.append(p)
            delayPos.append(0)
            fbGain.append(powf(10, -3 * Float(len) / (sr * rt60)))
        }
        ap1Len = Int(142 * sr / 48000); ap2Len = Int(107 * sr / 48000)
        ap1 = .allocate(capacity: ap1Len); ap1.initialize(repeating: 0, count: ap1Len)
        ap2 = .allocate(capacity: ap2Len); ap2.initialize(repeating: 0, count: ap2Len)
        for i in 0..<Self.bedCount { beds[i].a1 = 0 }
    }

    // MARK: Main-thread API

    private func post(_ c: Cmd) {
        guard enabled, !suppressed else { return }
        os_unfair_lock_lock(lock)
        if qCount < Self.queueCap { queue[qCount] = c; qCount += 1 }
        os_unfair_lock_unlock(lock)
    }

    /// Band-passed noise burst. `dur` is the decay time constant in seconds.
    func grain(freq: Float, q: Float, gain: Float, dur: Float, send: Float = 0.2, pan: Float = 0, click: Float = 0) {
        post(Cmd(kind: 1, a: freq, b: q, c: gain * worldGain, d: dur, e: send, f: pan, g: click))
    }
    /// Water-drop style bubble: sine with a rising pitch sweep.
    func bubble(freq: Float, gain: Float, decay: Float, sweep: Float = 0.5, send: Float = 0.5, pan: Float = 0) {
        post(Cmd(kind: 2, a: freq, b: gain * worldGain, c: decay, d: sweep, e: send, f: pan))
    }
    /// Additive tone. `set`: 0 glass, 1 harp-ish, 2 felt/soft, 3 bell
    func partials(freq: Float, gain: Float, decay: Float, send: Float = 0.5, pan: Float = 0, set: Int = 0) {
        post(Cmd(kind: 3, a: freq, b: gain * worldGain, c: decay, d: send, e: pan, f: Float(set)))
    }
    /// Karplus-Strong plucked string. `tau` ring time (s), `bright` 0 soft ... 1 bright.
    func pluck(freq: Float, gain: Float, tau: Float = 3, bright: Float = 0.6, send: Float = 0.5, pan: Float = 0) {
        post(Cmd(kind: 4, a: freq, b: gain * worldGain, c: tau, d: send, e: pan, f: bright))
    }
    /// Continuously controlled noise bed. type: 0 bandpass, 1 lowpass, 2 highpass.
    func bed(_ i: Int, gain: Float, cutoff: Float, q: Float = 0.7, type: Int32 = 0, send: Float = 0.12) {
        guard i >= 0, i < Self.bedCount else { return }
        beds[i].gainT = gain * worldGain
        beds[i].cutT = cutoff
        beds[i].q = q
        beds[i].type = type
        beds[i].send = send
    }
    func silenceBeds() { for i in 0..<Self.bedCount { beds[i].gainT = 0 } }

    // MARK: Render

    @inline(__always) private func noise() -> Float {
        rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5
        return Float(Int32(bitPattern: rng)) * (1.0 / 2147483648.0)
    }

    private func spawnKS(_ c: Cmd) {
        var slot = 0, oldest: Float = -1
        for i in 0..<Self.ksCount {
            if !ks[i].active { slot = i; oldest = .greatestFiniteMagnitude; break }
            if ks[i].age > oldest { oldest = ks[i].age; slot = i }
        }
        let f = max(c.a, 40)
        let total = sampleRate / f - 0.5
        var L = Int(total)
        let frac = total - Float(L)
        L = min(max(L, 4), Self.ksCap - 2)
        var k = KS()
        k.active = true; k.len = Int32(L); k.idx = 0
        k.apA = (1 - frac) / (1 + frac)
        k.decay = expf(-1 / (f * max(c.c, 0.2)))
        k.gain = c.b; k.send = c.d
        let pan = max(-1, min(1, c.e)); let ang = (pan + 1) * 0.25 * .pi
        k.panL = cosf(ang) * 1.2; k.panR = sinf(ang) * 1.2
        k.life = c.c * 3.2
        // excitation: noise smoothed by a one-pole low-pass; brighter = less smoothing
        let b = ksBuf + slot * Self.ksCap
        let a = 0.25 + 0.7 * max(0, min(1, c.f))
        var z: Float = 0
        for i in 0..<L { z += a * (noise() - z); b[i] = z * (1.5 + (1 - a) * 2) }
        // remove DC and shape (pluck position: a gentle comb)
        var mean: Float = 0; for i in 0..<L { mean += b[i] }; mean /= Float(L)
        for i in 0..<L { b[i] -= mean }
        ks[slot] = k
    }

    private func spawn(_ c: Cmd) {
        if c.kind == 4 { spawnKS(c); return }
        // find a free voice, else steal the oldest
        var idx = -1
        var oldest: Float = -1
        for i in 0..<Self.maxVoices {
            if voices[i].kind == 0 { idx = i; break }
            if voices[i].age > oldest { oldest = voices[i].age; idx = i }
        }
        guard idx >= 0 else { return }
        var v = Voice()
        v.kind = c.kind
        let pan = max(-1, min(1, c.kind == 1 ? c.f : (c.kind == 2 ? c.f : c.e)))
        let ang = (pan + 1) * 0.25 * .pi
        v.panL = cosf(ang) * 1.2; v.panR = sinf(ang) * 1.2
        switch c.kind {
        case 1:
            let w0 = 2 * Float.pi * min(c.a, sampleRate * 0.45) / sampleRate
            let alpha = sinf(w0) / (2 * max(c.b, 0.2))
            let a0 = 1 + alpha
            v.b0 = alpha / a0; v.b2 = -alpha / a0
            v.a1 = -2 * cosf(w0) / a0; v.a2 = (1 - alpha) / a0
            v.gain = c.c; v.decay = max(c.d, 0.003); v.send = c.e; v.click = c.g
            v.attack = 0.0008
            // normalise: narrow band-pass at high Q is quiet
            v.gain *= min(4, sqrtf(max(c.b, 0.5)) * 1.1)
        case 2:
            v.f0 = c.a; v.gain = c.b; v.decay = max(c.c, 0.02); v.sweep = c.d; v.send = c.e
            v.attack = 0.0025
        default:
            v.f0 = c.a; v.gain = c.b; v.decay = max(c.c, 0.05); v.send = c.d
            v.attack = 0.004
            switch Int(c.f) {
            case 0: (v.r0, v.r1, v.r2, v.r3) = (1, 2.76, 5.4, 8.9); (v.m0, v.m1, v.m2, v.m3) = (1, 0.32, 0.12, 0.05)
            case 1: (v.r0, v.r1, v.r2, v.r3) = (1, 2, 3, 4.01); (v.m0, v.m1, v.m2, v.m3) = (1, 0.42, 0.2, 0.09)
            case 2: (v.r0, v.r1, v.r2, v.r3) = (1, 2, 3, 5); (v.m0, v.m1, v.m2, v.m3) = (1, 0.18, 0.05, 0.02)
            default: (v.r0, v.r1, v.r2, v.r3) = (1, 2.0, 2.99, 4.2); (v.m0, v.m1, v.m2, v.m3) = (1, 0.5, 0.25, 0.1)
            }
        }
        voices[idx] = v
    }

    private func render(frames: Int, abl: UnsafeMutablePointer<AudioBufferList>) {
        let list = UnsafeMutableAudioBufferListPointer(abl)
        guard list.count >= 2,
              let l = list[0].mData?.assumingMemoryBound(to: Float.self),
              let r = list[1].mData?.assumingMemoryBound(to: Float.self) else { return }

        // drain commands
        if os_unfair_lock_trylock(lock) {
            for i in 0..<qCount { spawn(queue[i]) }
            qCount = 0
            os_unfair_lock_unlock(lock)
        }
        let sr = sampleRate, dt = 1 / sr
        let bedSmooth = 1 - expf(-1 / (0.03 * sr))
        let cutSmooth = 1 - expf(-1 / (0.05 * sr))
        let wg = worldGain
        blocks += 1

        for n in 0..<frames {
            var dryL: Float = 0, dryR: Float = 0, send: Float = 0

            // beds
            for bi in 0..<Self.bedCount {
                let b = beds + bi
                b.pointee.gain += (b.pointee.gainT - b.pointee.gain) * bedSmooth
                if b.pointee.gain < 1e-5 && b.pointee.gainT == 0 { continue }
                b.pointee.cut += (b.pointee.cutT - b.pointee.cut) * cutSmooth
                if n & 31 == 0 {
                    let w0 = 2 * Float.pi * min(max(b.pointee.cut, 30), sr * 0.45) / sr
                    let cw = cosf(w0), sw = sinf(w0), alpha = sw / (2 * b.pointee.q)
                    let a0 = 1 + alpha
                    switch b.pointee.type {
                    case 1:
                        b.pointee.b0 = (1 - cw) / 2 / a0; b.pointee.b1 = (1 - cw) / a0; b.pointee.b2 = (1 - cw) / 2 / a0
                    case 2:
                        b.pointee.b0 = (1 + cw) / 2 / a0; b.pointee.b1 = -(1 + cw) / a0; b.pointee.b2 = (1 + cw) / 2 / a0
                    default:
                        b.pointee.b0 = alpha / a0; b.pointee.b1 = 0; b.pointee.b2 = -alpha / a0
                    }
                    b.pointee.a1 = -2 * cw / a0; b.pointee.a2 = (1 - alpha) / a0
                }
                let x = noise()
                b.pointee.pink = b.pointee.pink * 0.55 + x * 0.45
                let inp = b.pointee.pink * 1.6
                let y = b.pointee.b0 * inp + b.pointee.z1
                b.pointee.z1 = b.pointee.b1 * inp - b.pointee.a1 * y + b.pointee.z2
                b.pointee.z2 = b.pointee.b2 * inp - b.pointee.a2 * y
                let o = y * b.pointee.gain
                dryL += o; dryR += o
                send += o * b.pointee.send
            }

            // voices
            for vi in 0..<Self.maxVoices {
                let v = voices + vi
                if v.pointee.kind == 0 { continue }
                let age = v.pointee.age
                var s: Float = 0
                let env: Float
                if age < v.pointee.attack { env = age / v.pointee.attack } else { env = expf(-(age - v.pointee.attack) / v.pointee.decay) }
                switch v.pointee.kind {
                case 1:
                    let x = noise()
                    let y = v.pointee.b0 * x + v.pointee.z1
                    v.pointee.z1 = -v.pointee.a1 * y + v.pointee.z2
                    v.pointee.z2 = v.pointee.b2 * x - v.pointee.a2 * y
                    s = y * env
                    if v.pointee.click > 0 {
                        let hp = x - v.pointee.lastN
                        s += hp * v.pointee.click * expf(-age / 0.0008) * 0.5
                    }
                    v.pointee.lastN = x
                    s *= v.pointee.gain
                case 2:
                    let f = v.pointee.f0 * (1 + v.pointee.sweep * (1 - expf(-age / 0.045)))
                    v.pointee.ph0 += 2 * Float.pi * f * dt
                    if v.pointee.ph0 > 2 * Float.pi { v.pointee.ph0 -= 2 * Float.pi }
                    v.pointee.ph1 = v.pointee.ph0 * 2
                    s = (sinf(v.pointee.ph0) + 0.07 * sinf(v.pointee.ph1)) * env * v.pointee.gain
                default:
                    let d = v.pointee.decay
                    let e0 = env
                    let e1 = age < v.pointee.attack ? env : expf(-(age - v.pointee.attack) / (d / 1.6))
                    let e2 = age < v.pointee.attack ? env : expf(-(age - v.pointee.attack) / (d / 2.6))
                    let e3 = age < v.pointee.attack ? env : expf(-(age - v.pointee.attack) / (d / 3.8))
                    let tp = 2 * Float.pi * dt * v.pointee.f0
                    v.pointee.ph0 += tp * v.pointee.r0; v.pointee.ph1 += tp * v.pointee.r1
                    v.pointee.ph2 += tp * v.pointee.r2; v.pointee.ph3 += tp * v.pointee.r3
                    if v.pointee.ph0 > 6.2831853 { v.pointee.ph0 -= 6.2831853 }
                    if v.pointee.ph1 > 6.2831853 { v.pointee.ph1 -= 6.2831853 }
                    if v.pointee.ph2 > 6.2831853 { v.pointee.ph2 -= 6.2831853 }
                    if v.pointee.ph3 > 6.2831853 { v.pointee.ph3 -= 6.2831853 }
                    s = (sinf(v.pointee.ph0) * v.pointee.m0 * e0 + sinf(v.pointee.ph1) * v.pointee.m1 * e1
                         + sinf(v.pointee.ph2) * v.pointee.m2 * e2 + sinf(v.pointee.ph3) * v.pointee.m3 * e3) * v.pointee.gain
                }
                v.pointee.age = age + dt
                if v.pointee.age > v.pointee.attack + v.pointee.decay * 9 { v.pointee.kind = 0 }
                dryL += s * v.pointee.panL; dryR += s * v.pointee.panR
                send += s * v.pointee.send
            }

            // plucked strings
            for ki in 0..<Self.ksCount {
                let k = ks + ki
                if !k.pointee.active { continue }
                let buf = ksBuf + ki * Self.ksCap
                let L = Int(k.pointee.len)
                let i = Int(k.pointee.idx)
                let nx = i + 1 >= L ? 0 : i + 1
                let y = buf[i]
                let avg = (y + buf[nx]) * 0.5
                // fractional-delay all-pass keeps the pitch in tune
                let ap = k.pointee.apA * (avg - k.pointee.apY) + k.pointee.apX
                k.pointee.apX = avg; k.pointee.apY = ap
                buf[i] = ap * k.pointee.decay
                k.pointee.idx = Int32(nx)
                let o = y * k.pointee.gain
                k.pointee.age += dt
                if k.pointee.age > k.pointee.life { k.pointee.active = false }
                dryL += o * k.pointee.panL; dryR += o * k.pointee.panR
                send += o * k.pointee.send
            }

            // reverb (FDN)
            var inp = send * 0.35
            // input diffusion (two allpasses)
            let a1o = ap1[ap1Pos]; let a1i = inp - 0.6 * a1o; ap1[ap1Pos] = a1i; inp = a1o + 0.6 * a1i
            ap1Pos += 1; if ap1Pos >= ap1Len { ap1Pos = 0 }
            let a2o = ap2[ap2Pos]; let a2i = inp - 0.6 * a2o; ap2[ap2Pos] = a2i; inp = a2o + 0.6 * a2i
            ap2Pos += 1; if ap2Pos >= ap2Len { ap2Pos = 0 }
            var outs: (Float, Float, Float, Float, Float, Float, Float, Float) = (0, 0, 0, 0, 0, 0, 0, 0)
            withUnsafeMutableBytes(of: &outs) { raw in
                let o = raw.bindMemory(to: Float.self)
                var sum: Float = 0
                for i in 0..<8 { o[i] = delayBufs[i][delayPos[i]]; sum += o[i] }
                let h = sum * 0.25
                for i in 0..<8 {
                    let fb = (o[i] - h) * fbGain[i]
                    lpState[i] += 0.42 * (fb - lpState[i])
                    delayBufs[i][delayPos[i]] = inp * signs[i] + lpState[i]
                    delayPos[i] += 1; if delayPos[i] >= delayLens[i] { delayPos[i] = 0 }
                }
            }
            let wetL = (outs.0 - outs.2 + outs.4 - outs.6) * 0.42
            let wetR = (outs.1 - outs.3 + outs.5 - outs.7) * 0.42

            var oL = (dryL + wetL) * wg2(wg), oR = (dryR + wetR) * wg2(wg)
            oL = softClip(oL); oR = softClip(oR)
            l[n] = oL; r[n] = oR
            let pk = max(abs(oL), abs(oR)); if pk > peak { peak = pk }
        }
    }

    @inline(__always) private func wg2(_ g: Float) -> Float { 1 }   // worldGain is applied when events are posted
    @inline(__always) private func softClip(_ x: Float) -> Float {
        let a = abs(x)
        if a < 0.6 { return x }
        let y = 0.6 + 0.4 * tanhf((a - 0.6) / 0.4)
        return x < 0 ? -y : y
    }
}
