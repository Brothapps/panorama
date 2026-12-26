import AppKit
import Metal
import simd

struct FrameU {
    var viewProj = simd_float4x4(), prevViewProj = simd_float4x4()
    var camHi = SIMD4<Float>(), camLo = SIMD4<Float>(), camDelta = SIMD4<Float>()
    var right = SIMD4<Float>(), up = SIMD4<Float>(), fwd = SIMD4<Float>()
    var res = SIMD4<Float>(), p0 = SIMD4<Float>(), p1 = SIMD4<Float>(), p2 = SIMD4<Float>()
    var sel = SIMD4<UInt32>()
}
struct HeroV { var c, col, m: SIMD4<Float> }
struct LineV { var ax, ay, az, w, bx, by, bz, gap: Float; var col: SIMD4<Float>
    init(_ a: SIMD3<Float>, _ b: SIMD3<Float>, w: Float, gap: Float, col: SIMD3<Float>, sigma: Float) {
        ax = a.x; ay = a.y; az = a.z; self.w = w; bx = b.x; by = b.y; bz = b.z; self.gap = gap; self.col = SIMD4(col, sigma)
    }
}
struct GlyphV { var rect, uv, col: SIMD4<Float> }

struct Camera { var pos: SIMD3<Double>; var q: simd_quatf; var fov: Float }

struct Supernova { var pos: SIMD3<Float>; var radius: Float; var color: SIMD3<Float>; var start: Double }

final class Renderer {
    let device: MTLDevice, queue: MTLCommandQueue
    static let hdrFormat = MTLPixelFormat.rgba16Float
    private var noise: MTLTexture!, psoNoise: MTLComputePipelineState!
    private var psoSky, psoBG, psoHero, psoLine, psoBird, psoBirdLine, psoDown, psoUp, psoFinal, psoText, psoFeather, psoEther, psoSpeck, psoHolo: MTLRenderPipelineState!
    private var dsNone, dsTest, dsWrite: MTLDepthStencilState!
    private var hdr, depth, birdMS, birdTex, birdDepth: MTLTexture?, bloom: [MTLTexture] = []
    private var bg: MTLBuffer!, bgCount = 0, dyn: [MTLBuffer] = [], ring = 0, frame = 0
    private let inflight = DispatchSemaphore(value: 3), pendLock = NSLock()
    private var pend = 0
    /// Frames handed to the GPU and not finished yet
    var pending: Int { pendLock.lock(); defer { pendLock.unlock() }; return pend }
    private func bump(_ d: Int) { pendLock.lock(); pend += d; pendLock.unlock() }
    let labels: LabelAtlas

    var stage: Stage? { didSet { spotlight = nil; hover = nil } }
    /// The view we are leaving: drawn at `ghostScale` around `ghostAt` while it fades
    var ghost: Stage?, ghostAt = SIMD3<Double>(), ghostScale = 1.0, ghostFade: Float = 0, ghostSwell: Float = 0
    /// 0: the map lies flat. 1: it has the depth of a ball.
    var swell: Float = 0
    /// The bubble around us (`roomA`) and the one we are going into or coming out of (`roomB`). `inner`: what is on stage lives inside `roomB`. `skin`: that bubble as seen from outside.
    var roomA: Room?, roomB: Room?, inner = false, skin = -1, peek: Peek?
    var feathers: [Feather] = []
    var hover: Int?, selected: Int?, spotlight: Int?
    private var spotAmt: Float = 0, spotNode = -1
    /// Pixels per point
    var ui: Float = 2, birth: Float = 1, warp: Float = 0, overlayHidden = false
    var novas: [Supernova] = [], extraLines: [LineV] = [], birdMesh: [BirdV] = [], birdAmount: Float = 0
    private(set) var gpuMs = 0.0
    var gpuMin = 1e9

