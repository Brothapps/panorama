import AppKit
import CoreServices

struct AppInfo: Identifiable, Equatable { let path: String, id: String, name: String, version: String, build: String; var bytes: UInt64 = 0; var used: Date?; let store: Bool, intel: Bool, feed: String? ; var open = false }
struct Update: Identifiable, Equatable { let name: String, from: String, to: String, url: URL?, source: String, path: String; var id: String { path + source } }

enum Apps {
    static func info(_ a: String) -> [String: Any] { NSDictionary(contentsOfFile: a + "/Contents/Info.plist") as? [String: Any] ?? [:] }
    static func name(_ a: String) -> String { ((a as NSString).lastPathComponent as NSString).deletingPathExtension }
    static func bundles(_ p: Place) -> [String] { p.apps.flatMap { r in Look.kids(r).flatMap { k -> [String] in k.hasSuffix(".app") ? [k] : Look.isDir(k) ? Look.kids(k).filter { $0.hasSuffix(".app") } : [] } } }
    static func system() -> [String] { ["/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices", "/System/Library/CoreServices/Applications"].flatMap(Look.kids).filter { $0.hasSuffix(".app") } }
    static func list(_ p: Place) -> [AppInfo] {
        let b = bundles(p), open = Set(p.fake ? [] : NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path }); var o = [AppInfo?](repeating: nil, count: b.count); let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: b.count) { k in let a = b[k], i = info(a); guard let id = i["CFBundleIdentifier"] as? String, !id.hasPrefix("com.apple.") || !p.fake && access(a + "/Contents/_MASReceipt/receipt", F_OK) == 0 else { return }
            let used = p.fake ? nil : MDItemCreate(nil, a as CFString).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
            let x = AppInfo(path: a, id: id, name: name(a), version: i["CFBundleShortVersionString"] as? String ?? "", build: i["CFBundleVersion"] as? String ?? "", bytes: Look.size(a), used: used, store: Look.exists(a + "/Contents/_MASReceipt/receipt"), intel: intel(a, i), feed: i["SUFeedURL"] as? String, open: open.contains(a)); lock.lock(); o[k] = x; lock.unlock() }
        return o.compactMap { $0 }.sorted { $0.bytes > $1.bytes }
    }
    private static func intel(_ a: String, _ i: [String: Any]) -> Bool { guard let e = i["CFBundleExecutable"] as? String, let b = Bundle(path: a), Look.exists(a + "/Contents/MacOS/" + e), let k = b.executableArchitectures?.map(\.intValue) else { return false }; return k.contains(NSBundleExecutableArchitectureX86_64) && !k.contains(NSBundleExecutableArchitectureARM64) }

    /// Everything an app left in the library: what carries its identifier, or exactly its name.
    static func belongings(_ a: AppInfo, _ p: Place, others: [AppInfo]) -> [Find] {
        let id = a.id.lowercased(), n = a.name.lowercased(); var o: [Find] = []; guard id.split(separator: ".").count >= 2 else { return [] }
        // An app that shares the identifier's beginning (com.x.app and com.x.app.pro) keeps its own things
        let longer = others.filter { $0.path != a.path }.map { $0.id.lowercased() }.filter { $0.hasPrefix(id + ".") }
        for d in ["Application Support", "Caches", "Preferences", "Preferences/ByHost", "Saved Application State", "HTTPStorages", "WebKit", "Logs", "LaunchAgents", "Application Scripts", "Containers", "Group Containers", "Cookies"] { for f in Look.kids(p.lib + "/" + d) {
            let raw = (f as NSString).lastPathComponent.lowercased(); var l = raw; if d == "Group Containers", let k = l.firstIndex(of: "."), l[..<k].count == 10 { l = String(l[l.index(after: k)...]) }; if l.hasPrefix("group.") { l = String(l.dropFirst(6)) }
            let mine = l == id || l.hasPrefix(id + ".") && !longer.contains { l == $0 || l.hasPrefix($0 + ".") }, named = n.count >= 4 && l == n && ["Application Support", "Caches", "Logs"].contains(d) && !others.contains { $0.path != a.path && $0.name.lowercased() == n }
            if mine || named { o.append(Find(path: f, group: .leftovers, name: (f as NSString).lastPathComponent, note: d, bytes: 0, how: .trash, app: a.id)) } } }
        return Look.sized(o, min: 0)
    }

    // ── Updates ──
    /// "1.10.2" is newer than "1.9"
    static func newer(_ a: String, than b: String) -> Bool { func k(_ s: String) -> [Int] { s.split { !$0.isNumber }.map { Int($0) ?? 0 } }; let x = k(a), y = k(b); for i in 0..<max(x.count, y.count) { let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0; if p != q { return p > q } }; return false }
    static func fetch(_ u: URL) async -> Data? { var r = URLRequest(url: u, timeoutInterval: 15); r.setValue("Mozilla/5.0 (Macintosh)", forHTTPHeaderField: "User-Agent"); guard let (d, s) = try? await URLSession(configuration: .ephemeral).data(for: r), (s as? HTTPURLResponse)?.statusCode == 200, d.count < 20_000_000 else { return nil }; return d }
    /// Reads the update list many apps publish (Sparkle's format).
    final class Cast: NSObject, XMLParserDelegate {
        struct Item { var build = "", short = "", url = "", channel = "", least = "" }; var items: [Item] = []; private var cur: Item?, text = ""
        static func best(_ d: Data) -> Item? { let c = Cast(), x = XMLParser(data: d); x.shouldResolveExternalEntities = false; x.delegate = c; x.parse(); let v = ProcessInfo.processInfo.operatingSystemVersion, os = "\(v.majorVersion).\(v.minorVersion)"; return c.items.filter { $0.channel.isEmpty && !$0.build.isEmpty && ($0.least.isEmpty || !Apps.newer($0.least, than: os)) }.max { Apps.newer($1.build, than: $0.build) } }
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName q: String?, attributes a: [String: String]) { text = ""; if e == "item" { cur = Item() }; if e == "enclosure", cur != nil { if let u = a["url"] { cur!.url = u }; if let b = a["sparkle:version"] { cur!.build = b }; if let s = a["sparkle:shortVersionString"] { cur!.short = s } } }
        func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName q: String?) { let t = text.trimmingCharacters(in: .whitespacesAndNewlines); switch e { case "sparkle:version": cur?.build = t; case "sparkle:shortVersionString": cur?.short = t; case "sparkle:channel": cur?.channel = t; case "sparkle:minimumSystemVersion": cur?.least = t; case "item": if let c = cur { items.append(c) }; cur = nil; default: break } }
    }
    static func updates(_ l: [AppInfo], country: String = Locale.current.region?.identifier ?? "ES") async -> [Update] {
        await withTaskGroup(of: Update?.self) { g in var o: [Update] = [], q = l.makeIterator(), n = 0
            func next() -> Bool { while let a = q.next() { if a.store { g.addTask { guard let u = URL(string: "https://itunes.apple.com/lookup?bundleId=\(a.id)&country=\(country)&entity=macSoftware"), let d = await fetch(u), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let r = (j["results"] as? [[String: Any]])?.first, let v = r["version"] as? String, newer(v, than: a.version), let t = r["trackId"] as? Int else { return nil }; return Update(name: a.name, from: a.version, to: v, url: URL(string: "macappstore://apps.apple.com/app/id\(t)"), source: "App Store", path: a.path) }; return true }
                if let f = a.feed, let u = URL(string: f), u.scheme == "https" { g.addTask { guard let d = await fetch(u), let c = Cast.best(d), newer(c.build, than: a.build) else { return nil }; return Update(name: a.name, from: a.version, to: c.short.isEmpty ? c.build : c.short, url: nil, source: L("Des de la mateixa app"), path: a.path) }; return true } }; return false }
            for _ in 0..<8 where next() { n += 1 }; while n > 0 { if let x = await g.next(), let u = x { o.append(u) }; n -= 1; if next() { n += 1 } }
            return o.sorted { $0.name < $1.name } }
    }
    static func system() async -> [String] { await Task.detached { Look.run("/usr/sbin/softwareupdate", ["-l"], seconds: 90).out.split(separator: "\n").compactMap { l in l.range(of: "Title: ").map { String(l[$0.upperBound...].prefix { $0 != "," }) } } }.value }
}
