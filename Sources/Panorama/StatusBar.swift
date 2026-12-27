import AppKit
import SwiftUI

/// The self-tests click on it, and a click would take the keyboard from the app somebody is typing in.
final class BarPanel: NSPanel { override var canBecomeKey: Bool { !quiet }; override func cancelOperation(_ s: Any?) { orderOut(nil) } }
final class BarHost<V: View>: NSHostingView<V> { override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true } }

/// The icon in the Mac's menu bar: the state at a glance and every option, without opening the window.
/// Its panel never needs Panorama to be the active app, so it works from inside any other one.
@MainActor final class StatusBar: NSObject {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let panel = BarPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 400), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let m: AppModel; private var timer: Timer?, outside: Any?
    init(_ m: AppModel, showWindow: @escaping () -> Void) {
        self.m = m; super.init()
        item.button?.image = Self.icon(); item.button?.imagePosition = .imageLeading; item.button?.target = self; item.button?.action = #selector(toggle); item.button?.toolTip = "Panorama"; item.button?.setAccessibilityLabel("Panorama")
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium); item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        panel.level = .popUpMenu; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let h = BarHost(rootView: StatusPanel(m: m, close: { [weak self] in self?.close() }, window: { [weak self] in self?.close(); showWindow() }, resized: { [weak self] in self?.place($0) })); h.sizingOptions = [.intrinsicContentSize]; panel.contentView = h
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.title() } }; timer?.tolerance = 0.2
    }
    /// When the disk is almost full, what is left shows next to the icon. Looked at every ten minutes.
    private var low = "", looked = Date.distantPast
    private func look() { guard -looked.timeIntervalSinceNow > 600 else { return }; looked = Date(); m.readDisk(); low = m.disk.map { $0.free < 10_000_000_000 ? " " + formatBytes($0.free) : "" } ?? "" }
    /// While scanning, the progress shows next to the icon.
    private func title() { look(); let s = m.phase == .scanning ? " " + percent(Int(min(1, m.scanFraction) * 100)) : low; if item.button?.title != s { item.button?.title = s } }
    @objc func toggle() {
        if panel.isVisible { close(); return }
        m.care.watch(true, "bar"); m.readDisk(); panel.contentView?.layoutSubtreeIfNeeded(); place(panel.contentView?.fittingSize ?? .zero); if quiet { panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 2); panel.orderBack(nil) } else { panel.makeKeyAndOrderFront(nil) }; item.button?.highlight(true)
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { if let s = self { s.pinned ? s.outsideClicks += 1 : s.close() } } }
    }
    /// For the self-test: stay open even if somebody is clicking elsewhere meanwhile, and count it.
    var pinned = false, outsideClicks = 0
    func close() { m.care.watch(false, "bar"); panel.orderOut(nil); item.button?.highlight(false); if let o = outside { NSEvent.removeMonitor(o); outside = nil } }
    /// Hangs under the icon, inside the screen.
    private func place(_ s: CGSize) {
        guard s.width > 1, let b = item.button, let w = b.window, let sc = (w.screen ?? NSScreen.main)?.visibleFrame else { return }
        let r = w.convertToScreen(b.convert(b.bounds, to: nil)); panel.setFrame(NSRect(x: min(sc.maxX - s.width - 8, max(sc.minX + 8, r.midX - s.width / 2)), y: min(r.minY, sc.maxY) - s.height - 6, width: s.width, height: s.height), display: true); panel.invalidateShadow()
    }
    /// Three spheres in the colours of the map: the big one red, then yellow and blue.
    static func icon() -> NSImage {
        let i = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            for (x, y, r, k) in [(7.6, 9.6, 6.6, 5), (16.0, 5.6, 3.6, 3), (15.2, 13.6, 2.7, 0)] as [(CGFloat, CGFloat, CGFloat, Int)] {
                let c = Heat.ramp[k], base = NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
                NSGradient(starting: base.blended(withFraction: 0.35, of: .white)!, ending: base)!.draw(in: NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), relativeCenterPosition: NSPoint(x: -0.4, y: 0.5))
            }
            return true
        }
        i.isTemplate = false; return i
    }
}

