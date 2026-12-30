import AppKit
import simd

/// Drives the real window with synthetic input, saves pictures of it and measures frame pacing.
///   Panorama --selftest data.pano outDir
@MainActor final class SelfTest {
    let d: AppDelegate, a: [String]; var bad = 0; var log = ""
    init(_ d: AppDelegate, _ a: [String]) { self.d = d; self.a = a }
    func wait(_ s: Double) async {
        let t0 = ProcessInfo.processInfo.systemUptime; try? await Task.sleep(nanoseconds: UInt64(s * 1e9)); let late = ProcessInfo.processInfo.systemUptime - t0 - s
        if late > 0.5 { say(String(format: "LATE %.1f s on a %.1f s wait  active %d visible %d", late, s, NSApp.isActive ? 1 : 0, d.window.occlusionState.contains(.visible) ? 1 : 0)) }
    }
    func say(_ s: String) { print(s); log += s + "\n"; fflush(stdout) }
    func snap(_ n: String) {
        let img = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(d.window.windowNumber), [.boundsIgnoreFraming, .bestResolution])
        if let img { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[1] + "/" + n + ".png")) } else { say("no snapshot \(n)") }
    }
    private func key(_ c: UInt16, _ s: String, _ f: NSEvent.ModifierFlags = []) {
        for t in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: d.window.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: c) { t == .keyDown ? d.view.keyDown(with: e) : d.view.keyUp(with: e) } }
    }
    func check(_ ok: Bool, _ s: String) { if !ok { bad += 1 }; say((ok ? "PASS " : "FAIL ") + s) }
    /// Real scan → trash → rescan, only on a throwaway folder given as the third argument.
    private func flow() async {
        let m = d.model, root = a[2], keep = m.history, fm = FileManager.default
        // A folder, a file inside it and another one outside, to throw away together
        try? fm.createDirectory(atPath: root + "/marca-dir", withIntermediateDirectories: true); for f in ["marca-dir/marca-1.bin", "marca-2.bin"] { fm.createFile(atPath: root + "/" + f, contents: Data(repeating: 7, count: 300_000)) }
        await wait(1); m.startScan(root); check(m.phase == .scanning, "scan starts"); var k = 0
        while m.phase != .galaxy && k < 200 { await wait(0.1); k += 1 }
        check(m.phase == .galaxy, "small folder becomes a galaxy"); guard let t = m.tree else { exit(1) }
        check(m.history.first?.path == root, "history remembers it"); await wait(3.5); await wait(0.5); snap("flow-small")
        let before = t.size[0]; guard let n = t.search("esborram.bin").first else { say("FAIL no test file"); exit(1) }
        m.select(n); check(m.targetURL?.path == root + "/sub/esborram.bin", "path is right: \(m.targetURL?.path ?? "-")"); let sz = t.size[n]
        var asked = 0, reply = NSApplication.ModalResponse.alertSecondButtonReturn; m.answer = { a in asked += 1; self.check(a.messageText.contains("esborram.bin") && a.buttons.count == 2 && a.buttons[1].keyEquivalent == "\r", "asks first, and Return means no"); return reply }
        m.trash(); await wait(0.3); check(asked == 1 && FileManager.default.fileExists(atPath: root + "/sub/esborram.bin"), "saying no keeps the file"); m.select(n); reply = .alertFirstButtonReturn; m.trash(); await wait(0.8); check(asked == 2, "asks again")
        await wait(0.8); snap("flow-nova"); check(!FileManager.default.fileExists(atPath: root + "/sub/esborram.bin"), "file left the folder"); check(t.size[0] == before - sz, "totals updated")
        m.select(0); m.trash(); await wait(0.3); check(d.window.attachedSheet == nil && FileManager.default.fileExists(atPath: root), "root is protected")
        check(AppModel.isProtected("/System/Library/x") && AppModel.isProtected(NSHomeDirectory()) && !AppModel.isProtected(NSHomeDirectory() + "/Downloads/x"), "protected list")
        m.refresh(); k = 0; await wait(0.2); while m.phase != .galaxy && k < 200 { await wait(0.1); k += 1 }
        check(m.tree?.search("esborram.bin").isEmpty == true, "rescan no longer sees it")
        if let t = m.tree { m.query = "marca"; await wait(1); m.markAll(true); check(m.marks.count == 3 && m.markedBytes == t.size[t.search("marca-dir")[0]] + t.size[t.search("marca-2.bin")[0]], "what is inside a ticked folder counts once")
            let was = t.size[0], b = m.markedBytes; var said = 0; reply = .alertSecondButtonReturn; m.answer = { a in said += 1; return reply }; m.trashMarked(); await wait(0.5); check(said == 1 && fm.fileExists(atPath: root + "/marca-2.bin") && m.marks.count == 3, "saying no keeps them all, still ticked")
            reply = .alertFirstButtonReturn; m.trashMarked(); await wait(1.5); check(!fm.fileExists(atPath: root + "/marca-dir") && !fm.fileExists(atPath: root + "/marca-2.bin") && t.size[0] == was - b && m.marked.isEmpty, "several go at once and the totals follow"); m.query = "" } else { check(false, "map after the rescan") }
        m.startScan("/nope/does-not-exist"); await wait(1.5); check(m.phase == .welcome && m.errorText != nil, "bad folder reports an error"); snap("flow-error")
        m.history = keep; AppModel.store.set(try? JSONEncoder().encode(keep), forKey: "history"); try? FileManager.default.removeItem(at: AppModel.cacheURL(root)); exit(0)
    }
    /// Presses every button with real mouse events, sent through the application's own queue. `a[2]`: a throwaway folder.
    private var serial = 1
    private var mega: Int { var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4); _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }; return Int(i.phys_footprint / 1_000_000) }
    /// Closing the window frees the map, and opening it brings the same one back.
    private func napTest() async {
        let m = d.model, bar = d.bar!, w = d.window!; bar.pinned = true; await wait(1.5); say("start \(mega) MB")
        if let t = FileTree.load(URL(fileURLWithPath: a[2])) { m.adopt(t) } else { exit(1) }; await rest(m, { m.phase == .galaxy }); await wait(1)
        let total = m.tree!.size[0]; m.setFolders(true); await wait(1); let into = m.top.first { m.tree!.isDir($0) }!; m.enter(into); await wait(1.5); let place = m.here, row = m.top; say("map open \(mega) MB, \(row.count) rows")
        await sleepCheck(m, w, "first"); say("closed \(mega) MB")
        for n in 1...2 { let s = ProcessInfo.processInfo.systemUptime; d.showWindow(); await rest(m, { m.phase == .galaxy && m.tree != nil && !m.top.isEmpty }); say(String(format: "back in %.2f s, %d MB", ProcessInfo.processInfo.systemUptime - s, mega)); check(m.here == place && m.top == row && m.folders && m.tree?.size[0] == total, "same map, same place"); await wait(1); snap("nap-back"); await sleepCheck(m, w, "again \(n)"); say("closed \(mega) MB") }
        bar.toggle(); await wait(0.8); check(m.leaders.count == 5 && bar.panel.isVisible, "the panel still lists the largest while asleep"); let first = m.leaders[0].id
        await press("bar-leader0", in: bar.panel); await rest(m, { m.selected != nil }); check(m.selected == first && w.isVisible, "a file from the panel wakes the map and gets chosen"); await sleepCheck(m, w, "third")
        bar.toggle(); await wait(0.6); await press("bar-search", in: bar.panel); await rest(m, { m.tree != nil && m.phase == .galaxy }); await wait(1); check(w.firstResponder is NSTextView, "search from the panel wakes the map"); await sleepCheck(m, w, "fourth")
        bar.toggle(); await wait(0.6); await press("bar-fly", in: bar.panel); await rest(m, { self.d.view.flight.flying }); check(d.view.flight.flying, "fly from the panel wakes the map"); await wait(1)
        d.showWindow(); w.performClose(nil); d.showWindow(); await wait(2.5); check(m.tree != nil && !m.asleep, "closing and opening at once keeps the map")
        try? FileManager.default.removeItem(at: AppModel.cacheDir); exit(0)
    }
    func rest(_ m: AppModel, _ ok: @escaping @MainActor () -> Bool) async { var k = 0; while !ok() && k < 80 { await wait(0.1); k += 1 } }
    private func sleepCheck(_ m: AppModel, _ w: NSWindow, _ n: String) async { weak var t = m.tree; w.performClose(nil); await rest(m, { m.asleep }); await wait(1); check(m.asleep && t == nil, "\(n): closing lets the map go (asleep \(m.asleep), gone \(t == nil))") }
    /// Into a folder, into a folder inside it, into a picture, out again, and home. `a[2]`: a throwaway folder.
    private func diveTest() async {
        let m = d.model, v = d.view!, keep = m.history, hz = Double(d.window.screen?.maximumFramesPerSecond ?? 60); await wait(1.2); m.startScan(a[2]); await rest(m, { m.phase == .galaxy }); guard let t = m.tree else { exit(1) }
        await wait(1); let files = v.renderer.stage!; check(!files.folders, "starts on the map of files"); key(49, " "); await wait(1); check(v.flight.flying && v.renderer.stage!.folders && v.renderer.stage!.bodies.contains { $0.dir }, "in the air the balls are folders"); key(49, " "); await wait(1.4); check(v.renderer.stage === files && !v.flight.flying, "landing brings the map of files back")
        m.setFolders(true); await wait(1.4)
        func go(_ n: Int, _ name: String) async -> Bool { v.dive.target = n; let l = v.dive.levels.count; var k = 0; while v.dive.levels.count == l && k < 150 { await wait(0.1); k += 1 }; let ok = v.dive.levels.count == l + 1 && v.renderer.stage?.root == n; check(ok, "flies into \(name) in \(Double(k) / 10) s"); return ok }
        let own = t.search("carpeta-a").isEmpty, folder = own ? "Holidays" : "carpeta-a", photo = own ? "beach.jpg" : "foto.jpg", data = own ? "data.bin" : "dades.bin"  // a sample with English names
        let map = v.renderer.stage!, sub = t.search(folder).first { t.isDir($0) }!; key(49, " "); await wait(1.2); check(v.flight.flying, "takes off")
        v.dive.target = sub; var most: Float = 0, k = 0, seen = 0; while v.dive.levels.isEmpty && k < 300 { if let p = v.renderer.peek, p.node == sub { most = max(most, p.room.amount); seen = p.stage.bodies.count; if p.room.amount > 0.75, k < 1000 { snap("dive-0-near"); k = 1000 - 1; break } }; await wait(0.03); k += 1 }
        check(most > 0.7 && seen == 4, "coming near, what it holds shows through (\(most), \(seen))"); if v.dive.levels.isEmpty, !(await go(sub, "a folder")) { exit(1) }; await wait(1.0); check(m.inside?.name == folder && v.renderer.stage!.bodies.count == 4, "its contents float inside (\(v.renderer.stage!.bodies.count))"); snap("dive-1-folder"); check(m.inside?.list.count == 4 && Surfaces.shared.spots.keys.filter { $0.hasPrefix("in") }.count >= 4, "the list says what is inside"); await wait(0.5); v.resetStats(); await wait(2); say(v.stats.report("inside", hz: hz))
        for (n, f) in [(photo, "dive-2-picture"), (data, "dive-3-bytes")] { guard let x = t.search(n).first(where: { v.renderer.stage!.body($0) != nil }) else { check(false, "\(n) is there"); continue }
            if n == photo { await press("in\(x)"); check(v.dive.target == x || v.renderer.stage?.root == x, "a row sends the bird there") }
            if v.renderer.stage?.root == x { check(true, "flies into \(n)") }; let there = v.renderer.stage?.root == x; if !there { v.dive.target = x }; if there ? true : await go(x, n) { var k = 0; while v.renderer.roomB?.guts?.specks == nil && k < 40 { await wait(0.1); k += 1 }; await wait(1.4); check(v.renderer.roomB?.guts?.specks.map { $0.1 > 5000 } == true, "real bytes float inside"); if n == photo { check(v.renderer.roomB?.guts?.picture != nil, "and its picture") }; snap(f); await wait(0.4); v.resetStats(); await wait(1); say(v.stats.report(n, hz: hz)); k = 0; while v.dive.levels.count == 2 && k < 200 { await wait(0.1); k += 1 }; check(v.dive.levels.count == 1 && v.renderer.stage?.root == sub, "comes out through the wall"); await wait(0.8) } }
        if v.dive.levels.count == 1 { v.dive.target = nil; var k = 0; while v.dive.levels.count == 1 && v.flight.flying && k < 250 { await wait(0.1); k += 1; if k % 40 == 0 { say("pos \(simd_length(v.flight.pos)) levels \(v.dive.levels.count)") } }; check(v.dive.levels.count != 1, "and out of the folder"); await wait(0.6); snap("dive-4-out") }
        if !v.dive.inside { _ = await go(sub, "the folder again"); await wait(0.6) }; key(49, " "); await wait(0.3); snap("dive-5-landing"); await wait(1.6); check(!v.flight.flying && !v.dive.busy && v.renderer.stage === map && m.inside == nil && m.top == map.list, "landing from inside goes back to the same map"); snap("dive-6-map")
        key(49, " "); await wait(1); _ = await go(sub, "it once more"); m.setFolders(false); await wait(1); check(!v.dive.busy && v.renderer.stage?.folders == false && m.inside == nil, "changing the view from inside is safe")
        m.history = keep; AppModel.store.set(try? JSONEncoder().encode(keep), forKey: "history"); try? FileManager.default.removeItem(at: AppModel.cacheURL(a[2])); say(bad == 0 ? "ALL GOOD" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    /// Pictures of the start menu and of the map's, large and at the smallest window, and the buttons of the rail.
    private func menuTest() async {
        let m = d.model, w = d.window!, big = w.frame; await wait(1.5); snap("menu-1-new"); let keep = m.history
        m.history = [("/", 736_580_000_000), ("/Users/x/apps", 212_300_000_000), ("/Users/x/Pictures", 48_200_000_000), ("/Volumes/Copia de seguretat", 9_800_000_000)].map { HistoryItem(path: $0.0, date: Date(), bytes: $0.1, files: 1000) }; await wait(1); snap("menu-2-recents")
        check(Surfaces.shared.spots.filter { $0.key.hasPrefix("recent") }.count == 4, "four recent balls"); w.setFrame(NSRect(origin: big.origin, size: w.minSize), display: true); await wait(1); snap("menu-3-small")
        let all = ["disk", "clean", "home", "choose", "recent0", "recent1", "recent2", "recent3"].compactMap { Surfaces.shared.spots[$0] }, v = w.contentView!.bounds; check(all.count == 8 && all.allSatisfy { v.contains($0) }, "all of them inside the smallest window")
        check(!all.indices.contains { i in all.indices.contains { j in j > i && hypot(all[i].midX - all[j].midX, all[i].midY - all[j].midY) < (all[i].width + all[j].width) / 2 } }, "none over another")
        m.history = keep; if let t = FileTree.load(URL(fileURLWithPath: a[2])) { m.adopt(t) }; await wait(2.5); snap("menu-4-map-small"); w.setFrame(big, display: true); await wait(1.5); m.select(m.top[2]); await wait(1); snap("menu-5-map")
        await press("to-clean"); check(m.caring, "«Neteja» opens the cleaning"); await wait(0.8); snap("menu-6-clean"); m.caring = false; await wait(0.8)
        await press("rail-home"); check(m.phase == .welcome, "«Inici» goes back to the start"); await wait(0.6); await press("clean"); check(m.caring, "the cleaning ball opens it"); m.caring = false; m.history = keep; exit(bad == 0 ? 0 : 1)
    }
    /// The menu bar icon, in each of its states, pressed with the mouse.
    private func barTest() async {
        let m = d.model, bar = d.bar!, keep = m.history; await wait(1.5); bar.pinned = true
        func pic(_ w: NSWindow?, _ n: String) { if let w, let img = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber), [.boundsIgnoreFraming, .bestResolution]) { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[1] + "/" + n + ".png")) } else { say("no picture \(n)") } }
        func icon(_ n: String) { let b = bar.item.button!; if let r = b.bitmapImageRepForCachingDisplay(in: b.bounds) { b.cacheDisplay(in: b.bounds, to: r); try? r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[1] + "/" + n + ".png")) } }
        func open() async { if !bar.panel.isVisible { bar.toggle() }; await wait(0.8); check(bar.panel.isVisible, "the icon opens its panel") }
        var pw: NSWindow? { bar.panel }
        check(bar.item.button?.image != nil && bar.item.isVisible, "icon is in the menu bar"); icon("bar-icon"); say("icon at \(bar.item.button!.window!.frame) screen \(NSScreen.main!.frame)")
        await open(); pic(pw, "bar-1-start"); check(m.disk != nil, "disk state: \(m.disk.map { formatBytes($0.free) + " free of " + formatBytes($0.total) } ?? "-")")
        await press("bar-home", in: pw); check(m.phase == .scanning, "scan starts from the menu bar"); await wait(1); await open(); pic(pw, "bar-2-scan"); icon("bar-icon-scan"); check(bar.item.button!.title.contains("%"), "progress next to the icon:\(bar.item.button!.title)")
        m.cancelScan(); await wait(1.5); bar.close(); if let t = FileTree.load(URL(fileURLWithPath: a[2])) { m.adopt(t) }; await wait(2)
        await open(); pic(pw, "bar-3-map"); check(m.leaders.count == 5, "five largest files listed")
        await press("bar-folders", in: pw); await wait(1); check(m.folders && m.phase == .galaxy, "«Carpetes» from the menu bar")
        await open(); await press("bar-leader0", in: pw); await wait(1.5); check(m.selected == m.leaders[0].id && !m.folders, "a file from the menu bar gets chosen in the map")
        m.select(nil); await open(); await press("bar-folders", in: pw); await wait(1); await open(); await press("bar-files", in: pw); await wait(1); check(!m.folders, "«Fitxers» from the menu bar")
        await open(); await press("bar-search", in: pw); await wait(0.3); check(d.window.firstResponder is NSTextView, "«Cerca» from the menu bar"); d.window.makeFirstResponder(d.view)
        await open(); await press("bar-fly", in: pw); await wait(0.6); check(d.view.flight.flying, "«Vola» from the menu bar"); d.view.land(); await wait(1.2)
        d.window.performClose(nil); await wait(0.8); check(!d.window.isVisible, "closing the window keeps the app"); await open(); await press("bar-open", in: pw); check(d.window.isVisible, "«Obre Panorama» brings it back"); await wait(1.2); let n = d.view.stats; _ = n; snap("bar-4-back")
        await open(); await press("bar-disk", in: pw); check(m.phase == .scanning, "«Disc» from the menu bar"); m.cancelScan(); await wait(1.5); bar.close()
        await open(); let was = bar.outsideClicks; bar.toggle(); check(!bar.panel.isVisible, "a second press closes it"); say("clicks elsewhere meanwhile: \(was)")
        m.history = keep; AppModel.store.set(try? JSONEncoder().encode(keep), forKey: "history"); exit(0)
    }
    func press(_ n: String, at x: CGFloat = 0.5, in win: NSWindow? = nil) async {
        let w: NSWindow = win ?? d.window
        guard let r = Surfaces.shared.spots[n] else { check(false, "\(n) is on screen"); return }
        let q = NSPoint(x: r.minX + r.width * x, y: r.midY), h: NSView = win == nil ? w.contentView! : w.contentView!, p = h.convert(NSPoint(x: q.x, y: h.isFlipped ? q.y : h.bounds.height - q.y), to: nil)
        for t in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] { NSApp.postEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: { self.serial += t == .leftMouseDown ? 1 : 0; return self.serial }(), clickCount: t == .mouseMoved ? 0 : 1, pressure: t == .leftMouseDown ? 1 : 0)!, atStart: false); await wait(0.06) }
        await wait(0.5)
    }
    /// Opens the menu of a control with the other button, notes what it offers and closes it.
    private func menu(_ n: String) async -> [String] {
        guard let r = Surfaces.shared.spots[n], let w = d.window, let h = w.contentView else { check(false, "\(n) is on screen"); return [] }
        final class Box { var got: [String] = [] }; let box = Box(), p = h.convert(NSPoint(x: r.midX, y: h.isFlipped ? r.midY : h.bounds.height - r.midY), to: nil)
        let o = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { e in MainActor.assumeIsolated { let m = e.object as! NSMenu; box.got = m.items.filter { !$0.isSeparatorItem }.map(\.title); RunLoop.main.perform(inModes: [.eventTracking, .common]) { MainActor.assumeIsolated { m.cancelTrackingWithoutAnimation() } } } }
        for t in [NSEvent.EventType.rightMouseDown, .rightMouseUp] { NSApp.postEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false) }
        await wait(0.8); NotificationCenter.default.removeObserver(o); return box.got
    }
    /// Asks the real GitHub, and a place where nobody answers.
    private func updatesTest() async {
        let u = Updates.shared, real = u.source, store = UserDefaults.standard, was = store.object(forKey: "updates.version"); var said = ""; await wait(1); u.answer = { a in said = a.messageText; return .alertSecondButtonReturn }
        u.source = URL(string: "http://127.0.0.1:9/")!; u.pretend = "1.0.0"; await u.lookNow(); check(said == L("No s'ha pogut preguntar a GitHub si hi ha una versió nova.") && u.version == nil, "without connection it says so: \(said)")
        u.source = real; u.pretend = "999.0"; await u.lookNow(); check(said == L("Tens l'última versió") && u.version == nil, "with the latest one it says so: \(said)")
        u.pretend = "1.0.0"; u.check(); await wait(2); check(u.version == nil, "it does not ask again and again"); u.tried = nil; u.check(); var k = 0; while u.version == nil && k < 100 { await wait(0.1); k += 1 }; check(u.version != nil, "on its own it finds the one on GitHub")
        await u.lookNow(); check(said == L("Hi ha una versió nova de Panorama.") && u.version != nil, "finds the one on GitHub: \(u.version ?? "-")"); let i = NSMenuItem(title: "", action: nil, keyEquivalent: ""); _ = u.validateMenuItem(i); check(i.title == L("Baixa la versió \(u.version ?? "")"), "the menu offers it: \(i.title)")
        await wait(0.6); snap("updates"); await u.lookNow(); check(d.window.titlebarAccessoryViewControllers.count == 1, "one button, however many times it looks"); store.set(was, forKey: "updates.version"); say(bad == 0 ? "ALL GOOD" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    private func clicks() async {
        let m = d.model, v = d.view!, keep = m.history; await wait(1.5)
        for n in ["disk", "home"] { await press(n); check(m.phase == .scanning, "«\(n)» starts a scan"); await press("cancel"); var k = 0; while m.phase != .welcome && k < 40 { await wait(0.1); k += 1 }; check(m.phase == .welcome, "cancel stops it"); await wait(0.6) }
        m.startScan(a[2]); var k = 0; while m.phase != .galaxy && k < 100 { await wait(0.1); k += 1 }; await wait(1.5); guard let t = m.tree else { exit(1) }
        let big = m.top[0]; await press("row\(big)"); check(m.selected == big, "a row chooses its file"); snap("chosen")
        await press("back"); check(m.selected == nil, "«Enrere» lets go")
        let rowMenu = await menu("row\(big)"), trailMenu = await menu("trail0"), finder = L("Mostra al Finder"), bin = L("Mou a la Paperera")
        check(rowMenu.contains(finder) && rowMenu.contains(bin) && m.selected == nil, "a row has its menu: \(rowMenu)"); check(trailMenu.contains(finder) && !trailMenu.contains(bin), "so does the trail, without the bin: \(trailMenu)")
        await press("mark\(big)"); check(m.marks == [big] && m.selected == nil, "a tick marks a row without choosing it"); await press("mark-all"); check(m.marks == m.top, "«Tots» ticks the whole list"); snap("marked")
        let many = await menu("row\(big)"); check(many.count == 4 && many.contains(L("Pregunta a la IA")) && many.contains(L("Copia els camins")), "a ticked row has the menu of all of them: \(many)"); await press("mark-all"); check(m.marks.isEmpty, "and lets go of it all")
        await press("mark\(big)"); await press("back"); check(m.marks.isEmpty && m.here == 0, "«Enrere» lets go of the ticks first"); await press("mark\(big)")
        await press("tabs", at: 0.75); await wait(0.6); check(m.folders, "tab «Carpetes»"); check(m.marked.isEmpty, "a new list starts with nothing ticked")
        if let f = m.top.first(where: { t.isDir($0) }) { await press("row\(f)"); await wait(0.8); check(m.here != 0, "a folder row opens it"); await press("back"); await wait(0.8); check(m.here == 0, "«Enrere» goes out") }
        await press("tabs", at: 0.25); await wait(0.6); check(!m.folders, "tab «Fitxers més grans»")
        await press("search"); check(d.window.firstResponder is NSTextView, "search field takes the keyboard"); d.window.makeFirstResponder(v)
        m.query = ""; await wait(0.4); let c = v.renderer.stage!.bodies[0]; v.aim(at: c.node); await wait(0.3); let mp = v.aimed
        for e in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { NSApp.postEvent(NSEvent.mouseEvent(with: e, location: v.convert(mp, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: d.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false); await wait(0.06) }
        await wait(0.5); check(m.selected == c.node, "the map still gets its own clicks"); v.aim(nil)
        await press("fly"); await wait(0.6); check(v.flight.flying, "«Vola» takes off"); await wait(0.6); await press("fly"); await wait(0.8); check(!v.flight.flying, "«Aterra» lands")
        check(d.window.firstResponder === v, "keyboard still drives the map")
        v.pause(true); await wait(0.3); let f0 = v.frames; await wait(0.4); let f1 = v.frames; v.pause(false); await wait(0.5); check(f1 == f0 && v.frames > f1 + 30, "the map stops while hidden and starts again (\(f1 - f0), \(v.frames - f1) frames)")
        await turns(); await wait(0.3)
        m.select(nil); check(!m.canGoBack, "at the top there is nowhere to go up"); await press("back"); await wait(0.8); check(m.phase == .welcome, "«Enrere» at the top goes to the start screen"); snap("back-home")
        m.history = keep; AppModel.store.set(try? JSONEncoder().encode(keep), forKey: "history"); exit(0)
    }
    /// Turning the ball by hand, moving it, and back to the front.
    private func turns() async {
        let m = d.model, v = d.view!, w = d.window!; m.select(nil); v.home(); await wait(1.4)
        func pull(_ a: NSPoint, _ b: NSPoint, right: Bool = false, slow: Bool = true) async {
            let k: [NSEvent.EventType] = right ? [.rightMouseDown, .rightMouseDragged, .rightMouseUp] : [.leftMouseDown, .leftMouseDragged, .leftMouseUp]; var was = a
            func send(_ t: NSEvent.EventType, _ p: NSPoint) {      // through CGEvent, so the event carries its movement
                let e = NSEvent.mouseEvent(with: t, location: v.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, c = e.cgEvent!
                c.setIntegerValueField(.mouseEventDeltaX, value: Int64((p.x - was.x).rounded())); c.setIntegerValueField(.mouseEventDeltaY, value: Int64((was.y - p.y).rounded())); was = p
                let q = NSEvent(cgEvent: c)!; switch t { case .leftMouseDown: v.mouseDown(with: q); case .rightMouseDown: v.rightMouseDown(with: q); case .leftMouseDragged: v.mouseDragged(with: q); case .rightMouseDragged: v.rightMouseDragged(with: q); case .leftMouseUp: v.mouseUp(with: q); default: v.rightMouseUp(with: q) }
            }
            send(k[0], a); for i in 1...30 { let x = CGFloat(i) / 30; send(k[1], NSPoint(x: a.x + (b.x - a.x) * x, y: a.y + (b.y - a.y) * x)); await wait(0.012) }; if slow { await wait(0.12) }; send(k[2], b)
        }
        let c = NSPoint(x: v.bounds.width * 0.35, y: v.bounds.midY), top = v.renderer.stage!.bodies[0], h0 = v.map.half
        check(v.map.turned < 0.001 && v.renderer.swell == 0, "from the front the map is flat")
        v.resetStats(); await pull(c, NSPoint(x: c.x + 220, y: c.y)); await wait(0.3); say(v.stats.report("turn", hz: 120)); snap("turn-1")
        check(v.map.turned > 0.5 && v.renderer.swell > 0.5, String(format: "dragging turns the ball (%.2f rad)", v.map.turned)); check(m.selected == nil, "and chooses nothing")
        let q = v.map.q; await wait(0.4); check(abs(simd_dot(q.vector, v.map.q.vector)) > 0.99999, "it stays where it is left")
        let b = v.renderer.stage!.bodies.first { v.aim(at: $0.node); return v.renderer.hover == $0.node }; v.aim(nil); check(b != nil, "turned balls can still be pointed at")
        let all = v.renderer.stage!.bodies; var touch = 0; for i in all.indices { for j in 0..<i where simd_distance(all[i].p3 + all[i].deep, all[j].p3 + all[j].deep) < (all[i].r + all[j].r) * 0.999 { touch += 1 } }; check(touch == 0, "in the ball nothing overlaps (\(touch))")
        await pull(c, NSPoint(x: c.x + 200, y: c.y - 60), slow: false); let s0 = v.map.turned; await wait(0.25); check(abs(v.map.turned - s0) > 0.02, "let go in motion, it keeps turning"); await wait(2.6); check(!v.map.busy, "and comes to rest"); snap("turn-2")
        let p0 = v.map.spot, q1 = v.map.q; await pull(c, NSPoint(x: c.x + 90, y: c.y + 40), right: true); check(simd_distance(p0, v.map.spot) > 20 && abs(simd_dot(q1.vector, v.map.q.vector)) > 0.99999, "the other button moves it without turning")
        if let b { var got: [String] = []; v.menuShown = { got = $0.items.map(\.title) }; v.aim(at: b.node); let at = v.aimed; v.aim(nil)
            for t in [NSEvent.EventType.rightMouseDown, .rightMouseUp] { let e = NSEvent.mouseEvent(with: t, location: v.convert(at, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!; if t == .rightMouseDown { v.rightMouseDown(with: e) } else { v.rightMouseUp(with: e) } }
            v.menuShown = nil; check(got.contains(L("Mostra al Finder")) && m.selected == nil, "without moving, it opens the bubble's menu: \(got)") }
        v.map.zoom(-1, at: v.map.spot); await wait(0.8); check(v.map.half < h0 * 0.5, "zoom works while turned"); snap("turn-3")
        v.home(); await wait(1.8); check(v.map.turned < 0.001 && v.renderer.swell == 0 && simd_length(v.map.spot) < 1, "home brings the front back")
        await pull(c, NSPoint(x: c.x - 260, y: c.y)); m.pick(top.node); await wait(1.8); check(v.map.turned < 0.001 && m.selected == top.node, "choosing in the list faces the front again"); m.select(nil)
        await pull(c, NSPoint(x: c.x, y: c.y + 330)); v.takeOff(); await wait(1.3); check(v.flight.flying && v.renderer.swell < 0.01, "taking off flattens it"); snap("turn-4-fly"); v.land(); await wait(1.4); check(v.map.turned < 0.001, "landing too")
    }
    /// How late each way of getting back to the main thread arrives, with the map drawing at full speed.
    private func probe() {
        let m = d.model, late = Late(); let now = { ProcessInfo.processInfo.systemUptime }
        if let t = FileTree.load(URL(fileURLWithPath: a[0])) { m.adopt(t) }
        Thread.detachNewThread { let end = now() + 25
            while now() < end { let t = now()
                DispatchQueue.main.async { late.add("main.async", now() - t) }
                RunLoop.main.perform(inModes: [.common]) { late.add("runloop.perform", now() - t) }; CFRunLoopWakeUp(CFRunLoopGetMain())
                Task { @MainActor in late.add("task hop", now() - t) }
                Task.detached { let u = now(); late.add("pool start", u - t); try? await Task.sleep(nanoseconds: 100_000_000); late.add("sleep (pool)", now() - u - 0.1) }
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { late.add("asyncAfter", now() - t - 0.1) }
                usleep(100_000); late.add("usleep", now() - t - 0.1)
            }
            sleep(1); print(late.report()); fflush(stdout); exit(0)
        }
    }
    private var stolen = 0, watch: Any?, keys: Any?
    func run() {
        watch = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.stolen += 1; self?.say("FAIL took the focus") } }
        // A panel can take the keyboard without its app ever becoming active
        keys = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.bad += 1; self?.say("FAIL took the keyboard") } }
        Task { @MainActor in
            let v = d.view!, m = d.model; try? FileManager.default.createDirectory(atPath: a[1], withIntermediateDirectories: true)
            
            if a[0] == "care" { await care(); return }
            if a[0] == "ask" { await askTest(); return }
            if a[0] == "updates" { await updatesTest(); return }
            if a[0] == "menu" { await menuTest(); return }
            if a[0] == "dive" { await diveTest(); return }
            if a[0] == "flow" { await flow(); return }
            if a[0] == "cycles" { await wait(1.5); if let t = FileTree.load(URL(fileURLWithPath: a[2])) { d.model.adopt(t) }; await wait(2)
                for n in 1...8 { d.window.performClose(nil); await rest(d.model, { self.d.model.asleep }); await wait(1); say("closed \(n): \(mega) MB"); if n == 1 || n == 8 { say("HOLD"); await wait(5) }; if n < 8 { d.showWindow(); await rest(d.model, { !self.d.model.top.isEmpty }); await wait(0.8) } }
                try? FileManager.default.removeItem(at: AppModel.cacheDir); exit(0) }
            if a[0] == "nap" { await napTest(); return }
            if a[0] == "bar" { await barTest(); return }
            if a[0] == "clicks" { await clicks(); return }
            if a[1].hasSuffix("probe") { probe(); return }
            let hz = Double(d.window.screen?.maximumFramesPerSecond ?? 60); say("screen \(hz) Hz")
            if let sf = d.window.screen?.visibleFrame { d.window.setFrame(sf.insetBy(dx: sf.width * 0.04, dy: sf.height * 0.03), display: true) }
            await wait(1.5); snap("1-welcome")
            m.phase = .building
            guard let t = await Task.detached(operation: { [a] in FileTree.load(URL(fileURLWithPath: a[0])) }).value else { say("no data"); exit(1) }
            // Size on screen must be size on disk: one bytes-to-area ratio for all, and no overlaps
            for folders in [false, true] {
                let s = Stage(t, root: 0, folders: folders), q = s.bodies.map { $0.r / Float(Double(t.size[$0.node]).squareRoot()) }; var bad = 0
                for a in s.bodies.indices { for b in 0..<a where simd_distance(s.bodies[a].p, s.bodies[b].p) < (s.bodies[a].r + s.bodies[b].r) * 0.999 { bad += 1 } }
                check(q.max()! / q.min()! < 1.0001 && bad == 0, "area follows bytes, nothing overlaps (\(s.bodies.count) spheres, \(bad) overlaps)")
            }
            let brute = (0..<t.count).filter { !t.isDir($0) }.max { t.size[$0] < t.size[$1] }!
            m.adopt(t); await wait(2); snap("2-files"); say("drawable \(v.pixelSize) res \(v.resScale)"); check(t.size[m.top[0]] == t.size[brute], "first in the list is the largest file of the disk")
            @MainActor func measure(_ n: String, _ secs: Double) async { await wait(0.7); v.resetStats(); await wait(secs); say(v.stats.report(n, hz: hz)) }
            await measure("map", 3); let big = m.top[0]
            v.aim(at: big); await wait(0.3); check(v.renderer.hover == big, "pointer finds it"); v.click(); await wait(0.6); check(m.selected == big, "one click chooses it"); snap("3-chosen")
            v.aim(nil); key(125, ""); await wait(0.6); check(m.selected == m.top[1], "arrow walks the list"); key(53, "\u{1b}"); await wait(0.6); check(m.selected == nil, "Esc lets go")
            m.view?.renderer.spotlight = m.top[60]; await wait(0.6); snap("4-pointing"); m.view?.renderer.spotlight = nil
            let root = m.here; m.setFolders(true); await wait(1.5); snap("5-folders")
            let kid = v.renderer.stage!.bodies.first { $0.dir }!.node; v.aim(at: kid); await wait(0.9); v.resetStats(); v.click(); await wait(1.6); say(v.stats.report("enter", hz: hz)); check(m.here == AppModel.unwrap(t, kid), "one click enters a folder"); snap("7-inside")
            v.aim(nil); await wait(0.9); v.resetStats(); key(53, "\u{1b}"); await wait(1.6); say(v.stats.report("back", hz: hz)); check(m.here == root, "Esc goes back out")
            m.query = "dmg"; await wait(1); snap("8-search"); check(!m.results.isEmpty, "search finds files (\(m.results.count))"); if let r = m.results.first(where: { !t.isDir($0) }) { m.pick(r); await wait(1.8); check(m.selected == r, "search result gets chosen"); snap("9-found") }
            m.enter(root); m.setFolders(false); await wait(1.6); let g = v.renderer.stage!.bodies[8].p
            v.resetStats(); for k in 0..<50 { v.map.zoom(k < 25 ? -0.09 : 0.09, at: [Double(g.x), Double(g.y), 0]); await wait(0.05) }; say(v.stats.report("zoom", hz: hz))
            v.home(); await wait(1); v.aim(NSPoint(x: v.bounds.midX, y: v.bounds.midY * 0.9)); key(49, " "); await wait(1.5); snap("10-takeoff"); await measure("fly", 4); snap("11-fly")
            check(v.flight.flying, "Space takes off"); key(49, " "); v.aim(nil); await wait(1.5); check(!v.flight.flying, "Space lands"); snap("12-landed"); say("final res \(v.resScale) \(v.pixelSize)")
            try? log.write(toFile: a[1] + "/log.txt", atomically: true, encoding: .utf8); exit(0)
        }
    }
}

final class Late: @unchecked Sendable {
    private var v: [String: [Double]] = [:]; private let l = NSLock()
    func add(_ k: String, _ s: Double) { l.lock(); v[k, default: []].append(s); l.unlock() }
    func report() -> String { l.lock(); defer { l.unlock() }; return v.keys.sorted().map { k in let q = v[k]!.sorted(); return String(format: "%@  n %d  p50 %.1f  p99 %.1f  max %.0f ms", k, q.count, q[q.count / 2] * 1000, q[q.count * 99 / 100] * 1000, q.last! * 1000) }.joined(separator: "\n") }
}
