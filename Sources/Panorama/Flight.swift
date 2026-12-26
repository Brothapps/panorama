import Foundation
import simd

struct FlightInput {
    var steer = SIMD2<Float>()      // pointer offset, -1…1 (x right, y up)
    var pitch: Float = 0, bank: Float = 0, yaw: Float = 0, throttle: Float = 0
    var flap = false, brake = false
    var pace: Float = 1             // slows down to turn tighter
    var look = SIMD2<Float>()       // drag, radians this frame
    var any: Bool { pitch != 0 || bank != 0 || yaw != 0 || throttle != 0 || flap || brake }
}

/// Bird-like flight: banking turns, momentum that slides through corners, dives that build speed
/// and climbs that spend it. Everything scales with how crowded the surroundings are.
final class Flight {
    var pos = SIMD3<Double>(0, -1500, 900)
    var q = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)     // body: x right, y forward, z up
    var vel = SIMD3<Float>()                          // units of `scale` per second
    var scale: Float = 100                            // local size of things
    var cruise: Float = 1                             // user gain (scroll)
    var flying = false, free = false, indoors = false     // indoors: inside a bubble, where there is no edge and no ground
    var energy: Float = 0                             // extra speed from flapping and diving
    var flapPhase: Float = 0, flapAmp: Float = 0, tuck: Float = 0, flare: Float = 0
    var fov: Float = 62
    private var rates = SIMD3<Float>(), thr: Float = 0.6
    private var lookV = SIMD2<Float>()

    var fwd: SIMD3<Float> { q.act([0, 1, 0]) }
    var up: SIMD3<Float> { q.act([0, 0, 1]) }
    var right: SIMD3<Float> { q.act([1, 0, 0]) }
    var speed: Float { length(vel) }
    var bank: Float { atan2(-right.z, up.z) }

    static func look(_ f: SIMD3<Float>, up u: SIMD3<Float> = [0, 0, 1]) -> simd_quatf {
        let y = normalize(f); var x = cross(y, abs(dot(y, u)) > 0.999 ? [1, 0, 0] : u); x = normalize(x)
        return simd_quatf(simd_float3x3(columns: (x, y, cross(x, y))))
    }

    func place(_ p: SIMD3<Double>, lookAt t: SIMD3<Double>) {
        pos = p; q = Self.look(SIMD3<Float>(simd_normalize(t - p))); vel = .zero; rates = .zero; energy = 0
    }

    @inline(__always) private func ease(_ rate: Float, _ dt: Float) -> Float { 1 - exp(-rate * dt) }

    func step(_ dt: Float, _ input: FlightInput, localScale: Float) {
        let target = log(max(localScale, 0.01)), cur = log(scale)
        scale = exp(cur + (target - cur) * ease(target < cur ? 2.4 : 1.1, dt))

        lookV = lookV * exp(-9 * dt) + input.look * 0.35

        // Pointer response: soft centre, stronger towards the edge
        func soft(_ v: Float) -> Float { let a = max(0, abs(v) - 0.05) / 0.95; return (v < 0 ? -1 : 1) * pow(a, 1.55) }
        let sx = min(1, max(-1, soft(input.steer.x) + input.bank)), sy = min(1, max(-1, soft(input.steer.y) + input.pitch))

        thr = min(1.6, max(0, thr + input.throttle * dt * 0.9))
        if input.flap { energy = min(3.2, energy + dt * 4.5) }
        let climb = fwd.z
        energy += -climb * dt * 1.1 * min(1, speed)                       // gravity: trade height for speed
        energy -= energy * ease(input.brake ? 5 : 0.42, dt); energy = max(-0.45, energy)
        var goal = max(0.10, thr + energy) * cruise * input.pace; if input.brake { goal *= 0.06 }

        var want = SIMD3<Float>()                                        // body rates: pitch, roll, yaw
        if free {
            want = [sy * 1.5, sx * 2.6, -sx * 0.35 - input.yaw * 0.9]
        } else {
            let b = bank, steep = smooth(0.985, 0.85, abs(climb))
            let bt = sx * 1.12
            want.y = (bt - b) * 3.4 * steep + sx * 1.6 * (1 - steep)
            let g: Float = 1.15 * tan(min(1.2, max(-1.2, b))) * steep     // coordinated turn about the galactic axis
            let turn = -min(1.35, max(-1.35, g)) - input.yaw * 0.7
            let wb = q.inverse.act([0, 0, turn]); want.z = wb.z; want.x = wb.x + sy * 1.25 * cos(b)
            if climb > 0.96 && want.x > 0 { want.x *= 0.1 }; if climb < -0.96 && want.x < 0 { want.x *= 0.1 }
        }
        // Beyond the edge an unseen current turns the bird back, and near the map it levels out: no getting lost
        if !free && !indoors {
            let out = SIMD3<Float>(simd_normalize(-pos)), R = Float(simd_length(pos))
            let pull = smooth(1500, 2600, R) * smooth(0.55, -0.2, dot(fwd, out))
            if pull > 0 { let ax = cross(fwd, out), l = length(ax); want += q.inverse.act(l > 0.05 ? ax / l : up) * pull * 1.6 }
            let low = smooth(0.55, 0.12, Float(pos.z) / scale); if low > 0, fwd.z < 0.12 { want.x += low * (0.12 - fwd.z) * 5 }
        }
        if rolling { want = [sy * 0.5, 0, 0]; if free { rates.y = 0 } }
        rates += (want - rates) * SIMD3(ease(6.5, dt), ease(7.5, dt), ease(6.5, dt))
        let dq = simd_quatf(angle: rates.x * dt, axis: [1, 0, 0]) * simd_quatf(angle: rates.y * dt + rollBurst(dt), axis: [0, 1, 0]) * simd_quatf(angle: rates.z * dt, axis: [0, 0, 1])
        q = simd_normalize(q * dq)
        if lookV != .zero { q = simd_normalize(q * simd_quatf(angle: -lookV.x, axis: [0, 0, 1]) * simd_quatf(angle: lookV.y, axis: [1, 0, 0])) }

        // Momentum: velocity swings after the nose
        let v = speed, nv = v + (goal - v) * ease(goal > v ? 1.7 : (input.brake ? 3.2 : 0.9), dt)
        var dir = v > 1e-3 ? vel / v : fwd; dir = normalize(dir + (fwd - dir) * ease(input.brake ? 6 : 3.1, dt))
        vel = dir * nv
        // Each wingbeat lifts and surges a little
        let beating = input.flap || goal > v * 1.08 || climb > 0.25
        flapAmp += ((beating ? 1 : 0.10) - flapAmp) * ease(beating ? 5 : 1.6, dt)
        flapPhase += dt * (input.flap ? 11 : 7.0) * (0.35 + 0.65 * flapAmp)
        tuck += (min(1, max(0, -climb * 1.4 - 0.25)) - tuck) * ease(3, dt)
        flare += ((input.brake ? 1 : 0) - flare) * ease(6, dt)
        let surge = 1 + 0.05 * flapAmp * sin(flapPhase)
        pos += SIMD3<Double>((vel * surge + up * 0.018 * flapAmp * cos(flapPhase)) * scale * dt)
        fov += (62 + 21 * smooth(0.7, 4.0, nv / max(cruise, 0.3)) - fov) * ease(2.6, dt)
    }

    private var burst: (dir: Float, t: Float)?
    /// A full barrel roll with eased start and end.
    func barrel(_ dir: Float) { if burst == nil && flying { burst = (dir, 0) } }
    private func rollBurst(_ dt: Float) -> Float {
        guard var b = burst else { return 0 }
        func s(_ x: Float) -> Float { let c = min(1, max(0, x)); return c * c * c * (c * (c * 6 - 15) + 10) }
        let d = (s((b.t + dt) / 0.95) - s(b.t / 0.95)) * 2 * .pi * b.dir; b.t += dt; burst = b.t >= 0.95 ? nil : b
        return d
    }
    var rolling: Bool { burst != nil }
}

@inline(__always) func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