    init(device: MTLDevice) throws {
        self.device = device; queue = device.makeCommandQueue()!; labels = LabelAtlas(device: device)
        let lib = try device.makeLibrary(source: try Self.shaderSource(), options: nil)
        func f(_ n: String) -> MTLFunction { lib.makeFunction(name: n)! }
        psoNoise = try device.makeComputePipelineState(function: f("noiseGen"))
        func rp(_ v: String, _ fr: String, _ fmt: MTLPixelFormat, depth: Bool, blend: Int, ms: Int = 1, cut: Bool = false) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor(); d.vertexFunction = f(v); d.fragmentFunction = f(fr); d.rasterSampleCount = ms; d.isAlphaToCoverageEnabled = cut; d.isAlphaToOneEnabled = cut
            let c = d.colorAttachments[0]!; c.pixelFormat = fmt; if depth { d.depthAttachmentPixelFormat = .depth32Float }
            if blend > 0 { c.isBlendingEnabled = true; c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one
                c.destinationRGBBlendFactor = blend == 1 ? .one : .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = c.destinationRGBBlendFactor }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        let H = Self.hdrFormat
        psoSky = try rp("fsV", "skyF", H, depth: true, blend: 0); psoBG = try rp("bgV", "bgF", H, depth: true, blend: 1)
        psoHero = try rp("heroV", "heroF", H, depth: true, blend: 2); psoLine = try rp("lineV", "lineF", H, depth: true, blend: 1)
        psoBird = try rp("birdV", "birdF", H, depth: true, blend: 0, ms: 4); psoFeather = try rp("featherV", "featherF", H, depth: true, blend: 0, ms: 4, cut: true)
        psoEther = try rp("fsV", "etherF", H, depth: true, blend: 2); psoSpeck = try rp("speckV", "speckF", H, depth: true, blend: 1); psoHolo = try rp("holoV", "holoF", H, depth: true, blend: 2)
        psoBirdLine = try rp("lineV", "lineF", H, depth: true, blend: 1, ms: 4)
        psoDown = try rp("fsV", "downF", H, depth: false, blend: 0); psoUp = try rp("fsV", "upF", H, depth: false, blend: 1)
        psoFinal = try rp("fsV", "finalF", .bgra8Unorm, depth: false, blend: 0); psoText = try rp("textV", "textF", .bgra8Unorm, depth: false, blend: 2)
        func ds(_ c: MTLCompareFunction, _ w: Bool) -> MTLDepthStencilState { let d = MTLDepthStencilDescriptor(); d.depthCompareFunction = c; d.isDepthWriteEnabled = w; return device.makeDepthStencilState(descriptor: d)! }
        dsNone = ds(.always, false); dsTest = ds(.greaterEqual, false); dsWrite = ds(.greaterEqual, true)
        for _ in 0..<3 { dyn.append(device.makeBuffer(length: 4 << 20, options: .storageModeShared)!) }
        makeNoise(); makeBackground()
    }

    static func shaderSource() throws -> String {
        var c: [URL] = []
        if let r = Bundle.main.resourceURL { c.append(r.appendingPathComponent("Shaders.metal")) }
        c.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Resources/Shaders.metal"))
        for u in c where FileManager.default.fileExists(atPath: u.path) { return try String(contentsOf: u, encoding: .utf8) }
        throw NSError(domain: "Panorama", code: 1, userInfo: [NSLocalizedDescriptionKey: L("No s'ha trobat Shaders.metal")])
    }

