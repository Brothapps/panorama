import SwiftUI

extension View {
    /// Plain dark surface. Live glass would make the system re-blur the moving map on every frame.
    func glass(_ r: CGFloat = 18) -> some View {
        self.background(Color(red: 0.055, green: 0.065, blue: 0.10).opacity(0.90), in: RoundedRectangle(cornerRadius: r, style: .continuous)).overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(.white.opacity(0.10)).allowsHitTesting(false)).modifier(Surface(name: nil))
    }
    /// Names a control so the self-test can click on it with the mouse.
    func spot(_ n: String) -> some View { modifier(Surface(name: n)) }
}

/// Where the panels are, in the window's own points from the top left.
@MainActor final class Surfaces {
    static let shared = Surfaces(); private(set) var panels: [UUID: CGRect] = [:], spots: [String: CGRect] = [:]; private var owner: [String: UUID] = [:]
    func set(_ id: UUID, _ n: String?, _ r: CGRect) { if let n { spots[n] = r; owner[n] = id } else { panels[id] = r } }
    func drop(_ id: UUID, _ n: String?) { if let n { if owner[n] == id { spots[n] = nil } } else { panels[id] = nil } }
    func covers(_ p: CGPoint) -> Bool { panels.values.contains { $0.contains(p) } }
}
struct Surface: ViewModifier {
    let name: String?; @State private var id = UUID()
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Surfaces.shared.set(id, name, $0) }.onDisappear { Surfaces.shared.drop(id, name) }
    }
}

struct RootUI: View {
    @ObservedObject var m: AppModel
    var body: some View {
        ZStack {
            if m.caring { CareRoot(m: m, c: m.care).transition(.opacity) } else { switch m.phase {
            case .welcome: Welcome(m: m).transition(.opacity.combined(with: .scale(scale: 0.98)))
            case .scanning, .building: Progress(m: m).transition(.opacity)
            case .galaxy: if !m.uiHidden { Hud(m: m, a: m.ask).transition(.opacity) }
            } }
            if let t = m.toast {
                VStack { Spacer(); HStack(spacing: 12) { Text(t); if m.toastAccess { Button("Obre Configuració") { AppModel.openPrivacy() }.buttonStyle(.link) } }
                    .font(.system(size: 13, weight: .medium)).padding(.horizontal, 18).padding(.vertical, 11).glass(20).padding(.bottom, 62) }.transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.35), value: m.phase).animation(.easeInOut(duration: 0.35), value: m.caring).animation(.easeInOut(duration: 0.25), value: m.uiHidden)
        .preferredColorScheme(.dark).tint(Color(red: 1, green: 0.80, blue: 0.50))
    }
}

struct Progress: View {
    @ObservedObject var m: AppModel
    var body: some View {
        VStack { Spacer()
            VStack(alignment: .leading, spacing: 12) {
                HStack { Text(m.phase == .building ? L("Dibuixant el mapa…") : L("Escanejant")).font(.system(size: 15, weight: .semibold)); Spacer(); Text(formatBytes(m.scanBytes)).font(.system(size: 13).monospacedDigit()).foregroundStyle(.white.opacity(0.7)) }
                if m.phase == .building { ProgressView().progressViewStyle(.linear) } else { ProgressView(value: min(1, m.scanFraction)) }
                Text(m.phase == .building ? " " : m.scanPath).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1).truncationMode(.middle)
                HStack { Text("\(formatCount(m.scanDirs)) carpetes · \(formatCount(m.scanFiles)) fitxers").font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.75)); Spacer()
                    if m.phase == .scanning { Button("Cancel·la") { m.cancelScan() }.spot("cancel").keyboardShortcut(.cancelAction) } }
            }.padding(22).frame(width: 520).glass(22).padding(.bottom, 70)
        }
    }
}

extension Color { init(_ p: SIMD3<Float>) { self.init(red: Double(p.x), green: Double(p.y), blue: Double(p.z)) } }

