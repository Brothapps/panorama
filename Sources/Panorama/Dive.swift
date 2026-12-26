import AppKit
import Metal
import MetalKit
import QuickLookThumbnailing
import simd

struct Speck { var x, y, z, size: Float; var col: SIMD4<Float> }      // in bubble radii; col.w: how freely it drifts
/// What floats inside a bubble besides its spheres. Filled in the background, so flying in never waits.
final class Guts: @unchecked Sendable {
    private let lock = NSLock(); private var _b: MTLBuffer?, _n = 0, _t: MTLTexture?; var born = -1.0; let face: SIMD3<Float>
    init(face: SIMD3<Float>) { self.face = face }
    var specks: (MTLBuffer, Int)? { lock.lock(); defer { lock.unlock() }; return _b.map { ($0, _n) } }
    var picture: MTLTexture? { lock.lock(); defer { lock.unlock() }; return _t }
    func set(_ s: [Speck], _ d: MTLDevice) { guard !s.isEmpty, let b = d.makeBuffer(bytes: s, length: s.count * MemoryLayout<Speck>.stride, options: .storageModeShared) else { return }; lock.lock(); _b = b; _n = s.count; lock.unlock() }
    func set(_ t: MTLTexture) { lock.lock(); _t = t; lock.unlock() }

    /// A folder: real files from inside each of its subfolders glow within their glass, and dust hangs in the air.
    static func folder(_ s: Stage) -> [Speck] {
        var r = RNG(UInt64(s.root) &+ 9), o = dust(&r, 2600); let t = s.tree
        for b in s.bodies where b.dir { let n = Int(t.sub[b.node]) - 1; if n < 1 { continue }; for _ in 0..<min(260, max(8, n)) { let i = b.node + 1 + Int(r.next() % UInt64(n)); if t.isDir(i) || t.size[i] == 0 { continue }; let p = (b.p3 + r.dir() * b.r * 0.84 * pow(r.f(), 0.45)) / Stage.radius, c = s.heat.color(t.size[i]), z = min(b.r * 0.09, max(b.r * 0.012, b.r * Float((Double(t.size[i]) / Double(max(1, t.size[b.node]))).squareRoot()) * 0.35)) / Stage.radius; o.append(Speck(x: p.x, y: p.y, z: p.z, size: z, col: SIMD4(c * 0.9, 0.25))) } }
        return o
    }
    static func dust(_ r: inout RNG, _ n: Int) -> [Speck] { (0..<n).map { _ in let p = r.dir() * 0.97 * pow(r.f(), 0.38), w = r.f(); return Speck(x: p.x, y: p.y, z: p.z, size: 0.0009 + 0.0022 * pow(r.f(), 5), col: SIMD4(simd_mix(SIMD3<Float>(0.6, 0.8, 1), SIMD3<Float>(1, 0.85, 0.7), .init(repeating: w)) * (0.10 + 0.35 * r.f()), 1)) } }
    /// A file: a spiral that runs from its first byte, at the centre, to its last, at the rim. Height and colour are the real bytes:
    /// blue for emptiness, gold for text, green for low codes, red for high ones.
    static func file(_ path: String, _ seed: Int) -> [Speck] {
        var r = RNG(UInt64(seed) &+ 5), o = dust(&r, 1600), st = stat(); guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size > 0, st.st_flags & 0x4000_0000 == 0 else { return o }      // never downloads from the cloud
        let f = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW); guard f >= 0 else { return o }; defer { close(f) }; let size = Int(st.st_size), chunks = 340, take = 80; var b = [UInt8](repeating: 0, count: take)
        for c in 0..<chunks { let t = Float(c) / Float(chunks), at = Int(Double(max(0, size - take)) * Double(t)), n = pread(f, &b, take, off_t(at)); if n <= 0 { continue }
            for i in 0..<n { let u = t + Float(i) / Float(take * chunks), v = b[i], h = Float(v) / 127.5 - 1, a = u * 2 * .pi * 4.6 + 0.10 * r.g(), R = 0.13 + 0.70 * pow(u, 0.72) + 0.020 * r.g(), k = v == 0 ? 0 : v == 9 || v == 10 || v == 13 || (v >= 32 && v < 127) ? 3 : v < 32 ? 2 : v < 192 ? 4 : 5
                o.append(Speck(x: cos(a) * R, y: sin(a) * R, z: h * (0.17 - 0.09 * u) + 0.012 * r.g(), size: 0.0016 + 0.0018 * r.f(), col: SIMD4(Heat.ramp[k] * (v == 0 ? 0.35 : 0.75), 0.18))) } }
        return o
    }
}

