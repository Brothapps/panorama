import AppKit
import CScan

/// Where everything is looked for. The self-test points it at a pretend home; nothing in Care ever builds a path in any other way.
struct Place {
    var home = NSHomeDirectory(), apps = ["/Applications", NSHomeDirectory() + "/Applications"], library = "/Library", volumes = "/Volumes", users = "/Users", fake = false
    var lib: String { home + "/Library" }; var support: String { lib + "/Application Support" }; var caches: String { lib + "/Caches" }
    /// macOS keeps some folders (Mail, Safari, the Trash, other apps' data) closed until the person allows it.
    var full: Bool { if fake { return true }; let f = open(support + "/com.apple.TCC/TCC.db", O_RDONLY); if f >= 0 { close(f) }; return f >= 0 }
}

enum Group: String, CaseIterable, Codable, Identifiable {
    case appCache, toolCache, languages, halves, logs, xcode, broken, system, aiJunk, aiModels, mail, trash, installers, leftovers, backups, users
    case large, old, duplicates, similar, downloads, cloud
    case history, cookies, recents, wifi
    var id: String { rawValue }
    var title: String { switch self {
        case .appCache: L("Memòria cau d'apps"); case .toolCache: L("Memòria cau d'eines"); case .logs: L("Registres"); case .languages: L("Idiomes que no fas servir"); case .halves: L("Codi per a Mac Intel"); case .xcode: L("Brossa d'Xcode"); case .broken: L("Preferències i inicis trencats"); case .system: L("Memòria cau del sistema"); case .aiJunk: L("Brossa d'eines d'IA"); case .aiModels: L("Models d'IA al disc")
        case .mail: L("Adjunts del Mail"); case .trash: L("Paperera"); case .installers: L("Instal·ladors"); case .leftovers: L("Restes d'apps esborrades"); case .backups: L("Còpies d'iPhone i iPad"); case .users: L("Usuaris esborrats")
        case .large: L("Fitxers grans"); case .old: L("Fitxers grans i oblidats"); case .duplicates: L("Duplicats"); case .similar: L("Fotos semblants"); case .downloads: L("Baixades velles"); case .cloud: L("Còpies locals del núvol")
        case .history: L("Historial i memòria cau web"); case .cookies: L("Galetes i sessions"); case .recents: L("Elements recents"); case .wifi: L("Xarxes Wi-Fi desades") } }
    var about: String { switch self {
        case .appCache: L("Les apps ho tornen a crear quan ho necessiten."); case .toolCache: L("npm, Homebrew, Gradle… Es torna a baixar si cal."); case .languages: L("Traduccions dins les apps. En queden el teu idioma i l'anglès."); case .halves: L("La meitat del programa que aquest Mac no executa."); case .logs: L("Diaris d'errors que només serveixen per investigar problemes."); case .xcode: L("Compilacions i dades de depuració. Es refan en compilar.")
        case .broken: L("Fitxers il·legibles i arrencades d'apps que ja no hi són."); case .system: L("Compartida per tots els usuaris. macOS et demanarà la contrasenya."); case .aiJunk: L("Memòria cau i registres de Claude, ChatGPT, Cursor…"); case .aiModels: L("Ocupen molt. Si els treus, els hauràs de tornar a baixar.")
        case .mail: L("Còpies dels adjunts que has obert. Els originals són al correu."); case .trash: L("El que ja havies llençat."); case .installers: L("Els .dmg i .pkg que ja has fet servir."); case .leftovers: L("Dades d'apps que ja no tens. Revisa-ho abans."); case .backups: L("Si l'esborres, no podràs recuperar l'aparell des d'aquesta còpia."); case .users: L("Carpetes de comptes que es van eliminar.")
        case .large: L("Més de 100 MB."); case .old: L("Més de 100 MB i més d'un any sense obrir-los."); case .duplicates: L("Contingut idèntic, comprovat byte a byte. Sempre en queda un."); case .similar: L("Fotos quasi iguals. Sempre en queda una."); case .downloads: L("Fa més d'un mes que són a Baixades."); case .cloud: L("Treu la còpia del Mac. El fitxer continua al núvol.")
        case .history: L("Pàgines visitades i fitxers temporals del navegador."); case .cookies: L("Hauràs de tornar a entrar als webs."); case .recents: L("Les llistes de documents i apps recents."); case .wifi: L("Xarxes on el Mac es connecta sol.") } }
    var icon: String { switch self {
        case .appCache: "square.stack.3d.up.fill"; case .toolCache: "wrench.and.screwdriver.fill"; case .logs: "doc.text.fill"; case .languages: "character.bubble.fill"; case .halves: "cpu"; case .xcode: "hammer.fill"; case .broken: "bandage.fill"; case .system: "gearshape.fill"; case .aiJunk: "sparkles"; case .aiModels: "brain"; case .mail: "paperclip"; case .trash: "trash.fill"; case .installers: "shippingbox.fill"; case .leftovers: "puzzlepiece.fill"; case .backups: "iphone"; case .users: "person.crop.circle.badge.xmark"
        case .large: "scalemass.fill"; case .old: "hourglass"; case .duplicates: "doc.on.doc.fill"; case .similar: "photo.on.rectangle.angled"; case .downloads: "arrow.down.circle.fill"; case .cloud: "icloud.fill"; case .history: "clock.fill"; case .cookies: "key.fill"; case .recents: "list.bullet"; case .wifi: "wifi" } }
}