/// Three things only: where you are, what takes up the most space, and what to do with it.
struct Hud: View {
    @ObservedObject var m: AppModel; @ObservedObject var a: Ask
    var body: some View {
        ZStack(alignment: .topLeading) {
            if !m.flying {
                Trail(m: m).padding(.top, 38).padding(.leading, 16).padding(.trailing, AppModel.panel + 8 + (a.open ? AskPanel.wide : 0)).transition(.opacity)
                HStack { Rail(m: m).padding(.leading, 14); Spacer() }.frame(maxHeight: .infinity).padding(.top, 44).transition(.move(edge: .leading).combined(with: .opacity))
                HStack { Spacer(); Ranking(m: m).frame(width: AppModel.panel - 24).padding(12) }.transition(.move(edge: .trailing).combined(with: .opacity))
                if a.open { HStack { Spacer(); AskPanel(m: m, a: a).padding(.vertical, 12).padding(.trailing, AppModel.panel - 4) }.transition(.move(edge: .trailing).combined(with: .opacity)) }
            }
            if m.flying, let i = m.inside, !i.list.isEmpty { HStack { Spacer(); Within(m: m, i: i) }.padding(12).id(i.name).transition(.move(edge: .trailing).combined(with: .opacity)) }
            if m.flying, let i = m.inside { VStack(spacing: 3) { Text(i.name).font(.system(size: 17, weight: .semibold)).lineLimit(1).truncationMode(.middle); Text(i.file ? L("\(formatBytes(i.size)) · la galàxia són els seus bytes, del centre a la vora") : i.count == 1 ? L("\(formatBytes(i.size)) · 1 element · surt travessant la paret") : L("\(formatBytes(i.size)) · \(formatCount(i.count)) elements · surt travessant la paret")).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.75)) }.padding(.horizontal, 20).padding(.vertical, 10).frame(maxWidth: 560).glass(20).padding(.top, 36).frame(maxWidth: .infinity).id(i.name).transition(.opacity) }
            VStack { Spacer(); ZStack { if m.flying { HStack { LandButton(m: m); Spacer() }; Hint() } else if !a.open { Legend(m: m) } }.frame(maxWidth: .infinity).padding(.leading, m.flying ? 0 : Rail.wide).padding(.trailing, m.flying ? 0 : AppModel.panel).padding(16) }
        }.animation(.spring(response: 0.3, dampingFraction: 0.9), value: m.selected).animation(.spring(response: 0.3, dampingFraction: 0.9), value: m.marks.isEmpty).animation(.spring(response: 0.3, dampingFraction: 0.9), value: a.open).animation(.easeInOut(duration: 0.4), value: m.flying).animation(.easeInOut(duration: 0.5), value: m.inside)
    }
}

