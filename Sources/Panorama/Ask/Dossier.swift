import AppKit
import PDFKit

/// What the assistant is told about one thing: what the map already knows, and never what is written inside.
struct Dossier: Codable, Sendable {
    var path: String, kind: String, size: String, modified: String? = nil, lastOpened: String? = nil, belongsTo: String? = nil, appIsInstalled: Bool? = nil, appIsOpenNow: Bool? = nil, downloadedFrom: [String]? = nil
    var items: Int? = nil, largestInside: [String]? = nil, largestFilesDeepInside: [String]? = nil, mustStay: String? = nil

    static let most = 40
    private static let day: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
    /// Without the name of the person, which is in every path of their folder.
    static func short(_ p: String) -> String { let h = NSHomeDirectory(); return p == h ? "~" : p.hasPrefix(h + "/") ? "~" + p.dropFirst(h.count) : p }

    static func make(_ t: FileTree, _ n: Int, _ c: Census, _ place: Place) -> Dossier {
        let p = t.path(n), dir = t.isDir(n), tag = t.projects.tag(n), md = MDItemCreate(nil, p as CFString)
        var d = Dossier(path: short(p), kind: dir ? (p.hasSuffix(".app") ? "app" : "folder") : "file", size: formatBytes(t.size[n]))
        d.modified = t.mtime[n] > 0 ? day.string(from: Date(timeIntervalSince1970: Double(t.mtime[n]))) : nil
        d.lastOpened = (md.flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) } as? Date).map(day.string)
        if !tag.name.isEmpty { d.belongsTo = (tag.project ? "project: " : "") + tag.name; if !tag.project { if c.names.contains(tag.name.lowercased()) { d.appIsInstalled = true }; if c.isOpen(tag.name) { d.appIsOpenNow = true } } }
        // Only the site: the whole address may carry a private key
        let from = Set((md.flatMap { MDItemCopyAttribute($0, kMDItemWhereFroms) } as? [String] ?? []).compactMap { URL(string: $0)?.host }); if !from.isEmpty { d.downloadedFrom = from.sorted() }
        if dir {
            func row(_ i: Int, _ name: String) -> String { "\(name)\(t.isDir(i) ? "/" : "") · \(formatBytes(t.size[i]))" }
            d.items = Int(t.sub[n]) - 1; d.largestInside = t.children(n).sorted { t.size[$0] > t.size[$1] }.prefix(12).map { row($0, t.name($0)) }
            d.largestFilesDeepInside = t.biggest(n, 6).map { row($0, String(t.path($0).dropFirst(p.count + (p.hasSuffix("/") ? 0 : 1)))) }
        }
        d.mustStay = held(p, place); return d
    }
    /// Why it should stay whatever the assistant says.
    static func held(_ p: String, _ place: Place) -> String? {
        guard let w = Remover(place).refuse(Find(path: p, group: .large, name: "", bytes: 0, how: .trash)) else { return nil }
        return [L("Ja no hi és"), L("La ruta passa per un enllaç")].contains(w) ? nil : w
    }
}

/// Reads what is written in a file, only after the person says so. Keys and passwords never.
enum Reader {
    static let files = 8, letters = 12_000
    private static func has(_ s: String, _ r: String) -> Bool { s.range(of: r, options: [.regularExpression, .caseInsensitive]) != nil }
    static func secret(_ path: String) -> Bool {
        [path, Look.real(path)].contains { p in
            has(p, #"/(\.ssh|\.gnupg|\.aws|\.kube|\.docker|\.config|\.password-store|Keychains|Messages|Accounts|AddressBook|Calendars|Cookies|com\.apple\.TCC|Library/Mail|Library/Safari)(/|$)"#) || p.contains(".photoslibrary/")
                || has(p, #"credential|secret|password|passwd|contrase|keychain|private.?key|wallet|recovery.?(code|key)|1password|bitwarden"#)
                || has((p as NSString).lastPathComponent, #"^\.env|^\.netrc|^\.npmrc|^\.pypirc|^\.pgpass|^\.git-credentials|^id_(rsa|dsa|ecdsa|ed25519)|^auth\.json|^(login data|cookies|key4\.db|logins\.json)|\.(pem|key|p8|p12|pfx|jks|keystore|kdbx?|mobileprovision|ovpn|asc|gpg)$"#)
        }
    }
    /// Those of these that could be read; of a folder, its read-me.
    static func readable(_ paths: [String]) -> [String] {
        var o: [String] = []
        for p in paths { if o.count == files { break }
            let l = Look.isDir(p) ? Look.kids(p).filter { ($0 as NSString).lastPathComponent.lowercased().hasPrefix("readme") }.sorted().prefix(1) : [p][...]
            for f in l where !o.contains(f) && text(f, 400) != nil { o.append(f) } }
        return o
    }
    static func text(_ p: String, _ most: Int = letters) -> String? {
        var s = stat(); guard lstat(p, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_size > 0, s.st_flags & 0x4000_0000 == 0, !secret(p) else { return nil }      // 0x40000000: it is only in the cloud, and reading would download it
        let u = URL(fileURLWithPath: p), kinds: [String: NSAttributedString.DocumentType] = ["docx": .officeOpenXML, "doc": .docFormat, "rtf": .rtf, "odt": .openDocument]; var t: String?
        switch u.pathExtension.lowercased() {
        case "pdf": guard s.st_size < 200 << 20, let d = PDFDocument(url: u), !d.isLocked else { return nil }; var x = ""; for i in 0..<min(d.pageCount, 20) where x.count < most { x += (d.page(at: i)?.string ?? "") + "\n" }; t = x
        case let e where kinds[e] != nil: guard s.st_size < 30 << 20 else { return nil }; t = (try? NSAttributedString(url: u, options: [.documentType: kinds[e]!], documentAttributes: nil))?.string
        default: guard let h = FileHandle(forReadingAtPath: p) else { return nil }; defer { try? h.close() }
            guard let d = try? h.read(upToCount: most * 4), !d.contains(0) else { return nil }
            for cut in 0..<4 { if let x = String(data: d.dropLast(cut), encoding: .utf8) { t = x; break } }      // the cut may fall in the middle of a letter
        }
        guard let t, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let c = clean(t) else { return nil }; return c.count > most ? String(c.prefix(most)) + "\n[…]" : c
    }
    /// Covers what looks like a password; a private key keeps the whole file out.
    static func clean(_ s: String) -> String? {
        if has(s, "-----BEGIN [A-Z ]*PRIVATE KEY") { return nil }; var o = s
        for (r, w) in [(#"\b(sk|pk|rk)[-_][A-Za-z0-9_-]{16,}|\bgh[pousr]_[A-Za-z0-9]{20,}|\bgithub_pat_\w{20,}|\bAKIA[0-9A-Z]{16}\b|\bxox[a-z]-[\w-]{10,}|\bAIza[\w-]{30,}|\beyJ[\w-]{8,}\.[\w-]{8,}\.[\w-]+"#, "[hidden]"),
                       (#"(?i)((?:password|passwd|pwd|passphrase|secret|token|api[_-]?key|access[_-]?key|contrasenya|contraseña|mot de passe|passwort|パスワード)[\w-]*["']?\s*[:=]\s*)("[^"\n]*"|'[^'\n]*'|[^\s,;]+)"#, "$1[hidden]"), (#"(://[^/\s:@]+:)[^/\s@]+@"#, "$1[hidden]@")] { o = o.replacingOccurrences(of: r, with: w, options: .regularExpression) }
        return o
    }
}
