import AppKit
import GameController
import QuartzCore
import QuickLookUI
import simd

/// Owns the Metal layer, the frame loop and all direct input.
final class GalaxyView: NSView, CALayerDelegate, @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    let renderer: Renderer, model: AppModel
    let flight = Flight(), bird = Bird(), map = MapCamera()
    private(set) lazy var dive: Dive = { let d = Dive(renderer, flight, bird); d.changed = { [weak self] s in self?.model.inside = s.map { AppModel.Inside(name: $0.tree.title($0.root), size: $0.tree.size[$0.root], count: Int($0.tree.sub[$0.root]) - 1, file: !$0.tree.isDir($0.root), list: $0.list, more: $0.tree.isDir($0.root) ? max(0, $0.tree.children(AppModel.unwrap($0.tree, $0.root)).filter { [t = $0.tree] in t.size[$0] > 0 }.count - $0.list.count) : 0) } }; return d }()
    private let ml = CAMetalLayer()
    private var link: CADisplayLink?, last: CFTimeInterval = 0, t0 = CACurrentMediaTime()
    private var keys = Set<UInt16>(), mouse: NSPoint?, dragged: CGFloat = 0, look = SIMD2<Float>(), grab: SIMD3<Double>?, turning = false, lastDrag = 0.0, dragV = SIMD3<Double>(), spinV = SIMD2<Double>()
    /// What the ball turns around when we are close: its depth, so it stays put
    private var pivot = SIMD3<Float>(), straight = false
    private(set) var cam = Camera(pos: [0, 0, 4000], q: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), fov: MapCamera.fov)
    /// Blend between the map and the bird's eye
    private var from: Camera?, blend: Float = 1
    private var localScale: Float = 300, tick = 0, birthT: Double?
    private(set) var stats = FrameStats()
    var resScale: CGFloat = 1

    init(renderer: Renderer, model: AppModel) {
        self.renderer = renderer; self.model = model; super.init(frame: .zero)
        wantsLayer = true; ml.device = renderer.device; ml.pixelFormat = .bgra8Unorm; ml.framebufferOnly = true; ml.maximumDrawableCount = 3
        ml.colorspace = CGColorSpace(name: CGColorSpace.sRGB); ml.isOpaque = true; ml.backgroundColor = .black
    }
    required init?(coder: NSCoder) { fatalError() }
    override func makeBackingLayer() -> CALayer { ml }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        link?.invalidate(); guard let w = window else { return }
        w.acceptsMouseMovedEvents = true
        let l = displayLink(target: self, selector: #selector(beat)); l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120); Ticker.shared.add(l); link = l
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        NotificationCenter.default.addObserver(self, selector: #selector(dropKeys), name: NSWindow.didResignKeyNotification, object: w)
        resizeDrawable()
    }
    /// Window closed: the video memory goes too. `rouse` before drawing again.
    func rest() { link?.isPaused = true; renderer.dropTargets(); ml.drawableSize = CGSize(width: 8, height: 8); resting = true }
    func rouse() { if resting { resting = false; resizeDrawable(); last = 0; link?.isPaused = false } }
    private var resting = false
    /// No frames while nobody can see them.
    var frames: Int { tick }
    func pause(_ p: Bool) { if resting { return }; link?.isPaused = p; if !p { last = 0 } }
    @objc private func dropKeys() { keys.removeAll(); mouse = nil }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); resizeDrawable() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resizeDrawable() }
    private func resizeDrawable() {
        if resting { return }
        let s = (window?.backingScaleFactor ?? 2) * resScale; ml.contentsScale = window?.backingScaleFactor ?? 2
        ml.drawableSize = CGSize(width: max(64, (bounds.width * s).rounded()), height: max(64, (bounds.height * s).rounded()))
    }

    // ── Scene ──
    enum Way { case fresh, into, out, swap }
    /// Puts a new family of spheres on stage. Going into a folder flies through its bubble; going out returns to it.
    /// The map of files left on the ground: in the air every ball is a folder, so there is always something to see inside.
    private var ground: Stage?
    private func swap(to s: Stage) { renderer.roomB = nil; renderer.skin = -1; renderer.ghost = renderer.stage; renderer.ghostScale = 1; renderer.ghostAt = .zero; ghostT = now; renderer.stage = s; birthT = now; renderer.birth = 0 }
    func present(_ s: Stage?, _ way: Way) {
        ground = nil; dive.calm()
        if flight.flying { flight.flying = false; from = nil }; if dive.busy { let old = dive.levels.first?.outer; dive.reset(); model.inside = nil; if let old { renderer.stage = old } }
        let old = renderer.stage; renderer.stage = s; renderer.selected = nil; renderer.hidden = []; renderer.novas = []; renderer.labels.reset(); birthT = nil; renderer.birth = 1
        guard let s else { renderer.ghost = nil; return }
        renderer.ghost = old; renderer.ghostSwell = renderer.swell; ghostT = now; let R = Double(Stage.radius)
        if way == .into, let old, let b = old.body(s.root) ?? old.bodies.first(where: { s.tree.contains($0.node, s.root) }) {
            let k = R / Double(b.r), c = renderer.place(b); renderer.ghostScale = k; renderer.ghostAt = -c * k; map.carry((map.spot - c) * k, map.half * k); map.go(.zero, fit)
        } else if way == .out, let old, let b = s.body(old.root) ?? s.bodies.first(where: { s.tree.contains($0.node, old.root) }) {
            let k = Double(b.r) / R, c = renderer.place(b); renderer.ghostScale = k; renderer.ghostAt = c; map.carry(c + map.spot * k, map.half * k); map.go(.zero, fit)
        } else { renderer.ghostScale = 1; renderer.ghostAt = .zero; way == .fresh ? map.jump(.zero, fit) : map.go(.zero, fit) }
        birthT = now; renderer.birth = 0
    }
    private var ghostT = 0.0
    private var fit: Double { let i = Double((AppModel.panel + Rail.wide) / max(1, bounds.width)), a = Double(bounds.width / max(1, bounds.height)); return 1000 * max(1.12, 1.06 / max(0.2, a * (1 - i))) }
    private var now: Double { CACurrentMediaTime() - t0 }
    func home() { land(); map.go(.zero, fit) }
    /// Brings a file into view only if it is too small or out of sight; otherwise the map stays put.
    func reveal(_ n: Int) {
        if ground != nil { land() }; guard let b = renderer.stage?.body(n) else { return }
        let r = Double(b.r), p = SIMD2<Double>(b.p), d = p - map.at, px = r / map.half * Double(bounds.height) / 2
        if map.turned > 0.05, !flight.flying { map.go(p, px < 15 ? r * 26 : map.half); return }      // it may be round the back: face the front again
        if px < 15 || abs(d.x) > map.half * map.aspect * (1 - map.inset) * 0.95 || abs(d.y) > map.half * 0.95 || flight.flying { land(); map.go(p, max(r * 7, min(map.half, r * 26))) }
    }
    func zoom(_ k: Double) { map.zoom(log(k), at: map.spot) }
    func takeOff() {
        guard !flight.flying, renderer.stage != nil else { return }
        if let s = renderer.stage, !s.folders { let f = Stage(s.tree, root: s.root, folders: true); if !f.bodies.isEmpty { ground = s; swap(to: f) } }
        // Same framing through a wide lens, then the bird takes over
        map.hold(); straight = map.turned > 0.05; let fwd = MapCamera.front.act([0, 1, 0]), d = map.half / tan(62 * .pi / 360)
        from = cam; blend = 0; flight.place(SIMD3(map.at.x, map.at.y, 0) - simd_normalize(fwd + SIMD3(0, 0.55, 0.25)) * d * 0.9, lookAt: SIMD3(map.at.x, map.at.y, 0)); flight.fov = 62; flight.flying = true
        flight.scale = renderer.localScale(flight.pos); renderer.hover = nil
    }
    func land() {
        guard flight.flying else { return }; flight.flying = false; straight = false; dive.calm(); cam = dive.surface(cam); from = cam; blend = 0; if let g = ground { ground = nil; swap(to: g) }
        map.jump(.zero, fit)        // always back to the whole picture
    }
    func explode(_ n: Int) {
        guard let b = renderer.stage?.body(n) else { return }
        renderer.hidden.insert(n); renderer.novas.append(Supernova(pos: SIMD3<Float>(renderer.place(b)), radius: b.r, color: b.color, start: now))
    }

    // ── Frame ──
    private func input(_ dt: Float) -> FlightInput {
        var i = FlightInput(); func k(_ c: UInt16) -> Float { keys.contains(c) ? 1 : 0 }
        i.throttle = k(13) - k(1); i.bank = k(2) + k(124) - k(0) - k(123); i.pitch = k(125) - k(126)       // ↓ pulls up, like a stick
        i.flap = shift; i.brake = keys.contains(7)
        if flight.flying, let m = mouse, bounds.contains(m), !overUI { let h = Float(min(bounds.width, bounds.height)) / 2
            i.steer = simd_clamp(SIMD2(Float(m.x - bounds.midX) / h, Float(m.y - bounds.midY) / h) * 1.05, [-1, -1], [1, 1]) }
        i.look = look; look = .zero
        if let g = GCController.current?.extendedGamepad {
            func dz(_ v: Float) -> Float { abs(v) < 0.12 ? 0 : (v - (v < 0 ? -0.12 : 0.12)) / 0.88 }
            i.bank += dz(g.leftThumbstick.xAxis.value); i.pitch -= dz(g.leftThumbstick.yAxis.value)
            i.look += SIMD2(dz(g.rightThumbstick.xAxis.value), dz(g.rightThumbstick.yAxis.value)) * dt * 5
            if g.rightTrigger.value > 0.2 { i.flap = true }; if g.leftTrigger.value > 0.2 { i.brake = true }
            if g.rightShoulder.isPressed { flight.barrel(1) }; if g.leftShoulder.isPressed { flight.barrel(-1) }
        }
        return i
    }
    private var shift = false
    var overUI: Bool { guard let m = mouse else { return true }; return model.phase != .galaxy || (!model.uiHidden && (m.x > bounds.width - AppModel.panel || Surfaces.shared.covers(CGPoint(x: m.x, y: isFlipped ? m.y : bounds.height - m.y)))) }

    private nonisolated let gate = Gate()
    /// Runs on the ticker thread: hands the frame to the main run loop, never more than one at a time.
    @objc private nonisolated func beat(_ l: CADisplayLink) {
        let ts = l.targetTimestamp; guard gate.enter() else { return }
        RunLoop.main.perform(inModes: [.common]) { [weak self] in MainActor.assumeIsolated { self?.gate.leave(); self?.frame(ts) } }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
    private func frame(_ ts: CFTimeInterval) {
         var dt = last == 0 ? 1.0 / 120 : ts - last; last = ts
        stats.add(dt * 1000); dt = min(dt, 1.0 / 20); let fdt = Float(dt), c0 = CACurrentMediaTime()
        if !quiet && window?.occlusionState.contains(.visible) != true { return }
        tick += 1
        if tick % 3 == 0 { localScale = renderer.localScale(flight.pos) }
        renderer.ui = Float((window?.backingScaleFactor ?? 2) * resScale); map.aspect = Double(bounds.width / max(1, bounds.height)); map.inset = model.phase == .galaxy && !model.uiHidden && !flight.flying ? Double((AppModel.panel - Rail.wide) / max(1, bounds.width)) : 0
        var inp = input(fdt); if flight.flying { dive.steer(&inp) }; map.step(Double(fdt))
        let puff = flight.flying ? renderer.swell * exp(-6 * fdt) : map.swell; if !flight.flying { map.lift(SIMD3<Double>((puff - renderer.swell) * pivot)) }; renderer.swell = puff < 0.001 ? 0 : puff
        if flight.flying {
            flight.step(fdt, inp, localScale: localScale)
            dive.step(dt); dive.ahead(dt)
        } else if renderer.roomB != nil { dive.step(dt) }
        let goal = flight.flying ? bird.camera(flight, fdt) : map.pose(); if !flight.flying { bird.rest() }
        if let f = from {
            blend = min(1, blend + fdt / 0.9); let k = blend * blend * blend * (blend * (blend * 6 - 15) + 10)
            // Height eases on a logarithmic scale and the lens widens with it, so the ground never lurches
            let z = exp(log(max(1e-6, abs(f.pos.z))) * Double(1 - k) + log(max(1e-6, abs(goal.pos.z))) * Double(k)), u = !straight && abs(f.pos.z - goal.pos.z) > 1e-6 ? (z - f.pos.z) / (goal.pos.z - f.pos.z) : Double(k)
            cam = Camera(pos: SIMD3(f.pos.x + (goal.pos.x - f.pos.x) * u, f.pos.y + (goal.pos.y - f.pos.y) * u, z), q: simd_slerp(f.q, goal.q, k), fov: f.fov + (goal.fov - f.fov) * k); if blend >= 1 { from = nil }
        } else { cam = goal }; if flight.flying { dive.seen(goal) }
        renderer.extraLines = bird.lines(flight, cam, now, fdt); renderer.birdMesh = bird.mesh; renderer.feathers = bird.feathers; renderer.birdAmount = bird.opacity
        let sp = flight.flying ? smooth(1.4, 4.2, flight.speed / max(flight.cruise, 0.3)) : 0; renderer.warp += (sp - renderer.warp) * (1 - exp(-4 * fdt))
        if let b = birthT { let x = Float(min(1, (now - b) / 0.8)); renderer.birth = x; if x >= 1 { birthT = nil; renderer.birth = 1 } }
        if renderer.ghost != nil, renderer.roomB == nil { let x = Float((now - ghostT) / 0.42); renderer.ghostFade = 1 - smooth(0, 1, x); if x >= 1 { renderer.ghost = nil } }
        if tick % 3 == 1 { point() }
        // Never block the main thread waiting for a drawable: clicks and menus come first
        if renderer.pending >= 2 { stats.skipped += 1; repeats += 1; return }
        let c1 = CACurrentMediaTime()
        guard let d = ml.nextDrawable() else { return }
        let c2 = CACurrentMediaTime()
        renderer.render(cam, to: d.texture, time: now, dt: fdt, present: d)
        stats.cpu(((c1 - c0) + (CACurrentMediaTime() - c2)) * 1000, renderer.gpuMs)
        if tick % 20 == 0 {
            if model.flying != flight.flying { model.flying = flight.flying }
        }
        if tick % 240 == 0 { model.fps = Int(stats.fps.rounded()); adapt() }
    }
    private var over = 0, calm = 0, repeats = 0
    /// Only ever lowers internal resolution, and only when frames are persistently late.
    private func adapt() {
        let budget = 1000.0 / Double(min(120, window?.screen?.maximumFramesPerSecond ?? 60)) * 0.92
        // A repeated frame is what the eye notices, so those count as much as GPU time.
        // Two bad readings in a row, so a passing spike from another app does not cost sharpness.
        let bad = renderer.gpuMs > budget || repeats > 3; over = bad ? over + 1 : 0; calm = repeats > 0 ? 0 : calm + 1; repeats = 0
        if over >= 2 && resScale > 0.62 { resScale = max(0.6, resScale * 0.92); over = 0; calm = 0; resizeDrawable() }
        else if renderer.gpuMs < budget * 0.80 && calm >= 4 && resScale < 1 { resScale = min(1, resScale / 0.92); calm = 0; resizeDrawable() }
    }

    // ── Mouse and trackpad ──
    private func ndc(_ m: NSPoint) -> SIMD2<Float> { [Float(m.x / bounds.width) * 2 - 1, Float(m.y / bounds.height) * 2 - 1] }
    private func ground(_ m: NSPoint) -> SIMD2<Double>? { Renderer.ground(cam, ndc(m), Float(map.aspect)).map { SIMD2<Double>($0) } }
    /// The point under the pointer: on the flat map from the front, on whatever is there once it is a ball.
    private func reach(_ m: NSPoint) -> SIMD3<Double>? {
        if map.turned < 0.05, let g = ground(m), abs(map.spot.z) < 1 { return [g.x, g.y, 0] }
        let px = SIMD2(Float(ml.drawableSize.width), Float(ml.drawableSize.height)), (_, r, u, f) = Renderer.basis(cam, Float(map.aspect)), n = ndc(m), d = SIMD3<Double>(f + r * n.x + u * n.y)
        let far = simd_dot((renderer.pick(cam, n, px).flatMap { renderer.stage?.body($0) }.map(renderer.place) ?? map.spot) - cam.pos, SIMD3<Double>(f)); return far > 0 ? cam.pos + d * far : nil
    }
    private func point() {
        var f: Int?
        if renderer.stage != nil, let m = mouse, !overUI, !flight.flying, from == nil, !(grab != nil || turning) || dragged <= 4 { f = renderer.pick(cam, ndc(m), SIMD2(Float(ml.drawableSize.width), Float(ml.drawableSize.height))) }
        if f != renderer.hover { renderer.hover = f; model.hovered = f; f == nil ? NSCursor.arrow.set() : NSCursor.pointingHand.set() }
    }
    private func at(_ e: NSEvent) -> NSPoint { convert(e.locationInWindow, from: nil) }
    override func mouseMoved(with e: NSEvent) { mouse = at(e) }
    override func mouseExited(with e: NSEvent) { mouse = nil }
    override func mouseDown(with e: NSEvent) { press(e, turn: !e.modifierFlags.contains(.shift)) }
    private func press(_ e: NSEvent, turn: Bool) {
        window?.makeFirstResponder(self); mouse = at(e); dragged = 0; dragV = .zero; spinV = .zero; turning = false; grab = nil; guard !flight.flying else { return }; map.hold()
        guard turn else { grab = reach(at(e)); return }
        // Close up, it turns around what is in the middle of the view; from afar, around its own centre
        turning = true; pivot = .zero
        if map.half < 700 { let c = NSPoint(x: bounds.midX - CGFloat(map.inset) * bounds.width / 2, y: bounds.midY); if let b = renderer.pick(cam, ndc(c), SIMD2(Float(ml.drawableSize.width), Float(ml.drawableSize.height))).flatMap({ renderer.stage?.body($0) }) { pivot = b.deep } }
    }
    override func mouseDragged(with e: NSEvent) {
        mouse = at(e); dragged += abs(e.deltaX) + abs(e.deltaY); guard dragged > 4, !flight.flying else { return }; let t = CACurrentMediaTime(), dt = max(0.004, t - lastDrag)
        if turning {      // half the height of the window is a bit more than a quarter turn
            let d = SIMD2(Double(e.deltaX), Double(e.deltaY)) * (3.6 / Double(max(200, bounds.height))); map.turn(d); spinV = spinV * 0.6 + d / dt * 0.4; lastDrag = t; return
        }
        guard let g = grab else { return }
        // Slides along the plane that faces us and goes through the point we hold
        let (_, r, u, f) = Renderer.basis(cam, Float(map.aspect)), n = ndc(at(e)), F = SIMD3<Double>(f), p = cam.pos + SIMD3<Double>(f + r * n.x + u * n.y) * simd_dot(g - cam.pos, F)
        let d = map.turned < 0.05 && abs(g.z) < 1 ? ground(at(e)).map { g - SIMD3($0.x, $0.y, 0) } ?? .zero : g - p
        map.pan(d); cam = map.pose(); dragV = dragV * 0.6 + d / dt * 0.4; lastDrag = t
    }
    override func mouseUp(with e: NSEvent) {
        let moved = dragged > 4, turned = turning; grab = nil; turning = false
        if moved { if CACurrentMediaTime() - lastDrag < 0.06, !flight.flying { turned ? map.whirl(spinV) : map.fling(dragV) }; return }
        if flight.flying { let m = at(e); if model.phase == .galaxy, let n = renderer.pick(cam, ndc(m), SIMD2(Float(ml.drawableSize.width), Float(ml.drawableSize.height))) { dive.target = n }; return }       // flying: a click sends the bird there
        if e.modifierFlags.contains(.control) { showMenu(at(e)); return }
        guard model.phase == .galaxy else { return }; point()
        click(double: e.clickCount == 2)
    }
    /// A folder opens; a file is chosen; empty space lets go.
    func click(double: Bool = false) {
        guard let n = renderer.hover, let s = renderer.stage else { model.select(nil); if double { home() }; return }
        if s.tree.isDir(n) { model.enter(n) } else { model.select(n); if double { model.quickLook() } }
    }
    // The other button (or two fingers pressed, or Shift) moves it instead of turning it
    override func rightMouseDown(with e: NSEvent) { press(e, turn: false) }
    override func rightMouseDragged(with e: NSEvent) { mouseDragged(with: e) }
    override func rightMouseUp(with e: NSEvent) { if dragged > 4 { mouseUp(with: e) } else { grab = nil; showMenu(at(e)) }; grab = nil }
    var menuShown: ((NSMenu) -> Void)?      // only the self-test sets it: an open menu would stop it
    /// Pressed without moving, it offers what can be done with the bubble. It stays lit, and the bird flies straight, while the menu is open.
    private func showMenu(_ p: NSPoint) {
        guard model.phase == .galaxy, renderer.stage != nil, let n = renderer.pick(cam, ndc(p), SIMD2(Float(ml.drawableSize.width), Float(ml.drawableSize.height))) else { return }
        let m = model.menu(n); if let f = menuShown { f(m); return }
        mouse = nil; renderer.spotlight = n; m.popUp(positioning: nil, at: p, in: self); if renderer.spotlight == n { renderer.spotlight = nil }
    }
    override func scrollWheel(with e: NSEvent) {
        let d = Double(e.hasPreciseScrollingDeltas ? e.scrollingDeltaY * 0.006 : e.scrollingDeltaY * 0.10)
        if flight.flying { flight.cruise = min(8, max(0.12, flight.cruise * exp(Float(d) * 0.7))) } else if let g = reach(at(e)) { map.zoom(-d, at: g) }
    }
    override func magnify(with e: NSEvent) { if !flight.flying, let g = reach(at(e)) { map.zoom(-Double(e.magnification) * 1.6, at: g) } }

    // ── Keyboard ──
    override func flagsChanged(with e: NSEvent) { shift = e.modifierFlags.contains(.shift) }
    override func keyUp(with e: NSEvent) { keys.remove(e.keyCode) }
    override func keyDown(with e: NSEvent) {
        if e.modifierFlags.contains(.command) { super.keyDown(with: e); return }
        guard model.phase == .galaxy else { return }
        if flight.flying, [0, 1, 2, 13, 7, 123, 124, 125, 126].contains(e.keyCode) { keys.insert(e.keyCode); return }
        if e.isARepeat { return }
        switch e.keyCode {
        case 49: flight.flying ? land() : takeOff()                                             // space
        case 12: flight.barrel(-1)
        case 14: flight.barrel(1)
        case 53, 123, 51: if flight.flying { land() } else { model.back() }                     // esc, ←, ⌫
        case 126, 125: model.step(e.keyCode == 125 ? 1 : -1)                                    // ↑ ↓ along the list
        case 36, 124: model.enterSelection()                                                    // return, →
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "g": if flight.flying { flight.free.toggle(); model.say(flight.free ? L("Vol lliure: sense horitzó") : L("Vol assistit: l'horitzó s'anivella sol"), 2.5) }
            case "v": bird.visible.toggle()
            case "h": model.uiHidden.toggle()
            case "+", "=": zoom(0.6)
            case "-": zoom(1.6)
            case "0": home()
            case "y": model.quickLook()
            default: super.keyDown(with: e)
            }
        }
    }

    // ── Quick Look ──
    func toggleQuickLook() { guard let p = QLPreviewPanel.shared() else { return }; if QLPreviewPanel.sharedPreviewPanelExists() && p.isVisible { p.orderOut(nil) } else { window?.makeFirstResponder(self); p.makeKeyAndOrderFront(nil) } }
    func showQuickLook() { if !(QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared()?.isVisible == true) { toggleQuickLook() } }
    func refreshQuickLook() { if QLPreviewPanel.sharedPreviewPanelExists(), let p = QLPreviewPanel.shared(), p.isVisible { if model.selected == nil { p.orderOut(nil) } else { p.reloadData() } } }
    override func acceptsPreviewPanelControl(_ p: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ p: QLPreviewPanel!) { p.dataSource = self; p.delegate = self }
    override func endPreviewPanelControl(_ p: QLPreviewPanel!) { p.dataSource = nil; p.delegate = nil }
    func numberOfPreviewItems(in p: QLPreviewPanel!) -> Int { model.targetURL == nil ? 0 : 1 }
    func previewPanel(_ p: QLPreviewPanel!, previewItemAt i: Int) -> (any QLPreviewItem)! { model.targetURL as NSURL? }

    // ── Test hooks ──
    func press(_ k: UInt16, _ down: Bool) { if down { keys.insert(k) } else { keys.remove(k) } }
    func aim(_ p: NSPoint?) { mouse = p }; var aimed: NSPoint { mouse ?? .zero }
    func aim(at n: Int) { if let b = renderer.stage?.body(n) { let q = renderer.place(b); aim(world: SIMD2(Float(q.x), Float(q.y)), z: q.z) } }
    func aim(world p: SIMD2<Float>, z: Double = 0) { let (vp, _, _, _) = Renderer.basis(cam, Float(map.aspect)), c = vp * SIMD4(SIMD3<Float>(SIMD3(Double(p.x), Double(p.y), z) - cam.pos), 1); mouse = NSPoint(x: bounds.width * CGFloat(c.x / c.w * 0.5 + 0.5), y: bounds.height * CGFloat(c.y / c.w * 0.5 + 0.5)); point() }
    var pixelSize: CGSize { ml.drawableSize }
    func resetStats() { stats.start() }
    func setShift(_ b: Bool) { shift = b }
}