/// What is inside the bubble the bird is in. A row sends the bird there.
struct Within: View {
    @ObservedObject var m: AppModel; let i: AppModel.Inside
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Dins de \(i.name)").font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle).padding(.bottom, 6)
            MarkAll(m: m, list: i.list).padding(.bottom, 4)
            ScrollView { LazyVStack(spacing: 1) { ForEach(i.list, id: \.self) { n in row(n) }
                if i.more > 0 { Text(i.more == 1 ? L("I 1 més petit") : L("I \(formatCount(i.more)) més petits")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).padding(.vertical, 8) } } }.scrollIndicators(.never)
            if !m.marks.isEmpty { MarkBar(m: m).padding(.top, 10) }
        }.padding(14).frame(width: 316).frame(maxHeight: CGFloat(i.list.count) * 43 + 98 + (i.more > 0 ? 32 : 0) + (m.marks.isEmpty ? 0 : 84), alignment: .top).glass(22).frame(maxHeight: .infinity, alignment: .top)
    }
    @ViewBuilder private func row(_ n: Int) -> some View {
        if let t = m.tree, n < t.count, let most = i.list.first.map({ Double(max(1, t.size[$0])) }) {
            let dir = t.isDir(n), share = Double(t.size[n]) / most
            HStack(spacing: 2) { MarkOne(m: m, n: n, name: t.name(n)); Button { m.view?.dive.target = n; m.view?.window?.makeFirstResponder(m.view) } label: { HStack(spacing: 10) {
                ZStack { Bead(color: m.view?.renderer.stage?.body(n)?.color ?? Heat.ramp[0], share: share, box: 30); if dir && share > 0.25 { Image(systemName: "folder.fill").font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.9)) } }
                VStack(alignment: .leading, spacing: 2) { HStack(spacing: 8) { Text(t.name(n)).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle); Spacer(minLength: 6); Text(formatBytes(t.size[n])).font(.system(size: 12.5, weight: .semibold).monospacedDigit()).fixedSize() }; Owner(tag: t.projects.tag(n)) }
            } }.buttonStyle(MenuRow()).spot("in\(n)") }.onHover { m.view?.renderer.spotlight = $0 ? n : (m.view?.renderer.spotlight == n ? nil : m.view?.renderer.spotlight) }.help(t.path(n)).contextMenu { ItemMenu(m: m, n: n) }
        }
    }
}

/// The colour scale, with the real sizes at both ends and in the middle.
struct Legend: View {
    @ObservedObject var m: AppModel
    var body: some View {
        if !m.top.isEmpty, let h = m.view?.renderer.stage?.heat, h.hi > h.lo * 1.02 {
            let at = { (k: Double) in UInt64(h.lo * pow(h.hi / h.lo, k)) }
            VStack(spacing: 5) {
                Capsule().fill(LinearGradient(colors: (0...20).map { Color(h.color(at(Double($0) / 20))) }, startPoint: .leading, endPoint: .trailing)).frame(height: 8)
                ZStack { HStack { Text(formatBytes(at(0))); Spacer(); Text(formatBytes(at(1))) }; Text(formatBytes(at(0.5))) }.font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.80))
            }.frame(width: 320).accessibilityLabel("Color segons la mida: blau els més petits, vermell els més grans").help("El color diu la mida: blau els més petits, vermell els més grans")
        }
    }
}

struct Trail: View {
    @ObservedObject var m: AppModel
    var body: some View {
        HStack(spacing: 10) {
            Button { m.canGoBack ? m.back() : m.goHome() } label: { HStack(spacing: 6) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold)); Text("Enrere").font(.system(size: 13, weight: .semibold)) }.padding(.horizontal, 14).frame(height: 34).contentShape(Capsule()) }
                .buttonStyle(.plain).glass(17).help(m.canGoBack ? L("Torna a la carpeta anterior (Esc)") : L("Torna a la pantalla d'inici")).spot("back")
            if let t = m.tree {
                let all = m.trail, shown = all.count > 5 ? [all[0], -1] + all.suffix(3) : all, names = shown.map { $0 < 0 ? "" : $0 == 0 && t.rootPath == "/" ? L("Tot el disc") : t.title($0) }
                HStack(spacing: 2) { ForEach(Array(shown.enumerated()), id: \.offset) { i, n in
                    if i > 0 { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.35)) }
                    if n < 0 { Text("…").foregroundStyle(.white.opacity(0.5)).padding(.horizontal, 5) }
                    else { Button { m.enter(n) } label: { Text(names[i]).lineLimit(1).truncationMode(.middle).font(.system(size: 13, weight: i == shown.count - 1 ? .semibold : .regular)).foregroundStyle(.white.opacity(i == shown.count - 1 ? 1 : 0.65)).padding(.horizontal, 7).frame(height: 34).contentShape(Rectangle()) }.buttonStyle(.plain).contextMenu { ItemMenu(m: m, n: n) }.spot("trail\(n)") }
                } }.padding(.horizontal, 7).glass(17)
            }
        }
    }
}