struct StatusPanel: View {
    @ObservedObject private var updates = Updates.shared
    @ObservedObject var m: AppModel; let close: () -> Void, window: () -> Void, resized: (CGSize) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            disk
            Signs(c: m.care)
            if m.phase == .scanning || m.phase == .building { scanning }
            else if m.phase == .galaxy, !m.leaders.isEmpty { biggest.padding(.horizontal, -8) }
            if let e = m.errorText { Text(e).font(.system(size: 12)).foregroundStyle(Color(Heat.ramp[4])).fixedSize(horizontal: false, vertical: true) }
            options
        }.padding(16).frame(width: 340).fixedSize(horizontal: false, vertical: true).preferredColorScheme(.dark).tint(Color(red: 1, green: 0.80, blue: 0.50))
            .background(Color(red: 0.055, green: 0.065, blue: 0.10), in: RoundedRectangle(cornerRadius: 24, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.14)).allowsHitTesting(false))
            .onGeometryChange(for: CGSize.self) { $0.size } action: { resized($0) }
    }
    private func map() { m.caring = false; window() }
    /// How full the disk is; the bar goes from blue to red as it fills up.
    @ViewBuilder private var disk: some View {
        if let d = m.disk {
            let used = Double(d.total - d.free) / Double(max(1, d.total))
            HStack(spacing: 18) {
                DiskBall(used: used).frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: 3) { Text(formatBytes(d.free)).font(.system(size: 28, weight: .semibold).monospacedDigit()).tracking(-0.5); Text("lliures de \(formatBytes(d.total))").font(.system(size: 13)).foregroundStyle(.secondary) }; Spacer(minLength: 0)
            }.padding(.leading, 4).padding(.top, 2)
        }
    }
    private var scanning: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack { Text(m.phase == .building ? L("Dibuixant el mapa…") : L("Escanejant")).font(.system(size: 13, weight: .semibold)); Spacer(); Text(formatBytes(m.scanBytes)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary) }
            if m.phase == .building { ProgressView().progressViewStyle(.linear) } else { GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.12)); Capsule().fill(LinearGradient(colors: Heat.ramp.map { Color($0) }, startPoint: .leading, endPoint: .trailing)).frame(width: g.size.width).mask(alignment: .leading) { Capsule().frame(width: max(8, g.size.width * min(1, m.scanFraction))) } } }.frame(height: 8) }
            HStack { Text("\(formatCount(m.scanFiles)) fitxers").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary); Spacer(); if m.phase == .scanning { Button("Cancel·la") { m.cancelScan() }.controlSize(.small) } }
        }
    }
    private var biggest: some View {
        let hi = m.leaders.first?.size ?? 1
        return VStack(alignment: .leading, spacing: 2) {
            Text("El que més ocupa · \(m.leaderRoot)").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.bottom, 4).lineLimit(1)
            ForEach(Array(m.leaders.enumerated()), id: \.element.id) { i, l in
                Button { self.map(); m.whenReady { m.show(l.id) } } label: {
                    HStack(spacing: 10) { Bead(color: l.color, share: Double(l.size) / Double(max(1, hi)), box: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack { Text(l.name).lineLimit(1).truncationMode(.middle); Spacer(minLength: 8); Text(formatBytes(l.size)).fontWeight(.semibold).monospacedDigit().fixedSize() }.font(.system(size: 12.5))
                            Owner(tag: l.tag)
                        } }
                }.buttonStyle(MenuRow()).spot("bar-leader\(i)")
            }
        }
    }
    private var options: some View {
        let busy = m.phase == .scanning || m.phase == .building, map = m.phase == .galaxy
        return VStack(alignment: .leading, spacing: 1) {
            Button { window(); m.caring = true; m.care.enter(.clean) } label: { HStack(spacing: 12) {
                ZStack { Sphere(color: Heat.ramp[4]); Image(systemName: "sparkles").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).shadow(color: .black.opacity(0.4), radius: 2) }.frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) { Text("Neteja el Mac").font(.system(size: 14.5, weight: .semibold)); Text("Mira què sobra").font(.system(size: 12)).foregroundStyle(.secondary) }; Spacer(minLength: 0)
            }.padding(.vertical, 4) }.buttonStyle(MenuRow()).spot("bar-clean").padding(.bottom, 12)
            HStack(spacing: 6) {
                tile("internaldrive.fill", 5, L("Disc"), busy) { m.startScan("/") }.spot("bar-disk")
                tile("house.fill", 4, L("Personal"), busy) { m.startScan(NSHomeDirectory()) }.spot("bar-home")
                tile("folder.fill", 3, L("Tria…"), busy) { window(); m.chooseFolder() }.spot("bar-choose")
                tile("arrow.clockwise", 2, L("Actualitza"), busy || !map) { m.refresh() }.spot("bar-again")
            }.padding(.horizontal, 8)
            HStack(spacing: 6) {
                tile("chart.bar.fill", 5, L("Fitxers"), !map) { self.map(); m.setFolders(false) }.spot("bar-files")
                tile("square.grid.2x2.fill", 1, L("Carpetes"), !map) { self.map(); m.setFolders(true) }.spot("bar-folders")
                tile("magnifyingglass", 0, L("Cerca"), !map) { self.map(); m.uiHidden = false; m.whenReady { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { NotificationCenter.default.post(name: .focusSearch, object: nil) } } }.spot("bar-search")
                tile("bird.fill", 2, L("Vola"), !map) { self.map(); m.whenReady { m.view?.takeOff() } }.spot("bar-fly")
            }.padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 12)
            opt("macwindow", 0, L("Obre Panorama")) { window() }.spot("bar-open")
            if !busy && !m.history.isEmpty {
                Text("Recents").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 2)
                ForEach(m.history.prefix(3)) { h in opt("clock.fill", 1, h.path == "/" ? L("Tot el disc") : (h.path as NSString).lastPathComponent, note: formatBytes(h.bytes)) { window(); m.open(h) } }
            }
            Divider().padding(.horizontal, 8).padding(.vertical, 6)
            opt("trash.fill", 4, L("Obre la Paperera")) { close(); NSWorkspace.shared.open(FileManager.default.urls(for: .trashDirectory, in: .userDomainMask)[0]) }
            opt("lock.fill", 3, L("Permisos d'accés al disc")) { close(); AppModel.openPrivacy() }
            if let v = updates.version { opt("arrow.down.circle.fill", 2, L("Baixa la versió \(v)")) { close(); updates.download() } }
            opt("globe", 1, L("Idioma")) { LanguageMenu.shared.popUp(); close() }.spot("bar-language")
            opt("chevron.left.forwardslash.chevron.right", 0, L("Codi a GitHub")) { close(); Links.shared.openCode() }
            if Links.coffee != nil { opt("cup.and.saucer.fill", 4, L("Convida'ns a un cafè")) { close(); Links.shared.openCoffee() } }
            opt("power", 5, L("Surt de Panorama")) { NSApp.terminate(nil) }
        }.padding(.horizontal, -8)
    }
    private func tile(_ i: String, _ c: Int, _ s: String, _ off: Bool, _ a: @escaping () -> Void) -> some View {
        OrbButton(icon: i, tint: c, title: s, size: 40, act: a).disabled(off)
    }
    private func opt(_ i: String, _ c: Int, _ s: String, _ off: Bool = false, note: String = "", _ a: @escaping () -> Void) -> some View {
        Button(action: a) { HStack(spacing: 10) {
            Image(systemName: i).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white).frame(width: 25, height: 25).background(Sphere(color: Heat.ramp[c], glow: 0))
            Text(s).font(.system(size: 13)).lineLimit(1).truncationMode(.middle); Spacer(minLength: 6); Text(note).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
        } }.buttonStyle(MenuRow()).disabled(off).opacity(off ? 0.4 : 1)
    }
}
struct MenuRow: ButtonStyle {
    struct B: View { let c: ButtonStyleConfiguration; @State var h = false
        var body: some View { c.label.padding(.horizontal, 8).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(c.isPressed ? 0.18 : h ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle()).onHover { h = $0 } } }
    func makeBody(configuration c: Configuration) -> some View { B(c: c) }
}