/// One thing that could go.
struct Find: Identifiable, Equatable {
    enum How: Equatable { case erase, trash, admin, evict, thin, command([String]) }        // erase: waits a minute in a holding folder, then is deleted
    var path: String, group: Group, name: String, note = "", bytes: UInt64, picked = true, how = How.erase, twin: String? = nil, date: Date? = nil, app: String? = nil
    var id: String { group.rawValue + "|" + path }
}

enum Look {
    static func isDir(_ p: String) -> Bool { var s = stat(); return lstat(p, &s) == 0 && s.st_mode & S_IFMT == S_IFDIR }
    static func exists(_ p: String) -> Bool { var s = stat(); return lstat(p, &s) == 0 }
    static func kids(_ p: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: p)) ?? []).filter { $0 != ".DS_Store" && $0 != ".localized" }.map { p + "/" + $0 } }
    static func real(_ p: String) -> String { realpath(p, nil).map { defer { free($0) }; return String(cString: $0) } ?? p }
    /// What removing it would really give back.
    static func size(_ p: String) -> UInt64 { var s = stat(); guard lstat(p, &s) == 0 else { return 0 }; return s.st_mode & S_IFMT == S_IFDIR ? cw_measure(p).bytes : own(p, UInt64(s.st_blocks) * 512 / UInt64(max(1, s.st_nlink))) }
    static func own(_ p: String, _ alloc: UInt64) -> UInt64 { let n = cw_private(p); return n < 0 ? alloc : min(alloc, UInt64(n)) }
    static func date(_ p: String) -> Date { var s = stat(); return lstat(p, &s) == 0 ? Date(timeIntervalSince1970: Double(s.st_mtimespec.tv_sec)) : .distantPast }
    /// Sizes many things at once, a few at a time.
    static func sized(_ f: [Find], min: UInt64 = 1) -> [Find] {
        var o = f; let lock = NSLock(); DispatchQueue.concurrentPerform(iterations: f.count) { i in if f[i].bytes == 0 { let n = size(f[i].path); lock.lock(); o[i].bytes = n; lock.unlock() } }; return o.filter { $0.bytes >= min }.sorted { $0.bytes > $1.bytes }
    }
    static func run(_ tool: String, _ a: [String], seconds: Double = 60) -> (code: Int32, out: String) {
        let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = a; p.standardOutput = o; p.standardError = o; p.standardInput = FileHandle.nullDevice; do { try p.run() } catch { return (-1, error.localizedDescription) }
        let stop = DispatchWorkItem { p.terminate() }; DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: stop); let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); stop.cancel(); return (p.terminationStatus, String(decoding: d, as: UTF8.self))
    }
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static func literal(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
    /// macOS shows its own password window; Panorama never sees the password.
    static func admin(_ script: String) -> (code: Int32, out: String) {
        let r = run("/usr/bin/osascript", ["-e", "do shell script \(literal(script)) with prompt \(literal(L("Panorama necessita permís per fer aquest manteniment."))) with administrator privileges"], seconds: 300); return r.out.contains("-128") ? (-128, "-128") : r
    }
}

struct Refused: Error { let why: String; init(_ w: String) { why = w } }
struct Gone: Equatable { let find: Find, now: String, slot: String? }       // slot: its holding folder; nil when it went to the Trash

/// The only door through which anything leaves the disk.
struct Remover {
    let place: Place, hold: String, census: Census
    init(_ p: Place) { place = p; census = Census.running(p); hold = p.support + "/Panorama/Espera" }

