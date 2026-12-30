import Foundation

/// Tells which project a file belongs to or, when there is none, which app or tool put it there.
final class Projects: @unchecked Sendable {
    struct Tag: Equatable { var name: String; var project: Bool }
    private unowned let t: FileTree      // the tree owns this; holding it back would keep both in memory for ever
    private let lock = NSRecursiveLock(), home = NSHomeDirectory()
    private var marks: [Int: Bool] = [:], groups: [Int: Bool] = [:], tags: [Int: Tag] = [:]
    /// Known projects by path, and the same paths the way Claude Code writes them as folder names
    private lazy var known: (byPath: [String: String], coded: [(String, String)], groups: [String]) = findKnown()
    private let sessions = Sessions()
    init(_ t: FileTree) { self.t = t }

    func tag(_ i: Int) -> Tag { lock.lock(); defer { lock.unlock() }; if let x = tags[i] { return x }; let x = work(i); tags[i] = x; return x }

    // ── Projects ──
    private static let files: Set = [".git", "package.json", "Package.swift", "Cargo.toml", "pubspec.yaml", "go.mod", "pyproject.toml", "composer.json", "Gemfile", "pom.xml", "build.gradle"]
    static func mark(_ n: String) -> Bool { files.contains(n) || n.hasSuffix(".xcodeproj") || n.hasSuffix(".xcworkspace") }
    /// A folder is a project when it holds a repository or a build manifest.
    private func isProject(_ d: Int) -> Bool {
        if let m = marks[d] { return m }
        let m = t.children(d).contains { Self.mark(t.name($0)) }
        marks[d] = m; return m
    }
    /// A folder that gathers projects, such as ~/apps.
    private func gathers(_ d: Int) -> Bool {
        if let g = groups[d] { return g }
        let g = t.children(d).lazy.filter { self.t.isDir($0) && !self.closed(self.t.name($0)) && self.isProject($0) }.prefix(3).count == 3; groups[d] = g; return g
    }
    private func closed(_ n: String) -> Bool { n.hasPrefix(".") || n == "Library" || n == "node_modules" || n.hasSuffix(".app") }
    private static let system: Set = ["System", "private", "Applications", "Library", "usr", "bin", "sbin", "opt", "cores"]

