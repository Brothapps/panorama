import AppKit
import Metal
import simd

/// Off-screen rendering with the very same renderer and flight model: used to review stills and motion.
///   Panorama --shot data.pano out.png [k=v …]
///   Panorama --fly  data.pano outDir script [k=v …]     script: "t:key=value,key=value;…"
enum Headless {
    static func opt(_ a: [String], _ k: String) -> String? { a.first { $0.hasPrefix(k + "=") }.map { String($0.dropFirst(k.count + 1)) } }
    static func vec(_ s: String) -> SIMD3<Double> { let v = s.split(separator: ",").map { Double($0)! }; return [v[0], v[1], v[2]] }

    static func write(_ t: MTLTexture, _ url: URL) {
        let w = t.width, h = t.height; var b = [UInt8](repeating: 0, count: w * h * 4)
        t.getBytes(&b, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let c = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let r = NSBitmapImageRep(cgImage: c.makeImage()!); try! r.representation(using: .png, properties: [:])!.write(to: url)
    }
    /// Panorama --rows data [in=folder] [folders=1]: the list as text, to review names and projects
    static func rows(_ a: [String]) {
        guard let t = FileTree.load(URL(fileURLWithPath: a[1])) else { return }; var n = 0; if let q = opt(a, "in"), let f = t.search(q, limit: 40).first(where: { t.isDir($0) }) { n = f }
        for i in Stage(t, root: n, folders: opt(a, "folders") == "1").list.prefix(150) { print(formatBytes(t.size[i]), "|", t.nick(i), "|", t.projects.tag(i).project ? "Projecte: " + t.projects.tag(i).name : t.projects.tag(i).name, "|", t.path(i)) }
    }
    static func run(_ a: [String]) throws {
        let dev = MTLCreateSystemDefaultDevice()!, R = try Renderer(device: dev)
        let t0 = Date(); guard let tree = FileTree.load(URL(fileURLWithPath: a[1])) else { print("no data"); exit(1) }
        let t1 = Date(); var n = AppModel.unwrap(tree, 0); if let q = opt(a, "in"), let f = tree.search(q, limit: 40).first(where: { tree.isDir($0) }) { n = AppModel.unwrap(tree, f) }
        let sc = Stage(tree, root: n, folders: opt(a, "folders") == "1"); R.stage = sc
        if opt(a, "raw") != "1" { print(String(format: "load %.2fs stage %.3fs bodies %d", t1.timeIntervalSince(t0), Date().timeIntervalSince(t1), sc.bodies.count)) }
        let W = Int(opt(a, "w") ?? "1600")!, H = Int(opt(a, "h") ?? "1000")!
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: W, height: H, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
        let tex = dev.makeTexture(descriptor: d)!
        if opt(a, "ui") == "0" { R.overlayHidden = true }; R.ui = Float(H) / 935
        let map = MapCamera(), fl = Flight(); map.aspect = Double(W) / Double(H); map.inset = Double(opt(a, "inset") ?? "0.216")!; map.jump(.zero, 1000 * Double(opt(a, "k") ?? "1.12")!); if let h = opt(a, "hover") { R.hover = sc.bodies[Int(h)!].node }
        if let v = opt(a, "turn") { let p = v.split(separator: ",").map { Double($0)! }; map.turn([p[0], p[1]]); R.swell = map.swell }
        let time0 = Double(opt(a, "time") ?? "20")!
        if a[0] == "--shot" {
            for i in 0..<Int(opt(a, "frames") ?? "40")! { if i == 40 { R.gpuMin = 1e9 }; R.render(map.pose(), to: tex, time: time0 + Double(i) / 60, dt: i < 30 ? 0.25 : 1.0 / 60, wait: true) }
            write(tex, URL(fileURLWithPath: a[2])); print(String(format: "gpu min %.2f avg %.2f ms", R.gpuMin, R.gpuMs)); return
        }
        // Scripted flight
        fl.place(vec(opt(a, "pos") ?? "0,-1100,700"), lookAt: vec(opt(a, "at") ?? "0,0,0")); fl.flying = true
        let out = URL(fileURLWithPath: a[2]); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let ev = a[3].split(separator: ";").map { s -> (Double, [String]) in let p = s.split(separator: ":", maxSplits: 1); return (Double(p[0])!, p[1].split(separator: ",").map(String.init)) }
        let fps = Double(opt(a, "fps") ?? "60")!, dur = Double(opt(a, "dur") ?? "6")!, every = Int(opt(a, "every") ?? "1")!
        var inp = FlightInput(), next = 0, depth = 0, log = ""; fl.scale = R.localScale(fl.pos); let bird = Bird(), dive = Dive(R, fl, bird); if opt(a, "bird") == "0" { bird.visible = false; bird.amount = 0 }
        for _ in 0..<24 { R.render(Camera(pos: fl.pos, q: fl.q, fov: fl.fov), to: tex, time: time0, dt: 0.25, wait: true) }
        for i in 0..<Int(dur * fps) {
            let t = Double(i) / fps
            while next < ev.count && ev[next].0 <= t {
                for kv in ev[next].1 { let p = kv.split(separator: "="), v = p.count > 1 ? Float(p[1]) ?? 0 : 0
                    switch p[0] { case "sx": inp.steer.x = v; case "sy": inp.steer.y = v; case "thr": inp.throttle = v; case "flap": inp.flap = v > 0; case "brake": inp.brake = v > 0
                    case "bank": inp.bank = v; case "pitch": inp.pitch = v; case "roll": fl.barrel(v); case "free": fl.free = v > 0; case "cruise": fl.cruise = v
                    case "go": if let l = R.stage?.bodies, Int(v) < l.count { dive.target = l[Int(v)].node }
                    default: break } }
                next += 1
            }
            let c0 = Date(); var i2 = inp; dive.steer(&i2); fl.step(Float(1 / fps), i2, localScale: R.localScale(fl.pos))
            dive.step(1 / fps); dive.ahead(1 / fps); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002)); let cam = bird.camera(fl, Float(1 / fps)); dive.seen(cam); R.extraLines = bird.lines(fl, cam, time0 + t); R.birdMesh = bird.mesh; R.feathers = bird.feathers; R.birdAmount = bird.opacity; R.warp = fl.flying ? smooth(1.4, 4.2, fl.speed / max(fl.cruise, 0.3)) : 0
            let cpu = Date().timeIntervalSince(c0)
            R.render(cam, to: tex, time: time0 + t, dt: Float(1 / fps), wait: true)
            if dive.levels.count != depth { depth = dive.levels.count; log += "level \(depth) \(R.stage!.tree.name(R.stage!.root)) bodies \(R.stage!.bodies.count)\n" }
            log += String(format: "%.3f pos %.3f %.3f %.3f spd %.3f scale %.2f bank %.3f fz %.3f fov %.1f gpu %.1f cpu %.2f\n", t, fl.pos.x, fl.pos.y, fl.pos.z, fl.speed, fl.scale, fl.bank, fl.fwd.z, fl.fov, R.gpuMs, cpu * 1000)
            if opt(a, "raw") == "1" {   // BGRA frames on stdout, straight into an encoder
                var b = Data(count: W * H * 4); b.withUnsafeMutableBytes { tex.getBytes($0.baseAddress!, bytesPerRow: W * 4, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0) }; FileHandle.standardOutput.write(b)
            } else if i % every == 0 { write(tex, out.appendingPathComponent(String(format: "f%05d.png", i / every))) }
        }
        try log.write(to: out.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
    }
}