    /// Folders that are never removed themselves, and places nothing is ever removed from.
    func refuse(_ f: Find) -> String? {
        let p = f.path, h = place.home, lib = place.lib
        guard p.hasPrefix("/"), !p.contains("/../"), !p.hasSuffix("/"), Look.exists(p) else { return L("Ja no hi és") }
        let parent = (p as NSString).deletingLastPathComponent; guard Look.real(parent) == parent else { return L("La ruta passa per un enllaç") }
        if let a = f.app, f.group != .leftovers, census.isOpen(a) { return L("L'app és oberta: tanca-la abans") }
        if AppModel.isProtected(p) || place.apps.contains(p) { return L("És una carpeta del sistema") }
        let whole = ["", "/Library", "/Library/Caches", "/Library/Logs", "/Library/Application Support", "/Library/Preferences", "/Library/Containers", "/Library/Group Containers", "/Library/Developer", "/Library/Developer/Xcode", "/Library/LaunchAgents", "/Library/Mobile Documents", "/Library/CloudStorage", "/Desktop", "/Documents", "/Downloads", "/Pictures", "/Movies", "/Music", "/.Trash", "/.cache", "/Applications", "/Public"].map { h + $0 }
        if whole.contains(p) { return L("És una carpeta del sistema") }
        for bad in ["/Library/Keychains", "/Library/Accounts", "/Library/Application Support/com.apple.TCC", "/Library/Application Support/AddressBook", "/Library/Calendars", "/Library/Messages", "/Library/Photos", "/.ssh", "/.gnupg", "/.aws", "/.config"].map({ h + $0 }) where p == bad || p.hasPrefix(bad + "/") { return L("Dades que no es toquen mai") }
        if p.contains(".photoslibrary/") || p.contains(".musiclibrary/") { return L("És dins d'una fototeca") }
        switch f.how {
        case .erase:                                              // only from known places, and never the place itself
            let ok = [lib + "/Caches/", lib + "/Logs/", place.support + "/", lib + "/Containers/", lib + "/Developer/", h + "/.npm/", h + "/.gradle/", h + "/.bun/", h + "/.cargo/registry/cache", h + "/.cocoapods/repos", h + "/.expo/", h + "/.android/cache", h + "/.cache/", h + "/.Trash/", lib + "/Saved Application State/", lib + "/HTTPStorages/", lib + "/WebKit/", lib + "/Safari/", lib + "/pnpm/"]
            if f.group == .languages, p.hasSuffix(".lproj"), p.contains(".app/Contents/Resources/"), place.apps.contains(where: { p.hasPrefix($0 + "/") }) { return nil }
            let bin = p.hasPrefix(place.volumes + "/") && p.contains("/.Trashes/\(getuid())/"); if !bin && !ok.contains(where: p.hasPrefix) { return L("Fora dels llocs que es poden netejar") }
        case .admin: if ![place.library + "/Caches/", place.library + "/Logs/", place.users + "/Deleted Users/"].contains(where: p.hasPrefix) || p.contains("\n") { return L("Fora dels llocs que es poden netejar") }
        case .thin: if !place.apps.contains(where: { p.hasPrefix($0 + "/") }) || !p.contains(".app/Contents/MacOS/") { return L("Fora dels llocs que es poden netejar") }
        case .trash, .evict, .command: break
        }
        return nil
    }
    func remove(_ f: Find) throws -> Gone {
        if case .command(let c) = f.how { let r = Look.run(c[0], Array(c.dropFirst()), seconds: 300); if r.code != 0 { throw Refused(String(r.out.suffix(160))) }; return Gone(find: f, now: "", slot: nil) }
        if let w = refuse(f) { throw Refused(w) }
        // A copy may only go while its twin is still there with the very same contents
        if f.group == .duplicates { guard let t = f.twin, t != f.path, Look.exists(t), FileManager.default.contentsEqual(atPath: t, andPath: f.path) else { throw Refused(L("L'altra còpia ha canviat")) } }
        if f.group == .similar { guard let t = f.twin, t != f.path, Look.exists(t) else { throw Refused(L("L'altra foto ja no hi és")) } }
        switch f.how {
        case .trash: if place.fake { let d = place.home + "/.Trash/" + UUID().uuidString; try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true); let to = d + "/" + (f.path as NSString).lastPathComponent; guard rename(f.path, to) == 0 else { throw Refused("prova") }; return Gone(find: f, now: to, slot: nil) }
            var u: NSURL?; do { try FileManager.default.trashItem(at: URL(fileURLWithPath: f.path), resultingItemURL: &u) } catch { throw Refused(error.localizedDescription) }; return Gone(find: f, now: u?.path ?? "", slot: nil)
        case .evict: do { try FileManager.default.evictUbiquitousItem(at: URL(fileURLWithPath: f.path)) } catch { throw Refused(error.localizedDescription) }; return Gone(find: f, now: "", slot: nil)
        case .thin: return try thin(f)
        case .admin, .command: throw Refused(L("Cal la contrasenya"))
        case .erase:
            var base = hold; if let v = volume(f.path) { base = v + "/.Trashes/\(getuid())/.panorama-espera" }
            let slot = base + "/" + UUID().uuidString; try? FileManager.default.createDirectory(atPath: slot, withIntermediateDirectories: true); guard Look.isDir(slot) else { throw Refused(L("No s'ha pogut preparar la neteja")) }
            try? f.path.write(toFile: slot + "/origen.txt", atomically: true, encoding: .utf8)
            guard rename(f.path, slot + "/contingut") == 0 else { let e = errno; try? FileManager.default.removeItem(atPath: slot); throw Refused(e == EPERM || e == EACCES ? L("macOS no ho permet") : String(cString: strerror(e))) }
            return Gone(find: f, now: slot + "/contingut", slot: slot)
        }
    }
    /// Keeps only the half of a program this Mac runs. If macOS no longer accepts its signature, the original goes straight back.
    private func thin(_ f: Find) throws -> Gone {
        guard let r = Junk.halves(f.path), let app = f.path.range(of: ".app/").map({ String(f.path[..<$0.lowerBound]) + ".app" }) else { throw Refused(L("El programa ha canviat")) }
        let was = Look.run("/usr/bin/codesign", ["--verify", app]).code == 0, slot = hold + "/" + UUID().uuidString, new = slot + "/nou"; try? FileManager.default.createDirectory(atPath: slot, withIntermediateDirectories: true); try? f.path.write(toFile: slot + "/origen.txt", atomically: true, encoding: .utf8)
        var good = false; defer { if !good { try? FileManager.default.removeItem(atPath: slot) } }
        guard let h = FileHandle(forReadingAtPath: f.path), (try? h.seek(toOffset: r.offset)) != nil, let d = try? h.read(upToCount: Int(r.size)), d.count == Int(r.size), FileManager.default.createFile(atPath: new, contents: d), copyfile(f.path, new, nil, copyfile_flags_t(COPYFILE_METADATA)) == 0 else { throw Refused(L("No s'ha pogut preparar")) }
        guard rename(f.path, slot + "/contingut") == 0 else { throw Refused(L("macOS no ho permet")) }
        if rename(new, f.path) != 0 || was && Look.run("/usr/bin/codesign", ["--verify", app]).code != 0 { if rename(slot + "/contingut", f.path) != 0 { good = true }; throw Refused(L("L'app no ho admet: s'ha deixat com estava")) }
        good = true; return Gone(find: f, now: slot + "/contingut", slot: slot)
    }
    private func volume(_ p: String) -> String? { guard p.hasPrefix(place.volumes + "/") else { return nil }; return place.volumes + "/" + (p.dropFirst(place.volumes.count + 1).split(separator: "/").first.map(String.init) ?? "") }
    /// Things only the administrator may delete go together, in one question.
    func removeAsAdmin(_ l: [Find]) -> (ok: Bool, why: String) {
        for f in l { if f.how != .admin { return (false, L("Element inesperat")) }; if let w = refuse(f) { return (false, w) } }
        let s = Self.adminScript(l); let r = Look.admin(s); return (r.code == 0, r.code == -128 ? L("Has cancel·lat la contrasenya") : String(r.out.suffix(160)))
    }
    static func adminScript(_ l: [Find]) -> String { l.map { "/bin/rm -rf -- " + Look.quote($0.path) }.joined(separator: "; ") }
    /// Never over something newer.
    func putBack(_ g: Gone) -> Bool {
        guard !g.now.isEmpty else { return false }; if g.find.how == .thin { guard rename(g.now, g.find.path) == 0 else { return false }; if let s = g.slot { try? FileManager.default.removeItem(atPath: s) }; return true }
        try? FileManager.default.createDirectory(atPath: (g.find.path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard renamex_np(g.now, g.find.path, UInt32(RENAME_EXCL)) == 0 else { if g.slot != nil, !place.fake { let n = (g.now as NSString).deletingLastPathComponent + "/" + (g.find.path as NSString).lastPathComponent; if rename(g.now, n) == 0, (try? FileManager.default.trashItem(at: URL(fileURLWithPath: n), resultingItemURL: nil)) != nil, let s = g.slot { try? FileManager.default.removeItem(atPath: s) } }; return false }; if let s = g.slot { try? FileManager.default.removeItem(atPath: s) }; return true
    }
    func destroy(_ g: Gone) -> Bool { guard let s = g.slot else { return true }; return destroy(slot: s) }
    private func destroy(slot: String) -> Bool {
        let base = (slot as NSString).deletingLastPathComponent; guard base == hold || base.hasSuffix("/.panorama-espera"), UUID(uuidString: (slot as NSString).lastPathComponent) != nil, Look.isDir(slot), Look.exists(slot + "/origen.txt") else { return false }
        if (try? FileManager.default.removeItem(atPath: slot)) == nil { _ = Look.run("/bin/chmod", ["-R", "u+rwX", slot]); _ = Look.run("/usr/bin/chflags", ["-R", "nouchg", slot]); try? FileManager.default.removeItem(atPath: slot) }
        rmdir(base); return !Look.exists(slot)
    }
    /// Only what this cleaner left itself, and only if a crash cut the minute short.
    func sweepLeftovers() { for s in Look.kids(hold) { _ = destroy(slot: s) } }
}
