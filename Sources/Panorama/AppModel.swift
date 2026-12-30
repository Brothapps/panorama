import AppKit
import CScan
import SwiftUI

struct HistoryItem: Codable, Identifiable, Equatable { var path: String; var date: Date; var bytes: UInt64; var files: Int; var id: String { path } }

@MainActor final class AppModel: ObservableObject {
    enum Phase { case welcome, scanning, building, galaxy }
    @Published var phase = Phase.welcome
    /// The cleaning screens, over the map. The map stops drawing meanwhile.
    let care = Care()
    private(set) lazy var ask = Ask(care.place)
    @Published var caring = false { didSet { if caring != oldValue { view?.pause(caring); view?.window?.makeFirstResponder(caring ? nil : view); care.seen = caring; if !caring { care.watch(false, "page") } else { care.enter(care.page) } } } }
    @Published var history: [HistoryItem] = []
    @Published var scanPath = ""
    @Published var scanDirs = 0
    @Published var scanFiles = 0
    @Published var scanBytes: UInt64 = 0
    @Published var scanFraction = 0.0
    @Published var hovered: Int?
    /// Ticked in the list on the right. A new list starts with none, so nothing out of sight is ever acted on.
    @Published private(set) var marked: Set<Int> = []
    @Published private(set) var binning = false
    @Published var selected: Int?
    @Published private(set) var here = 0
    @Published var folders = false
    @Published private(set) var top: [Int] = [] { didSet { unmark() } }
    @Published var uiHidden = false
    @Published var query = ""
    @Published var results: [Int] = [] { didSet { unmark() } }
    @Published var flying = false
    struct Inside: Equatable { var name: String, size: UInt64, count: Int, file: Bool, list: [Int] = [], more = 0 }
    /// The bubble the bird is in
    @Published var inside: Inside? { didSet { unmark() } }
    @Published var fps = 0
    @Published var toast: String?
    /// The message on screen is about permissions: it carries a button to System Settings
    @Published private(set) var toastAccess = false
    @Published var errorText: String?
    @Published private(set) var tree: FileTree? { didSet { unmark() } }
    @Published var sizeTick = 0
    /// For the menu bar: the largest files of the whole scan, whatever the window is showing.
    /// They stand on their own, so the panel works while the map is out of memory.
    struct Leader: Identifiable { let id: Int; let name: String; let size: UInt64; let tag: Projects.Tag; let color: SIMD3<Float> }
    @Published private(set) var leaders: [Leader] = []
    private(set) var leaderRoot = ""

    // ── Out of memory while the window is closed ──
    private var nap: (path: String, here: Int)?, saving: Task<Bool, Never>?, unsaved = false, dozing: Task<Void, Never>?, pending: (() -> Void)?
    var asleep: Bool { nap != nil }
    /// Closing the window: the map is made sure to be on disk and leaves memory. The panel keeps its summary.
    func sleep() {
        guard let t = tree, phase == .galaxy, nap == nil else { return }
        dozing?.cancel(); dozing = Task { await job?.value
            if let s = saving, await s.value == false { unsaved = true }
            if Task.isCancelled { return }
            if unsaved { let u = Self.cacheURL(t.rootPath), s = Task.detached(priority: .utility) { t.save(u) }; saving = s; unsaved = false; if await s.value == false { unsaved = true; return } }     // cannot save: better to keep it
            if Task.isCancelled || tree !== t || phase != .galaxy { return }
            // No farewell animations: with the window closed they would never end, and they hold on to the map
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { nap = (t.rootPath, here); searchTask?.cancel(); searchTask = nil; job = nil; saving = nil; query = ""; results = []; top = []; select(nil); hovered = nil; view?.present(nil, .fresh); tree = nil }
            view?.window?.contentView?.layoutSubtreeIfNeeded(); view?.rest() }
    }
    /// Opening the window again: same map, same place.
    func wake() {
        dozing?.cancel(); dozing = nil; view?.rouse(); guard let n = nap else { return }; nap = nil; phase = .building
        Task { let t = await Task.detached(priority: .userInitiated) { FileTree.load(Self.cacheURL(n.path)) }.value
            guard phase == .building, tree == nil else { return }
            guard let t, n.here < t.count, t.isDir(n.here) else { phase = .welcome; startScan(n.path); return }
            if !history.contains(where: { $0.path == n.path }) { try? FileManager.default.removeItem(at: Self.cacheURL(n.path)); unsaved = true } else { unsaved = false }
            _ = t.projects; tree = t; here = n.here; set(.fresh) }
    }
    /// Runs now, or as soon as the map is back.
    func whenReady(_ f: @escaping () -> Void) { if tree != nil && phase == .galaxy { f() } else if nap != nil || phase == .building { pending = f } }
    @Published private(set) var disk: (total: UInt64, free: UInt64)?
    func readDisk() {
        let v = try? URL(fileURLWithPath: "/System/Volumes/Data").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        if let t = v?.volumeTotalCapacity, let f = v?.volumeAvailableCapacityForImportantUsage { disk = (UInt64(max(0, t)), UInt64(min(Int64(t), max(0, f)))) }
    }
    /// Width taken by the list on the right
    static let panel: CGFloat = 344
    weak var view: GalaxyView?
    private var scan: OpaquePointer?, scanRoot = "", timer: Timer?, searchTask: Task<Void, Never>?

