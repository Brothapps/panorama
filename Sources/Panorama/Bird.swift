import Foundation
import simd

struct BirdV { var x, y, z, u: Float; var nx, ny, nz, t: Float; var tint: SIMD4<Float> }   // tint.w: 0 plumage, 1 bill, 2 eye and bare black skin
/// One feather, bent, ruffled and cut to shape on the graphics card.
struct Feather { var root, tip, side, col, form: SIMD4<Float> }     // +width, +arch, +seed, +kind; form: lopsided, flutter, curl, narrowing

/// A mute swan. The bones move on the processor; each of its thousand or so feathers hangs from them.
final class Bird {
    var visible = true
    var amount: Float = 0
    /// The bird only shows once the camera has pulled back clear of it
    var opacity: Float { smooth(0.62, 0.93, amount) }
    private(set) var mesh: [BirdV] = [], feathers: [Feather] = []
    private var camQ: simd_quatf?
    private var back: Float = 1
    private var L: Float = 0
    private var trail: [[(SIMD3<Double>, Float)]] = [[], []]
    private var motes: [(p: SIMD3<Double>, life: Float, w: Float)] = [], rng = RNG(77)
    private var gust: Float = 0, sway = SIMD2<Float>(), swayV = SIMD2<Float>(), lastBank: Float = 0

    /// Chase camera that lags a little behind the bird; collapses onto its eyes when hidden.
    func rest() { amount = 0; camQ = nil; motes = [] }
    /// The world changed size around it (going in or out of a bubble): nothing must be noticed.
    func move(_ k: Double, _ f: (SIMD3<Double>) -> SIMD3<Double>) { L *= Float(k); for i in 0..<2 { trail[i] = trail[i].map { (f($0.0), $0.1) } }; motes = motes.map { (f($0.p), $0.life, $0.w) } }
    func camera(_ f: Flight, _ dt: Float) -> Camera {
        amount += ((visible && f.flying ? 1 : 0) - amount) * (1 - exp(-3.2 * dt))
        if amount < 0.002 { amount = 0 }
        let want = max(0.004, 0.0065 * f.scale); L = L == 0 ? want : L * pow(want / L, 1 - exp(-2 * dt))
        let goal = f.q, q = camQ.map { simd_slerp($0, goal, 1 - exp(-7.5 * dt)) } ?? goal
        camQ = simd_slerp(goal, q, amount)
        let c = camQ!
        back += ((1 + 0.09 * min(3, f.speed)) - back) * (1 - exp(-2 * dt))
        let off = (c.act([0, 1, 0]) * -3.35 * back + c.act([0, 0, 1]) * 1.36 * (0.7 + 0.3 * back)) * L * amount
        return Camera(pos: f.pos + SIMD3<Double>(off), q: c, fov: f.fov)
    }

    /// Body outline: along, half width, half height, height of the axis
    private static let hull: [SIMD4<Float>] = [[-0.44, 0.004, 0.003, 0.016], [-0.38, 0.030, 0.018, 0.014], [-0.28, 0.066, 0.046, 0.006], [-0.16, 0.098, 0.078, -0.004], [-0.02, 0.116, 0.098, -0.010], [0.10, 0.114, 0.098, -0.008], [0.20, 0.094, 0.084, 0.002], [0.29, 0.066, 0.064, 0.014], [0.37, 0.043, 0.045, 0.026], [0.47, 0.030, 0.032, 0.036], [0.60, 0.0255, 0.028, 0.046], [0.71, 0.025, 0.028, 0.055], [0.775, 0.031, 0.033, 0.061], [0.82, 0.0335, 0.0355, 0.062], [0.86, 0.027, 0.030, 0.058], [0.885, 0.0185, 0.021, 0.053], [0.92, 0.0165, 0.012, 0.045], [0.96, 0.0155, 0.0075, 0.040], [0.99, 0.0105, 0.0055, 0.037], [1.005, 0.002, 0.002, 0.036]]
    private static func hull(_ y: Float) -> SIMD4<Float> {
        let h = hull; var i = 0; while i < h.count - 2 && h[i + 1].x < y { i += 1 }; let a = h[max(0, i - 1)], b = h[i], c = h[i + 1], d = h[min(h.count - 1, i + 2)], t = min(1, max(0, (y - b.x) / (c.x - b.x)))
        let m = (c - a) * ((c.x - b.x) / (c.x - a.x)), n = (d - b) * ((c.x - b.x) / (d.x - b.x)), t2 = t * t, t3 = t2 * t; var r = b * (2 * t3 - 3 * t2 + 1) + m * (t3 - 2 * t2 + t) + c * (3 * t2 - 2 * t3) + n * (t3 - t2); r.y = max(0.001, r.y); r.z = max(0.001, r.z); return r
    }