/// A bubble seen from close by or from inside. `at` and `r` are in the coordinates of the world being shown.
struct Room { var at: SIMD3<Double>, r: Double, color: SIMD3<Float>, amount: Float, guts: Guts? }

/// The bubble ahead, seen through its skin.
struct Peek { let node: Int, stage: Stage; var room: Room }

/// Flying into bubbles. Each one holds a whole world; crossing its skin only changes the units, so nothing jumps.
final class Dive {
    struct Level { let outer: Stage, body: Body, k: Double; let room: Room }
    private(set) var levels: [Level] = []; let R: Renderer, f: Flight, bird: Bird; private var cam = SIMD3<Double>()
    /// Both the bird and the camera have crossed the skin
    private var through = false
    private var was = SIMD3<Double>(), held = 0.0, chase = 0.0
    /// A bubble the bird is heading to by itself
    var target: Int?
    var changed: ((Stage?) -> Void)?
    init(_ r: Renderer, _ f: Flight, _ b: Bird) { R = r; self.f = f; bird = b }
    var inside: Bool { !levels.isEmpty }; var busy: Bool { inside || R.roomB != nil }

    /// The bubble ahead turns to glass as the bird gets near, and what it holds can be read before going in.
    private var ready: (node: Int, stage: Stage, guts: Guts)?, making: Int?, turn = 0
    func calm() { R.peek = nil; ready = nil; making = nil; turn += 1 }
    private func look(_ dt: Double) {
        guard let s = R.stage else { return }; if let b = R.roomB, !R.inner || b.amount < 0.9 { return }
        func gap(_ b: Body) -> Double { (simd_distance(SIMD3<Double>(b.p3), f.pos) - Double(b.r)) / Double(max(b.r, inside ? 110 : 60)) }
        var next: Body? = nil, least: Double = 3; if let n = target, let b = s.body(n), gap(b) < 3 { next = b }
        if next == nil { for b in s.bodies where !R.hidden.contains(b.node) {
            let g: Double = gap(b); if g >= least { continue }
            let way: SIMD3<Double> = SIMD3<Double>(b.p3) - f.pos, to: SIMD3<Float> = simd_normalize(SIMD3<Float>(way)); if simd_dot(f.fwd, to) > 0.35 { least = g; next = b } } }
        if var p = R.peek {
            var want: Float = 0, same = false; if let b = next, b.node == p.node { same = true; want = smooth(0, 1, Float((3 - gap(b)) / 2.1)) }
            let k = Float(1 - exp(-dt / (same ? 0.22 : 0.12))); p.room.amount += (want - p.room.amount) * k; if !same && p.room.amount < 0.02 { R.peek = nil } else { R.peek = p }; return
        }
        guard let b = next, gap(b) < 3 else { return }
        if let q = ready, q.node == b.node { R.peek = Peek(node: b.node, stage: q.stage, room: Room(at: SIMD3<Double>(b.p3), r: Double(b.r), color: b.color, amount: 0, guts: q.guts)); return }
        if making == b.node { return }; making = b.node; turn += 1; let mine = turn, g = guts(b), t = s.tree
        DispatchQueue.global(qos: .userInitiated).async { let q = Stage(t, inside: b.node); DispatchQueue.main.async { [weak self] in guard let self, self.turn == mine else { return }; self.making = nil; self.ready = (b.node, q, g); self.fill(g, q, b) } }
    }
    private func guts(_ b: Body) -> Guts { let c = SIMD3<Double>(b.p3); return Guts(face: SIMD3<Float>(simd_normalize(SIMD3((f.pos - c).x, (f.pos - c).y, 0) + SIMD3(1e-6, -1e-5, 0)))) }

