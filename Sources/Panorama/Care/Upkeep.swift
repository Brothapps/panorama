import AppKit
import SwiftUI

struct Chore: Identifiable { let id: String, title: String, about: String, icon: String, admin: Bool, script: String
    static func all(_ p: Place) -> [Chore] {
        var o = [Chore(id: "dns", title: L("Refresca les adreces d'internet"), about: L("Si una web no carrega i les altres sí. Buida la memòria DNS."), icon: "network", admin: true, script: "/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder"),
            Chore(id: "spotlight", title: L("Refés l'índex de Spotlight"), about: L("Si la cerca no troba fitxers que hi són. Durant una estona el Mac anirà més carregat."), icon: "magnifyingglass", admin: true, script: "/usr/bin/mdutil -E /System/Volumes/Data"),
            Chore(id: "snapshots", title: L("Aprima les còpies locals de Time Machine"), about: L("Demana a macOS que tregui instantànies antigues del disc. No toca el disc de còpies."), icon: "clock.arrow.circlepath", admin: true, script: "/usr/bin/tmutil thinlocalsnapshots / 50000000000 4"),
            Chore(id: "permissions", title: L("Repara els permisos de la teva carpeta"), about: L("Només si no pots obrir o desar fitxers teus."), icon: "lock.open.fill", admin: true, script: "/usr/sbin/diskutil resetUserPermissions / \(getuid())"),
            Chore(id: "openwith", title: L("Refés el menú «Obre amb»"), about: L("Si hi surten apps repetides o que ja no tens."), icon: "contextualmenu.and.cursorarrow", admin: false, script: "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -r -domain local -domain user"),
            Chore(id: "mail", title: L("Compacta l'índex del Mail"), about: L("Pot fer més ràpida la cerca al Mail. Cal tenir-lo tancat."), icon: "envelope.fill", admin: false, script: "for f in \(Look.quote(p.lib + "/Mail"))/V*/MailData/Envelope\\ Index; do [ -f \"$f\" ] || exit 3; /usr/bin/sqlite3 \"$f\" vacuum || exit 1; done"),
            Chore(id: "ram", title: L("Buida la memòria inactiva"), about: L("Rarament cal: macOS ja la gestiona sol, i just després pot anar més lent."), icon: "memorychip.fill", admin: true, script: "/usr/sbin/purge")]
        if Look.exists("/usr/sbin/periodic") { o.append(Chore(id: "periodic", title: L("Executa els manteniments periòdics"), about: L("Els que macOS fa cada dia, setmana i mes."), icon: "calendar", admin: true, script: "/usr/sbin/periodic daily weekly monthly")) }; return o
    }
    /// nil when it went well
    func run() -> String? {
        if id == "mail", !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").isEmpty { return L("Tanca el Mail i torna-ho a provar.") }
        let r = admin ? Look.admin(script) : Look.run("/bin/sh", ["-c", script], seconds: 300); return r.code == 0 ? nil : r.code == -128 ? L("Has cancel·lat la contrasenya.") : r.code == 3 ? L("Cal l'accés complet al disc, o no fas servir el Mail.") : L("No ha funcionat: \(String(r.out.suffix(120)))")
    }
}

/// Black screens and a deaf keyboard for two minutes, to wipe the Mac clean.
@MainActor final class Wipe {
    static let shared = Wipe(); private var windows: [NSWindow] = [], timer: Timer?, watch: Any?, before: NSApplication.PresentationOptions = [], held: Date?; private(set) var left = 0; var on: Bool { !windows.isEmpty }
    final class Cover: NSWindow { override var canBecomeKey: Bool { true } }
    final class State: ObservableObject { @Published var left = 120; @Published var hold = 0.0 }; let state = State()
    func start() {
        guard !on else { return }; state.left = 120; state.hold = 0; before = NSApp.presentationOptions
        for s in NSScreen.screens { let w = Cover(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.backgroundColor = .black; w.level = quiet ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1) : .screenSaver; w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; w.contentView = NSHostingView(rootView: Face(s: state)); w.setFrame(s.frame, display: true); if quiet { w.orderBack(nil) } else { w.makeKeyAndOrderFront(nil) }; windows.append(w) }
        if !quiet { NSApp.activate(ignoringOtherApps: true); NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableForceQuit, .disableSessionTermination, .disableHideApplication]; NSCursor.hide() }
        watch = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .scrollWheel, .systemDefined]) { [weak self] e in MainActor.assumeIsolated { if e.type == .keyDown, e.keyCode == 53 { if self?.held == nil { self?.held = Date() } } else if e.type == .keyUp, e.keyCode == 53 { self?.held = nil } }; return nil }
        let end = Date().addingTimeInterval(120); timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { guard let s = self else { return }; let n = Int(end.timeIntervalSinceNow.rounded(.up)); if s.state.left != n { s.state.left = n }; let h = s.held.map { min(1, -$0.timeIntervalSinceNow / 2) } ?? 0; if s.state.hold != h { s.state.hold = h }; if n <= 0 || h >= 1 { s.stop() } } }
    }
    func stop() { timer?.invalidate(); timer = nil; if let w = watch { NSEvent.removeMonitor(w) }; watch = nil; held = nil; if !quiet && on { NSApp.presentationOptions = before; NSCursor.unhide() }; windows.forEach { $0.orderOut(nil) }; windows = [] }
    struct Face: View { @ObservedObject var s: State; var body: some View { VStack(spacing: 14) { Text("Ja pots netejar la pantalla i el teclat").font(.system(size: 22, weight: .medium)); Text("\(s.left / 60):\(String(format: "%02d", s.left % 60))").font(.system(size: 60, weight: .light).monospacedDigit()); Text("Mantén premuda Esc 2 segons per sortir").font(.system(size: 14)); Capsule().fill(.white.opacity(0.15)).frame(width: 160, height: 4).overlay(alignment: .leading) { Capsule().fill(.white.opacity(0.6)).frame(width: 160 * s.hold) } }.foregroundStyle(.white.opacity(0.38)).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black) } }
}
