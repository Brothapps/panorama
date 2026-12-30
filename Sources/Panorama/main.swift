import AppKit
import SwiftUI

let args = Array(CommandLine.arguments.dropFirst())
if let f = args.first, f == "--shot" || f == "--fly" { try Headless.run(args); exit(0) }

/// Self-tests never take the screen or the keyboard from whoever is using the Mac.
let quiet = args.first == "--selftest"
extension Notification.Name { static let focusSearch = Notification.Name("focusSearch") }

if args.first == "--ask-check" { AskCheck.run(Array(args.dropFirst())) }
if args.first == "--care-report" { CareReport.run(); exit(0) }
if args.first == "--rows" { Headless.rows(args); exit(0) }

/// Clicks belong to the interface over its panels and to the map everywhere else. The panels say where they are:
/// SwiftUI draws most controls without a view of their own, so the view hierarchy cannot tell.
final class PassthroughHost<V: View>: NSHostingView<V> {
    override func hitTest(_ p: NSPoint) -> NSView? { guard let s = superview, Surfaces.shared.covers(convert(p, from: s)) else { return nil }; return super.hitTest(p) ?? self }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }   // the first click counts even if another app was in front
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = AppModel(); var window: NSWindow!, view: GalaxyView!, tests: SelfTest?, bar: StatusBar?
    func applicationDidFinishLaunching(_ n: Notification) {
        do {
            guard let dev = MTLCreateSystemDefaultDevice() else { throw NSError(domain: "Panorama", code: 2, userInfo: [NSLocalizedDescriptionKey: L("Aquest Mac no és compatible amb Metal.")]) }
            view = GalaxyView(renderer: try Renderer(device: dev), model: model)
        } catch { let a = NSAlert(error: error); a.runModal(); NSApp.terminate(nil); return }
        model.view = view
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        window = NSWindow(contentRect: vf.insetBy(dx: vf.width * 0.06, dy: vf.height * 0.05), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        Updates.shared.start(window)
        window.title = "Panorama"; window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden; window.minSize = NSSize(width: 980, height: 620); window.backgroundColor = .black; window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenPrimary]; window.delegate = self; if args.isEmpty { window.setFrameAutosaveName("Galaxy") }
        let host = PassthroughHost(rootView: RootUI(m: model)), root = NSView(); host.sizingOptions = []; window.contentView = root
        for v in [view!, host] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v); NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: root.leadingAnchor), v.trailingAnchor.constraint(equalTo: root.trailingAnchor), v.topAnchor.constraint(equalTo: root.topAnchor), v.bottomAnchor.constraint(equalTo: root.bottomAnchor)]) }
        buildMenu(); window.makeFirstResponder(view)
        if quiet { window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1); window.collectionBehavior = [.stationary, .ignoresCycle]; window.orderBack(nil) } else { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
        if args.isEmpty { model.care.sweep() }
        bar = StatusBar(model) { [weak self] in self?.showWindow() }
        if args.first == "--selftest" { tests = SelfTest(self, Array(args.dropFirst())); tests?.run() }
    }
    /// Closing the window leaves Panorama in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    /// Without a window the app leaves the Dock and stays in the menu bar.
    private func leaveDock() { DispatchQueue.main.async { [weak self] in if let w = self?.window, !w.isVisible, !w.isMiniaturized { NSApp.setActivationPolicy(.accessory) } } }
    /// ⌘Q in the window asks first. With only the menu bar icon left, it quits straight away, like the button there.
    @objc func askQuit() {
        guard NSApp.modalWindow == nil else { return }; guard window.isVisible || window.isMiniaturized else { NSApp.terminate(nil); return }; bar?.close()
        let a = NSAlert(); a.messageText = L("Vols sortir de Panorama?"); a.informativeText = L("Si només tanques la finestra, Panorama continua a la barra de menús."); a.addButton(withTitle: L("Surt de Panorama")); a.addButton(withTitle: L("Cancel·la")); NSApp.activate()
        if a.runModal() == .alertFirstButtonReturn { NSApp.terminate(nil) }
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows v: Bool) -> Bool { showWindow(); return true }
    func windowDidChangeOcclusionState(_ n: Notification) { if !quiet { let on = window.occlusionState.contains(.visible); view.pause(!on || model.caring); model.care.seen = on && model.caring } }
    func applicationWillTerminate(_ n: Notification) { model.ask.stop(); model.care.settle() }
    func windowWillClose(_ n: Notification) { leaveDock(); model.care.seen = false; DispatchQueue.main.async { if !self.window.isVisible { self.model.sleep() } } }
    func showWindow() { model.wake(); model.care.seen = model.caring; if window.isMiniaturized { window.deminiaturize(nil) }; if quiet { window.orderBack(nil); return }; NSApp.setActivationPolicy(.regular); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }

    @objc func back() { if !model.caring, model.phase == .galaxy { model.back() } }
    @objc func fly() { if !model.caring, model.phase == .galaxy { view.flight.flying ? view.land() : view.takeOff() } }
    @objc func quick() { if !model.caring { model.quickLook() } }
    @objc func openFolder() { model.chooseFolder() }
    @objc func find() { model.caring = false; if model.phase == .galaxy { model.uiHidden = false; NotificationCenter.default.post(name: .focusSearch, object: nil) } }
    @objc func openItem() { if !model.caring { model.openTarget() } }
    @objc func reveal() { if !model.caring { model.marks.isEmpty ? model.reveal() : model.revealMarked() } }
    @objc func trash() { if !model.caring { model.marks.isEmpty ? model.trash() : model.trashMarked() } }
    @objc func askAI() { if !model.caring, model.phase == .galaxy { model.askAbout() } }
    @objc func clean() { model.caring = true; model.care.enter(.clean) }
    @objc func rescan() { model.refresh() }
    @objc func help() { model.say(L("Espai enlaira i aterra. Ratolí: dirigeix. W i S: velocitat. A i D: gira. Maj: bat les ales. X: frena. Q i E: tonell."), 12) }
    private func buildMenu() {
        let main = NSMenu()
        func menu(_ t: String, _ items: [NSMenuItem]) { let i = NSMenuItem(), m = NSMenu(title: t); items.forEach { m.addItem($0) }; i.submenu = m; main.addItem(i) }
        func it(_ t: String, _ a: Selector?, _ k: String = "", _ mod: NSEvent.ModifierFlags = .command, mine: Bool = true) -> NSMenuItem { let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mod; if mine { i.target = self }; return i }
        menu("Panorama", [Links.shared.aboutItem] + Updates.shared.items + [.separator(), it(L("Amaga Panorama"), #selector(NSApplication.hide(_:)), "h", mine: false), it(L("Surt de Panorama"), #selector(askQuit), "q")])
        menu(L("Fitxer"), [it(L("Obre una carpeta…"), #selector(openFolder), "o"), it(L("Torna a escanejar"), #selector(rescan), "r", [.command, .shift]), .separator(), it(L("Obre l'element"), #selector(openItem), "\u{F701}"), it(L("Vista Ràpida"), #selector(quick), "y"), it(L("Mostra al Finder"), #selector(reveal), "r"), it(L("Pregunta a la IA"), #selector(askAI), "i"), it(L("Mou a la Paperera"), #selector(trash), "\u{8}"), .separator(), it(L("Tanca la finestra"), #selector(NSWindow.performClose(_:)), "w", mine: false)])
        menu(L("Edició"), [it(L("Retalla"), #selector(NSText.cut(_:)), "x", mine: false), it(L("Copia"), #selector(NSText.copy(_:)), "c", mine: false), it(L("Enganxa"), #selector(NSText.paste(_:)), "v", mine: false), it(L("Selecciona-ho tot"), #selector(NSText.selectAll(_:)), "a", mine: false), .separator(), it(L("Cerca"), #selector(find), "f")])
        menu(L("Vista"), [it(L("Neteja"), #selector(clean), "n"), it(L("Enrere"), #selector(back), "["), it(L("Vola com un ocell"), #selector(fly), "b")])
        menu(L("Idioma"), LanguageMenu.shared.items); menu(L("Finestra"), [it(L("Minimitza"), #selector(NSWindow.performMiniaturize(_:)), "m", mine: false), it(L("Pantalla completa"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control], mine: false)])
        menu(L("Ajuda"), [it(L("Com es vola"), #selector(help), "?"), .separator()] + Links.shared.items)
        NSApp.mainMenu = main
    }
}
let app = NSApplication.shared; app.setActivationPolicy(quiet ? .accessory : .regular)
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate; app.run()
