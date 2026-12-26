import AppKit

struct Permit: Identifiable, Equatable { let service: String, client: String, app: String, what: String; var id: String { service + client } }
enum Privacy {
    static let chromium = [("Google/Chrome", "Google Chrome", "com.google.Chrome"), ("Microsoft Edge", "Microsoft Edge", "com.microsoft.edgemac"), ("BraveSoftware/Brave-Browser", "Brave", "com.brave.Browser"), ("Arc/User Data", "Arc", "company.thebrowser.Browser"), ("Vivaldi", "Vivaldi", "com.vivaldi.Vivaldi"), ("com.operasoftware.Opera", "Opera", "com.operasoftware.Opera"), ("Chromium", "Chromium", "org.chromium.Chromium")]
    /// Bookmarks and saved passwords live in other files, which are never named here.
    static func finds(_ p: Place) -> [Find] {
        var o: [Find] = []; let c = Census.running(p); func add(_ f: String, _ g: Group, _ n: String, _ note: String, _ app: String) { if Look.exists(f) { o.append(Find(path: f, group: g, name: n, note: c.isOpen(app) ? L("Tanca \(n) abans") : note, bytes: 0, picked: false, app: app)) } }
        for (d, n, id) in chromium { let r = p.support + "/" + d; for q in [r] + Look.kids(r).filter({ let k = ($0 as NSString).lastPathComponent; return k == "Default" || k.hasPrefix("Profile ") }) where Look.exists(q + "/Preferences") { let who = (q as NSString).lastPathComponent
            for f in ["History", "History-journal", "Visited Links", "Top Sites", "Shortcuts"] { add(q + "/" + f, .history, n, who, id) }; for f in ["Cookies", "Cookies-journal", "Network/Cookies", "Network/Cookies-journal"] { add(q + "/" + f, .cookies, n, who, id) } } }
        for q in Look.kids(p.support + "/Firefox/Profiles") { let who = (q as NSString).lastPathComponent; add(q + "/cookies.sqlite", .cookies, "Firefox", who, "org.mozilla.firefox")
            let db = q + "/places.sqlite"; if Look.exists(db) { o.append(Find(path: db, group: .history, name: "Firefox", note: c.isOpen("org.mozilla.firefox") ? L("Tanca \("Firefox") abans") : L("Els marcadors es queden"), bytes: Look.size(db), picked: false, how: .command(["/usr/bin/sqlite3", db, "DELETE FROM moz_historyvisits; DELETE FROM moz_places WHERE foreign_count=0; UPDATE moz_places SET visit_count=0, last_visit_date=NULL; VACUUM;"]), app: "org.mozilla.firefox")) } }
        if p.full { for f in ["History.db", "History.db-shm", "History.db-wal", "LastSession.plist"] { add(p.lib + "/Safari/" + f, .history, "Safari", "", "com.apple.Safari") }; add(p.lib + "/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies", .cookies, "Safari", "", "com.apple.Safari")
            for f in Look.kids(p.support + "/com.apple.sharedfilelist") { let n = (f as NSString).lastPathComponent; for (k, t) in [("RecentApplications", L("Apps recents")), ("RecentDocuments", L("Documents recents")), ("ApplicationRecentDocuments", L("Documents recents de cada app")), ("RecentServers", L("Servidors recents")), ("RecentHosts", L("Ordinadors recents"))] where n.contains("LSSharedFileList." + k) { o.append(Find(path: f, group: .recents, name: t, bytes: 0, picked: false)) } } }
        return Look.sized(o)
    }
    static func wifi() -> [Find] {
        let l = Look.run("/usr/sbin/networksetup", ["-listallhardwareports"]).out.split(separator: "\n"); guard let i = l.firstIndex(where: { $0.contains("Wi-Fi") }), i + 1 < l.count, let d = l[i + 1].split(separator: " ").last.map(String.init) else { return [] }
        return Look.run("/usr/sbin/networksetup", ["-listpreferredwirelessnetworks", d]).out.split(separator: "\n").dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { Find(path: "wifi:" + $0, group: .wifi, name: $0, bytes: 0, picked: false, how: .command(["/usr/sbin/networksetup", "-removepreferredwirelessnetwork", d, $0])) }
    }
    static let words = ["Camera": L("Càmera"), "Microphone": L("Micròfon"), "ScreenCapture": L("Gravar la pantalla"), "Accessibility": L("Controlar el Mac"), "SystemPolicyAllFiles": L("Accés complet al disc"), "AddressBook": L("Contactes"), "Calendar": L("Calendari"), "Reminders": L("Recordatoris"), "Photos": L("Fotos"), "ListenEvent": L("Veure què tecleges"), "AudioCapture": L("Gravar el so"), "SystemPolicyDesktopFolder": L("Escriptori"), "SystemPolicyDocumentsFolder": L("Documents"), "SystemPolicyDownloadsFolder": L("Baixades"), "SpeechRecognition": L("Reconeixement de veu"), "BluetoothAlways": "Bluetooth"]
    static func permits(_ p: Place) -> [Permit] {
        guard p.full, !p.fake else { return [] }; var o: [Permit] = []
        for db in [p.support + "/com.apple.TCC/TCC.db", p.library + "/Application Support/com.apple.TCC/TCC.db"] { for l in Look.run("/usr/bin/sqlite3", ["-readonly", "-separator", "\t", db, "SELECT service,client FROM access WHERE auth_value=2 AND client_type=0"]).out.split(separator: "\n") {
            let c = l.split(separator: "\t").map(String.init); guard c.count == 2, !c[1].hasPrefix("com.apple.") else { continue }; let s = c[0].replacingOccurrences(of: "kTCCService", with: ""); guard let w = words[s] else { continue }; let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: c[1]); let x = Permit(service: s, client: c[1], app: u.map { Apps.name($0.path) } ?? c[1], what: w); if !o.contains(x) { o.append(x) } } }
        return o.sorted { ($0.what, $0.app) < ($1.what, $1.app) }
    }
    static func revoke(_ p: Permit) -> Bool { Look.run("/usr/bin/tccutil", ["reset", p.service, p.client]).code == 0 }
}

