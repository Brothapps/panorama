import SwiftUI

/// Every kind of rubbish is a ball, as large and as hot in colour as the room it takes. Cleaned ones fall into the middle.
@MainActor final class Balls {
    struct Ball { let g: Group; var x: Double, y: Double, r: Double, aim: Double, bytes: UInt64, dying = false }
    private(set) var balls: [Ball] = []; private var last = 0.0
    func set(_ l: [(Group, UInt64)], in s: CGSize) {
        let sum = l.reduce(0.0) { $0 + pow(Double($1.1), 0.62) }, room = Double(s.width * s.height) * 0.36; let k = sum > 0 ? (room / .pi / sum).squareRoot() : 0, top = Double(min(s.width, s.height)) * 0.30
        for i in balls.indices { if let n = l.first(where: { $0.0 == balls[i].g }) { balls[i].bytes = n.1; balls[i].dying = false } else { balls[i].dying = true; balls[i].aim = 0 } }
        for (n, x) in l.enumerated() { let r = min(top, max(17, pow(Double(x.1), 0.31) * k)); if let i = balls.firstIndex(where: { $0.g == x.0 }) { balls[i].aim = r } else { let a = Double(n) * 2.4; balls.append(Ball(g: x.0, x: cos(a) * (80 + Double(n) * 14), y: sin(a) * (80 + Double(n) * 14), r: 1, aim: r, bytes: x.1)) } }
    }
    func step(_ t: Double, _ s: CGSize, sucking: Bool) {
        let dt = min(0.05, max(0, t - last)); last = t; guard dt > 0, !balls.isEmpty else { return }
        for i in balls.indices { let b = balls[i]; balls[i].r += (b.aim - b.r) * min(1, dt * (b.dying ? 3.2 : 4.5)); let pull = b.dying ? 5.0 : sucking ? 1.6 : 0.9; balls[i].x -= b.x * min(1, dt * pull) * (b.dying ? 1 : Double(s.height / max(s.width, 1))); balls[i].y -= b.y * min(1, dt * pull) }
        for _ in 0..<6 { for i in balls.indices { for j in balls.indices where j > i && !balls[i].dying && !balls[j].dying { var dx = balls[j].x - balls[i].x, dy = balls[j].y - balls[i].y; var d = (dx * dx + dy * dy).squareRoot(); if d < 0.01 { dx = 0.1; dy = 0.1; d = 0.14 }; let o = balls[i].r + balls[j].r + 9 - d; if o > 0 { let w = balls[j].r / (balls[i].r + balls[j].r); balls[i].x -= dx / d * o * w; balls[i].y -= dy / d * o * w; balls[j].x += dx / d * o * (1 - w); balls[j].y += dy / d * o * (1 - w) } } }
            for i in balls.indices where !balls[i].dying { let mx = max(0, Double(s.width) / 2 - balls[i].r - 6), my = max(0, Double(s.height) / 2 - balls[i].r - 6); balls[i].x = min(mx, max(-mx, balls[i].x)); balls[i].y = min(my, max(-my, balls[i].y)) } }
        balls.removeAll { $0.dying && $0.r < 1.2 }
    }
    func at(_ p: CGPoint, _ s: CGSize) -> Group? { balls.last { !$0.dying && hypot(Double(p.x - s.width / 2) - $0.x, Double(p.y - s.height / 2) - $0.y) <= $0.r }?.g }
}
struct BallField: View {
    @ObservedObject var c: Care; let groups: [Group]; @State private var b = Balls(); @State private var hot: Group?
    /// In two lines as even as they can be. Japanese has no spaces: there a line may end after a particle
    static func halves(_ s: String) -> [String] { let c = Array(s), kana = { (x: Character) in ("ぁ"..."ゟ").contains(x) }; guard let k = c.indices.dropFirst().filter({ c[$0] == " " || kana(c[$0 - 1]) && !kana(c[$0]) }).min(by: { abs($0 * 2 - c.count) < abs($1 * 2 - c.count) }) else { return [s] }; return [String(c[..<k]), String(c[k...]).trimmingCharacters(in: .whitespaces)] }
    private var list: [(Group, UInt64)] { groups.compactMap { g in c.sums[g].flatMap { $0.bytes > 0 ? (g, $0.bytes) : nil } } }
    var body: some View {
        GeometryReader { g in let hi = Double(list.map(\.1).max() ?? 1), heat = Heat(lo: max(1, hi / 400), hi: max(2, hi)), looking = c.busy[c.page, default: 0] > 0
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !c.seen)) { t in
                Canvas(rendersAsynchronously: false) { x, s in let now = t.date.timeIntervalSinceReferenceDate; b.step(now, s, sucking: c.working != nil); let mid = CGPoint(x: s.width / 2, y: s.height / 2)
                    if looking || c.working != nil { for k in 0..<3 { let f = (now * 0.35 + Double(k) / 3).truncatingRemainder(dividingBy: 1), e = c.working != nil ? 1 - f : f, r = 30 + e * min(s.width, s.height) * 0.48; x.stroke(Path(ellipseIn: CGRect(x: mid.x - r, y: mid.y - r, width: r * 2, height: r * 2)), with: .color(Color(Heat.ramp[k * 2]).opacity((1 - e) * 0.45)), lineWidth: 1.5) } }
                    for q in b.balls { let bob = sin(now * 0.9 + q.x * 0.03) * min(3, q.r * 0.05), p = CGPoint(x: mid.x + q.x, y: mid.y + q.y + bob), col = heat.color(q.bytes), r = q.r * (hot == q.g ? 1.04 : 1), box = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                        x.fill(Path(ellipseIn: CGRect(x: p.x - r * 1.35, y: p.y - r * 1.35, width: r * 2.7, height: r * 2.7)), with: .radialGradient(Gradient(colors: [Color(col).opacity(0.26), .clear]), center: p, startRadius: r * 0.8, endRadius: r * 1.35))
                        x.fill(box, with: .radialGradient(Gradient(stops: [.init(color: Color(col + (SIMD3(1, 1, 1) - col) * 0.55), location: 0), .init(color: Color(col), location: 0.42), .init(color: Color(col * 0.34), location: 1)]), center: CGPoint(x: p.x - r * 0.34, y: p.y - r * 0.40), startRadius: 0, endRadius: r * 1.55))
                        if r > 30 { let title = q.g.title, y = x, wide = { (s: String, f: Double) in y.resolve(Text(s).font(.system(size: f, weight: .semibold))).measure(in: CGSize(width: 900, height: 90)).width }, f = min(17, max(9.5, r * 0.17)), rows = r <= 46 ? [] : wide(title, f) > r * 1.6 ? Self.halves(title) : [title], fs = f * min(1, r * 1.8 / max(1, rows.map { wide($0, f) }.max() ?? 1)); if r > 46 { x.draw(Text(Image(systemName: q.g.icon)).font(.system(size: fs * 1.35, weight: .semibold)).foregroundColor(.white), at: CGPoint(x: p.x, y: p.y - fs * (rows.count > 1 ? 2.3 : 1.9))) }
                            let name = { (s: String) in y.resolve(Text(s).font(.system(size: fs, weight: .semibold)).foregroundColor(.white)) }, one = name(title).measure(in: CGSize(width: 900, height: 90)), sz = CGSize(width: 0, height: one.height * Double(rows.count)); var sh = x; sh.addFilter(.shadow(color: .black.opacity(0.55), radius: 3)); if r > 46 { for (k, s) in rows.enumerated() { sh.draw(name(s), at: CGPoint(x: p.x, y: p.y + (Double(k) - Double(rows.count - 1) / 2) * one.height)) } }
                            sh.draw(Text(formatBytes(q.bytes)).font(.system(size: fs * 1.15, weight: .bold).monospacedDigit()).foregroundColor(.white), at: CGPoint(x: p.x, y: r > 46 ? p.y + sz.height / 2 + fs * 0.95 : p.y)) } } }
            }.contentShape(Rectangle()).onTapGesture { p in if let k = b.at(p, g.size) { withAnimation(.easeInOut(duration: 0.25)) { c.open = k } } }.onContinuousHover { h in if case .active(let p) = h { hot = b.at(p, g.size) } else { hot = nil } }.help(hot.map { "\($0.title): \($0.about)" } ?? "")
                .onAppear { b.set(list, in: g.size) }.onChange(of: c.sums) { b.set(list, in: g.size) }.onChange(of: g.size) { b.set(list, in: g.size) }
        }.accessibilityHidden(true)
    }
}