    private func makeNoise() {
        let d = MTLTextureDescriptor(); d.textureType = .type3D; d.pixelFormat = .rgba8Unorm; d.width = 128; d.height = 128; d.depth = 128
        d.mipmapLevelCount = 8; d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
        noise = device.makeTexture(descriptor: d)!
        let cb = queue.makeCommandBuffer()!, e = cb.makeComputeCommandEncoder()!
        e.setComputePipelineState(psoNoise); e.setTexture(noise, index: 0)
        e.dispatchThreads(MTLSize(width: 128, height: 128, depth: 128), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 8)); e.endEncoding()
        let b = cb.makeBlitCommandEncoder()!; b.generateMipmaps(for: noise); b.endEncoding(); cb.commit()
    }

    private func makeBackground() {
        var r = RNG(4242), v: [Float] = []
        for i in 0..<3600 {
            let d = r.dir(), gal = i < 120, t = r.f(), c: SIMD3<Float> = t < 0.3 ? [0.7, 0.82, 1] : t < 0.75 ? [1, 0.95, 0.88] : [1, 0.72, 0.48]
            let e: Float = gal ? 0.03 + 0.08 * pow(r.f(), 3) : 0.02 + 0.22 * pow(r.f(), 9)
            v += [d.x, d.y, d.z, e, c.x, c.y, c.z, gal ? 4 + 14 * pow(r.f(), 5) : 0]
        }
        bgCount = v.count / 8; bg = device.makeBuffer(bytes: v, length: v.count * 4, options: .storageModeShared)
    }

    /// Gives back the screen-sized textures; the next frame makes them again.
    func dropTargets() { hdr = nil; depth = nil; birdMS = nil; birdTex = nil; birdDepth = nil; bloom = [] }
    private func ensure(_ w: Int, _ h: Int) {
        if let t = hdr, t.width == w, t.height == h { return }
        func tex(_ f: MTLPixelFormat, _ w: Int, _ h: Int, _ u: MTLTextureUsage) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: max(1, w), height: max(1, h), mipmapped: false); d.usage = u; d.storageMode = .private; return device.makeTexture(descriptor: d)!
        }
        hdr = tex(Self.hdrFormat, w, h, [.renderTarget, .shaderRead]); depth = tex(.depth32Float, w, h, .renderTarget); birdTex = tex(Self.hdrFormat, w, h, [.renderTarget, .shaderRead])
        let md = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.hdrFormat, width: w, height: h, mipmapped: false); md.textureType = .type2DMultisample; md.sampleCount = 4; md.usage = .renderTarget; md.storageMode = .memoryless; birdMS = device.makeTexture(descriptor: md); md.pixelFormat = .depth32Float; birdDepth = device.makeTexture(descriptor: md)
        bloom = (1...6).map { tex(Self.hdrFormat, w >> $0, h >> $0, [.renderTarget, .shaderRead]) }
    }

    static func basis(_ c: Camera, _ aspect: Float) -> (simd_float4x4, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) {
        let r = c.q.act([1, 0, 0]), f = c.q.act([0, 1, 0]), u = c.q.act([0, 0, 1])
        let ty = tan(c.fov * .pi / 360), tx = ty * aspect, near: Float = 0.001
        let a = r / tx, b = u / ty
        return (simd_float4x4(columns: ([a.x, b.x, 0, f.x], [a.y, b.y, 0, f.y], [a.z, b.z, 0, f.z], [0, 0, near, 0])), r * tx, u * ty, f)
    }

    /// Where a view ray meets the plane of the map.
    static func ground(_ cam: Camera, _ ndc: SIMD2<Float>, _ aspect: Float) -> SIMD2<Float>? {
        let (_, r, u, f) = basis(cam, aspect), d = f + r * ndc.x + u * ndc.y; if abs(d.z) < 1e-5 { return nil }
        let t = -cam.pos.z / Double(d.z); if t <= 0 { return nil }; return [Float(cam.pos.x + Double(d.x) * t), Float(cam.pos.y + Double(d.y) * t)]
    }
    /// Sphere under a view ray.
    func pick(_ cam: Camera, _ ndc: SIMD2<Float>, _ size: SIMD2<Float>) -> Int? {
        guard let s = stage else { return nil }
        let (_, r, u, f) = Self.basis(cam, size.x / size.y), rd = normalize(f + r * ndc.x + u * ndc.y), focal = size.y / 2 / tan(cam.fov * .pi / 360); var best: Int?, near = Float.infinity
        for b in s.bodies { let q = rel(b, cam), along = dot(q, rd), perp = length(q - rd * along); if along > 0, perp < b.r + 3 * ui / focal * along, along < near { best = b.node; near = along } }
        return best
    }
    func place(_ b: Body) -> SIMD3<Double> { SIMD3<Double>(b.p3 + b.deep * swell) }
    private func rel(_ b: Body, _ cam: Camera) -> SIMD3<Float> { SIMD3<Float>(place(b) - cam.pos) }

    /// Distance to the nearest sphere: sets the pace of flight.
    func localScale(_ p: SIMD3<Double>) -> Float {
        let top: Float = inner ? 230 : 420; var d = top; if inner { d = max(60, abs(1000 - Float(simd_length(p))) * 0.8 + 60) }; for b in stage?.bodies ?? [] { d = min(d, max(b.r * 0.35, length(b.p3 - SIMD3<Float>(p)) - b.r)) }; return min(top, max(8, d * 0.75))
    }

    private var heroes: [HeroV] = [], outerCount = 0, liveEnd = 0, glassEnd = 0, bigs: [(Body, Float, SIMD3<Float>)] = []
    private func gather(_ cam: Camera, _ focal: Float, time: Double) {
        heroes.removeAll(keepingCapacity: true); bigs.removeAll(keepingCapacity: true); let f = cam.q.act([0, 1, 0])
        var glass: Body?
        func put(_ b: Body, _ q: SIMD3<Float>, _ r: Float, _ a: Float, _ live: Bool, last: Bool = false) {
            var a = a; if b.node == skin, roomB != nil, live != inner { a *= 1 - roomB!.amount }; if live, let p = peek, b.node == p.node { glass = b; a *= 1 - p.room.amount; if a < 0.996 && !last { return } }; if dot(q, f) < -r || a < 0.004 || length(q) < r * 1.001 { return }
            let on = b.node == spotNode, dim = on || !live ? 1 : 1 - 0.62 * spotAmt, c = b.color
            heroes.append(HeroV(c: SIMD4(q, r), col: SIMD4(pow(c.x, 1.7), pow(c.y, 1.7), pow(c.z, 1.7), dim), m: [Float((UInt32(truncatingIfNeeded: b.node) &* 2654435769) >> 22) / 1024, a, (live && (b.node == hover || b.node == selected) ? 1 : 0) + (b.dir ? 2 : 0), 0]))
            if live { bigs.append((b, r / max(length(q), 1e-6) * focal, q)) }
        }
        func sort(_ a: Int) { heroes[a...].sort { simd_length_squared(SIMD3($0.c.x, $0.c.y, $0.c.z)) > simd_length_squared(SIMD3($1.c.x, $1.c.y, $1.c.z)) } }
        func ghosts() { if let g = ghost, ghostFade > 0.003 { for b in g.bodies { put(b, SIMD3<Float>(ghostAt + SIMD3<Double>(b.p3 + b.deep * ghostSwell) * ghostScale - cam.pos), b.r * Float(ghostScale), ghostFade, false) } } }
        func lives() { if let s = stage { for (i, b) in s.bodies.enumerated() where b.r > 0 && !hidden.contains(b.node) {
            let x = min(1, max(0, birth * 1.6 - 0.6 * Float(i) / Float(max(1, s.bodies.count)))), k = 1 - pow(1 - x, 3); put(b, rel(b, cam), b.r * (0.35 + 0.65 * k), k, true) } } }
        // What is outside the bubble goes first, then its skin and its air, then what is inside
        if roomB == nil { ghosts(); lives(); sort(0); outerCount = heroes.count } else { inner ? ghosts() : lives(); sort(0); outerCount = heroes.count; inner ? lives() : ghosts(); sort(outerCount) }
        for v in novas { heroes.append(HeroV(c: SIMD4(SIMD3<Float>(SIMD3<Double>(v.pos) - cam.pos), v.radius), col: SIMD4(v.color, 1), m: [0.3, 1, 0, Float(min(1, (time - v.start) / 1.8)) + 1e-4])) }
        // The bubble ahead: its fading skin, and then what it holds
        liveEnd = heroes.count; glassEnd = liveEnd; guard let p = peek, let g = glass else { return }; if p.room.amount > 0.004 { put(g, rel(g, cam), g.r, 1, true, last: true) }; glassEnd = heroes.count
        if p.room.amount > 0.02 { let k = p.room.r / 1000, a = smooth(0.05, 0.6, p.room.amount); for b in p.stage.bodies { let q = SIMD3<Float>(p.room.at + SIMD3<Double>(b.p3) * k - cam.pos), r = b.r * Float(k); put(b, q, r, a, false); if dot(q, f) > r { var c = b; c.r = r; bigs.append((c, r / max(length(q), 1e-6) * focal, q)) } }; sort(glassEnd) }
    }
    var hidden = Set<Int>()

    // ── Names and sizes ──
    private var alpha: [Int: Float] = [:]
    static func short(_ s: String, _ n: Int) -> String { s.count <= n ? s : s.prefix((n - 1) * 3 / 5) + "…" + s.suffix((n - 1) * 2 / 5) }
    private func overlay(_ cam: Camera, _ vp: simd_float4x4, _ w: Float, _ h: Float, _ focal: Float, _ dt: Float) -> [GlyphV] {
        guard let s = stage, birth > 0.3 else { alpha.removeAll(); return [] }
        let t = s.tree; var out: [GlyphV] = [], boxes: [SIMD4<Float>] = [], live = Set<Int>(); let fadeIn = smooth(0.35, 0.9, birth)
        if let b = birdBox(vp, w, h) { boxes.append(b) }
        func screen(_ r: SIMD3<Float>) -> SIMD2<Float>? { let c = vp * SIMD4(r, 1); return c.w <= 0 ? nil : SIMD2((c.x / c.w * 0.5 + 0.5) * w, (0.5 - c.y / c.w * 0.5) * h) }
        func fade(_ k: Int) -> Float { live.insert(k); var a = alpha[k, default: 0]; a += (1 - a) * (1 - exp(-9 * dt)); alpha[k] = a; return a * fadeIn }
        func clash(_ b: SIMD4<Float>, _ m: Float) -> Bool { boxes.contains { b.x < $0.z + m && b.z > $0.x - m && b.y < $0.w + m && b.w > $0.y - m } }
        func text(_ g: LabelAtlas.Entry, _ k: Float, _ c: SIMD2<Float>, _ col: SIMD4<Float>) { let sz = SIMD2(Float(g.size.x), Float(g.size.y)) * k, p = c - sz / 2; out.append(GlyphV(rect: [p.x, p.y, sz.x, sz.y], uv: g.uv, col: col)) }
        let air = birdAmount > 0.3, clear = peek?.room.amount ?? 0; func within(_ n: Int) -> Bool { peek?.stage.body(n) != nil }
        func masked(_ b: Body, _ r: SIMD3<Float>) -> Bool { let far = length(r), rd = r / far; return (birdAmount > 0 || far < 2400 || swell > 0.02) && bigs.contains { let al = dot($0.2, rd); return $0.0.node != b.node && !(within(b.node) && $0.0.node == peek!.node) && al < far && al > 0 && length($0.2 - rd * al) < $0.0.r } }
        // Inside each sphere: its size first, then its name. The lettering grows with the sphere.
        bigs.sort { $0.1 > $1.1 }
        for (b, px, r) in bigs.prefix(110) where px < h * 1.2 {
            let fs = min(px * 0.36, (inner ? 54 : 84) * ui), n = b.node; if fs < 9.5 * ui && !(air && px > 3.5 * ui) { break }; guard let c = screen(r) else { continue }
            let near = air ? smooth(3.5, 7, px / ui) * (within(n) ? smooth(0.25, 0.7, clear) : 1) : 1; if near < 0.02 { continue }
            let open = n == peek?.node && clear > 0.25      // its name steps aside, above, and lets what is inside be read
            if air, open || fs * 0.52 < 12 * ui {      // in the air every ball says what it is: under it when it does not fit inside
                guard c.x > 0, c.x < w, c.y > 0, c.y < h, let g = labels.get(Int.min / 2 + n, [(Self.short(t.name(n), 30), 1, true), (formatBytes(t.size[n]), 0.92, false)], (open ? 19 : 13.5) * ui) else { continue }
                let k = (open ? 19 : 13.5) * ui / g.font, sz = SIMD2(Float(g.size.x), Float(g.size.y)) * k, p = SIMD2(c.x, open ? c.y - px - sz.y / 2 - 4 * ui : c.y + px + sz.y / 2 + ui), box = SIMD4(p.x - sz.x / 2, p.y - sz.y / 2, p.x + sz.x / 2, p.y + sz.y / 2)
                if clash(box, -2) || masked(b, r) { continue }; boxes.append(box); text(g, k, p, [1, 1, 1, fade(n) * near * (n == spotNode ? 1 : 1 - 0.5 * spotAmt)]); continue
            }
            let named = fs * 0.52 > 8.8 * ui
            guard let g = labels.get(air ? Int.min / 4 + n : n &* 2 &+ (named ? 1 : 0), named ? [(formatBytes(t.size[n]), 1, true), (Self.short(air ? t.name(n) : t.nick(n), air ? 24 : 20), 0.52, false)] : [(formatBytes(t.size[n]), 1, true)], fs) else { continue }
            let k = min(fs / g.font, px * 1.80 / Float(g.size.x)), sz = SIMD2(Float(g.size.x), Float(g.size.y)) * k, box = SIMD4(c.x - sz.x / 2, c.y - sz.y / 2, c.x + sz.x / 2, c.y + sz.y / 2)
            if clash(box, -4) { continue }
            // Hidden behind a nearer sphere
            if masked(b, r) { continue }
            boxes.append(box); text(g, k, c, [1, 1, 1, fade(n) * near * (n == spotNode ? 1 : 1 - 0.5 * spotAmt)])
        }
        // Too small to carry its own name: a tag appears when you point at it
        for n in Set([hover, spotlight].compactMap { $0 }) {
            guard let e = bigs.first(where: { $0.0.node == n }), e.1 * 0.36 * 0.52 <= 8.8 * ui, let c = screen(e.2), let g = labels.get(-n - 2, [(Self.short(t.nick(n), 44) + "   " + formatBytes(t.size[n]), 1, true)], 13 * ui) else { continue }
            let k = 13 * ui / g.font, sz = SIMD2(Float(g.size.x), Float(g.size.y)) * k + SIMD2(12, 2) * ui; var p = c - SIMD2(0, e.1 + sz.y / 2 + 9 * ui); p.x = min(max(p.x, sz.x / 2 + 8), w - sz.x / 2 - 8)
            out.append(GlyphV(rect: [p.x - sz.x / 2, p.y - sz.y / 2, sz.x, sz.y], uv: [3, 0, 4, 1], col: [0.035, 0.045, 0.08, 0.96])); text(g, k, p, [1, 0.86, 0.62, 1])
        }
        for k in alpha.keys where !live.contains(k) { alpha[k] = nil }
        // Rings: chosen in gold, pointed at in white
        for (n, col) in [(selected, SIMD4<Float>(1, 0.80, 0.45, 1)), (spotlight, SIMD4<Float>(1, 0.80, 0.45, 1)), (hover, SIMD4<Float>(1, 1, 1, 0.9))] {
            guard let n, let e = bigs.first(where: { $0.0.node == n }), let c = screen(e.2) else { continue }; let R = max(9 * ui, e.1 + 4 * ui); if R > h { continue }
            out.append(GlyphV(rect: [c.x - R, c.y - R, 2 * R, 2 * R], uv: [-2, 0, -1, 1], col: col))
        }
        return out
    }
    private func birdBox(_ vp: simd_float4x4, _ w: Float, _ h: Float) -> SIMD4<Float>? {
        guard birdAmount > 0.3, !birdMesh.isEmpty else { return nil }
        var mn = SIMD2<Float>(repeating: 1e9), mx = -mn
        for i in stride(from: 0, to: birdMesh.count, by: 37) { let v = birdMesh[i], c = vp * SIMD4(v.x, v.y, v.z, 1); if c.w > 0 { let p = SIMD2((c.x / c.w * 0.5 + 0.5) * w, (0.5 - c.y / c.w * 0.5) * h); mn = simd_min(mn, p); mx = simd_max(mx, p) } }
        return mx.x > mn.x ? SIMD4(mn.x, mn.y, mx.x, mx.y) : nil
    }

    /// Encodes one frame into `target`. Deterministic for a given sequence of inputs.
    func render(_ cam: Camera, to target: MTLTexture, time: Double, dt: Float, present: MTLDrawable? = nil, wait: Bool = false) {
        inflight.wait(); bump(1); labels.beginFrame()
        let w = target.width, h = target.height; ensure(w, h); frame += 1; ring = (ring + 1) % 3
        let W = Float(w), H = Float(h), focal = H / 2 / tan(cam.fov * .pi / 360), (vp, r, u, f) = Self.basis(cam, W / H)
        if let n = spotlight { spotNode = n }
        spotAmt += ((spotlight != nil ? 1 : 0) - spotAmt) * (1 - exp(-9 * dt)); if spotAmt < 0.004 && spotlight == nil { spotAmt = 0; spotNode = -1 }
        var F = FrameU(); F.viewProj = vp; F.prevViewProj = vp
        let hi = SIMD3<Float>(cam.pos), lo = SIMD3<Float>(cam.pos - SIMD3<Double>(hi)); F.camHi = SIMD4(hi, 0); F.camLo = SIMD4(lo, 0)
        F.right = SIMD4(r, 0); F.up = SIMD4(u, 0); F.fwd = SIMD4(f, 0); F.res = [W, H, 1 / W, 1 / H]; F.p0 = [focal, 1, 0, 1]
        F.p1 = [Float(time.truncatingRemainder(dividingBy: 7200)), Float(frame % 1024), 0, spotAmt]; let deep = max(roomA?.amount ?? 0, roomB?.amount ?? 0); F.p2 = [0, deep, 0.035 + 0.055 * deep, warp]

        gather(cam, focal, time: time); var lines: [LineV] = []
        if let s = stage, let n = hover ?? selected { for (a, b) in s.constellation(n) {
            let p = rel(a, cam), q = rel(b, cam), d = normalize(q - p); lines.append(LineV(p + d * a.r * 1.03, q - d * b.r * 1.03, w: 3, gap: 0, col: SIMD3(1, 0.80, 0.48) * 0.8, sigma: 0.9)) } }
        let glyphs = overlayHidden ? [] : overlay(cam, vp, W, H, focal, dt)
        let buf = dyn[ring]; var off = 0
        func put<T>(_ a: [T]) -> Int { let o = off, n = min(a.count * MemoryLayout<T>.stride, buf.length - off); a.withUnsafeBytes { b in if n > 0 { memcpy(buf.contents() + o, b.baseAddress!, n) } }; off = (o + n + 255) & ~255; return o }
        let oH = put(heroes), oL = put(lines), oG = put(glyphs), oB = put(birdMesh), oX = put(extraLines), oF = put(feathers), FS = MemoryLayout<FrameU>.stride

        let cb = queue.makeCommandBuffer()!, rd = MTLRenderPassDescriptor(); rd.colorAttachments[0].texture = hdr; rd.colorAttachments[0].loadAction = .dontCare; rd.colorAttachments[0].storeAction = .store
        rd.depthAttachment.texture = depth; rd.depthAttachment.clearDepth = 0; rd.depthAttachment.loadAction = .clear; rd.depthAttachment.storeAction = .dontCare
        let e = cb.makeRenderCommandEncoder(descriptor: rd)!
        func quads(_ e: MTLRenderCommandEncoder, _ n: Int) { e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n) }
        e.setVertexBytes(&F, length: FS, index: 0); e.setFragmentBytes(&F, length: FS, index: 0); e.setFragmentTexture(noise, index: 0)
        e.setDepthStencilState(dsNone); e.setRenderPipelineState(psoSky); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.setRenderPipelineState(psoBG); e.setVertexBuffer(bg, offset: 0, index: 1); e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: bgCount)
        func balls(_ a: Int, _ n: Int, solid: Bool = true) { if n > 0 { let o = oH + a * MemoryLayout<HeroV>.stride; e.setDepthStencilState(solid ? dsWrite : dsTest); e.setRenderPipelineState(psoHero); e.setVertexBuffer(buf, offset: o, index: 1); e.setFragmentBuffer(buf, offset: o, index: 1); quads(e, n) } }
        struct RoomU { var c, col, face: SIMD4<Float> }
        func uni(_ r: Room) -> RoomU { let c = SIMD3<Float>(r.at - cam.pos), l = r.color; return RoomU(c: SIMD4(c, Float(r.r)), col: SIMD4(pow(l.x, 1.7), pow(l.y, 1.7), pow(l.z, 1.7), r.amount), face: SIMD4(r.guts?.face ?? [0, -1, 0], 1)) }
        func ether(_ r: Room) { var u = uni(r); e.setDepthStencilState(dsTest); e.setRenderPipelineState(psoEther); e.setFragmentBytes(&u, length: MemoryLayout<RoomU>.stride, index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3) }
        func guts(_ r: Room) {
            guard let g = r.guts else { return }; var u = uni(r); e.setDepthStencilState(dsTest)
            if g.specks != nil || g.picture != nil, g.born < 0 { g.born = time }; let age = Float(g.born < 0 ? 0 : min(1, (time - g.born) / 1.2)); u.col.w *= age * age * (3 - 2 * age)
            if let (b, n) = g.specks { e.setRenderPipelineState(psoSpeck); e.setVertexBuffer(b, offset: 0, index: 1); e.setVertexBytes(&u, length: MemoryLayout<RoomU>.stride, index: 2); quads(e, n) }
            if let t = g.picture { u.face.w = Float(t.width) / Float(max(1, t.height)); e.setRenderPipelineState(psoHolo); e.setVertexBytes(&u, length: MemoryLayout<RoomU>.stride, index: 2); e.setFragmentBytes(&u, length: MemoryLayout<RoomU>.stride, index: 1); e.setFragmentTexture(t, index: 1); quads(e, 1) }
        }
        // Only what stands before the bubble may hide what is in it
        var behind = 0; if let b = roomB { let c = simd_length(b.at - cam.pos); behind = c < b.r ? outerCount : heroes[..<outerCount].firstIndex { Double(length(SIMD3($0.c.x, $0.c.y, $0.c.z))) < c } ?? outerCount }
        if let a = roomA { ether(a) }; balls(0, behind, solid: false); balls(behind, outerCount - behind); if let a = roomA { guts(a) }; if let b = roomB { ether(b); balls(outerCount, liveEnd - outerCount); guts(b) } else { balls(outerCount, liveEnd - outerCount) }
        if let p = peek, p.room.amount > 0.004 { balls(liveEnd, glassEnd - liveEnd, solid: false); ether(p.room); balls(glassEnd, heroes.count - glassEnd); guts(p.room) }
        if !lines.isEmpty { e.setDepthStencilState(dsNone); e.setRenderPipelineState(psoLine); e.setVertexBuffer(buf, offset: oL, index: 1); quads(e, lines.count) }
        e.endEncoding()
        // The nearest large sphere throws its colour on the plumage
        struct Glow { var dir, col, air: SIMD4<Float> }; var glow = Glow(dir: [0, 0, -1, 0], col: .zero, air: roomB.map { inner ? SIMD4($0.color, $0.amount) : .zero } ?? .zero); var best: Float = 0
        for b in bigs { let d = max(length(b.2), 1e-3), k = min(1, pow(b.0.r / d, 2)); if k > best { best = k; glow.dir = SIMD4(b.2 / d, 0); glow.col = SIMD4(b.0.color * k, 0) } }
        if !birdMesh.isEmpty {   // the swan gets its own 4× antialiased layer
            let d = MTLRenderPassDescriptor(), c = d.colorAttachments[0]!; c.texture = birdMS; c.resolveTexture = birdTex; c.loadAction = .clear; c.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0); c.storeAction = .multisampleResolve; d.depthAttachment.texture = birdDepth; d.depthAttachment.clearDepth = 0; d.depthAttachment.loadAction = .clear; d.depthAttachment.storeAction = .dontCare
            let e = cb.makeRenderCommandEncoder(descriptor: d)!
            e.setVertexBytes(&F, length: FS, index: 0); e.setFragmentBytes(&F, length: FS, index: 0)
            e.setDepthStencilState(dsWrite); e.setFragmentBytes(&glow, length: MemoryLayout<Glow>.stride, index: 1); e.setRenderPipelineState(psoBird); e.setVertexBuffer(buf, offset: oB, index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: birdMesh.count)
            e.setRenderPipelineState(psoFeather); e.setVertexBuffer(buf, offset: oF, index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 216, instanceCount: feathers.count)
            if !extraLines.isEmpty { e.setDepthStencilState(dsTest); e.setRenderPipelineState(psoBirdLine); e.setVertexBuffer(buf, offset: oX, index: 1); quads(e, extraLines.count) }
            e.endEncoding()
        }
        func pass(_ t: MTLTexture, _ p: MTLRenderPipelineState, load: MTLLoadAction = .dontCare, _ body: (MTLRenderCommandEncoder) -> Void) {
            let d = MTLRenderPassDescriptor(); d.colorAttachments[0].texture = t; d.colorAttachments[0].loadAction = load; d.colorAttachments[0].storeAction = .store
            let e = cb.makeRenderCommandEncoder(descriptor: d)!; e.setRenderPipelineState(p); body(e); e.endEncoding()
        }
        for i in bloom.indices { var first: Float = i == 0 ? 1 : 0; pass(bloom[i], psoDown) { $0.setFragmentTexture(i == 0 ? hdr : bloom[i - 1], index: 0); $0.setFragmentBytes(&first, length: 4, index: 0); $0.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3) } }
        for i in stride(from: bloom.count - 2, through: 0, by: -1) { pass(bloom[i], psoUp, load: .load) { $0.setFragmentTexture(bloom[i + 1], index: 0); $0.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3) } }
        pass(target, psoFinal) {
            $0.setFragmentBytes(&F, length: FS, index: 0); $0.setFragmentTexture(hdr, index: 0); $0.setFragmentTexture(bloom[0], index: 1); $0.setFragmentTexture(birdTex, index: 2); var on: Float = birdMesh.isEmpty ? 0 : birdAmount; $0.setFragmentBytes(&on, length: 4, index: 1); $0.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            if !glyphs.isEmpty { $0.setRenderPipelineState(psoText); $0.setVertexBytes(&F, length: FS, index: 0); $0.setVertexBuffer(buf, offset: oG, index: 1); $0.setFragmentTexture(labels.texture, index: 0); quads($0, glyphs.count) }
        }
        if let present { cb.present(present) }
        cb.addCompletedHandler { [weak self] c in guard let self else { return }; self.gpuMin = min(self.gpuMin, (c.gpuEndTime - c.gpuStartTime) * 1000); self.gpuMs += ((c.gpuEndTime - c.gpuStartTime) * 1000 - self.gpuMs) * 0.1; self.bump(-1); self.inflight.signal() }
        cb.commit(); if wait { cb.waitUntilCompleted() }
        novas.removeAll { time - $0.start > 1.8 }
    }
}
