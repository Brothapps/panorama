import AppKit
import SwiftUI

@MainActor final class Care: ObservableObject {
    enum Page: String, CaseIterable, Identifiable { case clean, files, apps, startup, privacy, tabs, mail, upkeep, state; var id: String { rawValue }
        var title: String { switch self { case .clean: L("Neteja"); case .files: L("Fitxers"); case .apps: L("Apps"); case .startup: L("Arrencada"); case .privacy: L("Privacitat"); case .tabs: L("Pestanyes"); case .mail: L("Correu"); case .upkeep: L("Manteniment"); case .state: L("Estat del Mac") } }
        var icon: String { switch self { case .clean: "sparkles"; case .files: "doc.on.doc.fill"; case .apps: "square.grid.2x2.fill"; case .startup: "power"; case .privacy: "hand.raised.fill"; case .tabs: "rectangle.stack.fill"; case .mail: "envelope.fill"; case .upkeep: "wrench.and.screwdriver.fill"; case .state: "waveform.path.ecg" } }
        var tint: Int { switch self { case .clean: 4; case .files: 3; case .apps: 1; case .startup: 5; case .privacy: 2; case .tabs: 0; case .mail: 4; case .upkeep: 3; case .state: 5 } }
        var groups: [Group] { switch self { case .clean: [.appCache, .toolCache, .aiJunk, .xcode, .logs, .trash, .installers, .mail, .broken, .leftovers, .languages, .halves, .aiModels, .backups, .system, .users]; case .files: [.duplicates, .similar, .old, .large, .downloads, .cloud]; case .privacy: [.history, .cookies, .recents, .wifi]; default: [] } } }
    let place: Place; private let store = AppModel.store
    init() { let a = CommandLine.arguments; if AppModel.testing { let r = a.count > 4 && a[2] == "care" ? a[4] : "/nonexistent"; place = Place(home: r + "/home", apps: [r + "/apps"], library: r + "/library", volumes: r + "/volumes", users: r + "/users", fake: true); wait = 3 } else { place = Place(); wait = 60 }; total = UInt64(max(0, store.integer(forKey: "freed"))) }

    @Published private(set) var page = Page.clean
    @Published var seen = false
    @Published private(set) var finds: [Find] = [] { didSet { count() } }
    @Published var open: Group?
    @Published private(set) var busy: [Page: Int] = [:]         // looks still running
    @Published private(set) var looked: Set<Page> = []
    struct Sum: Equatable { var n = 0, bytes: UInt64 = 0, picked = 0, pickedBytes: UInt64 = 0 }
    @Published private(set) var sums: [Group: Sum] = [:]
    @Published private(set) var working: Double?
    @Published private(set) var workingOn = ""
    @Published var asking = false
    struct Result: Equatable { var freed: UInt64 = 0, binned: UInt64 = 0, done = 0, failed: [String] = [], undo = false, undone = false }
    @Published private(set) var result: Result?
    @Published private(set) var total: UInt64
    @Published private(set) var full = true
    private func count() { var s: [Group: Sum] = [:]; for f in finds { s[f.group, default: Sum()].n += 1; s[f.group]!.bytes += f.bytes; if f.picked { s[f.group]!.picked += 1; s[f.group]!.pickedBytes += f.bytes } }; if s != sums { sums = s } }
    func picked(_ p: Page) -> [Find] { finds.filter { $0.picked && p.groups.contains($0.group) } }
    func pickedBytes(_ p: Page) -> UInt64 { p.groups.reduce(0) { $0 + (sums[$1]?.pickedBytes ?? 0) } }