    /// Poses the bird for this instant and returns the streaks of air around it.
    func lines(_ f: Flight, _ cam: Camera, _ time: Double, _ dt: Float = 1 / 60) -> [LineV] {
        mesh.removeAll(keepingCapacity: true); feathers.removeAll(keepingCapacity: true)
        guard opacity > 0.01 else { trail = [[], []]; motes = []; return [] }
        let L = L, o = SIMD3<Float>(f.pos - cam.pos), T = Float(time.truncatingRemainder(dividingBy: 3600))
        // Drawn slightly nose-up so the chase camera sees the spread of the wings, not their edge
        let q = f.q * simd_quatf(angle: 0.36, axis: [1, 0, 0])
        gust = 0.5 + 0.5 * sin(T * 0.9) * sin(T * 0.37 + 1) + 0.25 * sin(T * 2.3)
        let turn = (f.bank - lastBank) / max(dt, 1e-3); lastBank = f.bank; swayV += (-sway * 46 - swayV * 7 + SIMD2(min(4, max(-4, turn)) * 1.6, 0)) * min(dt, 0.03); sway += swayV * min(dt, 0.03)     // the soft parts arrive late
        func W(_ p: SIMD3<Float>) -> SIMD3<Float> { o + q.act(p * L) }
        func v(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ u: Float, _ t: Float, _ c: SIMD3<Float>, _ k: Float) -> BirdV { let w = W(p), m = q.act(n); return BirdV(x: w.x, y: w.y, z: w.z, u: u, nx: m.x, ny: m.y, nz: m.z, t: t, tint: SIMD4(c, k)) }
        func quad(_ a: BirdV, _ b: BirdV, _ c: BirdV, _ d: BirdV) { mesh.append(a); mesh.append(b); mesh.append(c); mesh.append(c); mesh.append(b); mesh.append(d) }
        var seed: Float = 0; let air = 0.35 + 0.5 * min(3, f.speed) + 0.6 * f.flare
        /// kind 0: flight feather, 1: covert, 2: body plumage. `lop`: narrower towards the leading edge.
        func feather(_ root: SIMD3<Float>, _ dir: SIMD3<Float>, _ len: Float, _ up: SIMD3<Float>, _ w: Float, _ c: SIMD3<Float>, _ kind: Float, arch: Float = 0, lop: Float = 0, flutter: Float = 0.01, curl: Float = 0, narrow: Float = 0) {
            seed += 0.6180339; seed -= seed.rounded(.down); let d = normalize(dir), side = normalize(cross(d, up)); feathers.append(Feather(root: SIMD4(W(root), w * L), tip: SIMD4(W(root + d * len), arch * L), side: SIMD4(q.act(side), seed), col: SIMD4(c, kind), form: [lop, flutter * air, curl * L, narrow]))
        }
        let white = SIMD3<Float>(0.95, 0.955, 0.97), cream = SIMD3<Float>(0.97, 0.935, 0.87), shade = SIMD3<Float>(0.70, 0.74, 0.83)
        func tone(_ k: Float) -> SIMD3<Float> { simd_mix(simd_mix(white, cream, .init(repeating: 0.5 + 0.5 * sin(k * 12.9898))), shade, .init(repeating: 0.10 + 0.10 * sin(k * 7.31))) }
        // The downstroke takes longer than the way up
        let ph = f.flapPhase + 0.34 * sin(f.flapPhase + 0.3), amp = f.flapAmp, A = 0.08 + 0.62 * amp, tuck = f.tuck, fl = f.flare, load = -cos(ph) * amp, glide = 1 - amp
        let bob = -0.055 * amp * sin(ph - 0.5)

        // ── Tail: a fan that opens to brake and twists into the turn ──
        let spread = 0.34 + 0.55 * fl + 0.14 * abs(f.bank), twist = f.bank * 0.22 + sway.x * 0.10
        for k in -7...7 { let a = Float(k) / 7 * spread, d = SIMD3<Float>(sin(a), -cos(a), -0.05 - 0.22 * fl + sin(a) * twist), up = normalize(SIMD3<Float>(-0.12 * Float(k) / 7 - twist, 0, 1)), far = abs(Float(k)) / 7
            feather([sin(a) * 0.05, -0.29, 0.016 + bob - 0.0014 * abs(Float(k))], d, 0.25 - 0.07 * far * far, up, 0.030, tone(Float(k)), 0, arch: 0.008, lop: 0.25 * Float(k) / 7, flutter: 0.012, curl: 0.010) }
        for row in 0..<3 { for k in -4...4 { let a = Float(k) / 4 * spread * 0.8, y = Float(-0.20) - 0.045 * Float(row); let h = Self.hull(y); feather([sin(a) * h.y * 1.1, y, h.w + h.z * 0.86 * cos(a * 1.4) + bob + 0.004], [sin(a) * 0.6, -1, -0.10], 0.15 - 0.012 * Float(row), [0.3 * sin(a), 0, 1], 0.027, tone(Float(k + row * 9)), 1, arch: 0.006, flutter: 0.016) } }

        for s: Float in [-1, 1] {
            // Joint angles: the wave runs from shoulder to tip; the wrist folds on the way up
            let side = s < 0 ? 0 : 1, fold = max(0, cos(ph)) * amp, trim = s * (-0.10 * f.bank + 0.020 * sin(T * 1.7) * glide), flick = 0.018 * sin(T * 2.6 + s) * glide * (0.4 + gust)
            let a1 = A * sin(ph) + 0.13 + 0.35 * fl + trim, a2 = a1 + A * 0.34 * sin(ph - 0.75) - 0.11 - 0.24 * fold, a3 = a2 + A * 0.48 * sin(ph - 1.35) - 0.05 + 0.13 * glide + flick
            let sw = 0.20 - 0.25 * tuck
            func seg(_ len: Float, _ ang: Float, _ sweep: Float) -> SIMD3<Float> { [s * len * cos(ang) * cos(sweep), len * sin(sweep), len * sin(ang) * cos(sweep)] }
            let sh = SIMD3<Float>(s * 0.062, 0.13, 0.038 + bob)
            let el = sh + seg(0.40 * (1 - 0.35 * tuck), a1, sw + 0.12), wr = el + seg(0.44 * (1 - 0.25 * tuck), a2, sw - 0.12 + 0.25 * tuck), tip = wr + seg(0.50, a3, -0.30 - 0.75 * tuck - 0.42 * fold)
            func raw(_ x: Float) -> SIMD3<Float> { x < 1 ? simd_mix(sh, el, .init(repeating: max(0, x))) : x < 2 ? simd_mix(el, wr, .init(repeating: x - 1)) : simd_mix(wr, tip, .init(repeating: min(1, x - 2))) }
            func calc(_ x: Float) -> SIMD3<Float> { (raw(x - 0.52) + raw(x - 0.26) * 2 + raw(x) * 3 + raw(x + 0.26) * 2 + raw(x + 0.52)) / 9 }
            let N = 48; var P: [SIMD3<Float>] = [], U: [SIMD3<Float>] = [], B: [SIMD3<Float>] = [], D: [SIMD3<Float>] = []        // 0 shoulder, 1 elbow, 2 wrist, 3 tip
            for i in 0...N { P.append(calc(Float(i) / Float(N) * 3)) }
            for i in 0...N { let t = normalize(P[min(N, i + 1)] - P[max(0, i - 1)]), b = normalize(SIMD3<Float>(0, -1, 0) - t * -t.y); D.append(t); B.append(b); U.append(normalize(cross(t, -b)) * s) }
            func at(_ l: [SIMD3<Float>], _ x: Float) -> SIMD3<Float> { let y = min(2.999, max(0, x)) / 3 * Float(N), i = Int(y); return simd_mix(l[i], l[i + 1], .init(repeating: y - Float(i))) }
            // Primaries, spread like fingers; the air bends them up on the way down
            for k in 0..<10 { let t = Float(k) / 9, x = 2.02 + 0.64 * t, fan = (1 - t) * 1.30 + 0.14 + 0.45 * tuck + 0.10 * fold, u = at(U, x), dir = at(D, x) * cos(fan) + at(B, x) * sin(fan) - u * 0.03, len: Float = (0.42 + 0.22 * sin(t * 2.3)) * (1 - 0.12 * tuck)
                feather(at(P, x) - u * 0.002 * t, dir, len, normalize(u + at(B, x) * 0.12 * (1 + load)), 0.032 - 0.003 * t, simd_mix(tone(t * 9), shade, .init(repeating: 0.25 * t)), 0, arch: 0.010, lop: s * (0.20 + 0.30 * t), flutter: 0.010 + 0.014 * t, curl: (0.10 * load + 0.075 * glide) * (0.35 + t) + 0.03 * fl, narrow: smooth(0.35, 0.9, t) * 0.5)
                feather(at(P, x) + u * 0.007, dir, len * 0.40, u, 0.021, tone(t * 5 + 2), 1, arch: 0.007, lop: s * 0.15, flutter: 0.010); feather(at(P, x) - u * 0.008, dir, len * 0.36, -u, 0.021, tone(t * 5 + 3), 1, arch: 0.004, flutter: 0.010) }
            // Thumb feathers, raised to brake
            for k in 0..<3 { let x = 2.02 + 0.05 * Float(k), u = at(U, x); feather(at(P, x) - at(B, x) * 0.016 + u * 0.006, at(D, x) + at(B, x) * (0.22 - 0.35 * fl) + u * (0.05 + 0.4 * fl), 0.15 - 0.025 * Float(k), u, 0.014, tone(Float(k)), 0, arch: 0.004, lop: s * 0.3, flutter: 0.012) }
            // Secondaries and tertials
            let nS = 22; for k in 0..<nS { let t = (Float(k) + 0.5) / Float(nS), x = t * 2.05, u = at(U, x), dir = at(B, x) + at(D, x) * (-0.06 + 0.26 * t) - u * (0.10 + 0.05 * load)
                feather(at(P, x), dir, (0.415 - 0.045 * t + 0.010 * sin(Float(k) * 2.4) - 0.05 * max(0, 0.15 - t) / 0.15) * (1 - 0.2 * tuck), u, 0.031, tone(Float(k) * 1.7), 0, arch: 0.020, lop: s * 0.14, flutter: 0.012, curl: 0.035 * load + 0.018) }
            // Overlapping rows of coverts, above and below
            for (row, len) in [Float(0.255), 0.200, 0.150, 0.110, 0.078].enumerated() { let n = 26 + row * 4, z = 0.007 + 0.0042 * Float(row), into: Float = [0.050, 0.034, 0.018, 0.004, -0.010][row]
                for k in 0..<n { let t = (Float(k) + (row % 2 == 0 ? 0.5 : 0.1)) / Float(n), x = t * 2.66, u = at(U, x), out = max(0, x - 1.75), jit = 0.05 * sin(Float(k * 7 + row * 13))
                    feather(at(P, x) + at(B, x) * into + u * z, at(B, x) + at(D, x) * (0.06 + 0.85 * out + jit) - u * 0.10, len * (1 - 0.30 * out) * (1 + jit), u, 0.028 - 0.0022 * Float(row), tone(Float(k) + Float(row) * 3.3), 1, arch: 0.007, flutter: 0.014 + 0.004 * Float(row)) } }
            for (row, len) in [Float(0.230), 0.150, 0.085].enumerated() { let n = 24; for k in 0..<n { let t = (Float(k) + 0.5) / Float(n), x = t * 2.6, u = at(U, x), out = max(0, x - 1.75)
                feather(at(P, x) + at(B, x) * (0.030 - 0.018 * Float(row)) - u * (0.007 + 0.004 * Float(row)), at(B, x) + at(D, x) * (0.06 + 0.8 * out) + u * 0.02, len * (1 - 0.3 * out), -u, 0.030, tone(Float(k) * 2.1), 1, arch: 0.005, flutter: 0.012) } }
            // Rounded leading edge
            var last: [BirdV]?; for i in 0...22 { let x = Float(i) / 22 * 2.80, c = at(P, x), r: Float = 0.022 * (1 - 0.80 * x / 2.8), u = at(U, x), b = at(B, x); let ring = (0...8).map { j -> BirdV in let a = Float(j) / 8 * 2 * .pi, n = -b * cos(a) + u * sin(a); return v(c + b * 0.004 + n * r * (cos(a) > 0 ? 1 : 0.75), n, Float(j) / 8, x * 0.4, white, 0) }
                if let p = last { for j in 0..<8 { quad(p[j], p[j + 1], ring[j], ring[j + 1]) } }; last = ring }
            // Scapulars melt the shoulder into the back
            for row in 0..<6 { for k in 0..<7 { let t = (Float(k) + (row % 2 == 0 ? 0.5 : 0)) / 7 * 0.8, y = 0.18 - 0.034 * Float(row), h = Self.hull(y), a = SIMD3<Float>(s * h.y * 0.35, y, h.w + h.z * 0.90 + bob), root = simd_mix(a, at(P, 0.42) + at(U, 0.42) * 0.012 + SIMD3(0, -0.030 * Float(row), 0), .init(repeating: t)), up = normalize(simd_mix(SIMD3<Float>(s * 0.25, 0, 1), at(U, 0.5), .init(repeating: t)))
                feather(root + up * 0.004, [s * (0.05 + 0.12 * t), -1, -0.20], 0.125, up, 0.026, tone(Float(k + row * 8)), 2, arch: 0.010, flutter: 0.018) } }
            // Wing-tip vortex
            let wp = f.pos + SIMD3<Double>(q.act((tip + (tip - wr) * 0.55) * L)), str = min(1, max(0, f.speed - 1.2) * 0.35 + abs(f.bank) * 0.6)
            trail[side].append((wp, str)); if trail[side].count > 34 { trail[side].removeFirst() }
        }

        // ── Body, neck and head: the head stays level while the rest moves ──
        let look = 0.030 * sin(T * 0.43) * sin(T * 0.19 + 2) - 0.045 * sin(f.bank) - sway.x * 0.02, nod = 0.010 * sin(T * 0.7)
        func axis(_ y: Float) -> SIMD3<Float> { let h = Self.hull(y), k = smooth(0.25, 0.85, y); return [look * k * k, y, h.w + bob * (1 - k * 0.85) + nod * k * k - 0.020 * sin(k * .pi) * (0.6 + 0.4 * glide)] }
        var last: [BirdV]?; let rings = 60, segs = 20
        for i in 0...rings { let g = Float(i) / Float(rings), y = -0.44 + 1.445 * g, h = Self.hull(y), h2 = Self.hull(y + 0.01), c = axis(y), slope = (h2.y - h.y) / 0.01, bill = smooth(0.872, 0.880, y), col = simd_mix(simd_mix(white, cream, .init(repeating: 0.35 * smooth(0.5, 0.8, y))), SIMD3<Float>(0.94, 0.30, 0.055), .init(repeating: bill))
            let ring = (0...segs).map { j -> BirdV in let a = Float(j) / Float(segs) * 2 * .pi, x = cos(a), z = sin(a), lore = y > 0.845 && y < 0.905 && z > -0.2 + (y - 0.845) * 14 - 0.2, nail = y > 0.985; return v(c + [x * h.y, 0, z * h.z], normalize([x / max(h.y, 0.004) * 0.02, -slope * 0.7, z / max(h.z, 0.004) * 0.02]), Float(j) / Float(segs), y, lore || nail ? [0.018, 0.017, 0.020] : col, lore || nail ? 2 : bill) }
            if let p = last { for j in 0..<segs { quad(p[j], p[j + 1], ring[j], ring[j + 1]) } }; last = ring }
        for s: Float in [-1, 1] { let c = axis(0.838) + [s * 0.0292, 0, 0.010]; for i in 0..<5 { for j in 0..<8 { func e(_ i: Int, _ j: Int) -> BirdV { let a = Float(i) / 5 * .pi, b = Float(j) / 8 * 2 * .pi, n = SIMD3<Float>(cos(a), sin(a) * cos(b), sin(a) * sin(b)); return v(c + n * 0.0058, n, 0, 0, [0.012, 0.010, 0.010], 2) }; quad(e(i, j), e(i + 1, j), e(i, j + 1), e(i + 1, j + 1)) } } }
        // Plumage over all of it, row over row, finer towards the neck
        var y: Float = 0.80, row = 0
        while y > -0.36 { let h = Self.hull(y), h2 = Self.hull(y - 0.02), c = axis(y), c2 = axis(y - 0.02), size = min(1, max(0.24, h.y / 0.11)), m = y > 0.36 ? 13 : 19, len = 0.036 + 0.075 * size, up = 0.35 * smooth(0.5, 1, gust)
            for j in 0..<m { let a = (Float(j) + (row % 2 == 0 ? 0.5 : 0)) / Float(m) * 2 * .pi, d = SIMD3<Float>(cos(a), 0, sin(a)), r = SIMD3<Float>(d.x * h.y, 0, d.z * h.z), r2 = SIMD3<Float>(d.x * h2.y, 0, d.z * h2.z), n = normalize(SIMD3<Float>(d.x * h.z, 0, d.z * h.y))
                feather(c + r + n * 0.0015, (c2 + r2) - (c + r) + n * (0.0035 + 0.002 * up), len, n, .pi * 1.95 * h.y / Float(m) + 0.0040, tone(Float(j) * 1.3 + Float(row) * 5.1), 2, arch: 0.004 * size, flutter: 0.020 + 0.022 * gust) }
            y -= 0.013 + 0.021 * size; row += 1 }

        // ── Air ──
        var out: [LineV] = []; let v3 = SIMD3<Double>(f.vel * f.scale), reach = Double(L) * 13, breeze = SIMD3<Double>(Double(sin(T * 0.21)), Double(cos(T * 0.17)), 0.25) * Double(L) * 0.7
        while motes.count < 110 { let d = SIMD3<Double>(rng.dir()) * reach * Double(pow(rng.f(), 0.4)); motes.append((f.pos + d + SIMD3<Double>(f.fwd) * reach * 0.4, rng.f(), 0.4 + rng.f())) }
        let rush = smooth(0.35, 2.6, f.speed)
        for i in motes.indices { var m = motes[i]; m.life += dt * 0.55; let r = SIMD3<Float>((m.p - f.pos) / Double(L)); let swirl = SIMD3<Double>(Double(sin(r.y * 0.7 + T)), Double(sin(r.z * 0.8 + T * 0.7)), Double(sin(r.x * 0.6 - T * 0.8))) * Double(L) * 0.5; m.p += (breeze + swirl) * Double(dt)
            // The wings push the air down and out of the way
            let near = exp(-length_squared(r) / 3); m.p -= SIMD3<Double>(f.up) * Double(L * near * max(0, load) * 5 * dt)
            if simd_distance(m.p, f.pos) > reach || m.life > 1 { let d = SIMD3<Double>(rng.dir()) * reach * 0.7 * Double(pow(rng.f(), 0.4)); m = (f.pos + d + SIMD3<Double>(f.fwd) * reach * (0.2 + 0.6 * Double(rush)), 0, 0.4 + rng.f()) }
            motes[i] = m; let a = SIMD3<Float>(m.p - cam.pos), b = SIMD3<Float>(m.p + (v3 * -0.020 + breeze * 0.12) - cam.pos), fade = sin(m.life * .pi) * m.w; if dot(a, cam.q.act([0, 1, 0])) < L * 2.2 || simd_length(a) < L * 2.2 { continue }
            out.append(LineV(a, b, w: 3, gap: 0, col: SIMD3(0.62, 0.78, 1) * fade * (0.030 + 0.085 * rush) * amount, sigma: 0.62)) }
        for tr in trail where tr.count > 2 { for i in 1..<tr.count {
            let k = Float(i) / Float(tr.count), a = SIMD3<Float>(tr[i - 1].0 - cam.pos), b = SIMD3<Float>(tr[i].0 - cam.pos); if simd_distance(a, b) > L * 3 || length(a) < L * 2.4 { continue }
            out.append(LineV(a, b, w: 3, gap: 0, col: SIMD3(0.5, 0.72, 1) * k * k * 0.15 * tr[i].1 * amount, sigma: 0.8 + 1.2 * (1 - k))) } }
        return out
    }
}
@inline(__always) private func length_squared(_ v: SIMD3<Float>) -> Float { simd_length_squared(v) }
