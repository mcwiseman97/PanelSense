import AppKit
import CoreGraphics

/// Procedural leaf sprites. Each 256² slice packs four channels:
///   R silhouette coverage · G vein network · B mottling · A height (for normals)
/// Colour is applied per leaf in the shader, so seasons need no regeneration.
enum LeafSpecies: Int, CaseIterable { case maple, oak, birch, beech }

enum LeafAtlas {
    static let size = 256
    static let perSpecies = 4
    static var count: Int { LeafSpecies.allCases.count * perSpecies }
    static let version = 4

    struct RNG {
        var s: UInt64
        mutating func next() -> Double {
            s &+= 0x9E3779B97F4A7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 53)
        }
        mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
    }

    // MARK: Cache

    private static var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PanelSense", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("leaves-v\(version)-\(size).bin")
    }

    /// All slices, base level only, tightly packed RGBA8.
    static func loadOrGenerate() -> Data {
        let expected = count * size * size * 4
        if let d = try? Data(contentsOf: cacheURL), d.count == expected { return d }
        var all = Data(capacity: expected)
        for i in 0..<count { all.append(contentsOf: generate(index: i)) }
        try? all.write(to: cacheURL, options: .atomic)
        return all
    }

    // MARK: Outlines (leaf space: x right, y down, tip at y = -0.98, blade base at y = 0.72)

    static let baseY = 0.72

    private static func saw(_ x: Double) -> Double { let f = x - floor(x); return f < 0.82 ? f / 0.82 : (1 - f) / 0.18 }

    static func outline(_ sp: LeafSpecies, rng: inout RNG) -> [CGPoint] {
        var pts: [CGPoint] = []
        switch sp {
        case .maple:
            let cy = 0.12
            let j1 = rng.range(-0.07, 0.07), j2 = rng.range(-0.07, 0.07)
            let l0 = rng.range(0.98, 1.12), l1 = rng.range(0.90, 1.02), l2 = rng.range(0.62, 0.78)
            let wv = rng.range(0.92, 1.1)
            let lobes: [(Double, Double, Double)] = [(0, l0, 0.56 * wv), (0.80 + j1, l1, 0.52 * wv), (1.52 + j2, l2, 0.44 * wv), (2.22, 0.50, 0.32 * wv)]
            let n = 900
            for i in 0...n {
                let th = -Double.pi + Double(i) / Double(n) * 2 * .pi
                let a = abs(th)
                var floorR = 0.50 + 0.10 * pow(max(0, (a - 2.3) / (Double.pi - 2.3)), 1.4)
                floorR += 0.025 * sin(a * 3)
                var r = floorR
                for (ang, len, w) in lobes {
                    let d = abs(a - ang) / w
                    if d < 1 { r = max(r, floorR + (len - floorR) * pow(1 - d, 0.95)) }
                }
                let toothAmp = 0.055 * max(0, (r - floorR) / 0.6)
                r *= 1 + toothAmp * (saw(a * 12.5) - 0.5) * 2
                if a > 2.8 { r = min(r, 0.64) }
                pts.append(CGPoint(x: r * sin(th), y: cy - r * cos(th)))
            }
        case .oak, .birch, .beech:
            let tipY = -0.98, baseY = Self.baseY
            let lobes = rng.range(4.2, 5.0)
            let phaseL = rng.range(0, 0.4), phaseR = rng.range(0.3, 0.8)
            let n = 260
            func halfWidth(_ t: Double, side: Int) -> Double {
                switch sp {
                case .oak:
                    let env = 0.66 * pow(sin(.pi * pow(t, 0.72)), 0.85)
                    let ph = side < 0 ? phaseL : phaseR
                    let lobe = 0.52 + 0.48 * pow(abs(cos(.pi * (lobes * t + ph))), 0.62)
                    return env * lobe
                case .birch:
                    let env = 0.64 * pow(sin(.pi * pow(t, 0.62)), 0.92)
                    let teeth = 1 + 0.055 * (saw(t * 30 + Double(side)) - 0.5) + 0.025 * (saw(t * 9) - 0.5)
                    return env * teeth
                default:
                    let env = 0.52 * pow(sin(.pi * pow(t, 0.82)), 0.82)
                    return env * (1 + 0.028 * sin(t * 44 + Double(side) * 1.7))
                }
            }
            var left: [CGPoint] = [], right: [CGPoint] = []
            for i in 0...n {
                let t = Double(i) / Double(n)
                let y = tipY + t * (baseY - tipY)
                let curve = 0.035 * sin(t * .pi) * (sp == .beech ? 1.0 : 0.5)
                left.append(CGPoint(x: -halfWidth(t, side: -1) + curve, y: y))
                right.append(CGPoint(x: halfWidth(t, side: 1) + curve, y: y))
            }
            pts = left + right.reversed()
        }
        let sx = rng.range(0.9, 1.1), skew = rng.range(-0.04, 0.04)
        return pts.map { CGPoint(x: $0.x * sx + skew * $0.y, y: $0.y) }
    }

    // MARK: Generation

    static func generate(index: Int) -> [UInt8] {
        let sp = LeafSpecies(rawValue: index / perSpecies)!
        var rng = RNG(s: UInt64(index + 1) &* 7919 &+ 17)
        let N = size
        let outlinePts = outline(sp, rng: &rng)

        func map(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x * 0.5 + 0.5) * Double(N), y: (p.y * 0.5 + 0.5) * Double(N)) }
        let path = CGMutablePath()
        for (i, p) in outlinePts.enumerated() { i == 0 ? path.move(to: map(p)) : path.addLine(to: map(p)) }
        path.closeSubpath()

        let cs = CGColorSpaceCreateDeviceGray()
        func ctx() -> CGContext {
            let c = CGContext(data: nil, width: N, height: N, bitsPerComponent: 8, bytesPerRow: N, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            c.setAllowsAntialiasing(true); c.setShouldAntialias(true)
            c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: N, height: N))
            // flip so +y is down, matching leaf space
            c.translateBy(x: 0, y: CGFloat(N)); c.scaleBy(x: 1, y: -1)
            return c
        }
        let alphaC = ctx(), veinC = ctx()
        alphaC.setFillColor(gray: 1, alpha: 1); alphaC.addPath(path); alphaC.fillPath()
        // petiole
        let stemEnd = sp == .maple ? 0.99 : 0.95
        alphaC.setStrokeColor(gray: 1, alpha: 1); alphaC.setLineCap(.round)
        alphaC.setLineWidth(CGFloat(N) * 0.018)
        alphaC.move(to: map(CGPoint(x: 0, y: baseY - 0.05))); alphaC.addLine(to: map(CGPoint(x: 0.01, y: stemEnd))); alphaC.strokePath()

        // ---- veins ----
        veinC.saveGState()
        veinC.addPath(path); veinC.clip()
        veinC.setLineCap(.round)
        func vein(_ pts: [CGPoint], w0: Double, w1: Double, g: Double) {
            // sample a quadratic/cubic polyline in few tapered segments
            let m = pts.map(map)
            let segs = 10
            func at(_ t: Double) -> CGPoint {
                if m.count == 2 { return CGPoint(x: m[0].x + (m[1].x - m[0].x) * t, y: m[0].y + (m[1].y - m[0].y) * t) }
                let u = 1 - t
                return CGPoint(x: u * u * m[0].x + 2 * u * t * m[1].x + t * t * m[2].x, y: u * u * m[0].y + 2 * u * t * m[1].y + t * t * m[2].y)
            }
            veinC.setStrokeColor(gray: CGFloat(g), alpha: 1)
            for s in 0..<segs {
                let t0 = Double(s) / Double(segs), t1 = Double(s + 1) / Double(segs)
                veinC.setLineWidth(CGFloat((w0 + (w1 - w0) * t0) * Double(N) / 256))
                veinC.move(to: at(t0)); veinC.addLine(to: at(t1)); veinC.strokePath()
            }
        }
        func edgeX(_ y: Double, side: Double) -> Double {
            // find outline x at height y (outermost point on the requested side)
            var best = 0.0
            for p in outlinePts where abs(p.y - y) < 0.02 { if side * p.x > side * best { best = p.x } }
            return best
        }
        switch sp {
        case .maple:
            let cy = 0.12
            let tipAngles: [(Double, Double)] = [(0, 0.95), (0.80, 0.86), (-0.80, 0.86), (1.52, 0.62), (-1.52, 0.62)]
            for (a, r) in tipAngles {
                let tip = CGPoint(x: r * sin(a), y: cy - r * cos(a))
                let ctrl = CGPoint(x: tip.x * 0.45, y: 0.50 + (tip.y - 0.50) * 0.45)
                vein([CGPoint(x: 0, y: 0.60), ctrl, tip], w0: 3.6, w1: 0.9, g: 1)
                // secondary veins branching outward from each primary
                for f in [0.38, 0.62] {
                    let bx = ctrl.x * (1 - f) * (1 - f) * 0 + (0) , _ = bx
                    let t = f
                    let u = 1 - t
                    let px = u * u * 0 + 2 * u * t * ctrl.x + t * t * tip.x
                    let py = u * u * 0.60 + 2 * u * t * ctrl.y + t * t * tip.y
                    for sgn in [-1.0, 1.0] {
                        let ang = a + sgn * 0.75
                        let len = 0.26 * (1 - f * 0.4)
                        let e = CGPoint(x: px + len * sin(ang), y: py - len * cos(ang))
                        vein([CGPoint(x: px, y: py), CGPoint(x: (px + e.x) / 2 + 0.02 * sgn, y: (py + e.y) / 2), e], w0: 1.7, w1: 0.5, g: 0.78)
                    }
                }
            }
        default:
            let n = sp == .birch ? 9 : (sp == .oak ? 6 : 8)
            vein([CGPoint(x: 0, y: baseY + 0.02), CGPoint(x: 0, y: -0.93)], w0: 3.6, w1: 0.8, g: 1)
            for k in 0..<n {
                let t = 0.10 + 0.78 * Double(k) / Double(n)
                let y0 = baseY - t * (baseY + 0.98) * 0.98 - 0.02
                for sgn in [-1.0, 1.0] {
                    let yEnd = y0 - (sp == .beech ? 0.26 : 0.34)
                    let ex = edgeX(yEnd, side: sgn) * 0.93
                    let e = CGPoint(x: ex == 0 ? sgn * 0.3 : ex, y: yEnd)
                    let ctrl = CGPoint(x: e.x * 0.45, y: y0 - 0.04)
                    vein([CGPoint(x: 0, y: y0), ctrl, e], w0: 2.1, w1: 0.55, g: 0.85)
                    // tertiary cross-veins between this secondary and the next one
                    for j in 0..<3 {
                        let f = 0.25 + 0.25 * Double(j)
                        let u = 1 - f
                        let px = 2 * u * f * ctrl.x + f * f * e.x, py = u * u * y0 + 2 * u * f * ctrl.y + f * f * e.y
                        let nx = px + sgn * 0.12, ny = py - 0.16
                        vein([CGPoint(x: px, y: py), CGPoint(x: nx, y: ny)], w0: 0.9, w1: 0.5, g: 0.4)
                    }
                }
            }
        }
        // fine tertiary mesh
        for _ in 0..<120 {
            let x = rng.range(-0.8, 0.8), y = rng.range(-0.95, 0.7)
            let a = rng.range(0, .pi * 2), l = rng.range(0.05, 0.13)
            vein([CGPoint(x: x, y: y), CGPoint(x: x + l * cos(a), y: y + l * sin(a))], w0: 0.65, w1: 0.45, g: 0.26)
        }
        veinC.restoreGState()
        // the petiole itself
        veinC.setStrokeColor(gray: 1, alpha: 1); veinC.setLineWidth(CGFloat(N) * 0.016); veinC.setLineCap(.round)
        veinC.move(to: map(CGPoint(x: 0, y: baseY - 0.05))); veinC.addLine(to: map(CGPoint(x: 0.01, y: stemEnd))); veinC.strokePath()

        // ---- per-pixel packing ----
        let alphaBuf = alphaC.data!.assumingMemoryBound(to: UInt8.self)
        let veinBuf = veinC.data!.assumingMemoryBound(to: UInt8.self)
        var aF = [Float](repeating: 0, count: N * N), vF = [Float](repeating: 0, count: N * N)
        for i in 0..<(N * N) { aF[i] = Float(alphaBuf[i]) / 255; vF[i] = Float(veinBuf[i]) / 255 }
        let vBlur = boxBlur(vF, N, 2), aBlur = boxBlur(boxBlur(aF, N, 6), N, 6)
        let seed = Float(index) * 13.37
        var out = [UInt8](repeating: 0, count: N * N * 4)
        for y in 0..<N {
            for x in 0..<N {
                let i = y * N + x
                let fx = Float(x) / Float(N), fy = Float(y) / Float(N)
                let low = SandField.vnoise(fx * 5 + seed, fy * 5) * 0.55 + SandField.vnoise(fx * 11 + seed, fy * 11) * 0.3 + SandField.vnoise(fx * 26 + seed, fy * 26) * 0.15
                let h = 0.58 + 0.22 * (low - 0.5) - 0.34 * vBlur[i] + 0.04 * SandField.vnoise(fx * 90, fy * 90 + seed)
                let edgeRoll = 0.35 + 0.65 * min(1, aBlur[i] * 1.6)
                out[i * 4 + 0] = UInt8(max(0, min(255, aF[i] * 255)))
                out[i * 4 + 1] = UInt8(max(0, min(255, vBlur[i] * 255)))
                out[i * 4 + 2] = UInt8(max(0, min(255, low * 255)))
                out[i * 4 + 3] = UInt8(max(0, min(255, h * edgeRoll * 255)))
            }
        }
        return out
    }

    static func boxBlur(_ src: [Float], _ n: Int, _ r: Int) -> [Float] {
        var tmp = [Float](repeating: 0, count: n * n), dst = [Float](repeating: 0, count: n * n)
        let inv = 1 / Float(2 * r + 1)
        for y in 0..<n {
            var sum: Float = 0
            for x in -r...r { sum += src[y * n + min(max(x, 0), n - 1)] }
            for x in 0..<n {
                tmp[y * n + x] = sum * inv
                sum += src[y * n + min(x + r + 1, n - 1)] - src[y * n + max(x - r, 0)]
            }
        }
        for x in 0..<n {
            var sum: Float = 0
            for y in -r...r { sum += tmp[min(max(y, 0), n - 1) * n + x] }
            for y in 0..<n {
                dst[y * n + x] = sum * inv
                sum += tmp[min(y + r + 1, n - 1) * n + x] - tmp[max(y - r, 0) * n + x]
            }
        }
        return dst
    }

    /// Debug: contact sheet of the atlas, shown as colour-coded channels.
    static func contactSheet(_ data: Data, to path: String) {
        let cols = 4, rows = count / cols, N = size
        let W = cols * N, H = rows * N * 2
        var rgba = [UInt8](repeating: 20, count: W * H * 4)
        data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            for s in 0..<count {
                let cx = (s % cols) * N, cy = (s / cols) * N * 2
                for y in 0..<N { for x in 0..<N {
                    let i = ((s * N + y) * N + x) * 4
                    let a = Float(p[i]) / 255, v = Float(p[i + 1]) / 255, m = Float(p[i + 2]) / 255, h = Float(p[i + 3]) / 255
                    // top: a fake-coloured leaf; bottom: height
                    let col = SIMD3<Float>(0.75, 0.42, 0.1) * (0.7 + 0.5 * m) + SIMD3<Float>(0.3, 0.25, 0.0) * v
                    let o = ((cy + y) * W + cx + x) * 4
                    rgba[o] = UInt8(min(255, (20 * (1 - a) + col.x * 255 * a))); rgba[o + 1] = UInt8(min(255, (20 * (1 - a) + col.y * 255 * a))); rgba[o + 2] = UInt8(min(255, (20 * (1 - a) + col.z * 255 * a))); rgba[o + 3] = 255
                    let o2 = ((cy + N + y) * W + cx + x) * 4
                    let g = UInt8(h * 255 * a)
                    rgba[o2] = g; rgba[o2 + 1] = g; rgba[o2 + 2] = g; rgba[o2 + 3] = 255
                } }
            }
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: &rgba, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let img = ctx.makeImage()!
        let rep = NSBitmapImageRep(cgImage: img)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
