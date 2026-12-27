import AppKit
import CoreServices

/// Which apps exist and which are open, so that nothing of theirs is mistaken for rubbish.
struct Census {
    var ids: Set<String> = [], names: Set<String> = [], open: Set<String> = [], openNames: Set<String> = []
    static func take(_ p: Place) -> Census {
        var c = Census(); for a in Apps.bundles(p) + (p.fake ? [] : Apps.system()) { c.names.insert(Apps.name(a).lowercased()); if let i = Apps.info(a)["CFBundleIdentifier"] as? String { c.ids.insert(i.lowercased()) } }
        if !p.fake { for r in NSWorkspace.shared.runningApplications { if let i = r.bundleIdentifier { c.open.insert(i.lowercased()); c.ids.insert(i.lowercased()) }; if let n = r.localizedName { c.openNames.insert(n.lowercased()) } } }
        return c
    }
    static func running(_ p: Place) -> Census { var c = Census(); if !p.fake { for r in NSWorkspace.shared.runningApplications { if let i = r.bundleIdentifier { c.open.insert(i.lowercased()) }; if let n = r.localizedName { c.openNames.insert(n.lowercased()) } } }; return c }
    func isOpen(_ s: String) -> Bool { let l = s.lowercased(); if let k = ["bravesoftware": "brave browser", "mozilla": "firefox", "google": "google chrome"][l], openNames.contains(k) { return true }; return open.contains { l == $0 || l.hasPrefix($0 + ".") } || openNames.contains(l) }
    /// Installed itself, or a helper of something installed.
    func knows(_ id: String) -> Bool { let l = id.lowercased(); return ids.contains { l == $0 || l.hasPrefix($0 + ".") || $0.hasPrefix(l + ".") } }
    /// Same maker as something installed: com.vendor.*
    func vendor(_ id: String) -> Bool { let v = id.lowercased().split(separator: ".").prefix(2).joined(separator: ".") + "."; return ids.contains { $0.hasPrefix(v) } }
}

enum Junk {
    private static func nice(_ n: String) -> String { let known = ["ms-playwright": L("Navegadors de Playwright"), "Homebrew": "Homebrew", "pip": "Python (pip)", "CocoaPods": "CocoaPods", "Yarn": "Yarn", "go-build": "Go", "com.apple.dt.Xcode": "Xcode", "puppeteer": L("Navegadors de Puppeteer")]; if let k = known[n] { return k }; let c = n.split(separator: "."); return c.count >= 3 && c[0].count <= 4 ? c.dropFirst(2).joined(separator: " ").capitalized : n }
    static let slow: Set<String> = ["ccache", "sccache", "Gradle"]      // safe to clear, but the next builds take much longer
    static let tools: Set<String> = ["ccache", "sccache", "dotslash", "ReactNative", "bazel", "Bazel", "gopls", "JetBrains", "turbo", "eas-cli", "expo", "ms-playwright", "ms-playwright-go", "Homebrew", "pip", "CocoaPods", "Yarn", "go-build", "node-gyp", "typescript", "electron", "electron-builder", "deno", "bun", "pnpm", "puppeteer", "firebase", "mongodb-binaries", "vscode-ripgrep", "uv", "poetry", "composer", "org.swift.swiftpm", "Google/AndroidStudio"]
    static let manual: Set<String> = ["ms-playwright", "ms-playwright-go", "puppeteer", "firebase", "mongodb-binaries", "vscode-ripgrep"]      // these do not come back by themselves
    static let ai: Set<String> = ["claude", "com.anthropic.claudefordesktop", "com.openai.chat", "com.openai.codex", "opencode", "cursor", "com.todesktop.230313mzl4w4u92", "claude-cli-nodejs", "windsurf", "copilot"]

