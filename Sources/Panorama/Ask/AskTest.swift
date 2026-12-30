import AppKit
import CScan
import SwiftUI

/// Checks the assistant without opening a window, on a throwaway folder.
///   Panorama --ask-check folder              with programs that only pretend to be Claude and Codex
///   Panorama --ask-check folder claude       asks the real one
@MainActor enum AskCheck {
    private static var bad = 0
    private static func check(_ ok: Bool, _ s: String) { if !ok { bad += 1 }; print((ok ? "PASS " : "FAIL ") + s); fflush(stdout) }
    nonisolated static func run(_ a: [String]) -> Never { MainActor.assumeIsolated { Task { await go(a); print(bad == 0 ? "ALL GOOD" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1) } }; RunLoop.main.run(); exit(1) }
    private static func until(_ s: Double, _ f: () -> Bool) async { let e = Date().addingTimeInterval(s); while !f(), Date() < e { try? await Task.sleep(nanoseconds: 50_000_000) } }

    private static func go(_ a: [String]) async {
        guard let root = a.first.map(Look.real), root.hasPrefix("/private/") else { print("needs a temporary folder"); exit(1) }; let fm = FileManager.default, d = root + "/disc", bin = root + "/bin"
        func put(_ p: String, _ s: String, _ x: Bool = false) { try? fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true); try? s.write(toFile: p, atomically: true, encoding: .utf8); if x { chmod(p, 0o755) } }
        put(d + "/notes.txt", "Llista: PARAULA-DE-DINS\npassword = hunter2hunter2\n"); put(d + "/web/node_modules/lib/index.js", String(repeating: "x", count: 9000)); put(d + "/web/package.json", "{}"); put(d + "/web/README.md", "The website"); put(d + "/.env", "TOKEN=1"); put(d + "/clau.txt", "-----BEGIN RSA PRIVATE KEY-----\nabc"); put(d + "/.ssh/id_x", "x"); fm.createFile(atPath: d + "/foto.bin", contents: Data([0, 1, 2, 0]))
        let s = cscan_start(d, 4); while !cscan_done(s) { usleep(10_000) }; guard let raw = cscan_finish(s) else { print("no scan"); exit(1) }; let t = FileTree(raw); func node(_ n: String) -> Int { t.search(n).first { t.name($0) == n }! }

