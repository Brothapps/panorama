import Foundation
import simd

/// Looks down on the map from a slight tilt through a long lens, so sizes compare fairly across the view.
/// The whole ball can be turned by hand; every trip somewhere brings it back to face the front.
final class MapCamera {
    static let fov: Float = 24, tilt = 0.40
    static let front = simd_quatd(angle: tilt - .pi / 2, axis: [1, 0, 0])
    private(set) var spot = SIMD3<Double>(), half = 1150.0          // what is centred, and half the height in view
    private(set) var q = front
    var at: SIMD2<Double> { [spot.x, spot.y] }
    private var trip: (a0: SIMD3<Double>, h0: Double, a1: SIMD3<Double>, h1: Double, t: Double, dur: Double, q0: simd_quatd)?
    private var pendZoom = 0.0, anchor = SIMD3<Double>(), glide = SIMD3<Double>(), spin = SIMD2<Double>()
    /// Share of the half-width hidden by the side panel: the target sits in the middle of what is left.
    var inset = 0.0, aspect = 1.6
    var busy: Bool { trip != nil || abs(pendZoom) > 0.002 || simd_length(glide) > half * 0.002 || simd_length(spin) > 0.01 }
    /// How far it has been turned away from the front, in radians.
    var turned: Double { 2 * acos(min(1, abs(simd_dot(q.vector, Self.front.vector)))) }
    /// 0 seen from the front, where the map is flat and sizes compare best; 1 once turned, when it is a real ball.
    var swell: Float { smooth(0.03, 0.75, Float(turned)) }

    var focal: Double { tan(Double(Self.fov) * .pi / 360) }
    var ahead: SIMD3<Double> { q.act([0, 1, 0]) }
    func pose() -> Camera {
        let c = spot + q.act([1, 0, 0]) * (inset * half * aspect)
        return Camera(pos: c - ahead * (half / focal), q: simd_quatf(ix: Float(q.imag.x), iy: Float(q.imag.y), iz: Float(q.imag.z), r: Float(q.real)), fov: Self.fov)
    }
    private func still() { trip = nil; pendZoom = 0; glide = .zero; spin = .zero }
    func jump(_ p: SIMD2<Double>, _ h: Double) { still(); spot = [p.x, p.y, 0]; half = h; q = Self.front }
    /// Changes the frame of reference without the picture moving: it keeps the turn it had.
    func carry(_ p: SIMD3<Double>, _ h: Double) { still(); spot = p; half = h }
    func go(_ p: SIMD2<Double>, _ h: Double) {
        still(); let g = SIMD3(p.x, p.y, 0), r = abs(log2(h / half)), d = simd_distance(g, spot) / max(h, half)
        trip = (spot, half, g, h, 0, min(1.25, 0.42 + 0.10 * r + 0.18 * min(2, d) + 0.14 * turned), q)
    }
    func zoom(_ k: Double, at p: SIMD3<Double>) { trip = nil; pendZoom += k; anchor = p }
    func pan(_ d: SIMD3<Double>) { trip = nil; spot = clampAt(spot + d) }
    func fling(_ v: SIMD3<Double>) { glide = v }
    /// Turns the ball as if held by the hand: right and down, in radians.
    func turn(_ d: SIMD2<Double>) { trip = nil; q = (q * simd_quatd(angle: -d.x, axis: [0, 0, 1]) * simd_quatd(angle: -d.y, axis: [1, 0, 0])).normalized }
    func whirl(_ v: SIMD2<Double>) { let l = simd_length(v); spin = l > 7 ? v / l * 7 : v }
    func hold() { spin = .zero; glide = .zero }
    /// The ball puffs up while it turns; what we are looking at must not drift away with it.
    func lift(_ d: SIMD3<Double>) { if trip == nil { spot += d; anchor += d } }
    private func clampAt(_ p: SIMD3<Double>) -> SIMD3<Double> { let l = simd_length(p); return l > 1050 ? p / l * 1050 : p }

    func step(_ dt: Double) {
        if var t = trip {
            t.t += dt; let x = min(1, t.t / t.dur), s = x < 0.5 ? 8 * x * x * x * x : 1 - pow(2 - 2 * x, 4) / 2
            let near = min(t.h0, t.h1), d = simd_distance(t.a0, t.a1), hump = max(0, log(d / (2.2 * near + 1e-12))) * (abs(log(t.h0 / t.h1)) < 1.2 ? 0.55 : 0)
            half = exp(log(t.h0) * (1 - s) + log(t.h1) * s + hump * sin(.pi * s))
            // While zooming, the target travels in a straight line across the screen
            let e = abs(t.h0 - t.h1) / max(t.h0, t.h1), base = exp(log(t.h0) * (1 - s) + log(t.h1) * s), k = e > 1e-6 ? (base - t.h1) / (t.h0 - t.h1) : 1 - s, m = e * k + (1 - e) * (1 - s)
            spot = t.a1 + (t.a0 - t.a1) * m; q = x >= 1 ? Self.front : simd_slerp(t.q0, Self.front, s)
            trip = x >= 1 ? nil : t; return
        }
        if pendZoom != 0 {
            let k = pendZoom * (1 - exp(-16 * dt)); pendZoom -= k; if abs(pendZoom) < 1e-4 { pendZoom = 0 }
            let h = min(1250, max(1e-3, half * exp(k))); spot = clampAt(anchor + (spot - anchor) * (h / half)); half = h
        }
        if spin != .zero { turn(spin * dt); spin *= exp(-2.6 * dt); if simd_length(spin) < 0.01 { spin = .zero } }
        if glide != .zero { spot = clampAt(spot + glide * dt); glide *= exp(-5 * dt); if simd_length(glide) < half * 0.002 { glide = .zero } }
    }
}