    static func caches(_ p: Place, _ c: Census) -> [Find] { Look.sized(cacheList(p, c), min: 1_000_000) }
    /// Found, not measured yet
    static func cacheList(_ p: Place, _ c: Census) -> [Find] {
        var o: [Find] = []
        for d in Look.kids(p.caches) { let n = (d as NSString).lastPathComponent, l = n.lowercased()
            if l.hasPrefix("app.panorama") || l == "panorama" || ["cloudkit", "com.apple.homekit", "familycircle", "com.apple.ap.adprivacyd", "com.apple.containermanagerd"].contains(l) { continue }
            let apple = l.hasPrefix("com.apple."), open = c.isOpen(n), g: Group = ai.contains(l) ? .aiJunk : tools.contains(n) ? .toolCache : .appCache
            o.append(Find(path: d, group: g, name: nice(n), note: open ? L("L'app és oberta: tanca-la abans") : apple ? L("És de macOS: millor deixar-ho") : manual.contains(n) ? L("S'han de tornar a instal·lar a mà") : slow.contains(n) ? L("Les pròximes compilacions seran més lentes") : "", bytes: 0, picked: !open && !apple && !manual.contains(n) && !slow.contains(n), app: n))
        }
        // Tools that keep theirs in the home folder
        for (d, n) in [(".npm/_cacache", "npm"), (".npm/_npx", "npx"), (".gradle/caches", "Gradle"), (".gradle/daemon", L("Registres de Gradle")), (".bun/install/cache", "Bun"), (".cargo/registry/cache", "Cargo"), ("Library/pnpm/store", "pnpm"), (".cocoapods/repos", L("Repositoris de CocoaPods")), (".expo/ios-simulator-app-cache", "Expo Go"), (".android/cache", "Android")] { let f = p.home + "/" + d; if Look.isDir(f) { o.append(Find(path: f, group: .toolCache, name: n, note: n == "pnpm" ? L("Els projectes hi estan enllaçats") : slow.contains(n) ? L("Les pròximes compilacions seran més lentes") : "", bytes: 0, picked: n != "pnpm" && n != "Gradle")) } }
        for d in Look.kids(p.home + "/.cache") { let n = (d as NSString).lastPathComponent, l = n.lowercased(); if ["huggingface", "kokoro", "whisper", "torch", "lm-studio"].contains(l) { continue }; o.append(Find(path: d, group: ai.contains(l) ? .aiJunk : .toolCache, name: nice(n), note: manual.contains(n) ? L("S'han de tornar a instal·lar a mà") : "~/.cache", bytes: 0, picked: tools.contains(n) && !manual.contains(n))) }
        // Apps built on a browser engine keep several caches among their data; only those folders are named
        for a in Look.kids(p.support) where Look.isDir(a) { let n = (a as NSString).lastPathComponent, open = c.isOpen(n) || c.openNames.contains { $0.contains(n.lowercased()) }
            for k in ["Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache", "CachedData", "CachedExtensionVSIXs", "Service Worker/CacheStorage", "logs"] { let d = a + "/" + k; if Look.isDir(d) { o.append(Find(path: d, group: ai.contains(n.lowercased()) || n == "ChatGPT" ? .aiJunk : k == "logs" ? .logs : .appCache, name: n, note: open ? L("L'app és oberta: tanca-la abans") : k, bytes: 0, picked: !open, app: n)) } } }
        if p.full { for a in Look.kids(p.lib + "/Containers") { let n = (a as NSString).lastPathComponent, d = a + "/Data/Library/Caches"; if n.lowercased().hasPrefix("com.apple.") || !Look.isDir(d) { continue }; for k in Look.kids(d) { o.append(Find(path: k, group: .appCache, name: nice(n), note: c.isOpen(n) ? L("L'app és oberta: tanca-la abans") : "", bytes: 0, picked: !c.isOpen(n), app: n)) } } }
        return o
    }
    static func logs(_ p: Place) -> [Find] { Look.sized(Look.kids(p.lib + "/Logs").map { Find(path: $0, group: .logs, name: ($0 as NSString).lastPathComponent, bytes: 0, picked: Look.date($0).timeIntervalSinceNow < -86_400) }, min: 10_000) }
    static func xcode(_ p: Place) -> [Find] {
        let d = p.lib + "/Developer"; var o = Look.kids(d + "/Xcode/DerivedData").map { let n = ($0 as NSString).lastPathComponent, k = n.split(separator: "-").dropLast().joined(separator: "-"); return Find(path: $0, group: .xcode, name: L("Compilació de \(k.isEmpty ? n : k)"), bytes: 0, picked: Look.date($0).timeIntervalSinceNow < -3600) }
        for (f, n) in [("iOS DeviceSupport", L("Símbols d'iPhone")), ("watchOS DeviceSupport", L("Símbols d'Apple Watch")), ("tvOS DeviceSupport", L("Símbols d'Apple TV"))] { o += Look.kids(d + "/Xcode/" + f).map { Find(path: $0, group: .xcode, name: n, note: ($0 as NSString).lastPathComponent, bytes: 0, picked: Look.date($0).timeIntervalSinceNow < -90 * 86_400) } }
        o += Look.kids(d + "/Xcode/Archives").map { Find(path: $0, group: .xcode, name: L("Arxius per publicar"), note: L("\(($0 as NSString).lastPathComponent). Els necessites per llegir errors d'apps publicades"), bytes: 0, picked: false, how: .trash) }
        if Look.isDir(d + "/CoreSimulator/Caches") { o.append(Find(path: d + "/CoreSimulator/Caches", group: .xcode, name: L("Memòria cau de simuladors"), bytes: 0)) }
        return Look.sized(o, min: 1_000_000)
    }
    /// The part of a double program (Intel + Apple) that this Mac runs, when there are exactly those two.
    static func halves(_ f: String) -> (offset: UInt64, size: UInt64, spare: UInt64)? {
        guard let h = FileHandle(forReadingAtPath: f), let d = try? h.read(upToCount: 4096), d.count > 48 else { return nil }; func w(_ i: Int) -> UInt32 { d[i..<i + 4].reduce(0) { $0 << 8 | UInt32($1) } }
        guard w(0) == 0xcafebabe, w(4) == 2 else { return nil }; let a = (0..<2).map { (cpu: w(8 + $0 * 20), at: UInt64(w(16 + $0 * 20)), n: UInt64(w(20 + $0 * 20))) }; guard let mine = a.first(where: { $0.cpu == 0x0100000c }), let other = a.first(where: { $0.cpu == 0x01000007 }) else { return nil }; return (mine.at, mine.n, other.n)
    }
    static func apps(_ p: Place, _ c: Census) -> [Find] {
        var o: [Find] = []; let mine = Set((spoken + ["en"]).flatMap { l -> [String] in let b = String(l.prefix { $0 != "-" }); return [b, l, l.replacingOccurrences(of: "-", with: "_")] }.map { $0.lowercased() } + ["base", "english", "catalan", "spanish", "french", "german", "japanese"])
        for a in Apps.bundles(p) { let i = Apps.info(a), id = i["CFBundleIdentifier"] as? String ?? ""; if id.hasPrefix("com.apple.") || access(a + "/Contents", W_OK) != 0 { continue }; let n = Apps.name(a), open = c.isOpen(id), dev = (i["CFBundleDevelopmentRegion"] as? String ?? "en").lowercased()
            for l in Look.kids(a + "/Contents/Resources") where l.hasSuffix(".lproj") { let k = ((l as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased(), b = String(k.prefix { $0 != "-" && $0 != "_" }); if mine.contains(k) || mine.contains(b) || k == dev || b == dev { continue }; o.append(Find(path: l, group: .languages, name: n, note: open ? L("L'app és oberta: tanca-la abans") : k, bytes: 0, picked: false, app: id)) }
            if let e = i["CFBundleExecutable"] as? String, let h = halves(a + "/Contents/MacOS/" + e), h.spare > 1_000_000 { o.append(Find(path: a + "/Contents/MacOS/" + e, group: .halves, name: n, note: open ? L("L'app és oberta: tanca-la abans") : "", bytes: h.spare, picked: false, how: .thin, app: id)) } }
        return Look.sized(o, min: 1000)
    }
    static func models(_ p: Place) -> [Find] {
        var o: [Find] = []; func add(_ f: String, _ n: String) { if Look.isDir(p.home + "/" + f) { o.append(Find(path: p.home + "/" + f, group: .aiModels, name: n, note: f, bytes: 0, picked: false, how: .trash)) } }
        for (f, n) in [(".ollama/models", "Ollama"), (".cache/kokoro", "Kokoro"), (".cache/whisper", "Whisper"), (".cache/torch", "PyTorch"), ("Library/Application Support/nomic.ai/GPT4All", "GPT4All"), ("Library/Application Support/Jan/data/models", "Jan"), ("Library/Application Support/MacWhisper/models", "MacWhisper")] { add(f, n) }
        for m in Look.kids(p.home + "/.cache/huggingface/hub") where (m as NSString).lastPathComponent.hasPrefix("models--") { o.append(Find(path: m, group: .aiModels, name: (m as NSString).lastPathComponent.dropFirst(8).replacingOccurrences(of: "--", with: "/"), note: "Hugging Face", bytes: 0, picked: false, how: .trash)) }
        for r in [".lmstudio/models", ".cache/lm-studio/models"] { for v in Look.kids(p.home + "/" + r) { for m in Look.kids(v) where Look.isDir(m) { o.append(Find(path: m, group: .aiModels, name: (m as NSString).lastPathComponent, note: "LM Studio", bytes: 0, picked: false, how: .trash)) } } }
        return Look.sized(o, min: 1_000_000)
    }
    static func broken(_ p: Place) -> [Find] {
        var o: [Find] = []
        for f in Look.kids(p.lib + "/Preferences") where f.hasSuffix(".plist") { let n = (f as NSString).lastPathComponent; if n.hasPrefix("com.apple.") || n.hasPrefix(".") { continue }; guard let d = FileManager.default.contents(atPath: f), !d.isEmpty else { continue }; if (try? PropertyListSerialization.propertyList(from: d, format: nil)) == nil { o.append(Find(path: f, group: .broken, name: n, note: L("No es pot llegir"), bytes: Look.size(f), how: .trash)) } }
        for s in Startup.list(p) where s.missing && s.path.hasPrefix(p.home) { o.append(Find(path: s.path, group: .broken, name: s.name, note: L("Vol obrir una app que ja no hi és"), bytes: max(1, Look.size(s.path)), how: .trash)) }
        return o
    }
    static func system(_ p: Place) -> [Find] { Look.sized((Look.kids(p.library + "/Caches").filter { !($0 as NSString).lastPathComponent.hasPrefix("com.apple.") } + Look.kids(p.library + "/Logs").filter { ($0 as NSString).lastPathComponent != "DiagnosticReports" }).map { Find(path: $0, group: .system, name: ($0 as NSString).lastPathComponent, bytes: 0, picked: false, how: .admin) } + Look.kids(p.users + "/Deleted Users").map { Find(path: $0, group: .users, name: ($0 as NSString).lastPathComponent, bytes: 0, picked: false, how: .admin) }, min: 100_000) }
    static func mail(_ p: Place) -> [Find] { p.full ? Look.sized(Look.kids(p.lib + "/Containers/com.apple.mail/Data/Library/Mail Downloads").map { Find(path: $0, group: .mail, name: Look.kids($0).first.map { ($0 as NSString).lastPathComponent } ?? ($0 as NSString).lastPathComponent, bytes: 0, how: .trash) }) : [] }
    static func bins(_ p: Place) -> [Find] {
        var o = Look.kids(p.home + "/.Trash").map { Find(path: $0, group: .trash, name: ($0 as NSString).lastPathComponent, bytes: 0) }
        for v in Look.kids(p.volumes) where Look.isDir(v) { o += Look.kids(v + "/.Trashes/\(getuid())").filter { !$0.hasSuffix(".panorama-espera") }.map { Find(path: $0, group: .trash, name: ($0 as NSString).lastPathComponent, note: (v as NSString).lastPathComponent, bytes: 0) } }
        return Look.sized(o)
    }
    static func backups(_ p: Place) -> [Find] { Look.sized(Look.kids(p.support + "/MobileSync/Backup").filter(Look.isDir).map { b in let i = NSDictionary(contentsOfFile: b + "/Info.plist"); let d = i?["Last Backup Date"] as? Date; return Find(path: b, group: .backups, name: i?["Device Name"] as? String ?? L("Còpia de seguretat"), note: d.map { L("Del \(day($0))") } ?? "", bytes: 0, picked: false, how: .trash) }) }
    static func installers(_ p: Place) -> [Find] { Look.sized(["Downloads", "Desktop"].flatMap { Look.kids(p.home + "/" + $0) }.filter { ["dmg", "pkg", "xip", "iso", "mpkg"].contains(($0 as NSString).pathExtension.lowercased()) }.map { let old = added($0).timeIntervalSinceNow < -7 * 86_400; return Find(path: $0, group: .installers, name: ($0 as NSString).lastPathComponent, note: old ? "" : L("És d'aquesta setmana"), bytes: 0, picked: old, how: .trash) }) }
    static func downloads(_ p: Place) -> [Find] { Look.sized(Look.kids(p.home + "/Downloads").filter { !($0 as NSString).lastPathComponent.hasPrefix(".") && !["dmg", "pkg", "xip", "iso", "mpkg", "download", "crdownload", "part"].contains(($0 as NSString).pathExtension.lowercased()) }.compactMap { f in let d = p.fake ? Look.date(f) : added(f); return d.timeIntervalSinceNow < -30 * 86_400 ? Find(path: f, group: .downloads, name: (f as NSString).lastPathComponent, note: L("Del \(day(d))"), bytes: 0, picked: false, how: .trash, date: d) : nil }) }
    static func added(_ f: String) -> Date { (try? URL(fileURLWithPath: f).resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate ?? Look.date(f) }
    /// Every language of the Mac and of this app: the app can be set to one the Mac does not list.
    static var spoken: [String] { Locale.preferredLanguages + (CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] ?? []) }
    static func day(_ d: Date) -> String { d.formatted(.dateTime.day().month().year().locale(language)) }

    /// Data of apps that are no longer here. Only names that are clearly an app identifier, and only if macOS does not know that app either.
    static func leftovers(_ p: Place, _ c: Census) -> [Find] {
        var o: [Find] = []; let skip = ["group.com.apple", "com.apple.", "systemgroup.", "app.panorama", "org.swift.", "com.crashlytics", "com.google.keystone", "com.google.sdks", "io.sentry", "com.segment", "com.amplitude"]
        for (d, how) in [("Application Support", Find.How.trash), ("Preferences", .trash), ("Saved Application State", .trash), ("HTTPStorages", .trash), ("WebKit", .trash), ("Application Scripts", .trash), ("Containers", .trash), ("Group Containers", .trash)] {
            if ["Containers", "Group Containers"].contains(d) && !p.full { continue }
            for f in Look.kids(p.lib + "/" + d) { let n = (f as NSString).lastPathComponent; var id = n; for e in [".plist", ".savedState", ".binarycookies"] where id.hasSuffix(e) { id = String(id.dropLast(e.count)) }
                if d == "Group Containers", let k = id.firstIndex(of: "."), id[..<k].count == 10 { id = String(id[id.index(after: k)...]) }; if id.hasPrefix("group.") { id = String(id.dropFirst(6)) }
                let l = id.lowercased(), parts = l.split(separator: "."); guard parts.count >= 3, ["com", "org", "net", "io", "app", "co", "me", "dev", "ai", "eu", "de", "uk", "fr", "es", "cat"].contains(String(parts[0])), !skip.contains(where: { l.hasPrefix($0) }), !n.hasPrefix("."), !c.knows(id), !c.isOpen(id), Look.date(f).timeIntervalSinceNow < -30 * 86_400 else { continue }
                if !p.fake, NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil { continue }
                let same = c.vendor(id); o.append(Find(path: f, group: .leftovers, name: id, note: same ? L("\(d). Tens una altra app del mateix fabricant") : d, bytes: 0, picked: false, how: how, app: id)) } }
        return Look.sized(o)
    }
}

/// Programs that start with the Mac.
struct Starter: Identifiable, Equatable { let path: String, label: String, name: String, program: String, missing: Bool, everyone: Bool; var on: Bool; var id: String { path } }
enum Startup {
    static func list(_ p: Place) -> [Starter] {
        let off = p.fake ? [:] : disabled(); var o: [Starter] = []
        for (d, all) in [(p.lib + "/LaunchAgents", false), (p.library + "/LaunchAgents", true), (p.library + "/LaunchDaemons", true)] { for f in Look.kids(d) where f.hasSuffix(".plist") {
            guard let i = NSDictionary(contentsOfFile: f), let l = i["Label"] as? String, !l.hasPrefix("com.apple.") else { continue }; let prog = i["Program"] as? String ?? (i["ProgramArguments"] as? [String])?.first ?? ""
            let gone = prog.hasPrefix("/") && !Look.exists(prog) && !prog.hasPrefix(p.volumes + "/"); let app = prog.range(of: ".app/").map { (String(prog[..<$0.lowerBound]) as NSString).lastPathComponent }
            o.append(Starter(path: f, label: l, name: app ?? l, program: prog, missing: gone, everyone: all, on: !(off[l] ?? (i["Disabled"] as? Bool ?? false)))) } }
        return o.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    static func disabled(_ text: String? = nil) -> [String: Bool] { var o: [String: Bool] = [:]; for l in (text ?? Look.run("/bin/launchctl", ["print-disabled", "gui/\(getuid())"]).out).split(separator: "\n") { let c = l.components(separatedBy: "\" => "); if c.count == 2, let q = c[0].firstIndex(of: "\"") { o[String(c[0][c[0].index(after: q)...])] = c[1].hasPrefix("disabled") || c[1].hasPrefix("true") } }; return o }
    /// Uses macOS's own switch: the file stays, so it can always be turned on again.
    static func set(_ s: Starter, _ on: Bool) -> String? {
        let u = getuid(), daemon = s.path.contains("/LaunchDaemons/"), t = daemon ? "system" : "gui/\(u)", a = "/bin/launchctl \(on ? "enable" : "disable") \(Look.quote(t + "/" + s.label))", b = on ? "/bin/launchctl bootstrap \(t) \(Look.quote(s.path))" : "/bin/launchctl bootout \(Look.quote(t + "/" + s.label))"
        let r = daemon ? Look.admin(a + "; " + b + " || true") : Look.run("/bin/sh", ["-c", a + "; " + b + " 2>/dev/null || true"]); return r.code == 0 ? nil : r.out
    }
}