struct Ranking: View {
    @ObservedObject var m: AppModel; @FocusState var typing: Bool
    var body: some View {
        if let t = m.tree {
            let list = m.query.isEmpty ? m.top : m.results, most = Double(max(1, list.map { t.size[$0] }.max() ?? 1))
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(m.here == 0 && t.rootPath == "/" ? L("Tot el disc") : t.title(m.here)).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle).foregroundStyle(.white.opacity(0.75))
                }
                Text(formatBytes(t.size[m.here])).font(.system(size: 32, weight: .semibold).monospacedDigit()).tracking(-0.6).padding(.bottom, 12).id(m.sizeTick)
                HStack(spacing: 8) { Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)); TextField("Cerca", text: $m.query).spot("search").textFieldStyle(.plain).font(.system(size: 13)).focused($typing).onSubmit { if let r = m.results.first { m.pick(r) } }.onExitCommand { m.query = ""; m.view?.window?.makeFirstResponder(m.view) }
                    if !m.query.isEmpty { Button { m.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.5)) }.buttonStyle(.plain).accessibilityLabel("Esborra la cerca") } }
                    .padding(.horizontal, 10).frame(height: 32).background(.white.opacity(0.08), in: Capsule()).padding(.bottom, 8)
                if m.query.isEmpty { MapTabs(m: m).spot("tabs").padding(.bottom, 8) }
                if !list.isEmpty { MarkAll(m: m, list: list).padding(.leading, 2).padding(.bottom, 4) }
                ScrollViewReader { sv in ScrollView { LazyVStack(spacing: 1) { ForEach(list, id: \.self) { n in Line(m: m, n: n, most: most).id(n) } } }.scrollIndicators(.never).onChange(of: m.selected) { if let n = m.selected { withAnimation { sv.scrollTo(n) } } } }
                if !m.marks.isEmpty { MarkBar(m: m).padding(.top, 12).transition(.move(edge: .bottom).combined(with: .opacity)) }
                else if let n = m.selected { Card(m: m, n: n).padding(.top, 12).transition(.move(edge: .bottom).combined(with: .opacity)) }
                if list.isEmpty { Text(m.query.isEmpty ? L("Aquí no hi ha res que ocupi espai.") : L("Cap resultat")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)) }
            }.padding(16).frame(maxHeight: .infinity, alignment: .top).glass(22)
                .onChange(of: m.query) { m.runSearch() }.onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in typing = true }
        }
    }
    struct Line: View {
        // Rows ask the model for the map and never keep it: SwiftUI holds on to them after the window closes
        @ObservedObject var m: AppModel; let n: Int, most: Double
        var body: some View { if let t = m.tree, n < t.count { row(t) } }
        private func row(_ t: FileTree) -> some View {
            let share = Double(t.size[n]) / most, dir = t.isDir(n), on = m.selected == n, hot = m.hovered == n
            return HStack(spacing: 2) { MarkOne(m: m, n: n, name: t.nick(n)); Button { m.pick(n) } label: {
                HStack(spacing: 11) {
                    ZStack { Bead(color: m.view?.renderer.stage?.heat.color(t.size[n]) ?? Heat.ramp[0], share: share, box: 36); if dir && share > 0.2 { Image(systemName: "folder.fill").font(.system(size: 11)).foregroundStyle(.white.opacity(0.9)) } }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) { Text(t.nick(n)).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle); Spacer(minLength: 6); Text(formatBytes(t.size[n])).font(.system(size: 12.5, weight: .semibold).monospacedDigit()).fixedSize() }
                        Owner(tag: t.projects.tag(n))
                    }
                }.padding(.leading, 4).padding(.trailing, 10).padding(.vertical, 5).background(.white.opacity(on ? 0.18 : hot ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 23, style: .continuous)).contentShape(Rectangle())
            }.buttonStyle(.plain).spot("row\(n)") }.onHover { m.view?.renderer.spotlight = $0 ? n : (m.view?.renderer.spotlight == n ? nil : m.view?.renderer.spotlight) }.help(t.path(n)).contextMenu { ItemMenu(m: m, n: n) }
        }
    }
}