    func enter(_ p: Page) {
        if page != p { open = nil; asking = false }; page = p; full = place.full; watch(p == .state, "page"); if !looked.contains(p), busy[p, default: 0] == 0 { look(p) } }
    func look(_ p: Page) {
        guard busy[p, default: 0] == 0, working == nil else { return }; asking = false; let place = place; looked.insert(p); full = place.full
        switch p {
        case .clean, .files, .privacy:
            finds.removeAll { p.groups.contains($0.group) }; result = result?.undo == true ? result : nil
            let c = Task.detached(priority: .userInitiated) { Census.take(place) }
            let jobs: [@Sendable (Census) -> [Find]] = p == .files ? [{ _ in Files.large(place) }, { _ in Files.duplicates(place) }, { _ in Files.similar(place) }, { _ in Junk.downloads(place) }, { _ in Files.cloud(place) }]
                : p == .privacy ? [{ _ in Privacy.finds(place) }, { _ in place.fake ? [] : Privacy.wifi() }]
                : [{ _ in Junk.logs(place) + Junk.installers(place) + Junk.broken(place) }, { _ in Junk.xcode(place) }, { _ in Junk.bins(place) + Junk.mail(place) }, { Junk.apps(place, $0) }, { Junk.leftovers(place, $0) }, { _ in Junk.models(place) + Junk.backups(place) }, { _ in Junk.system(place) }]
            busy[p] = jobs.count; for j in jobs { Task { let c = await c.value; let r = await Task.detached(priority: .userInitiated) { j(c) }.value; let have = Set(finds.map(\.id)); withAnimation(.spring(duration: 0.5)) { finds += r.filter { !have.contains($0.id) }; busy[p]! -= 1 } } }
            // Some caches hold millions of files: each one shows as soon as it is measured
            if p == .clean { busy[p]! += 1; Task { let c = await c.value; await withTaskGroup(of: Find.self) { g in var l = await Task.detached { Junk.cacheList(place, c) }.value.makeIterator(); let one: @Sendable (Find) -> Find = { f in var f = f; f.bytes = Look.size(f.path); return f }
                for _ in 0..<6 { if let f = l.next() { g.addTask(priority: .userInitiated) { one(f) } } }; var wait: [Find] = [], last = Date()
                @MainActor func show() { let have = Set(finds.map(\.id)); let l = wait.filter { !have.contains($0.id) }; wait = []; last = Date(); if !l.isEmpty { withAnimation(.spring(duration: 0.5)) { finds += l } } }
                while let f = await g.next() { if f.bytes >= 1_000_000 { wait.append(f) }; if last.timeIntervalSinceNow < -0.4 { show() }; if let n = l.next() { g.addTask(priority: .userInitiated) { one(n) } } }; show() }; busy[p]! -= 1 } }
            if p == .privacy { Task { permits = await Task.detached { Privacy.permits(place) }.value } }
        case .apps: busy[p] = 1; Task { apps = await Task.detached(priority: .userInitiated) { Apps.list(place) }.value; busy[p] = 0 }
        case .startup: busy[p] = 1; Task { starters = await Task.detached { Startup.list(place) }.value; busy[p] = 0 }
        case .tabs: browsers = place.fake ? [] : Tabs.open()
        case .upkeep: if chores.isEmpty { chores = Chore.all(place) }
        case .mail, .state: break
        }
    }

    // ── Choosing ──
    func pick(_ f: Find) { if let i = finds.firstIndex(where: { $0.id == f.id }) { finds[i].picked.toggle(); asking = false } }
    func pick(_ g: Group, _ on: Bool) { var l = finds; for i in l.indices where l[i].group == g { l[i].picked = on }; finds = l; asking = false }
    /// What cannot be brought back, in words, before doing it.
    func warnings(_ p: Page) -> [String] {
        let l = picked(p); var o: [String] = []; func n(_ g: Group) -> Int { l.filter { $0.group == g }.count }
        if n(.system) + n(.users) > 0 { o.append(L("Els elements del sistema s'esborren de seguida, amb la teva contrasenya.")) }; if n(.cloud) > 0 { o.append(L("Els fitxers del núvol es tornaran a baixar quan els obris.")) }; if n(.wifi) > 0 { o.append(n(.wifi) == 1 ? L("El Mac oblidarà una xarxa Wi-Fi.") : L("El Mac oblidarà \(n(.wifi)) xarxes Wi-Fi.")) }; if l.contains(where: { $0.group == .history && $0.name == "Firefox" }) { o.append(L("L'historial de Firefox no es pot recuperar.")) }
        if n(.cookies) > 0 { o.append(L("Hauràs de tornar a entrar als webs.")) }; if n(.backups) > 0 { o.append(L("Sense la còpia no podràs restaurar l'iPhone des d'aquest Mac.")) }; if n(.aiModels) > 0 { o.append(L("Hauràs de tornar a baixar els models d'IA.")) }; return o
    }

