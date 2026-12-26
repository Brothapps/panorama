import Foundation
import simd

struct RNG {
    var s: UInt64
    init(_ seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 ^ 0xD1B54A32D192ED03 }
    @inline(__always) mutating func next() -> UInt64 {
        s = s &+ 0x9E3779B97F4A7C15; var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    @inline(__always) mutating func f() -> Float { Float(next() >> 40) * (1 / 16777216) }
    @inline(__always) mutating func g() -> Float { sqrt(-2 * log(max(f(), 1e-7))) * cos(2 * .pi * f()) }
    @inline(__always) mutating func dir() -> SIMD3<Float> {
        let z = f() * 2 - 1, a = f() * 2 * .pi, r = sqrt(max(0, 1 - z * z)); return [r * cos(a), r * sin(a), z]
    }
}

/// Packs circles tightly around the biggest one (front-chain packing, as in d3-hierarchy).
final class Packer {
    var x: [Double] = [], y: [Double] = [], r: [Double] = [], nx: [Int] = [], pv: [Int] = []
    func clear() { x.removeAll(keepingCapacity: true); y.removeAll(keepingCapacity: true); r.removeAll(keepingCapacity: true) }
    func add(_ v: Double) { x.append(0); y.append(0); r.append(v) }

    @inline(__always) private func place(_ b: Int, _ a: Int, _ c: Int) {
        let dx = x[b] - x[a], dy = y[b] - y[a], d2 = dx * dx + dy * dy
        if d2 <= 0 { x[c] = x[a] + r[a] + r[c]; y[c] = y[a]; return }
        let a2 = (r[a] + r[c]) * (r[a] + r[c]), b2 = (r[b] + r[c]) * (r[b] + r[c])
        if a2 > b2 { let u = (d2 + b2 - a2) / (2 * d2), v = sqrt(max(0, b2 / d2 - u * u)); x[c] = x[b] - u * dx - v * dy; y[c] = y[b] - u * dy + v * dx }
        else { let u = (d2 + a2 - b2) / (2 * d2), v = sqrt(max(0, a2 / d2 - u * u)); x[c] = x[a] + u * dx - v * dy; y[c] = y[a] + u * dy + v * dx }
    }
    @inline(__always) private func hits(_ a: Int, _ b: Int) -> Bool {
        let s = (r[a] + r[b]) * (1 - 1e-7), dx = x[a] - x[b], dy = y[a] - y[b]; return s * s > dx * dx + dy * dy
    }
    @inline(__always) private func score(_ a: Int) -> Double {
        let b = nx[a], ab = r[a] + r[b], dx = (x[a] * r[b] + x[b] * r[a]) / ab, dy = (y[a] * r[b] + y[b] * r[a]) / ab; return dx * dx + dy * dy
    }
    /// Lays the circles out, recentres them on their enclosing circle and returns its radius.
    func pack() -> Double {
        let n = r.count; if n == 0 { return 0 }; if n == 1 { return r[0] }
        nx = [Int](repeating: 0, count: n); pv = nx
        x[0] = -r[1]; x[1] = r[0]; var a = 0, b = 1
        if n > 2 {
            place(1, 0, 2); nx[0] = 1; pv[2] = 1; nx[1] = 2; pv[0] = 2; nx[2] = 0; pv[1] = 0
            var i = 3, tries = 0
            outer: while i < n {
                place(a, b, i); var j = nx[b], k = pv[a], sj = r[b], sk = r[a]
                if tries < n + 64 { repeat {
                    if sj <= sk { if hits(j, i) { b = j; nx[a] = b; pv[b] = a; tries += 1; continue outer }; sj += r[j]; j = nx[j] }
                    else { if hits(k, i) { a = k; nx[a] = b; pv[b] = a; tries += 1; continue outer }; sk += r[k]; k = pv[k] }
                } while j != nx[k] }
                tries = 0; pv[i] = a; nx[i] = b; nx[a] = i; pv[b] = i; b = i
                var best = score(a), c = nx[i]
                while c != b { let s = score(c); if s < best { a = c; best = s }; c = nx[c] }
                b = nx[a]; i += 1
            }
        } else { nx[0] = 1; nx[1] = 0 }
        // Enclosing circle of the outer chain
        var ring = [a], c = nx[a]; while c != a { ring.append(c); c = nx[c] }
        var cx = 0.0, cy = 0.0, w = 0.0; for i in ring { cx += x[i] * r[i]; cy += y[i] * r[i]; w += r[i] }; cx /= w; cy /= w
        func far() -> (Int, Double) { var m = ring[0], d = 0.0; for i in ring { let e = hypot(x[i] - cx, y[i] - cy) + r[i]; if e > d { d = e; m = i } }; return (m, d) }
        var R = far(), bx = cx, by = cy, bR = R.1
        for k in 1...48 {
            let l = max(1e-300, hypot(x[R.0] - cx, y[R.0] - cy)), step = R.1 / Double(k + 2) * 0.5
            cx += (x[R.0] - cx) / l * min(step, l); cy += (y[R.0] - cy) / l * min(step, l); R = far(); if R.1 < bR { bR = R.1; bx = cx; by = cy }
        }
        for i in 0..<n { x[i] -= bx; y[i] -= by }
        return bR
    }
}

struct Body { var node: Int; var p: SIMD2<Float>; var z: Float = 0; /// Where it goes, from its place in the flat map, once that is turned into a ball
    var deep = SIMD3<Float>(); var p3: SIMD3<Float> { [p.x, p.y, z] }; var r: Float; var dir: Bool; var color: SIMD3<Float> }

/// What is on show: one flat family of spheres, the largest in the middle. Disc area is proportional
/// to bytes with a single scale for all of them, so twice the bytes is always twice the area.
final class Stage {
    static let radius: Float = 1000
    let tree: FileTree, root: Int, folders: Bool, list: [Int], heat: Heat; private(set) var bodies: [Body]
    private var index: [Int: Int] = [:]