struct Tab: Identifiable, Equatable { let browser: String, window: Int, key: String, title: String, url: String; var copy = false; var id: String { browser + "\(window)/" + key } }
/// Open pages, asked of the browser itself. macOS asks for permission the first time.
enum Tabs {
    static let browsers = [("Google Chrome", "com.google.Chrome"), ("Microsoft Edge", "com.microsoft.edgemac"), ("Brave Browser", "com.brave.Browser"), ("Safari", "com.apple.Safari")]
    static func open() -> [String] { browsers.filter { b in !NSRunningApplication.runningApplications(withBundleIdentifier: b.1).isEmpty }.map(\.0) }
    static func list(_ b: String) -> (tabs: [Tab], denied: Bool) {
        let saf = b == "Safari", js = "const a=Application('\(b)');JSON.stringify([].concat(...a.windows().map(w=>{try{return w.tabs().map((t,i)=>[w.id()|0,\(saf ? "String(t.index())" : "String(t.id())"),\(saf ? "t.name()" : "t.title()")||'',t.url()||''])}catch(e){return[]}})))"
        let r = Look.run("/usr/bin/osascript", ["-l", "JavaScript", "-e", js], seconds: 40); guard r.code == 0, let d = r.out.data(using: .utf8), let l = try? JSONSerialization.jsonObject(with: d) as? [[Any]] else { return ([], r.out.contains("-1743")) }
        return (mark(l.compactMap { t in t.count == 4 ? Tab(browser: b, window: t[0] as? Int ?? 0, key: t[1] as? String ?? "", title: t[2] as? String ?? "", url: t[3] as? String ?? "") : nil }), false)
    }
    static func mark(_ l: [Tab]) -> [Tab] { var seen = Set<String>(); return l.map { t in var t = t; let u = String(t.url.prefix { $0 != "#" }); t.copy = !u.isEmpty && u.hasPrefix("http") && !seen.insert(u).inserted; return t } }
    /// Closes a page only if it still shows the same address. From last to first: Safari only knows them by position.
    static func close(_ l: [Tab]) -> Int {
        var n = 0; for (b, g) in Dictionary(grouping: l, by: \.browser) { let saf = b == "Safari"; let q = g.sorted { (Int($0.key) ?? 0) > (Int($1.key) ?? 0) }.map { [$0.window, $0.key, $0.url] as [Any] }; guard let d = try? JSONSerialization.data(withJSONObject: q) else { continue }
            let js = "const a=Application('\(b)');let n=0;for(const [w,k,u] of \(String(decoding: d, as: UTF8.self))){try{const v=a.windows().find(x=>x.id()==w);const t=v.tabs().find(x=>String(\(saf ? "x.index()" : "x.id()"))==k);if(t&&t.url()==u){t.close();n++}}catch(e){}};n"
            n += Int(Look.run("/usr/bin/osascript", ["-l", "JavaScript", "-e", js]).out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }; return n
    }
}