    /// Self-tests keep their history and their maps apart from the user's.
    nonisolated static let testing = CommandLine.arguments.contains("--selftest") || CommandLine.arguments.contains("--ask-check")
    static let store: UserDefaults = testing ? UserDefaults(suiteName: "app.panorama.selftest") ?? .standard : .standard

    init() {
        if let d = Self.store.data(forKey: "history"), let h = try? JSONDecoder().decode([HistoryItem].self, from: d) { history = h }
        // Maps that no longer belong to any recent scan
        let keep = Set(history.map { Self.cacheURL($0.path).lastPathComponent })
        for u in (try? FileManager.default.contentsOfDirectory(at: Self.cacheDir, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == "pano" && !keep.contains(u.lastPathComponent) { try? FileManager.default.removeItem(at: u) }
    }

    // ── Scans and history ──
    nonisolated static var cacheDir: URL {
        let u = testing ? FileManager.default.temporaryDirectory.appendingPathComponent("PanoramaSelfTest", isDirectory: true) : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Panorama", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u
    }
    nonisolated static func cacheURL(_ path: String) -> URL {
        var h: UInt64 = 0xcbf29ce484222325; for b in path.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return cacheDir.appendingPathComponent(String(h, radix: 16) + ".pano")
    }
    private func saveHistory() { Self.store.set(try? JSONEncoder().encode(history), forKey: "history") }
    func clearHistory() {
        for h in history { try? FileManager.default.removeItem(at: Self.cacheURL(h.path)) }
        history = []; saveHistory(); saving = nil; unsaved = tree != nil
    }

    func chooseFolder() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false; p.showsHiddenFiles = false
        p.prompt = L("Escaneja"); p.message = L("Tria la carpeta o el disc que vols convertir en galàxia"); p.directoryURL = URL(fileURLWithPath: "/")
        p.begin { [weak self] r in if r == .OK, let u = p.url { self?.startScan(u.path) } }
    }

    func startScan(_ path: String) {
        guard scan == nil else { return }
        caring = false; nap = nil; pending = nil; tree = nil; top = []; results = []; job?.cancel(); job = nil      // the old map goes first: never two in memory
        errorText = nil; scanRoot = path; scanFraction = 0; scanDirs = 0; scanFiles = 0; scanBytes = 0; scanPath = path; phase = .scanning
        select(nil); view?.present(nil, .fresh)
        let s = cscan_start(path, Int32(min(10, max(2, ProcessInfo.processInfo.activeProcessorCount - 2)))); scan = s
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tickScan() } }
    }
    private func tickScan() {
        guard let s = scan else { return }
        var d: UInt32 = 0, f: UInt32 = 0, b: UInt64 = 0, fr = 0.0; var buf = [CChar](repeating: 0, count: 1024)
        cscan_progress(s, &d, &f, &b, &fr, &buf, 1024)
        scanDirs = Int(d); scanFiles = Int(f); scanBytes = b; scanFraction = max(scanFraction, fr); scanPath = String(cString: buf)
        guard cscan_done(s) else { return }
        timer?.invalidate(); scan = nil
        if cancelled { cancelled = false; phase = .welcome; Task.detached { _ = cscan_finish(s) }; return }
        phase = .building; let root = scanRoot
        nonisolated(unsafe) let sp = s
        Task.detached(priority: .userInitiated) {
            nonisolated(unsafe) let raw = cscan_finish(sp)
            await MainActor.run {
                guard let raw else { self.phase = .welcome; self.errorText = L("No he pogut llegir «\(root)». Comprova els permisos de la carpeta."); return }
                let t = FileTree(raw); self.present(t)
                self.remember(t)
            }
        }
    }
    private var cancelled = false
    func cancelScan() { if let s = scan { cancelled = true; cscan_cancel(s) } }

    private func remember(_ t: FileTree) {
        history.removeAll { $0.path == t.rootPath }
        history.insert(HistoryItem(path: t.rootPath, date: Date(), bytes: t.size[0], files: Int(t.raw.pointee.files)), at: 0)
        while history.count > 4 { let h = history.removeLast(); try? FileManager.default.removeItem(at: Self.cacheURL(h.path)) }
        saveHistory(); let u = Self.cacheURL(t.rootPath)
        unsaved = false; saving = Task.detached(priority: .utility) { t.save(u) }
    }
    func open(_ h: HistoryItem) {
        caring = false
        nap = nil; pending = nil; tree = nil; top = []; results = []; select(nil); view?.present(nil, .fresh); phase = .building
        Task.detached(priority: .userInitiated) {
            let t = FileTree.load(Self.cacheURL(h.path))
            await MainActor.run { if let t { self.present(t); self.unsaved = false } else { self.phase = .welcome; self.startScan(h.path) } }
        }
    }
    private func present(_ t: FileTree) {
        guard let v = view else { return }
        guard t.raw.pointee.files > 0 else { phase = .welcome; errorText = L("La carpeta «\(t.rootPath)» no té cap fitxer."); return }
        _ = v; adopt(t); if t.raw.pointee.errors > 20 { say(L("\(formatCount(Int(t.raw.pointee.errors))) carpetes sense permís. Dona Accés complet al disc per veure-ho tot."), 9, access: true) }
    }
    func adopt(_ t: FileTree) { _ = t.projects; tree = t; unsaved = true; saving = nil; query = ""; selected = nil; here = Self.unwrap(t, 0); set(.fresh) }
    func refresh() { if let p = tree?.rootPath ?? nap?.path { startScan(p) } }
    func goHome() { guard scan == nil else { return }; nap = nil; tree = nil; top = []; results = []; leaders = []; select(nil); view?.present(nil, .fresh); phase = .welcome }

    // ── Where we are and what is chosen ──
    /// Skips folders that only wrap another folder.
    nonisolated static func unwrap(_ t: FileTree, _ i: Int) -> Int { var n = i; while t.isDir(n), t.sub[n] > 1, t.isDir(n + 1), t.end(n + 1) == t.end(n) { n += 1 }; return n }
    private var job: Task<Void, Never>?
    /// Works out what to show and hands it to the view and the list together, so both always match.
    private func set(_ way: GalaxyView.Way) {
        guard let t = tree else { return }; let n = here, d = folders; job?.cancel()
        job = Task { let (s, big) = await Task.detached(priority: .userInitiated) { let s = Stage(t, root: n, folders: d), big = t.biggest(0, 150); for i in s.list + big.prefix(5) { _ = t.projects.tag(i) }; return (s, big) }.value; if Task.isCancelled { return }
            self.selected = nil; self.hovered = nil; self.top = s.list; let h = Heat(lo: max(1, big.last.map { Double(t.size[$0]) } ?? 1), hi: max(1, big.first.map { Double(t.size[$0]) } ?? 1)); self.leaders = big.prefix(5).map { Leader(id: $0, name: t.nick($0), size: t.size[$0], tag: t.projects.tag($0), color: h.color(t.size[$0])) }; self.phase = .galaxy; self.view?.present(s, way)
            self.leaderRoot = t.rootPath == "/" ? L("Tot el disc") : t.title(0)
            let p = self.pending; self.pending = nil; p?()
            if self.view?.window.map({ !$0.isVisible && !$0.isMiniaturized }) == true { self.sleep() } }
    }
    func setFolders(_ on: Bool) { if on != folders { folders = on; set(.swap) } }
    func select(_ n: Int?) { selected = n; view?.renderer.selected = n; view?.refreshQuickLook() }
    func enter(_ n: Int) {
        guard let t = tree, t.isDir(n) else { return }; let m = Self.unwrap(t, n); if m == here { view?.home(); return }
        let way: GalaxyView.Way = !folders ? .swap : t.contains(here, m) ? .into : t.contains(m, here) ? .out : .swap; here = m; set(way)
    }
    /// One step out: first let go of what is ticked, then of the chosen file, then the parent folder.
    func back() {
        if !marks.isEmpty { unmark(); return }
        if selected != nil { select(nil); view?.home(); return }
        guard let t = tree else { return }; let l = trail; if l.count > 1 { enter(l[l.count - 2]) } else if t.count > 0 { view?.home() }
    }
    var canGoBack: Bool { !marks.isEmpty || selected != nil || trail.count > 1 }
    /// Choosing in the list or in the search results.
    func pick(_ n: Int) {
        guard let t = tree else { return }
        if t.isDir(n) { query = ""; folders = true; enter(n); return }
        if view?.renderer.stage?.body(n) == nil {      // found by search: go to its folder and point it out
            here = Self.unwrap(t, Int(t.parent[n])); folders = true; query = ""; set(.swap); let j = job
            Task { await j?.value; self.select(n); self.view?.reveal(n) }; return
        }
        select(n); view?.reveal(n); view?.window?.makeFirstResponder(view)
    }
    /// From the menu bar: back to the files of the whole scan, with this one chosen.
    func show(_ n: Int) {
        guard let t = tree, phase == .galaxy else { return }
        if view?.renderer.stage?.body(n) == nil { here = Self.unwrap(t, 0); folders = false; query = ""; set(.swap); let j = job; Task { await j?.value; self.select(n); self.view?.reveal(n) } } else { select(n); view?.reveal(n) }
    }
    func step(_ d: Int) {
        guard query.isEmpty, !top.isEmpty else { return }
        let i = selected.flatMap { top.firstIndex(of: $0) }.map { min(top.count - 1, max(0, $0 + d)) } ?? 0; select(top[i]); view?.reveal(top[i])
    }
    func enterSelection() { if let n = selected { if tree?.isDir(n) == true { enter(n) } else { openTarget() } } }
    /// Trail from the root to here, without folders that only wrap another.
    var trail: [Int] { guard let t = tree else { return [] }; return t.ancestors(here).reversed().filter { $0 == here || Self.unwrap(t, $0) == $0 } }
    var target: Int? { selected }
    var targetURL: URL? { guard let t = tree, let n = target else { return nil }; return URL(fileURLWithPath: t.path(n)) }

    // ── Actions on files ──
    /// These act on the chosen file, or on the one given.
    private func existing(_ n: Int? = nil) -> URL? {
        guard let t = tree, let n = n ?? target else { return nil }; let u = URL(fileURLWithPath: t.path(n))
        if FileManager.default.fileExists(atPath: u.path) { return u }
        say(L("Aquest element ja no hi és. Torna a escanejar per actualitzar-ho.")); return nil
    }
    func openTarget(_ n: Int? = nil) { if let u = existing(n) { NSWorkspace.shared.open(u) } }
    func reveal(_ n: Int? = nil) { if let u = existing(n) { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
    func quickLook() { if existing() != nil { view?.toggleQuickLook() } }
    /// Shows this one, whether or not Quick Look was already open.
    func preview(_ n: Int) { if existing(n) != nil { select(n); view?.showQuickLook() } }

    nonisolated static func isProtected(_ path: String) -> Bool {
        let home = NSHomeDirectory(), exact: Set = ["/", "/Users", "/Applications", "/Library", "/private", "/opt", home, home + "/Library", home + "/Documents", home + "/Desktop", home + "/Downloads", home + "/Pictures", home + "/Movies", home + "/Music", home + "/Applications"]
        if exact.contains(path) { return true }
        return ["/System/", "/bin/", "/sbin/", "/usr/", "/etc/", "/private/etc/", "/private/var/db/"].contains { (path + "/").hasPrefix($0) && !path.hasPrefix("/usr/local/") }
    }
    var answer: ((NSAlert) -> NSApplication.ModalResponse)?      // only the self-test sets it
    /// Any sheet brings the app to the front, so the self-test answers without showing it
    private func ask(_ a: NSAlert, _ w: NSWindow, _ f: @escaping (NSApplication.ModalResponse) -> Void) { if let t = answer { f(t(a)) } else { a.beginSheetModal(for: w, completionHandler: f) } }
    func trash(_ n: Int? = nil) {
        guard let t = tree, let n = n ?? target, let u = existing(n), let w = view?.window else { return }
        view?.land(); if n == 0 || Self.isProtected(u.path) { say(L("«\(u.lastPathComponent)» és una carpeta del sistema: Panorama no la pot esborrar.")); return }
        let a = NSAlert(); a.alertStyle = .warning; a.messageText = L("Vols moure «\(u.lastPathComponent)» a la Paperera?")
        let k = Int(t.sub[n]) - 1, b = formatBytes(t.size[n])
        a.informativeText = (!t.isDir(n) || k < 1 ? L("Ocupa \(b). L'espai s'alliberarà quan buidis la Paperera.") : k == 1 ? L("La carpeta conté 1 element. Ocupa \(b). L'espai s'alliberarà quan buidis la Paperera.") : L("La carpeta conté \(formatCount(k)) elements. Ocupa \(b). L'espai s'alliberarà quan buidis la Paperera.")) + "\n\n\(u.path)"
        a.addButton(withTitle: L("Mou a la Paperera")); a.addButton(withTitle: L("Cancel·la")); a.buttons[0].hasDestructiveAction = true; a.buttons[0].keyEquivalent = ""; a.buttons[1].keyEquivalent = "\r"
        ask(a, w) { r in
            guard r == .alertFirstButtonReturn else { return }
            do {
                try FileManager.default.trashItem(at: u, resultingItemURL: nil)
                self.view?.explode(n); let b = t.size[n]; t.remove(n); self.results.removeAll { t.contains(n, $0) }; self.unsaved = true; self.select(nil); self.sizeTick += 1; DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { self.set(.swap) }
                self.say(L("\(formatBytes(b)) a la Paperera"))
            } catch { self.say(L("No s'ha pogut moure a la Paperera: \(error.localizedDescription)"), 6) }
        }
    }

    // ── Several at once ──
    /// The list on the right, whichever it is now.
    var listed: [Int] { flying ? inside?.list ?? [] : query.isEmpty ? top : results }
    var marks: [Int] { marked.isEmpty ? [] : listed.filter(marked.contains) }
    func mark(_ n: Int) { if marked.contains(n) { marked.remove(n) } else { marked.insert(n) } }
    func markAll(_ on: Bool) { marked = on ? Set(listed) : [] }
    private func unmark() { if !marked.isEmpty { marked = [] } }
    /// Without what is already inside another one of them, as a search can find a folder and its files.
    static func outer(_ l: [Int], _ t: FileTree) -> [Int] { var o: [Int] = []; for n in l.sorted() where o.last.map({ !t.contains($0, n) }) ?? true { o.append(n) }; return o }
    var markedBytes: UInt64 { guard let t = tree else { return 0 }; return Self.outer(marks, t).reduce(0) { $0 + t.size[$1] } }
    func copyMarked() { guard let t = tree, !marks.isEmpty else { return }; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(marks.map(t.path).joined(separator: "\n"), forType: .string) }
    func revealMarked() {
        guard let t = tree, let w = view?.window, !marks.isEmpty else { return }
        let l = marks.map { URL(fileURLWithPath: t.path($0)) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        if l.isEmpty { say(L("Aquest element ja no hi és. Torna a escanejar per actualitzar-ho.")); return }
        // The Finder opens a window for each folder
        let k = Set(l.map { $0.deletingLastPathComponent().path }).count; if k <= 5 { NSWorkspace.shared.activateFileViewerSelecting(l); return }
        let a = NSAlert(); a.messageText = L("Vols obrir \(formatCount(k)) finestres del Finder?"); a.informativeText = L("Els elements triats són en carpetes diferents."); a.addButton(withTitle: L("Obre-les")); a.addButton(withTitle: L("Cancel·la"))
        ask(a, w) { r in if r == .alertFirstButtonReturn { NSWorkspace.shared.activateFileViewerSelecting(l) } }
    }
    /// Those ticked, or the ones given.
    func trashMarked(_ these: [Int]? = nil) {
        guard !binning, let t = tree, let w = view?.window else { return }; let l = these ?? marks; if l.count == 1 { trash(l[0]); return }; if l.isEmpty { return }
        // Never a system folder, nor the one being shown or one that holds it
        let free = l.filter { $0 != 0 && !t.contains($0, here) && !Self.isProtected(t.path($0)) }, held = l.count - free.count
        let go = Self.outer(free, t).map { (n: $0, path: t.path($0)) }.filter { FileManager.default.fileExists(atPath: $0.path) }.sorted { t.size[$0.n] > t.size[$1.n] }
        if go.isEmpty { say(held > 0 ? L("Panorama no pot esborrar res del que has triat: són carpetes del sistema.") : L("Aquest element ja no hi és. Torna a escanejar per actualitzar-ho.")); return }
        view?.land(); let total = formatBytes(go.reduce(0) { $0 + t.size[$1.n] })
        let a = NSAlert(); a.alertStyle = .warning; a.messageText = go.count == 1 ? L("Vols moure «\((go[0].path as NSString).lastPathComponent)» a la Paperera?") : L("Vols moure \(formatCount(go.count)) elements a la Paperera?")
        var s = go.prefix(8).map { "\(t.nick($0.n)) · \(formatBytes(t.size[$0.n]))" }; if go.count > 8 { s.append(go.count == 9 ? L("I 1 més") : L("I \(formatCount(go.count - 8)) més")) }
        a.informativeText = L("En total, \(total). L'espai s'alliberarà quan buidis la Paperera.") + "\n\n" + s.joined(separator: "\n") + (held == 0 ? "" : "\n\n" + (held == 1 ? L("1 element és del sistema i es quedarà on és.") : L("\(formatCount(held)) elements són del sistema i es quedaran on són.")))
        a.addButton(withTitle: L("Mou a la Paperera")); a.addButton(withTitle: L("Cancel·la")); a.buttons[0].hasDestructiveAction = true; a.buttons[0].keyEquivalent = ""; a.buttons[1].keyEquivalent = "\r"
        ask(a, w) { r in
            guard r == .alertFirstButtonReturn, !self.binning else { return }; self.binning = true
            Task { let gone = await Task.detached(priority: .userInitiated) { go.filter { (try? FileManager.default.trashItem(at: URL(fileURLWithPath: $0.path), resultingItemURL: nil)) != nil }.map(\.n) }.value
                self.binning = false; let b = formatBytes(gone.reduce(0) { $0 + t.size[$1] }), bad = go.count - gone.count
                if self.tree === t, !gone.isEmpty {
                    for n in gone { self.view?.explode(n); t.remove(n) }
                    self.results.removeAll { r in gone.contains { t.contains($0, r) } }; self.unsaved = true; self.unmark(); self.select(nil); self.sizeTick += 1; DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { if self.tree === t { self.set(.swap) } }
                }
                self.say(bad == 0 ? L("\(b) a la Paperera") : bad == 1 ? L("\(b) a la Paperera. 1 element no s'ha pogut moure") : L("\(b) a la Paperera. \(formatCount(bad)) elements no s'han pogut moure"), bad == 0 ? 4 : 6) }
        }
    }

    // ── Search ──
    func runSearch() {
        searchTask?.cancel(); guard let t = tree else { return }; let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { results = []; return }
        searchTask = Task { try? await Task.sleep(nanoseconds: 120_000_000); if Task.isCancelled { return }
            let r = await Task.detached { let r = t.search(q, limit: 40); for i in r { _ = t.projects.tag(i) }; return r }.value; if !Task.isCancelled { self.results = r } }
    }

    private var toastID = 0
    func say(_ s: String, _ secs: Double = 4, access: Bool = false) {
        toastID += 1; let id = toastID; withAnimation(.easeOut(duration: 0.25)) { toast = s; toastAccess = access }
        DispatchQueue.main.asyncAfter(deadline: .now() + secs) { if self.toastID == id { withAnimation(.easeIn(duration: 0.4)) { self.toast = nil } } }
    }
    static func openPrivacy() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!) }
}