    /// `folders`: the direct contents of `root`. Otherwise: the largest files anywhere inside it.
    init(_ t: FileTree, root: Int, folders: Bool, limit: Int = 150) {
        tree = t; self.root = root; self.folders = folders
        list = folders ? Array(t.children(root).filter { t.size[$0] > 0 }.prefix(400)) : t.biggest(root, limit)
        let shown = list.prefix(limit), most = shown.first.map { Double(t.size[$0]).squareRoot() } ?? 1
        // Specks under 1/70 of the leader's width would only be noise here; the list still has them
        let keep = shown.filter { Double(t.size[$0]).squareRoot() > most / 70 }, k = Packer()
        for n in keep { k.add(Double(t.size[n]).squareRoot() * 1.035) }
        let R = max(k.pack(), 1e-9), s = Double(Self.radius) / R * (keep.count == 1 ? 0.62 : 1)
        let h = Heat(lo: max(1, keep.last.map { Double(t.size[$0]) } ?? 1), hi: max(1, keep.first.map { Double(t.size[$0]) } ?? 1)); heat = h
        bodies = keep.enumerated().map { i, n in Body(node: n, p: [Float(k.x[i] * s), Float(k.y[i] * s)], r: Float(Double(t.size[n]).squareRoot() * s), dir: t.isDir(n), color: h.color(t.size[n])) }
        for (i, v) in Self.ball(bodies).enumerated() { bodies[i].deep = v }
        for (i, b) in bodies.enumerated() { index[b.node] = i }
    }
    init(_ t: FileTree, root: Int, bodies: [Body], heat: Heat) { tree = t; self.root = root; folders = true; self.bodies = bodies; list = bodies.map(\.node); self.heat = heat; for (i, b) in bodies.enumerated() { index[b.node] = i } }
    /// Packs the same spheres in depth too: the largest in the middle, each next one touching the others as near the centre as it fits,
    /// on its own side of the map so that nothing crosses over while it takes shape.
    static func ball(_ b: [Body]) -> [SIMD3<Float>] {
        var o: [SIMD3<Float>] = [], far: Float = 1; if b.count < 3 { return b.map { _ in .zero } }
        for (i, me) in b.enumerated() {
            if i == 0 { o.append(.zero); far = me.r; continue }
            let side = simd_length(me.p) > 1 ? simd_normalize(me.p) : SIMD2(1, 0); var best = SIMD3<Float>(), cost = Float.infinity
            for k in 0..<160 {      // directions spread evenly over a sphere; along each, the first place where it fits coming from the centre
                let z = 1 - (2 * Float(k) + 1) / 160, a = Float(k) * 2.3999632 + Float(i), w = (1 - z * z).squareRoot(), d = SIMD3(w * cos(a), w * sin(a), z); var t: Float = 0, fits = false
                for _ in 0..<200 { var out = t; for j in 0..<o.count { let c = o[j], s = (b[j].r + me.r) * 1.03, m = simd_dot(c, d), h = s * s - (simd_length_squared(c) - m * m); if h > 0 { let q = h.squareRoot(); if out > m - q + 0.01, out < m + q - 0.01 { out = m + q } } }; if out == t { fits = true; break }; t = out }; if !fits { continue }
                let c = t * (1.12 - 0.12 * (d.x * side.x + d.y * side.y)); if c < cost { cost = c; best = d * t }
            }
            o.append(best); far = max(far, simd_length(best) + me.r)
        }
        // Loose enough to see in between
        let k = min(1.22, max(1, radius / far)); return zip(o, b).map { SIMD3($0.x * k - $1.p.x, $0.y * k - $1.p.y, $0.z * k) }
    }
    func body(_ n: Int) -> Body? { index[n].map { bodies[$0] } }
    /// Files of the same folder form a constellation, joined by the shortest set of lines.
    func constellation(_ n: Int) -> [(Body, Body)] {
        guard let me = body(n), !me.dir else { return [] }
        let kin = bodies.filter { !$0.dir && tree.parent[$0.node] == tree.parent[n] }; if kin.count < 2 { return [] }
        var out: [(Body, Body)] = [], inn = [kin[0]], rest = Array(kin.dropFirst())
        while !rest.isEmpty {
            var best = (0, 0, Float.infinity); for (i, a) in inn.enumerated() { for (j, b) in rest.enumerated() { let d = simd_distance(a.p, b.p); if d < best.2 { best = (i, j, d) } } }
            out.append((inn[best.0], rest[best.1])); inn.append(rest.remove(at: best.1))
        }
        return out
    }
}

/// Colour says size: blue for the smallest on show, then green, yellow and red for the largest.
/// The steps are even in proportion (each colour is so many times the one before), like the sizes themselves.
struct Heat {
    let lo: Double, hi: Double
    static let ramp: [SIMD3<Float>] = [[0.22, 0.40, 1], [0.08, 0.72, 0.92], [0.24, 0.80, 0.42], [1, 0.82, 0.14], [1, 0.48, 0.10], [1, 0.17, 0.20]]
    /// Nearly equal sizes get nearly equal colours: the full ramp needs at least a 1.5× spread.
    func level(_ bytes: UInt64) -> Double { min(1, max(0, 1 - log(hi / max(1, Double(bytes))) / max(log(hi / lo), log(1.5)))) }
    func color(_ bytes: UInt64) -> SIMD3<Float> { Self.at(level(bytes)) }
    static func at(_ v: Double) -> SIMD3<Float> {
        let x = min(1, max(0, v)) * Double(Self.ramp.count - 1), k = min(Self.ramp.count - 2, Int(x)); return simd_mix(Self.ramp[k], Self.ramp[k + 1], SIMD3(repeating: Float(x - Double(k))))
    }
}
