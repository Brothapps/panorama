import Foundation
import simd

/// Looks down on the map from a slight tilt through a long lens, so sizes compare fairly across the view.
final class MapCamera {
    static let fov: Float = 24, tilt = 0.40
    private(set) var at = SIMD2<Double>(), half = 1150.0            // what is centred, and half the height in view
    private var az = 0.0, lean = tilt
    private var trip: (a0: SIMD2<Double>, h0: Double, a1: SIMD2<Double>, h1: Double, t: Double, dur: Double, z0: Double, l0: Double)?
    private var pendZoom = 0.0, anchor = SIMD2<Double>(), glide = SIMD2<Double>()
    /// Share of the half-width hidden by the side panel: the target sits in the middle of what is left.
    var inset = 0.0, aspect = 1.6
    var busy: Bool { trip != nil || abs(pendZoom) > 0.002 || simd_length(glide) > half * 0.002 }

    var focal: Double { tan(Double(Self.fov) * .pi / 360) }
    func pose() -> Camera {
        let side = SIMD3(cos(az), sin(az), 0), back = SIMD3(sin(az) * sin(lean), -cos(az) * sin(lean), cos(lean)), c = SIMD3(at.x, at.y, 0) + side * (inset * half * aspect)
        let f = SIMD3<Float>(-back), r = SIMD3<Float>(side); return Camera(pos: c + back * (half / focal), q: simd_quatf(simd_float3x3(columns: (r, f, cross(r, f)))), fov: Self.fov)
    }
    func jump(_ p: SIMD2<Double>, _ h: Double) { at = p; half = h; trip = nil; pendZoom = 0; glide = .zero; az = 0; lean = Self.tilt }
    func go(_ p: SIMD2<Double>, _ h: Double) {
        pendZoom = 0; glide = .zero; let r = abs(log2(h / half)), d = simd_distance(p, at) / max(h, half)
        trip = (at, half, p, h, 0, min(1.25, 0.42 + 0.10 * r + 0.18 * min(2, d)), az, lean)
    }
    func zoom(_ k: Double, at p: SIMD2<Double>) { trip = nil; pendZoom += k; anchor = p }
    func pan(_ d: SIMD2<Double>) { trip = nil; at += d; at = clampAt(at) }
    func fling(_ v: SIMD2<Double>) { glide = v }
    func orbit(_ dx: Double, _ dy: Double) { trip = nil; az += dx; lean = min(1.25, max(0, lean + dy)) }
    private func clampAt(_ p: SIMD2<Double>) -> SIMD2<Double> { let l = simd_length(p); return l > 1050 ? p / l * 1050 : p }

    func step(_ dt: Double) {
        if var t = trip {
            t.t += dt; let x = min(1, t.t / t.dur), s = x < 0.5 ? 8 * x * x * x * x : 1 - pow(2 - 2 * x, 4) / 2
            let near = min(t.h0, t.h1), d = simd_distance(t.a0, t.a1), hump = max(0, log(d / (2.2 * near + 1e-12))) * (abs(log(t.h0 / t.h1)) < 1.2 ? 0.55 : 0)
            half = exp(log(t.h0) * (1 - s) + log(t.h1) * s + hump * sin(.pi * s))
            // While zooming, the target travels in a straight line across the screen
            let e = abs(t.h0 - t.h1) / max(t.h0, t.h1), base = exp(log(t.h0) * (1 - s) + log(t.h1) * s), k = e > 1e-6 ? (base - t.h1) / (t.h0 - t.h1) : 1 - s, m = e * k + (1 - e) * (1 - s)
            at = t.a1 + (t.a0 - t.a1) * m; az = t.z0 * (1 - s); lean = t.l0 * (1 - s) + Self.tilt * s
            trip = x >= 1 ? nil : t; return
        }
        if pendZoom != 0 {
            let k = pendZoom * (1 - exp(-16 * dt)); pendZoom -= k; if abs(pendZoom) < 1e-4 { pendZoom = 0 }
            let h = min(1250, max(1e-3, half * exp(k))); at = clampAt(anchor + (at - anchor) * (h / half)); half = h
        }
        if glide != .zero { at = clampAt(at + glide * dt); glide *= exp(-5 * dt); if simd_length(glide) < half * 0.002 { glide = .zero } }
    }
}