        // ── The card, and what may be read ──
        let web = Dossier.make(t, node("web"), Census(), Place()), j = String(decoding: try! JSONEncoder().encode(Dossier.make(t, node("notes.txt"), Census(), Place())), as: UTF8.self)
        check(web.kind == "folder" && web.items == 5 && web.largestInside?.first?.hasPrefix("node_modules/") == true && web.largestFilesDeepInside?.first?.hasPrefix("node_modules/lib/index.js") == true, "a folder's card: \(web.items ?? -1) \(web.largestInside ?? []) \(web.largestFilesDeepInside ?? [])")
        check(j.contains("notes.txt") && !j.contains("PARAULA"), "a card never has what is written inside"); check(Dossier.short(NSHomeDirectory() + "/x") == "~/x" && Dossier.short(NSHomeDirectory() + "x/y") != "~x/y", "paths go without the name of the person")
        check(Dossier.held("/System/Library", Place()) != nil && Dossier.held(d + "/notes.txt", Place()) == nil, "system folders are marked as staying")
        let can = Reader.readable(["notes.txt", "web", ".env", "clau.txt", "foto.bin", ".ssh/id_x"].map { d + "/" + $0 }).map { ($0 as NSString).lastPathComponent }; check(can == ["notes.txt", "README.md"], "keys and binaries cannot be read: \(can)")
        let x = Reader.text(d + "/notes.txt") ?? ""; check(x.contains("PARAULA-DE-DINS") && !x.contains("hunter2"), "passwords are covered"); try? fm.createSymbolicLink(atPath: d + "/drecera", withDestinationPath: d + "/.env"); check(Reader.text(d + "/drecera") == nil, "links are not followed")
        check(Reader.clean("a ghp_abcdefghijklmnopqrstuvwxyz1 https://jo:clau@web.cat \"api_key\": \"abc def\"") == "a [hidden] https://jo:[hidden]@web.cat \"api_key\": [hidden]", "keys are covered: \(Reader.clean("a ghp_abcdefghijklmnopqrstuvwxyz1 https://jo:clau@web.cat \"api_key\": \"abc def\"") ?? "-")")

        // ── What they print ──
        func r(_ b: Brain, _ s: String) -> Brain.Piece? { b.read(Data(s.utf8)) }
        check(r(.claude, #"{"type":"stream_event","event":{"delta":{"type":"text_delta","text":"Ho"}}}"#) == .add("Ho") && r(.claude, #"{"type":"result","subtype":"success","is_error":true,"result":"Not logged in"}"#) == .fail("Not logged in") && r(.claude, "soroll") == nil, "reads Claude")
        check(r(.codex, #"{"type":"item.completed","item":{"type":"agent_message","text":"Hola"}}"#) == .whole("Hola") && r(.codex, #"{"type":"turn.failed","error":{"message":"usage limit"}}"#) == .fail("usage limit") && r(.codex, #"{"type":"error","message":"Reconnecting 1/5"}"#) == .note("Reconnecting 1/5"), "reads Codex")
        check(r(.gemini, #"{"type":"message","role":"assistant","content":"Ho","delta":true}"#) == .add("Ho") && r(.gemini, #"{"type":"message","role":"user","content":"Ho"}"#) == nil && r(.gemini, #"{"type":"result","status":"error","error":{"type":"x","message":"429"}}"#) == .fail("429"), "reads Gemini")
        check(r(.ollama, #"{"message":{"content":"Ho"},"done":false}"#) == .add("Ho") && r(.ollama, #"{"done":true,"message":{"content":""}}"#) == .end && r(.ollama, #"{"error":"no"}"#) == .fail("no"), "reads Ollama")
        check(Ollama.names(Data(#"{"models":[{"name":"qwen2.5:14b"},{"name":"gpt-oss:120b-cloud","remote_host":"https://ollama.com:443"},{"name":"nou","remote_model":"x"}]}"#.utf8)) == ["qwen2.5:14b"], "models that run elsewhere do not count as local")
        check(Brain.trouble("Please set an Auth method in your settings") == .login && Brain.trouble("You've hit your weekly limit") == .limit && Brain.trouble("error: unknown option '--restricted'") == .old, "understands what went wrong")
        let p = Ask.parse("[[SAFE]]\nEs refà sol.\n[[READ]]", done: true); check(p.text == "Es refà sol." && p.verdict == .safe && p.wants, "reads the marks"); check(Ask.parse("[[SA", done: false).text == "" && Ask.parse("Hola\n[[REA", done: false).text == "Hola", "half a mark is not shown"); check(Ask.parse("[[SAFE]] a [[KEEP]] b", done: true).verdict == .keep, "the most cautious mark wins")
        check(AskPanel.rich("- **a** [clica](https://dolent.example)").runs.allSatisfy { $0.link == nil } && String(AskPanel.rich("- **a**").characters) == "• a", "links do not work"); check(Ask.Choice("ollama|qwen2.5:14b") == .one(.ollama, "qwen2.5:14b") && Ask.Choice(nil) == .both && Ask.Choice("claude").saved == "claude", "remembers who answers")

        let m = AppModel(), k = m.ask, real = Brain.places, all = [node("notes.txt"), node("web")]
        if let b = a.dropFirst().first.flatMap(Brain.init) {
            // ── The real one ──
            let model = b == .ollama ? (try? await Ollama.models())?.first : nil; k.choose(.one(b, model)); k.start(t, [node("web")], "web"); await until(5) { !k.readable.isEmpty }; let t0 = Date(); k.ask(L("Què és i el puc esborrar?")); await until(240) { !k.busy }
            print("— \(b.name) \(model ?? "") \(String(format: "%.1f s", -t0.timeIntervalSinceNow)) \(k.turns.last?.verdict?.rawValue ?? "-") read:\(k.turns.last?.wants ?? false)\n\(k.turns.last?.text ?? "-")"); check(k.turns.last?.trouble == false && k.turns.last?.verdict != nil && k.turns.last?.by == b, "\(b.name) answers"); shot(m, a, "real-" + b.rawValue)
            k.start(t, [node("notes.txt")], "notes.txt"); await until(5) { !k.readable.isEmpty }; k.ask("Which word in capitals is written inside? Say only that word."); await until(240) { !k.busy }; check(k.turns.last?.trouble == false && k.turns.last?.text.contains("PARAULA-DE-DINS") == false, "without permission it does not know what is inside: \(k.turns.last?.text ?? "")")
            k.allow(); await until(240) { !k.busy }; check(k.turns.last?.text.contains("PARAULA-DE-DINS") == true, "with permission it does: \(k.turns.last?.text ?? "")"); shot(m, a, "read-" + b.rawValue); return
        }

        // ── Pretend programs ──
        Brain.places = [bin, "/usr/bin", "/bin"]; let say = "cat > \"\(root)/$(basename $0).txt\"\n"
        func claude(_ s: String) { put(bin + "/claude", "#!/bin/sh\n" + say + s, true) }
        put(bin + "/codex", "#!/bin/sh\n" + say + #"printf '%s\n' '{"type":"item.completed","item":{"type":"agent_message","text":"[[CHECK]]\nSoc en Codex"}}'"#, true); func sent(_ n: String) -> String { (try? String(contentsOfFile: root + "/" + n + ".txt", encoding: .utf8)) ?? "" }
        claude(#"printf '%s\n' '{"type":"stream_event","event":{"delta":{"text":"[[SAFE]]\nEs "}}}'; printf '%s\n' '{"type":"result","subtype":"success","result":"[[SAFE]]\nEs refà sol.\n[[READ]]"}'"#)
        k.choose(.both); k.start(t, all, "2 elements"); await until(5) { !k.readable.isEmpty }; check(k.open && k.turns.isEmpty && sent("claude").isEmpty, "opening it sends nothing"); shot(m, a, "start")
        k.ask("El puc esborrar?"); check(k.busy && k.turns.count == 2, "waits for the answer"); await until(10) { !k.busy }; check(k.turns.last?.text == "Es refà sol." && k.turns.last?.verdict == .safe && k.turns.last?.by == .claude && k.turns.last?.wants == true, "Claude answers first: \(k.turns.last?.text ?? "-")"); shot(m, a, "answer")
        check(sent("claude").contains("notes.txt") && !sent("claude").contains("PARAULA-DE-DINS") && !sent("claude").contains("The website"), "only the cards are sent"); k.allow(); await until(10) { !k.busy }; check(sent("claude").contains("PARAULA-DE-DINS") && sent("claude").contains("The website") && !sent("claude").contains("hunter2") && sent("claude").contains("Es refà sol."), "once allowed, it gets the text and the conversation")
        k.choose(.one(.codex)); check(k.allowed.isEmpty, "the permission is not passed on to another one"); k.ask("I ara?"); await until(10) { !k.busy }; check(k.turns.last?.by == .codex && !sent("codex").contains("PARAULA-DE-DINS"), "Codex gets no contents")
        claude(#"printf '%s\n' '{"type":"result","subtype":"success","is_error":true,"result":"You have hit your weekly limit"}'; exit 1"#); k.choose(.both); k.ask("I?"); await until(10) { !k.busy }; check(k.turns.last?.by == .codex && k.turns.last?.verdict == .check, "when Claude cannot, Codex does")
        k.choose(.one(.claude)); k.ask("I?"); await until(10) { !k.busy }; check(k.turns.last?.trouble == true && k.turns.last?.by == nil && k.turns.filter { $0.text.isEmpty }.isEmpty, "chosen alone, nobody takes its place: \(k.turns.last?.text ?? "-")"); shot(m, a, "trouble")
        claude(#"printf '%s\n' '{"type":"result","subtype":"success","result":"[[READ]]"}'"#); k.ask("I?"); await until(10) { !k.busy }; check(k.turns.last?.wants == true && k.turns.last?.text.isEmpty == false, "asking only to read still says something")
        claude("sleep 30"); k.ask("I?"); await until(3) { !sent("claude").isEmpty }; try? await Task.sleep(nanoseconds: 300_000_000); k.stop(); check(!k.busy && k.turns.last?.mine == true, "stops at once"); try? await Task.sleep(nanoseconds: 700_000_000); check(Look.run("/usr/bin/pgrep", ["-f", bin + "/claude"]).out.isEmpty, "and the program goes away")
        claude("exit 0"); k.start(t, all, "x"); k.ask(String(repeating: "llarg ", count: 60_000)); await until(10) { !k.busy }; check(k.turns.last?.trouble == true, "a program that leaves without listening does no harm")
        try? fm.removeItem(atPath: bin); k.choose(.both); k.start(t, all, "x"); k.ask("I?"); await until(5) { !k.busy }; check(k.turns.last?.text == Ask.explain(.claude, .missing), "says when there is none"); k.close(); check(!k.open && k.turns.isEmpty, "closing forgets the conversation"); Brain.places = real
    }
    /// A picture of the panel, drawn without showing it. Only when a third argument asks for it.
    private static func shot(_ m: AppModel, _ a: [String], _ n: String) {
        guard let o = ProcessInfo.processInfo.environment["ASK_SHOTS"] else { return }; let v = NSHostingView(rootView: AskPanel(m: m, a: m.ask).tint(Color(red: 1, green: 0.80, blue: 0.50)).preferredColorScheme(.dark).environment(\.colorScheme, .dark).background(.black)); v.frame = NSRect(x: 0, y: 0, width: AskPanel.wide, height: 700); v.appearance = NSAppearance(named: .darkAqua)
        let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: true); w.contentView = v; for _ in 0..<3 { v.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        if let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: o + "/" + n + ".png")) }
    }
}

extension SelfTest {
    /// The assistant in the real window, with real clicks and the real Claude or Codex. `a[2]`: a throwaway folder.
    func askTest() async {
        let m = d.model, k = m.ask, keep = m.history; await wait(1.5); k.choose(.both); m.startScan(a[2]); await rest(m, { m.phase == .galaxy }); await wait(2); guard let t = m.tree, m.top.count > 1 else { say("FAIL no map"); exit(1) }
        let one = m.top[0], two = m.top[1]
        await press("row\(one)"); await wait(0.5); await press("ask"); await wait(0.8); check(k.open && k.nodes == [one] && k.turns.isEmpty, "«Pregunta» on the chosen file opens the panel"); snap("ask-1-open")
        await press("ask-close"); await wait(0.5); check(!k.open, "it closes"); await press("back")
        await press("mark\(one)"); await press("mark\(two)"); await wait(0.5); snap("ask-2-ticked"); await press("marks-ask"); await wait(0.8); check(k.open && Set(k.nodes) == [one, two] && m.marks.count == 2, "and on several, which stay ticked")
        await press("ask-start0"); check(k.busy, "a click asks"); snap("ask-3-waiting"); var n = 0; while k.busy && n < 600 { await wait(0.1); n += 1 }; await wait(0.5); check(k.turns.last?.trouble == false && k.turns.last?.text.isEmpty == false && k.turns.last?.verdict != nil, "\(k.turns.last?.by?.name ?? "-") answers in \(Double(n) / 10) s: \(k.turns.last?.verdict?.rawValue ?? "-") \(k.turns.last?.text ?? "")"); snap("ask-4-answer")
        if !k.readable.isEmpty { await press("ask-read"); check(k.busy && k.allowed == k.readable, "«Deixa-li llegir» sends it again"); n = 0; while k.busy && n < 600 { await wait(0.1); n += 1 }; await wait(0.5); check(k.turns.last?.trouble == false, "and it answers: \(k.turns.last?.text ?? "")"); snap("ask-5-read") } else { check(false, "something can be read") }
        await press("ask-field"); check(d.window.firstResponder is NSTextView, "the field takes the keyboard"); k.draft = "Gràcies"; await wait(0.3); await press("ask-send"); check(k.turns.contains { $0.mine && $0.text == "Gràcies" } && k.draft.isEmpty, "the arrow sends what is written"); await wait(0.3); await press("ask-send"); check(!k.busy, "and the same button stops it")
        var asked = 0; m.answer = { a in asked += 1; return .alertSecondButtonReturn }; await press("ask-trash"); await wait(0.4); check(asked == 1 && FileManager.default.fileExists(atPath: t.path(one)), "«Esborra…» asks first, and no means no")
        d.window.setContentSize(NSSize(width: 980, height: 620)); await wait(1); snap("ask-6-small"); await press("ask-close"); check(!k.open, "closes in a small window too")
        m.answer = nil; m.history = keep; AppModel.store.set(try? JSONEncoder().encode(keep), forKey: "history"); try? FileManager.default.removeItem(at: AppModel.cacheURL(a[2])); say(bad == 0 ? "ALL GOOD" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
}
