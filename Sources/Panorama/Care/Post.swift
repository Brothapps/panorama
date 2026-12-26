import Foundation
import Network

struct Sender: Identifiable, Equatable { let address: String; var name: String, uids: [Int], bytes: UInt64, leave: URL?; var id: String { address } }
struct Bother: Error { let text: String }

/// Talks to the mail server directly (IMAP). Nothing goes through anybody else and the password is never written down.
actor Imap {
    private let c: NWConnection; private var buf = Data(), n = 0
    init(host: String, port: UInt16 = 993, tls: Bool = true) { c = NWConnection(host: .init(host), port: .init(rawValue: port)!, using: tls ? .tls : .tcp) }
    func open() async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in var done = false; let q = DispatchQueue(label: "imap")
            c.stateUpdateHandler = { s in guard !done else { return }; switch s { case .ready: done = true; k.resume(); case .failed, .waiting: done = true; self.c.cancel(); k.resume(throwing: Bother(text: L("No puc connectar amb el servidor de correu."))); case .cancelled: done = true; k.resume(throwing: Bother(text: L("Connexió tancada."))); default: break } }
            q.asyncAfter(deadline: .now() + 20) { if !done { self.c.cancel() } }; c.start(queue: q) }
        _ = try await line()
    }
    func close() { c.cancel() }
    private func more() async throws { let d: Data = try await withCheckedThrowingContinuation { k in c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 18) { d, _, end, e in if let d, !d.isEmpty { k.resume(returning: d) } else { k.resume(throwing: Bother(text: end ? L("El servidor ha tancat la connexió.") : L("S'ha perdut la connexió."))) } } }; buf.append(d) }
    private func line() async throws -> String { while true { if let r = buf.firstRange(of: Data([13, 10])) { let l = String(decoding: buf[buf.startIndex..<r.lowerBound], as: UTF8.self); buf.removeSubrange(buf.startIndex..<r.upperBound); return l }; if buf.count > 8 << 20 { throw Bother(text: L("Resposta inesperada.")) }; try await more() } }
    /// Each reply with the blocks of text that come attached to it.
    func ask(_ s: String) async throws -> [(line: String, text: String)] {
        guard !s.contains("\r"), !s.contains("\n") else { throw Bother(text: L("Text no vàlid.")) }; n += 1; let tag = "P\(n)", d = Data("\(tag) \(s)\r\n".utf8); try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in c.send(content: d, completion: .contentProcessed { e in e == nil ? k.resume() : k.resume(throwing: Bother(text: L("S'ha perdut la connexió."))) }) }
        var o: [(String, String)] = []; while true { var l = try await line(), t = ""
            if l.hasPrefix(tag + " ") { if l.dropFirst(tag.count + 1).uppercased().hasPrefix("OK") { return o }; throw Bother(text: l.uppercased().contains("AUTH") || s.hasPrefix("LOGIN") ? L("Adreça o contrasenya incorrectes. A Gmail i iCloud cal una «contrasenya d'app».") : L("El servidor ha dit que no.")) }
            while l.hasSuffix("}"), let b = l.lastIndex(of: "{"), let k = Int(l[l.index(after: b)...].dropLast().replacingOccurrences(of: "+", with: "")), k < 4 << 20 { while buf.count < k { try await more() }; t += String(decoding: buf.prefix(k), as: UTF8.self); buf.removeFirst(k); l = String(l[..<b]) + (try await line()) }; o.append((l, t)) }
    }
}
struct Mailbox {
    var user = "", pass = "", host = "", port: UInt16 = 993, tls = true
    static func server(_ a: String) -> String? { let d = a.split(separator: "@").last.map { $0.lowercased() } ?? ""; return ["gmail.com": "imap.gmail.com", "googlemail.com": "imap.gmail.com", "icloud.com": "imap.mail.me.com", "me.com": "imap.mail.me.com", "mac.com": "imap.mail.me.com", "yahoo.com": "imap.mail.yahoo.com", "yahoo.es": "imap.mail.yahoo.com"][d] }
    static func quoted(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
    struct Report { var senders: [Sender] = [], valid = "", bin = "", all = "", spam = "", spamCount = 0, drafts = "", draftCount = 0 }
    private func enter() async throws -> Imap { let i = Imap(host: host, port: port, tls: tls); try await i.open(); _ = try await i.ask("LOGIN \(Self.quoted(user)) \(Self.quoted(host == "imap.gmail.com" ? pass.replacingOccurrences(of: " ", with: "") : pass))"); return i }
    private func select(_ i: Imap, _ box: String) async throws -> (valid: String, count: Int) { let r = try await i.ask("SELECT \(Self.quoted(box))"); let v = r.lazy.compactMap { l -> String? in l.line.range(of: "UIDVALIDITY ").map { q in String(l.line[q.upperBound...].prefix { $0.isNumber }) } }.first ?? "", c = r.lazy.compactMap { l -> Int? in let p = l.line.split(separator: " "); return p.count == 3 && p[2] == "EXISTS" ? Int(p[1]) : nil }.first ?? 0; return (v, c) }
    /// Newsletters and advertising: messages that carry a way to unsubscribe, gathered by sender.
    func look(limit: Int = 4000, _ step: @Sendable @escaping (Double) -> Void = { _ in }) async throws -> Report {
        let i = try await enter(); defer { Task { await i.close() } }; var r = Report()
        for l in try await i.ask("LIST \"\" \"*\"") { let s = l.line, low = s.lowercased(); var name = l.text; if name.isEmpty { guard s.hasSuffix("\""), let b = s.dropLast().range(of: "\" \"", options: .backwards) else { continue }; name = String(s.dropLast()[b.upperBound...]).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\") }; if low.contains("\\trash") { r.bin = name }; if low.contains("\\all") || low.contains("\\archive") { r.all = name }; if low.contains("\\junk") { r.spam = name }; if low.contains("\\drafts") { r.drafts = name } }
        if !r.spam.isEmpty { r.spamCount = try await select(i, r.spam).count }; if !r.drafts.isEmpty { r.draftCount = try await select(i, r.drafts).count }
        r.valid = try await select(i, "INBOX").valid; let ids = try await i.ask("UID SEARCH HEADER List-Unsubscribe \"\"").flatMap { $0.line.hasPrefix("* SEARCH") ? $0.line.split(separator: " ").compactMap { Int($0) } : [] }.suffix(limit); var by: [String: Sender] = [:]
        let list = Array(ids); for k in stride(from: 0, to: list.count, by: 200) { let part = list[k..<min(list.count, k + 200)]
            for l in try await i.ask("UID FETCH \(part.map(String.init).joined(separator: ",")) (UID RFC822.SIZE BODY.PEEK[HEADER.FIELDS (FROM LIST-UNSUBSCRIBE)])") { func num(_ k: String) -> Int? { l.line.range(of: k + " ").flatMap { Int(l.line[$0.upperBound...].prefix { $0.isNumber }) } }; guard let u = num("UID"), part.contains(u) else { continue }; let h = Self.headers(l.text), f = Self.from(h["from"] ?? ""); if f.address.isEmpty { continue }
                var s = by[f.address] ?? Sender(address: f.address, name: f.name, uids: [], bytes: 0, leave: nil); s.uids.append(u); s.bytes += UInt64(max(0, num("RFC822.SIZE") ?? 0)); if let x = Self.leave(h["list-unsubscribe"] ?? "") { s.leave = x }; by[f.address] = s }; step(Double(k + part.count) / Double(max(1, list.count))) }
        r.senders = by.values.sorted { ($0.uids.count, $0.address) > ($1.uids.count, $1.address) }; return r
    }
    /// Only moves: to the mail bin (the server empties it after about 30 days) or to the archive.
    func move(_ uids: [Int], from box: String = "INBOX", to dest: String, valid: String) async throws {
        guard !dest.isEmpty, !uids.isEmpty else { throw Bother(text: L("Aquest correu no té paperera coneguda.")) }; let i = try await enter(); defer { Task { await i.close() } }; guard try await select(i, box).valid == valid else { throw Bother(text: L("La bústia ha canviat. Torna a mirar-la.")) }
        for k in stride(from: 0, to: uids.count, by: 300) { _ = try await i.ask("UID MOVE \(uids[k..<min(uids.count, k + 300)].map(String.init).joined(separator: ",")) \(Self.quoted(dest))") }
    }
    static func headers(_ t: String) -> [String: String] { var o: [String: String] = [:], k = ""; for l in t.components(separatedBy: "\r\n") { if let f = l.first, f == " " || f == "\t" { o[k, default: ""] += " " + l.trimmingCharacters(in: .whitespaces) } else if let c = l.firstIndex(of: ":") { k = l[..<c].lowercased(); o[k] = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces) } }; return o }
    static func from(_ s: String) -> (name: String, address: String) { guard let a = s.lastIndex(of: "<"), let b = s[a...].firstIndex(of: ">") else { return (s, s.lowercased()) }; let m = s[s.index(after: a)..<b].lowercased(), n = words(s[..<a].trimmingCharacters(in: CharacterSet(charactersIn: " \""))); return (n.isEmpty ? m : n, m) }
    /// Only ordinary web links; a page is opened, never called behind the person's back.
    static func leave(_ s: String) -> URL? { s.split(separator: ",").compactMap { URL(string: $0.trimmingCharacters(in: CharacterSet(charactersIn: " <>"))) }.first { $0.scheme == "https" } }
    static func words(_ s: String) -> String {
        var o = s.replacingOccurrences(of: #"\?=\s+=\?"#, with: "?==?", options: .regularExpression); while let r = o.range(of: #"=\?[^?]+\?[bBqQ]\?[^?]*\?="#, options: .regularExpression) { let p = o[r].components(separatedBy: "?"); let e: String.Encoding = p[1].lowercased() == "utf-8" ? .utf8 : .isoLatin1; var d = Data()
            if p[2].lowercased() == "b" { d = Data(base64Encoded: p[3] + String(repeating: "=", count: (4 - p[3].count % 4) % 4)) ?? Data() } else { var u = Array(p[3].utf8)[...]; while let c = u.popFirst() { if c == 95 { d.append(32) } else if c == 61, u.count >= 2, let h = UInt8(String(decoding: u.prefix(2), as: UTF8.self), radix: 16) { d.append(h); u.removeFirst(2) } else { d.append(c) } } }; o.replaceSubrange(r, with: String(data: d, encoding: e) ?? "") }; return o
    }
}