struct FrameStats {
    private(set) var ms: [Double] = [], cpuMs: [Double] = [], gpuMs: [Double] = []
    var recording = false
    var skipped = 0
    private var avg = 8.3, carry = 0.0
    var fps: Double { 1000 / avg }
    mutating func add(_ d: Double) { carry += d; if recording { ms.append(d) } }
    /// Called once per frame really handed to the screen, so repeated frames lower the figure
    mutating func cpu(_ c: Double, _ g: Double) { avg += (carry - avg) * 0.02; carry = 0; if recording { cpuMs.append(c); gpuMs.append(g) } }
    mutating func start() { skipped = 0; ms = []; cpuMs = []; gpuMs = []; recording = true }
    func report(_ name: String, hz: Double) -> String {
        func p(_ a: [Double], _ q: Double) -> Double { let s = a.sorted(); return s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * q))] }
        let slot = 1000 / hz, miss = ms.filter { $0 > slot * 1.5 }.count
        return String(format: "%@: frames %d  shown fps %.1f  p50 %.2f p99 %.2f max %.2f ms  missed %d skipped %d  cpu p50 %.2f p99 %.2f  gpu p50 %.2f p99 %.2f", name, ms.count, 1000 * Double(cpuMs.count) / max(1, ms.reduce(0, +)), p(ms, 0.5), p(ms, 0.99), ms.max() ?? 0, miss, skipped, p(cpuMs, 0.5), p(cpuMs, 0.99), p(gpuMs, 0.5), p(gpuMs, 0.99))
    }
}

/// Keeps the screen clock off the main run loop: with it there, the main dispatch queue could stall for seconds.
final class Ticker: @unchecked Sendable {
    static let shared = Ticker()
    private var loop: RunLoop!; private let ready = DispatchSemaphore(value: 0)
    private init() {
        let t = Thread { self.loop = .current; self.loop.add(NSMachPort(), forMode: .common); self.ready.signal(); while true { autoreleasepool { _ = self.loop.run(mode: .default, before: .distantFuture) } } }
        t.name = "Panorama ticker"; t.qualityOfService = .userInteractive; t.start(); ready.wait()
    }
    func add(_ l: CADisplayLink) { l.add(to: loop, forMode: .common) }
}
final class Gate: @unchecked Sendable {
    private var busy = false; private let l = NSLock()
    func enter() -> Bool { l.lock(); defer { l.unlock() }; if busy { return false }; busy = true; return true }
    func leave() { l.lock(); busy = false; l.unlock() }
}
