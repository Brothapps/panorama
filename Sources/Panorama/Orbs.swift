import SwiftUI
import simd

/// The menus are made of what the map is made of: a sphere lit from the top left, in one of the colours of the map.
struct Sphere: View {
    let color: SIMD3<Float>; var glow = 0.30
    var body: some View {
        GeometryReader { g in let r = min(g.size.width, g.size.height) / 2
            ZStack {
                Circle().fill(RadialGradient(colors: [Color(color).opacity(glow), .clear], center: .center, startRadius: r * 0.86, endRadius: r * 1.34)).frame(width: r * 2.7, height: r * 2.7)
                Circle().fill(RadialGradient(stops: [.init(color: Color(simd_mix(color, SIMD3(1, 1, 1), SIMD3(repeating: 0.34)) * 0.94), location: 0), .init(color: Color(color * 0.84), location: 0.45), .init(color: Color(color * 0.46), location: 1)], center: UnitPoint(x: 0.34, y: 0.27), startRadius: 0, endRadius: r * 1.62)).frame(width: r * 2, height: r * 2)
            }.frame(width: g.size.width, height: g.size.height)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
/// Grows a little under the pointer, gives way under the finger.
struct OrbStyle: ButtonStyle {
    struct B: View { let c: ButtonStyleConfiguration; @State var h = false; @Environment(\.isEnabled) var on; @Environment(\.accessibilityReduceMotion) var still
        var body: some View { c.label.brightness(h && on ? 0.07 : 0).scaleEffect(still ? 1 : c.isPressed ? 0.94 : h && on ? 1.05 : 1).animation(.spring(response: 0.28, dampingFraction: 0.62), value: h).animation(.spring(response: 0.2, dampingFraction: 0.7), value: c.isPressed).opacity(on ? 1 : 0.32).onHover { h = $0 } } }
    func makeBody(configuration c: Configuration) -> some View { B(c: c) }
}
/// A small sphere with its name under it: the buttons of the map and of the menu bar.
struct OrbButton: View {
    let icon: String, tint: Int, title: String; var size: CGFloat = 42; let act: () -> Void
    var body: some View {
        Button(action: act) { VStack(spacing: 6) {
            ZStack { Sphere(color: Heat.ramp[tint], glow: 0.22); Image(systemName: icon).font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(.white).shadow(color: .black.opacity(0.45), radius: 2) }.frame(width: size, height: size)
            Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.88)).lineLimit(1).fixedSize()
        }.frame(maxWidth: .infinity).contentShape(Rectangle()) }.buttonStyle(OrbStyle()).accessibilityLabel(title)
    }
}
/// The ball a file has on the map, at the scale of its list: the area says the size.
struct Bead: View {
    let color: SIMD3<Float>, share: Double; var box: CGFloat = 34
    var body: some View { Sphere(color: color, glow: 0.2).frame(width: max(5, box * min(1, max(0, share)).squareRoot()), height: max(5, box * min(1, max(0, share)).squareRoot())).frame(width: box, height: box) }
}

/// The start menu: a small map whose balls are the things you can do.
struct Welcome: View {
    @ObservedObject var m: AppModel; @State private var out = false; @Environment(\.accessibilityReduceMotion) private var still
    private struct Ball: Identifiable { let id: String, r: CGFloat, color: SIMD3<Float>, icon: String, title: String, sub: String, act: () -> Void }
    private var balls: [Ball] {
        let used = m.disk.map { L("\(formatBytes($0.total - $0.free)) ocupats") } ?? L("Tots els fitxers")
        var o = [Ball(id: "disk", r: 122, color: Heat.ramp[5], icon: "internaldrive.fill", title: L("Tot el disc"), sub: used) { m.startScan("/") },
                 Ball(id: "clean", r: 98, color: Heat.ramp[4], icon: "sparkles", title: L("Neteja el Mac"), sub: L("Mira què sobra")) { m.caring = true; m.care.enter(.clean) },
                 Ball(id: "home", r: 84, color: Heat.ramp[3], icon: "house.fill", title: L("La meva carpeta"), sub: L("Els teus fitxers")) { m.startScan(NSHomeDirectory()) },
                 Ball(id: "choose", r: 70, color: Heat.ramp[2], icon: "folder.fill", title: L("Tria…"), sub: L("Carpeta o disc")) { m.chooseFolder() }]
        for (k, h) in m.history.enumerated() { o.append(Ball(id: "recent\(k)", r: k == 0 ? 62 : 56, color: Heat.ramp[k == 0 ? 1 : 0], icon: "clock.fill", title: h.path == "/" ? L("Tot el disc") : (h.path as NSString).lastPathComponent, sub: formatBytes(h.bytes)) { m.open(h) }) }
        return o
    }
    /// Each ball goes against two others, as near the middle as it fits; wide rather than tall, like the window.
    private static func pack(_ r: [CGFloat]) -> [CGPoint] {
        var p: [CGPoint] = []; let gap: CGFloat = 9
        for (n, a) in r.enumerated() {
            if n == 0 { p.append(.zero); continue }; if n == 1 { p.append(CGPoint(x: r[0] + a + gap, y: 0)); continue }
            var best = CGPoint.zero, cost = CGFloat.infinity
            for i in 0..<n { for j in 0..<n where j != i {
                let A = r[i] + a + gap, B = r[j] + a + gap, dx = p[j].x - p[i].x, dy = p[j].y - p[i].y, d = hypot(dx, dy); guard d < A + B, d > 1 else { continue }
                let u = (A * A - B * B + d * d) / (2 * d), h = max(0, A * A - u * u).squareRoot(), q = CGPoint(x: p[i].x + (dx * u - dy * h) / d, y: p[i].y + (dy * u + dx * h) / d)
                guard (0..<n).allSatisfy({ hypot(q.x - p[$0].x, q.y - p[$0].y) >= r[$0] + a + gap - 0.5 }) else { continue }
                let c = hypot(q.x - 40, q.y * 1.7); if c < cost { cost = c; best = q }
            } }
            p.append(best)
        }
        return p
    }
    var body: some View {
        GeometryReader { g in
            let b = balls, p = Self.pack(b.map(\.r)), i = b.indices, x0 = i.map { p[$0].x - b[$0].r }.min()!, x1 = i.map { p[$0].x + b[$0].r }.max()!, y0 = i.map { p[$0].y - b[$0].r }.min()!, y1 = i.map { p[$0].y + b[$0].r }.max()!
            let room = g.size.height - 250, k = min(1.25, (g.size.width - 80) / (x1 - x0), room / (y1 - y0)), w = (x1 - x0) * k, h = (y1 - y0) * k
            VStack(spacing: 0) {
                Text(verbatim: "Panorama").font(.system(size: 46, weight: .semibold)).tracking(-1)
                Text("Com més ocupa un fitxer, més gran el veus.").font(.system(size: 15)).foregroundStyle(.white.opacity(0.72)).padding(.top, 6).padding(.bottom, 34)
                ZStack { ForEach(Array(b.enumerated()), id: \.element.id) { n, q in let at = CGPoint(x: (p[n].x - x0) * k, y: (p[n].y - y0) * k)
                    ball(q, q.r * k).position(out || still ? at : CGPoint(x: w / 2, y: h / 2)).scaleEffect(out || still ? 1 : 0.2).opacity(out ? 1 : 0).animation(.spring(response: 0.6, dampingFraction: 0.74).delay(Double(n) * 0.035), value: out)
                } }.frame(width: w, height: h)
                SwiftUI.Group { if let e = m.errorText { Text(e).foregroundStyle(Color(Heat.ramp[4])).multilineTextAlignment(.center) }
                    else if !m.history.isEmpty { Button("Oblida els mapes recents") { m.clearHistory() }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)) } }.font(.system(size: 12.5)).frame(maxWidth: 520).padding(.top, 26)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.modifier(Surface(name: nil)).onAppear { m.readDisk(); out = true }
    }
    private func ball(_ q: Ball, _ r: CGFloat) -> some View {
        let recent = q.id.hasPrefix("recent"), fs = max(11, min(20, r * 0.17))
        return Button(action: q.act) { ZStack {
            Sphere(color: q.color)
            VStack(spacing: r * 0.035) {
                Image(systemName: q.icon).font(.system(size: recent ? r * 0.24 : r * 0.30, weight: .semibold)).padding(.bottom, r * 0.03)
                Text(q.title).font(.system(size: fs, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(q.sub).font(.system(size: max(11, fs * 0.74), weight: .medium).monospacedDigit()).opacity(0.92).lineLimit(1)
            }.minimumScaleFactor(0.85).frame(width: r * 1.66).foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 3)
        }.frame(width: r * 2, height: r * 2).contentShape(Circle()) }.buttonStyle(OrbStyle()).spot(q.id).frame(width: r * 2, height: r * 2).accessibilityLabel(recent ? L("Mapa recent: \(q.title), \(q.sub)") : "\(q.title). \(q.sub)").help(recent ? L("Obre el mapa desat de \(q.title)") : q.title)
    }
}

/// Everything you can do with the map, down the left side.
struct Rail: View {
    @ObservedObject var m: AppModel; static let wide: CGFloat = 92
    var body: some View {
        VStack(spacing: 15) {
            OrbButton(icon: "bird.fill", tint: 2, title: L("Vola"), size: 54) { if let v = m.view { v.takeOff(); v.window?.makeFirstResponder(v) } }.spot("fly").help("Sobrevola el mapa com un ocell (Espai)")
            OrbButton(icon: "sparkles", tint: 4, title: L("Neteja"), size: 54) { m.caring = true }.spot("to-clean").help("Mira què sobra al Mac")
            OrbButton(icon: "arrow.clockwise", tint: 1, title: L("Actualitza"), size: 40) { m.refresh() }.spot("rail-again").help("Torna a escanejar")
            OrbButton(icon: "folder.fill", tint: 3, title: L("Tria…"), size: 40) { m.chooseFolder() }.spot("rail-choose").help("Obre una altra carpeta")
            OrbButton(icon: "circle.hexagongrid.fill", tint: 0, title: L("Inici"), size: 40) { m.goHome() }.spot("rail-home").help("Pantalla d'inici")
        }.padding(.vertical, 16).frame(width: Self.wide - 14).glass(26)
    }
}

/// The disk as one ball that fills up, bluer when there is room and redder when there is not.
struct DiskBall: View {
    let used: Double
    var body: some View { let c = Heat.at(used)
        ZStack {
            Sphere(color: c, glow: 0.3); Sphere(color: c * 0.30, glow: 0)
            GeometryReader { g in let y = g.size.height * (1 - used), a = g.size.height * 0.035
                Sphere(color: c, glow: 0).mask { Path { p in p.move(to: CGPoint(x: -40, y: y)); p.addLine(to: CGPoint(x: 0, y: y)); p.addCurve(to: CGPoint(x: g.size.width, y: y), control1: CGPoint(x: g.size.width * 0.33, y: y - a * 3), control2: CGPoint(x: g.size.width * 0.66, y: y + a * 3)); p.addLine(to: CGPoint(x: g.size.width + 40, y: y)); p.addLine(to: CGPoint(x: g.size.width + 40, y: g.size.height + 40)); p.addLine(to: CGPoint(x: -40, y: g.size.height + 40)) } } }
            Circle().strokeBorder(.white.opacity(0.14))
            VStack(spacing: 0) { Text(percent(Int(used * 100))).font(.system(size: 21, weight: .bold).monospacedDigit()); Text("ple").font(.system(size: 12, weight: .medium)) }.foregroundStyle(.white).shadow(color: .black.opacity(0.55), radius: 3)
        }.accessibilityElement().accessibilityLabel("Disc ple al \(Int(used * 100)) per cent")
    }
}