    func reset() { calm(); levels = []; target = nil; R.roomA = nil; R.roomB = nil; R.inner = false; f.indoors = false; R.skin = -1 }
    func steer(_ i: inout FlightInput) {
        guard let n = target else { return }; guard let b = R.stage?.body(n) else { target = nil; return }; if i.bank != 0 || i.pitch != 0 || i.brake { target = nil; return }
        let d = f.q.inverse.act(SIMD3<Float>(simd_normalize(SIMD3<Double>(b.p3) - f.pos))); func soft(_ a: Float) -> Float { let k = min(1, abs(a) * 1.5); return (a < 0 ? -1 : 1) * (pow(k, 1 / 1.55) * 0.95 + 0.05) }
        i.steer = [soft(atan2(d.x, d.y)), soft(atan2(d.z, max(0.05, hypot(d.x, d.y))))]; i.pace = (0.45 + 0.9 * max(0, d.y) * max(0, d.y)) * Float(1 + min(3, chase * 0.3))
    }
    /// After the bird has moved and before the camera follows.
    func step(_ dt: Double) {
        guard let s = R.stage else { return }
        // The longer it takes, the straighter it goes: small ones could be circled for ever
        if let n = target, let b = s.body(n) { let to = SIMD3<Float>(simd_normalize(SIMD3<Double>(b.p3) - f.pos)), k = Float(1 - exp(-min(4, 0.25 + chase * 0.7) * dt)); if abs(to.z) < 0.98 { f.q = simd_normalize(simd_slerp(f.q, Flight.look(to), k)) }; let v = f.speed; if v > 1e-3 { f.vel = normalize(f.vel / v + (to - f.vel / v) * k) * v } }
        let far = simd_length(f.pos), eye = simd_length(cam); if inside, !through, far < 985, eye < 995 { through = true }
        if let l = levels.last, (through ? min(far, eye) > 1006 : far > 1330 && dot(f.vel, SIMD3<Float>(f.pos)) > 0) { leave(l) }
        else { for b in s.bodies where !R.hidden.contains(b.node) { let d = f.pos - SIMD3<Double>(b.p3), l = simd_length(d), r = Double(b.r); if l > r * 1.3 + 40 { continue }
            // Head for it and you go in; brush past it and a cushion of air keeps you off
            let to = -Double(dot(f.speed > 0.01 ? normalize(f.vel) : f.fwd, SIMD3<Float>(d / max(l, 1e-6)))); if (target == nil && (to > 0.62 || held > 0.8 && l < r * 1.2 + 30)) || target == b.node, l < r * 1.24 { enter(b, s); break }
            // On its way to another one it goes around; if there is no way around, straight through
            let room = inside ? r * 1.05 + 8 : r * 1.16 + min(26, r * 0.4); if l < room, target != b.node, chase < 7 { let n = d / max(l, 1e-6); f.pos += n * (room - l) * (1 - exp(-7 * dt))
                let v = SIMD3<Double>(f.vel), t = v - n * simd_dot(v, n), side = simd_length(t) > 0.15 * simd_length(v) ? t : simd_cross(n, SIMD3<Double>(f.right)); if to > 0 { f.pos += simd_normalize(side + SIMD3(1e-9, 0, 0)) * simd_length(v) * Double(f.scale) * to * dt } } } }
        let moved = simd_distance(f.pos, was); held = moved < Double(f.speed * f.scale) * dt * 0.35 ? held + dt : 0; was = f.pos; chase = target == nil ? 0 : chase + dt
        let k = Float(1 - exp(-dt / 0.30)); if R.inner { R.roomB!.amount += (1 - R.roomB!.amount) * k; let a = R.roomB!.amount; R.ghostFade = 1 - 0.55 * a; R.roomA?.amount = 1 - a; if a > 0.985 { R.roomA = nil } }
        else if R.roomB != nil { R.roomB!.amount *= 1 - k; let a = R.roomB!.amount; R.ghostFade = a; R.roomA?.amount = 1 - a; if a < 0.01 { R.roomB = nil; R.ghost = nil; R.skin = -1; R.roomA?.amount = 1 } }
    }
    func ahead(_ dt: Double) { look(dt) }
    func seen(_ c: Camera) { cam = c.pos }
    private func shift(_ k: Double, _ g: @escaping (SIMD3<Double>) -> SIMD3<Double>) { f.pos = g(f.pos); cam = g(cam); f.scale *= Float(k); bird.move(k, g) }
    private func enter(_ b: Body, _ s: Stage) {
        let c = SIMD3<Double>(b.p3), k = 1000 / Double(b.r), here = R.inner ? R.roomB : R.roomA; target = nil
        let had = ready?.node == b.node ? ready : nil, g = had?.guts ?? guts(b), inner = had?.stage ?? Stage(s.tree, inside: b.node); if had == nil { fill(g, inner, b) }; let room = Room(at: .zero, r: 1000, color: b.color, amount: R.peek?.node == b.node ? R.peek!.room.amount : 0, guts: g); calm()
        through = false; held = 0; chase = 0; levels.append(Level(outer: s, body: b, k: k, room: room)); shift(k) { ($0 - c) * k }
        R.roomA = here.map { Room(at: ($0.at - c) * k, r: $0.r * k, color: $0.color, amount: $0.amount, guts: $0.guts) }; R.roomB = room; R.inner = true; R.skin = b.node
        R.ghost = s; R.ghostScale = k; R.ghostAt = -c * k; R.ghostFade = 1; R.stage = inner; R.birth = 1; f.indoors = true; changed?(inner)
    }
    private func leave(_ l: Level) {
        calm(); levels.removeLast(); through = true; let c = SIMD3<Double>(l.body.p3), k = l.k; shift(1 / k) { $0 / k + c }; let was = R.stage
        R.stage = l.outer; R.ghost = was; R.ghostScale = 1 / k; R.ghostAt = c; R.ghostFade = 1; R.roomB = Room(at: c, r: Double(l.body.r), color: l.body.color, amount: R.roomB?.amount ?? 1, guts: R.roomB?.guts); R.roomA = levels.last.map { var r = $0.room; r.amount = 0; return r }; R.inner = false; R.skin = l.body.node; f.indoors = inside; changed?(inside ? l.outer : nil)
    }
    /// Back to the map from any depth: gives the camera in the map's own coordinates.
    func surface(_ c: Camera) -> Camera {
        guard let first = levels.first else { return c }; var c = c; for l in levels.reversed() { c.pos = c.pos / l.k + SIMD3<Double>(l.body.p3) }
        let g = levels.count == 1 ? R.roomB?.guts : nil, b = first.body; reset(); R.stage = first.outer; R.ghost = nil; R.roomB = Room(at: SIMD3<Double>(b.p3), r: Double(b.r), color: b.color, amount: 1, guts: g); R.skin = b.node; changed?(nil); return c
    }
    private func fill(_ g: Guts, _ s: Stage, _ b: Body) {
        let d = R.device, path = s.tree.path(b.node), dir = b.dir, n = b.node; DispatchQueue.global(qos: .userInitiated).async { g.set(dir ? Guts.folder(s) : Guts.file(path, n), d) }
        if dir { return }; var st = stat(); guard lstat(path, &st) == 0, st.st_flags & 0x4000_0000 == 0 else { return }
        let q = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: 1200, height: 1200), scale: 1, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: q) { r, _ in guard let i = r?.cgImage, let t = try? MTKTextureLoader(device: d).newTexture(cgImage: i, options: [.SRGB: true, .generateMipmaps: true, .textureStorageMode: MTLStorageMode.private.rawValue]) else { return }; g.set(t) }
    }
}