    // ── Cleaning ──
    private var gone: [Gone] = [], keepers = Set<String>(), later: Task<Void, Never>?; let wait: Double
    func clean(_ p: Page) {
        let l = picked(p); guard working == nil, !l.isEmpty else { return }; if !asking, !warnings(p).isEmpty { asking = true; return }; asking = false; run(l)
    }
    func run(_ l: [Find], then: (([Find]) -> Void)? = nil) {
        guard working == nil else { return }; settle(); working = 0; result = nil; let place = place, all = Double(max(1, l.count)); var keep = keepers; for f in l { if let t = f.twin { keep.insert(t) } }; let keepNow = keep
        Task {
            let out = await Task.detached(priority: .userInitiated) { () -> (gone: [Gone], why: [String]) in
                let r = Remover(place); var g: [Gone] = [], bad: [String] = []; let admin = l.filter { $0.how == .admin }
                for (i, f) in l.enumerated() where f.how != .admin { if i % 8 == 0 || f.bytes > 50_000_000 { let k = Double(i) / all, n = f.name; Task { @MainActor in if self.working != nil { self.working = k; self.workingOn = n } } }
                    if keepNow.contains(where: { $0 == f.path || $0.hasPrefix(f.path + "/") }) { bad.append(L("\(f.name): és la còpia que es queda")); continue }
                    do { g.append(try r.remove(f)) } catch { bad.append("\(f.name): \((error as? Refused)?.why ?? error.localizedDescription)") } }
                if !admin.isEmpty { let a = r.removeAsAdmin(admin); if a.ok { g += admin.map { Gone(find: $0, now: "", slot: nil) } } else { bad.append(a.why) } }
                return (g, bad)
            }.value
            gone = out.gone; for g in gone { if let t = g.find.twin { keepers.insert(t) } }; let ids = Set(gone.map(\.find.id)), paths = Set(gone.filter { $0.find.how == .erase || $0.find.how == .trash }.map(\.find.path)); var r = Result(); r.done = gone.count; r.failed = out.why
            for g in gone { if g.find.how == .trash { r.binned += g.find.bytes } else { r.freed += g.find.bytes } }; r.undo = gone.contains { !$0.now.isEmpty }
            withAnimation(.easeInOut(duration: 0.9)) { finds.removeAll { ids.contains($0.id) || paths.contains($0.path) }; working = nil; workingOn = ""; result = r }; then?(gone.map(\.find))
            later = Task { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)); if !Task.isCancelled { settle() } }
        }
    }
    /// The minute is over (or the app closes): what was waiting is deleted for good. What went to the Trash stays there.
    func settle() {
        later?.cancel(); later = nil; let l = gone.filter { $0.slot != nil }; let freed = gone.filter { $0.find.how != .trash }.reduce(0) { $0 + $1.find.bytes }; guard !gone.isEmpty else { return }; gone = []; result?.undo = false; total += freed; store.set(Int(min(total, UInt64(Int.max))), forKey: "freed")
        guard !l.isEmpty else { return }; let r = Remover(place), left = Task.detached(priority: .utility) { l.filter { !r.destroy($0) }.count }; Task { let n = await left.value; if n > 0 { result?.failed.append(n == 1 ? L("1 element no s'ha pogut acabar d'esborrar") : L("\(n) elements no s'han pogut acabar d'esborrar")) } }
    }
    func undo() {
        guard working == nil, !gone.isEmpty else { return }; later?.cancel(); let l = gone; gone = []; let r = Remover(place)
        Task { let back = await Task.detached { l.filter { r.putBack($0) } }.value; for g in back { if let t = g.find.twin { keepers.remove(t) } }; let have = Set(finds.map(\.id)); withAnimation(.spring(duration: 0.6)) { finds += back.map(\.find).filter { !have.contains($0.id) && page.groups.contains($0.group) }; result = Result(done: back.count, failed: back.count < l.filter { !$0.now.isEmpty }.count ? [L("Alguns elements són a la Paperera: al seu lloc ja n'hi havia de nous")] : [], undone: true) }
            apps = []; looked.remove(.apps); if page == .apps { look(.apps) } }
    }
    func dismiss() { settle(); result = nil }
    func sweep() { let r = Remover(place); Task.detached(priority: .background) { r.sweepLeftovers() } }

    // ── Apps ──
    @Published private(set) var apps: [AppInfo] = []
    @Published private(set) var chosen: AppInfo?
    @Published private(set) var extras: [Find] = []
    @Published private(set) var updates: [Update]?
    @Published private(set) var updating = false
    @Published private(set) var macUpdates: [String] = []
    func choose(_ a: AppInfo?) { chosen = a; extras = []; guard let a else { return }; let p = place, o = apps; Task { let e = await Task.detached { Apps.belongings(a, p, others: o) }.value; if chosen == a { extras = e } } }
    func toggleExtra(_ f: Find) { if let i = extras.firstIndex(of: f) { extras[i].picked.toggle() } }
    func quit(_ a: AppInfo) { NSRunningApplication.runningApplications(withBundleIdentifier: a.id).forEach { $0.terminate() }; Task { try? await Task.sleep(nanoseconds: 1_500_000_000); if NSRunningApplication.runningApplications(withBundleIdentifier: a.id).isEmpty, let i = apps.firstIndex(where: { $0.path == a.path }) { apps[i].open = false; if chosen?.path == a.path { chosen = apps[i] } } } }
    func uninstall() {
        guard let a = chosen, working == nil else { return }; if !place.fake, !NSRunningApplication.runningApplications(withBundleIdentifier: a.id).isEmpty { result = Result(failed: [L("Tanca \(a.name) abans de desinstal·lar-la")]); return }
        let app = Find(path: a.path, group: .leftovers, name: a.name, bytes: a.bytes, how: .trash, app: a.id), l = extras.filter(\.picked)
        // Its data only goes once the app itself is gone
        let rest: ([Find]) -> Void = { [weak self] d in guard let s = self, d.contains(where: { $0.path == a.path }) else { return }; s.apps.removeAll { $0.path == a.path }; s.chosen = nil; s.extras = [] }
        settle(); if (try? FileManager.default.attributesOfItem(atPath: a.path)[.ownerAccountID] as? Int) == 0 {       // belongs to the system: macOS asks for the password itself
            NSWorkspace.shared.recycle([URL(fileURLWithPath: a.path)]) { m, e in Task { @MainActor in if e == nil, !m.isEmpty { rest([app]); if !l.isEmpty { self.run(l) } else { self.result = Result(binned: a.bytes, done: 1) } } else { self.result = Result(failed: [L("\(a.name): macOS no ha deixat treure-la")]) } } }; return }
        if place.fake || access((a.path as NSString).deletingLastPathComponent, W_OK) == 0 { run([app] + l, then: rest) } else { result = Result(failed: [L("No tens permís per treure \(a.name)")]) }
    }
    func checkUpdates() { guard !updating else { return }; updating = true; let l = apps; Task { async let a = Apps.updates(l); async let b = Apps.system(); updates = await a; macUpdates = await b; updating = false } }

    // ── The rest ──
    @Published private(set) var starters: [Starter] = []
    @Published private(set) var permits: [Permit] = []
    @Published private(set) var browsers: [String] = []
    @Published private(set) var tabs: [Tab] = []
    @Published private(set) var tabNote: String?
    @Published private(set) var chores: [Chore] = []
    @Published private(set) var choreState: [String: String] = [:]
    func turn(_ s: Starter, _ on: Bool) { let p = place; Task { let e = await Task.detached { p.fake ? nil : Startup.set(s, on) }.value; if e == nil, let i = starters.firstIndex(where: { $0.id == s.id }) { starters[i].on = on } else if let e { result = Result(failed: [e == "-128" ? L("Has cancel·lat la contrasenya") : L("No s'ha pogut canviar \(s.name)")]) } } }
    func revoke(_ x: Permit) { Task { if await Task.detached(operation: { Privacy.revoke(x) }).value { permits.removeAll { $0 == x } } else { result = Result(failed: [L("macOS no ha deixat treure el permís de \(x.app)")]) } } }
    func readTabs() { let b = browsers; busy[.tabs] = 1; Task { let r = await Task.detached { b.map { Tabs.list($0) } }.value; tabs = r.flatMap(\.tabs); tabNote = r.contains { $0.denied } ? L("Falta permís: Configuració → Privacitat → Automatització → Panorama.") : tabs.isEmpty ? L("Cap pestanya oberta.") : nil; busy[.tabs] = 0 } }
    func closeTabs(_ l: [Tab]) { Task { let n = await Task.detached { Tabs.close(l) }.value; readTabs(); tabNote = n == 1 ? L("1 tancada") : L("\(n) tancades") } }
    func run(_ h: Chore) { guard choreState[h.id] != "…" else { return }; choreState[h.id] = "…"; Task { let e = await Task.detached { h.run() }.value; choreState[h.id] = e ?? "" } }

    @Published var box = Mailbox()
    @Published private(set) var report: Mailbox.Report?
    @Published private(set) var mailBusy: Double?
    @Published private(set) var mailNote: String?
    func readMail() { guard mailBusy == nil else { return }; if box.host.isEmpty { box.host = Mailbox.server(box.user) ?? "" }; guard !box.host.isEmpty else { mailNote = L("Escriu el servidor IMAP del teu correu."); return }; mailBusy = 0; mailNote = nil; let b = box
        Task { do { report = try await b.look { k in Task { @MainActor in if self.mailBusy != nil { self.mailBusy = k } } } } catch { mailNote = (error as? Bother)?.text ?? L("No s'ha pogut llegir el correu.") }; mailBusy = nil } }
    func moveMail(_ s: Sender, archive: Bool) { guard mailBusy == nil, let r = report else { return }; mailBusy = 0; let b = box; Task { do { try await b.move(s.uids, to: archive ? r.all : r.bin, valid: r.valid); report?.senders.removeAll { $0 == s }; let n = s.uids.count, k = formatCount(n); mailNote = archive ? n == 1 ? L("1 missatge de \(s.name) arxivat") : L("\(k) missatges de \(s.name) arxivats") : n == 1 ? L("1 missatge de \(s.name) a la paperera del correu") : L("\(k) missatges de \(s.name) a la paperera del correu") } catch { mailNote = (error as? Bother)?.text ?? L("No s'ha pogut fer.") }; mailBusy = nil } }
    func forgetMail() { box = Mailbox(); report = nil; mailNote = nil }

    @Published private(set) var vitals: Vitals?
    private var viewers = Set<String>(), beat: Timer?, reading = false; private let pulse = Pulse(), q = DispatchQueue(label: "pulse", qos: .utility)
    /// Reads the Mac's state once a second, only while a screen showing it is open.
    func watch(_ on: Bool, _ who: String) {
        if on { viewers.insert(who) } else { viewers.remove(who) }; if viewers.isEmpty { beat?.invalidate(); beat = nil; return }; guard beat == nil else { return }; tick(); beat = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } } }
    private func tick() { if viewers == ["page"], !seen { return }; guard !reading else { return }; reading = true; let p = pulse; nonisolated(unsafe) let pp = p; q.async { let v = pp.read(); Task { @MainActor in self.vitals = v; self.reading = false } } }
    /// Asks the app to close, like ⌘Q; it can still ask to save.
    func close(_ h: Vitals.Hog) { NSRunningApplication(processIdentifier: h.pid)?.terminate() }
}