    private func findProject(_ line: [Int]) -> String? {
        for (k, d) in line.enumerated() where t.isDir(d) {
            let n = t.title(d), p = d == 0 ? t.rootPath : ""
            if k > 0 && closed(n) || k == 1 && t.rootPath == "/" && Self.system.contains(n) { return nil }
            if d == 0 && (p == "/" || Self.system.contains { p.hasPrefix("/" + $0 + "/") } || p.split(separator: "/").contains { closed(String($0)) }) && p != "/" { return nil }
            if isProject(d) { return n }
            if gathers(d), k + 1 < line.count, t.isDir(line[k + 1]), !closed(t.name(line[k + 1])) {
                let c = line[k + 1], cn = t.name(c); if t.path(d) == home && !isProject(c) && !gathers(c) { continue }
                if isProject(c) { return cn }
                for q in line.dropFirst(k + 2) where t.isDir(q) { if closed(t.name(q)) { break }; if isProject(q) { return cn + " › " + t.name(q) } }
                return cn
            }
        }
        return nil
    }
    private func node(_ path: String) -> Int? {
        let r = t.rootPath == "/" ? "" : t.rootPath; if path == t.rootPath { return 0 }; guard path.hasPrefix(r + "/") else { return nil }
        var n = 0; for c in path.dropFirst(r.count).split(separator: "/") { guard let k = t.children(n).first(where: { t.name($0) == c }) else { return nil }; n = k }; return n
    }
    private static func code(_ p: String) -> String { String(p.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }) }
    private func findKnown() -> (byPath: [String: String], coded: [(String, String)], groups: [String]) {
        var by: [String: String] = [:], gs: [String] = []
        func look(_ d: Int, _ prefix: String, _ depth: Int) {
            for c in t.children(d) where t.isDir(c) && !closed(t.name(c)) {
                let n = prefix + t.name(c); if isProject(c) { by[t.path(c)] = n } else if gathers(c) { if depth == 0 { gs.append(t.path(c)); look(c, "", 1) } else { by[t.path(c)] = n; look(c, n + " › ", 2) } } else if depth == 1 { by[t.path(c)] = n; look(c, n + " › ", 2) }
            }
        }
        if let h = node(home) { look(h, "", 0) } else if gathers(0) { gs.append(t.rootPath); look(0, "", 1) }
        return (by, by.map { (Self.code($0.key), $0.value) }.sorted { $0.0.count > $1.0.count }, gs)
    }
    /// "-Users-me-apps-shop" → "shop"
    private func decode(_ n: String) -> String? {
        if let k = known.coded.first(where: { n == $0.0 || n.hasPrefix($0.0 + "-") }) { return k.1 }
        for g in known.groups { let c = Self.code(g) + "-"; if n.hasPrefix(c), n.count > c.count { return String(n.dropFirst(c.count)) } }
        return nil
    }
    /// A linked worktree names its repository inside its `.git` file.
    static func repository(_ git: String) -> String? {
        guard let s = try? String(contentsOfFile: git, encoding: .utf8), let a = s.range(of: "gitdir: "), let b = s.range(of: "/.git/worktrees/"), a.upperBound <= b.lowerBound else { return nil }
        return String(s[a.upperBound..<b.lowerBound])
    }
    private func worktree(_ line: [Int]) -> String? {
        for d in line.reversed() where t.isDir(d) {
            guard let g = t.children(d).first(where: { !t.isDir($0) && t.name($0) == ".git" }) else { continue }
            guard let p = Self.repository(t.path(g)) else { return nil }; return known.byPath[p] ?? (p as NSString).lastPathComponent
        }
        return nil
    }

    // ── Apps and tools ──
    private static let tools: [String: String] = [".ollama": "Ollama", ".codex": "Codex", ".claude": "Claude Code", ".gradle": "Gradle", ".npm": "npm", ".expo": "Expo", ".cocoapods": "CocoaPods", ".cargo": "Rust", ".rustup": "Rust", ".bun": "Bun", ".pnpm-store": "pnpm", ".docker": "Docker", ".vscode": "VS Code", ".cursor": "Cursor", ".nvm": "Node.js", ".android": "Android", ".Trash": L("Paperera")]
    private static let places: [String: String] = ["Downloads": L("Baixades"), "Documents": L("Documents"), "Desktop": L("Escriptori"), "Movies": L("Vídeos"), "Music": L("Música"), "Pictures": L("Imatges"), "Applications": L("Aplicacions"), "Public": L("Pública")]
    private static func plain(_ s: String) -> String {      // com.google.Chrome → Chrome
        let p = s.split(separator: "."); let n = p.count >= 3 && ["com", "org", "net", "io", "app", "dev", "group"].contains(p[0]) ? String(p[p[0] == "group" && p.count > 3 ? 3 : 2]) : s; return n.prefix(1).uppercased() + n.dropFirst()
    }
    private func owner(_ i: Int) -> String {
        let full = t.path(i), c = full.split(separator: "/").map(String.init); func after(_ s: String) -> String? { c.firstIndex(of: s).flatMap { $0 + 1 < c.count ? c[$0 + 1] : nil } }
        if let a = c.first(where: { $0.hasSuffix(".avd") }) { return L("Emulador d'Android · \(a.dropLast(4).replacingOccurrences(of: "_", with: " "))") }
        if c.contains("CoreSimulator") {
            if let u = after("Devices"), let r = c.firstIndex(of: "Devices"), let d = NSDictionary(contentsOfFile: "/" + c[0...r].joined(separator: "/") + "/" + u + "/device.plist"), let n = d["name"] as? String { return L("Simulador · \(n)") }
            return L("Simulador d'iOS")
        }
        if let r = c.first(where: { $0.hasSuffix("SimulatorRuntime") }) { let s = r.contains("watchOS") ? "watchOS" : r.contains("appleTV") || r.contains("tvOS") ? "tvOS" : r.contains("xrOS") ? "visionOS" : "iOS"; return L("Simulador · \(s)") }
        if let d = after("DerivedData") { return "Xcode · " + (d.lastIndex(of: "-").map { String(d[..<$0]) } ?? d) }
        if c.contains("Xcode.app") || full.contains("/Library/Developer/") { return "Xcode" }
        if full.hasPrefix(home + "/.local/share/claude") { return "Claude Code" }
        if full.hasPrefix(home + "/."), let f = full.dropFirst(home.count + 1).split(separator: "/").first, let n = Self.tools[String(f)] { return n }
        if let a = c.first(where: { $0.contains(".app") && ($0.hasSuffix(".app") || $0.hasSuffix(".app.bundle")) }) { let n = a.components(separatedBy: ".app")[0]; return c.contains { $0.contains("code_sign_clone") } ? L("\(n) · còpia temporal") : n }
        if let k = c.first(where: { $0.hasSuffix(".code_sign_clone") }) { return L("\(Self.plain(k)) · còpies temporals") }
        if c.contains("Homebrew") || full.hasPrefix("/opt/homebrew") { return "Homebrew" }
        let h = home.split(separator: "/").map(String.init)
        if c.count > h.count, Array(c.prefix(h.count)) == h {
            let r = Array(c.dropFirst(h.count))
            if let n = Self.tools[r[0]] { return n }
            if [".cache", ".local", ".config"].contains(r[0]) { let s = r.dropFirst().first { !["share", "state", "lib", "bin"].contains($0) }; return s.map(Self.plain) ?? L("Eines") }
            if r[0].hasPrefix(".") { return Self.plain(String(r[0].dropFirst())) }
            if r[0] == "Library" { if r.count > 1, r[1] == "Android" { return "Android SDK" }; if r.count > 2, ["Application Support", "Caches", "Containers", "Group Containers", "Logs"].contains(r[1]) { return Self.plain(r[2]) }; return L("Biblioteca") }
            if let p = Self.places[r[0]] { return p }
            return r.count > 1 || t.isDir(i) ? r[0] : L("La meva carpeta")
        }
        if full.hasPrefix("/Volumes/"), c.count > 1 { return c[1] }
        if full.hasPrefix("/Applications") { return L("Aplicacions") }
        if full.hasPrefix("/Users") { return L("Usuaris") }
        if full.hasPrefix("/private/tmp") || full.hasPrefix("/private/var/folders") { return L("Fitxers temporals") }
        if c.isEmpty || full == "/" || Self.system.contains(c[0]) { return "macOS" }
        return c.dropLast().last ?? L("Disc")
    }

    private func work(_ i: Int) -> Tag {
        if let f = Sessions.folder(t.path(i)) { return sessions.project(f).map { Tag(name: $0, project: true) } ?? Tag(name: "Claude Code · " + L("Fitxers temporals"), project: false) }
        let line = Array(t.ancestors(i).reversed())
        if t.isDir(i), gathers(i), !isProject(i) { return Tag(name: L("Carpeta de projectes"), project: false) }
        if let p = findProject(line) { return Tag(name: p, project: true) }
        for d in line where t.isDir(d) { let n = t.name(d); if n.hasPrefix("-"), let p = decode(n) { return Tag(name: p, project: true) } }
        if line.contains(where: { t.name($0).hasPrefix("worktree") }), let p = worktree(line) { return Tag(name: p, project: true) }
        return Tag(name: owner(i), project: false)
    }
}