extension Stage {
    /// Area follows bytes as on the map, scattered through the inside of a bubble; but here even the smallest file is large enough to be seen.
    convenience init(_ t: FileTree, inside n: Int) {
        let kids = t.isDir(n) ? Array(t.children(AppModel.unwrap(t, n)).filter { t.size[$0] > 0 }.prefix(140)) : [], most = kids.first.map { Double(t.size[$0]).squareRoot() } ?? 1, keep = kids
        let h = Heat(lo: max(1, keep.last.map { Double(t.size[$0]) } ?? 1), hi: max(1, keep.first.map { Double(t.size[$0]) } ?? 1)), raw = keep.map { Float(max(Double(t.size[$0]).squareRoot(), most * 0.10)) }, cube = raw.reduce(0) { $0 + $1 * $1 * $1 }
        var s = min(290 / max(raw.first ?? 1, 1e-6), pow(0.075e9 / max(cube, 1e-6), 1 / 3)), r = RNG(UInt64(n) &+ 31), o: [Body] = []
        outer: for _ in 0..<12 { o = []; for (i, a) in raw.enumerated() { let q = a * s; var best: (SIMD3<Float>, Float)?; for _ in 0..<44 { let p = r.dir() * (900 - q) * pow(r.f(), 0.42) * SIMD3(1, 1, 0.72); var gap = Float(400); for b in o { gap = min(gap, simd_distance(p, b.p3) - b.r - q) }; if gap > 14, gap > best?.1 ?? 0 { best = (p, gap) } }; guard let b = best else { s *= 0.86; continue outer }; o.append(Body(node: keep[i], p: [b.0.x, b.0.y], z: b.0.z, r: q, dir: t.isDir(keep[i]), color: h.color(t.size[keep[i]]))) }; break }
        self.init(t, root: n, bodies: o, heat: h)
    }
}