/// The project in gold; when a file belongs to none, the app or tool behind it in grey.
struct Owner: View {
    let tag: Projects.Tag
    var body: some View { Text(tag.project ? L("Projecte: \(tag.name)") : tag.name).font(.system(size: 11.5, weight: tag.project ? .semibold : .regular)).foregroundStyle(tag.project ? AnyShapeStyle(.tint) : AnyShapeStyle(.white.opacity(0.60))).lineLimit(1).truncationMode(.middle) }
}

struct Card: View {
    @ObservedObject var m: AppModel; let n: Int
    var body: some View { if let t = m.tree, n < t.count { card(t) } }
    private func card(_ t: FileTree) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Divider().opacity(0.5).padding(.bottom, 9)
            Text(formatBytes(t.size[n])).font(.system(size: 24, weight: .semibold).monospacedDigit()).tracking(-0.4)
            Text(t.title(n)).font(.system(size: 12.5, weight: .medium)).lineLimit(2).truncationMode(.middle)
            Owner(tag: t.projects.tag(n)).padding(.vertical, 2)
            Text((t.path(n) as NSString).deletingLastPathComponent).font(.system(size: 11)).foregroundStyle(.white.opacity(0.58)).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            HStack(spacing: 6) { OrbButton(icon: "eye.fill", tint: 1, title: L("Mira'l"), size: 38) { m.quickLook() }.spot("look"); OrbButton(icon: "folder.fill", tint: 3, title: "Finder", size: 38) { m.reveal() }; OrbButton(icon: "questionmark.bubble.fill", tint: 2, title: L("Pregunta"), size: 38) { m.askAbout() }.help(L("Pregunta a la IA")).spot("ask"); OrbButton(icon: "trash.fill", tint: 5, title: L("Esborra"), size: 38) { m.trash() }.spot("trash") }.padding(.top, 9)
        }
    }
}
struct LandButton: View {
    @ObservedObject var m: AppModel
    var body: some View {
        Button { if let v = m.view { v.land(); v.window?.makeFirstResponder(v) } } label: { HStack(spacing: 7) { Image(systemName: "arrow.down.to.line").font(.system(size: 14)); Text("Aterra").font(.system(size: 13, weight: .semibold)) }.padding(.horizontal, 16).frame(height: 38).contentShape(Capsule()) }
            .buttonStyle(.plain).glass(19).help("Torna al mapa (Espai)").spot("fly")
    }
}
/// What the balls are: single files, or whole folders.
struct MapTabs: View {
    @ObservedObject var m: AppModel
    var body: some View { HStack(spacing: 0) { tab(L("Fitxers més grans"), false); tab(L("Carpetes"), true) }.padding(3).background(.white.opacity(0.07), in: Capsule()) }
    private func tab(_ s: String, _ f: Bool) -> some View { Button { m.setFolders(f) } label: { Text(s).font(.system(size: 12.5, weight: m.folders == f ? .semibold : .medium)).foregroundStyle(.white.opacity(m.folders == f ? 1 : 0.65)).frame(maxWidth: .infinity).frame(height: 28).background(.white.opacity(m.folders == f ? 0.17 : 0), in: Capsule()).contentShape(Capsule()) }.buttonStyle(.plain).accessibilityAddTraits(m.folders == f ? .isSelected : []) }
}
struct Hint: View { var body: some View { Text("Vola cap a una bombolla o clica-la per entrar-hi   ·   W S velocitat   ·   Maj bat les ales   ·   Espai aterra").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.85)).padding(.horizontal, 16).frame(height: 38).glass(19) } }
