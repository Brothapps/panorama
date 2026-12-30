import Foundation

/// Who answers. The first three are programs the person already has, with their own account; Ollama runs on this Mac.
enum Brain: String, CaseIterable, Identifiable, Sendable {
    case claude, codex, gemini, ollama
    var id: String { rawValue }
    var name: String { switch self { case .claude: "Claude"; case .codex: "Codex"; case .gemini: "Gemini"; case .ollama: "Ollama" } }

    /// Where these programs get installed: an app opened from the Finder does not know the PATH of the Terminal. Only the tests change it.
    nonisolated(unsafe) static var places: [String] = {
        let h = NSHomeDirectory(), nvm = h + "/.nvm/versions/node"
        let node = ((try? FileManager.default.contentsOfDirectory(atPath: nvm)) ?? []).sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map { nvm + "/" + $0 + "/bin" }
        return [h + "/.local/bin", h + "/.claude/local", "/opt/homebrew/bin", "/usr/local/bin", h + "/.npm-global/bin", h + "/.bun/bin", h + "/.volta/bin"] + node + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    }()
    var program: String? { Self.places.lazy.map { $0 + "/" + rawValue }.first { FileManager.default.isExecutableFile(atPath: $0) } }

    enum Trouble: Error, Equatable { case missing, login, limit, old, off, empty, time, other(String) }
    static func trouble(_ s: String) -> Trouble {
        func has(_ r: String) -> Bool { s.range(of: r, options: [.regularExpression, .caseInsensitive]) != nil }
        if has(#"unknown (option|argument|configuration field)|unexpected argument|unrecognized (option|argument)|requires a newer version"#) { return .old }
        if has(#"\b(hit|reached) (your|the) .{0,40}limit|(usage|session|weekly|5-hour|rate)[ _-]limit|out of (extra )?usage|insufficient_quota|quota exceeded|resource_exhausted|\b429\b"#) { return .limit }
        if has(#"not logged in|/login|invalid api key|authentication|oauth token|credit balance|sign in|unauthorized|refresh token|set an auth method|\b401\b"#) { return .login }
        return .other(String(s.trimmingCharacters(in: .whitespacesAndNewlines).suffix(200)))
    }

    /// One line of what they print while they answer.
    enum Piece: Equatable, Sendable { case add(String), whole(String), note(String), fail(String), end }
    func read(_ line: Data) -> Piece? {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }; let type = o["type"] as? String
        func message(_ x: Any?) -> String { (x as? [String: Any])?["message"] as? String ?? x as? String ?? "" }
        switch self {
        case .claude:
            if type == "stream_event", let e = o["event"] as? [String: Any], let d = e["delta"] as? [String: Any], let t = d["text"] as? String { return .add(t) }
            guard type == "result" else { return nil }; let t = o["result"] as? String ?? ""
            return o["is_error"] as? Bool == true || o["subtype"] as? String != "success" ? .fail(t.isEmpty ? o["subtype"] as? String ?? "" : t) : .whole(t)
        case .codex:
            if type == "item.completed", let i = o["item"] as? [String: Any], i["type"] as? String == "agent_message", let t = i["text"] as? String { return .whole(t) }
            if type == "turn.failed" { return .fail(message(o["error"])) }
            return type == "error" ? .note(message(o["message"])) : nil      // it may still be trying again
        case .gemini:
            if type == "message", o["role"] as? String == "assistant", let t = o["content"] as? String { return o["delta"] as? Bool == true ? .add(t) : .whole(t) }
            if type == "result", o["status"] as? String == "error" { return .fail(message(o["error"])) }
            return type == "error" ? .note(message(o["message"])) : nil
        case .ollama:
            if let e = o["error"] { return .fail(message(e)) }
            if let t = (o["message"] as? [String: Any])?["content"] as? String, !t.isEmpty { return .add(t) }
            return o["done"] as? Bool == true ? .end : nil
        }
    }

    // ── Asking ──
    /// With no tools, no extensions and an empty folder to stand in: they only know what they are told, and can touch nothing.
    func arguments(_ exe: String, _ system: String, _ folder: String) -> [String] {
        switch self {
        case .claude: return ["-p", "--restricted", "--strict-mcp-config", "--tools", "", "--permission-mode", "dontAsk", "--permission-prompts", "none", "--no-session-persistence", "--model", "sonnet", "--output-format", "stream-json", "--verbose", "--include-partial-messages", "--system-prompt", system]
        case .codex:
            // Even without a terminal it can open pictures anywhere, so its own sandbox leaves it nothing to read but itself
            var own = exe; let pack = ((exe as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent; if FileManager.default.fileExists(atPath: pack + "/package.json") { own = pack }
            let q = own.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return ["exec", "--ephemeral", "--ignore-user-config", "--skip-git-repo-check", "--web-search", "disabled", "--no-subagents", "--no-read-memories"] + ["shell_tool", "unified_exec", "apps", "plugins", "hooks"].flatMap { ["--disable", $0] }
                + ["-c", "default_permissions=\"panorama\"", "-c", "permissions.panorama.filesystem={\":minimal\"=\"read\", \":workspace_roots\"={\".\"=\"read\"}, \"\(q)\"=\"read\"}", "-c", "permissions.panorama.network.enabled=false", "--json", "-"]
        case .gemini: return ["-o", "stream-json", "-e", "none", "--allowed-mcp-server-names", "none"]
        case .ollama: return []
        }
    }
    private func environment(_ folder: String) -> [String: String] {
        let e = ProcessInfo.processInfo.environment
        var o = e.filter { ["HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY", "https_proxy", "http_proxy", "no_proxy"].contains($0.key) }; o["PATH"] = Self.places.joined(separator: ":")
        if self == .claude { o["CLAUDE_CONFIG_DIR"] = e["CLAUDE_CONFIG_DIR"] }; if self == .codex { o["CODEX_HOME"] = e["CODEX_HOME"] }
        if self == .gemini { for (k, v) in e where k.hasPrefix("GEMINI_API") || k.hasPrefix("GOOGLE_") { o[k] = v }; o["GEMINI_CLI_NO_RELAUNCH"] = "true"; o["GEMINI_CLI_SYSTEM_SETTINGS_PATH"] = folder + "/.panorama-settings.json" }
        return o
    }

    /// Letting go of the stream stops the program.
    func ask(_ system: String, _ prompt: String, model: String? = nil, seconds: Double = 180) -> AsyncThrowingStream<Piece, Error> {
        if self == .ollama { return Ollama.ask(system, prompt, model) }
        return AsyncThrowingStream { c in
            guard let f = program else { c.finish(throwing: Trouble.missing); return }
            let run = Run(); c.onTermination = { _ in run.stop() }
            Thread.detachNewThread { do { try run.go(self, Look.real(f), system, prompt, seconds) { c.yield($0) }; c.finish() } catch { c.finish(throwing: error) } }
        }
    }

    private final class Run: @unchecked Sendable {
        private let lock = NSLock(), p = Process(); private var stopped = false, started = false, late = false
        func stop(late l: Bool = false) {
            lock.lock(); defer { lock.unlock() }; if stopped { return }; stopped = true; late = l; guard started, p.isRunning else { return }
            p.terminate(); let p = p; DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        }
        func go(_ b: Brain, _ exe: String, _ system: String, _ prompt: String, _ seconds: Double, _ say: (Piece) -> Void) throws {
            let fm = FileManager.default, dir = Look.real(NSTemporaryDirectory()) + "/panorama-ask-" + UUID().uuidString; try fm.createDirectory(atPath: dir, withIntermediateDirectories: true); defer { try? fm.removeItem(atPath: dir) }
            if b == .gemini { try Data(#"{"tools":{"core":["none"]},"mcp":{"allowed":["none"]},"hooks":{"enabled":false}}"#.utf8).write(to: URL(fileURLWithPath: dir + "/.panorama-settings.json")) }
            let i = Pipe(), o = Pipe(), e = Pipe(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = b.arguments(exe, system, dir); p.environment = b.environment(dir); p.currentDirectoryURL = URL(fileURLWithPath: dir); p.standardInput = i; p.standardOutput = o; p.standardError = e
            lock.lock(); if stopped { lock.unlock(); return }; do { try p.run(); started = true; lock.unlock() } catch { lock.unlock(); throw Trouble.other(error.localizedDescription) }
            let timer = DispatchWorkItem { self.stop(late: true) }; DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: timer); defer { timer.cancel() }
            // What is asked goes in here and not in the command, where every program of the Mac could see it. If the other side has already left, that must not take Panorama down
            let w = i.fileHandleForWriting; _ = fcntl(w.fileDescriptor, F_SETNOSIGPIPE, 1); let text = Data((b == .claude ? prompt : system + "\n\n" + prompt).utf8)
            DispatchQueue.global().async { try? w.write(contentsOf: text); try? w.close() }
            nonisolated(unsafe) var why = Data(); let done = DispatchGroup(); done.enter(); DispatchQueue.global().async { why = e.fileHandleForReading.readDataToEndOfFile(); done.leave() }
            var rest = Data(), buf = [UInt8](repeating: 0, count: 65536), got = false, bad: String?, note = ""
            func line(_ l: Data) { switch b.read(l) { case .add(let t)?: got = got || !t.isEmpty; say(.add(t)); case .whole(let t)?: got = got || !t.isEmpty; say(.whole(t)); case .fail(let s)?: bad = s; case .note(let s)?: note = s; case .end?, nil: break } }
            while true { let n = Darwin.read(o.fileHandleForReading.fileDescriptor, &buf, buf.count); if n < 0 && errno == EINTR { continue }; if n <= 0 { break }; rest.append(contentsOf: buf[0..<n])
                while let k = rest.firstIndex(of: 10) { line(rest.subdata(in: rest.startIndex..<k)); rest = rest.subdata(in: (k + 1)..<rest.endIndex) } }
            if !rest.isEmpty { line(rest) }
            p.waitUntilExit(); _ = done.wait(timeout: .now() + 2)
            lock.lock(); let gone = stopped, slow = late; stopped = true; lock.unlock(); if slow { throw Trouble.time }; if gone { return }
            if let bad { throw Brain.trouble(bad) }; if !got || p.terminationStatus != 0 { throw Brain.trouble(note.isEmpty ? String(decoding: why.suffix(4000), as: UTF8.self) : note) }
        }
    }
}

/// Talks to the Ollama of this Mac and to nobody else.
enum Ollama {
    nonisolated(unsafe) static var home = URL(string: "http://127.0.0.1:11434")!
    /// Ollama also offers models that run on its servers. Those are left out: here, Ollama means that nothing leaves the Mac.
    static func models() async throws -> [String] {
        var r = URLRequest(url: home.appendingPathComponent("api/tags")); r.timeoutInterval = 3
        guard let (d, _) = try? await session.data(for: r) else { throw Brain.Trouble.off }; return names(d)
    }
    static func names(_ d: Data) -> [String] {
        let l = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["models"] as? [[String: Any]] ?? []
        return l.filter { ($0["remote_host"] as? String ?? "").isEmpty && ($0["remote_model"] as? String ?? "").isEmpty }.compactMap { $0["name"] as? String }.filter { !$0.hasSuffix("-cloud") && !$0.hasSuffix(":cloud") && !$0.contains("embed") }
    }
    /// Never through a proxy, and leaving nothing on disk.
    private static let session: URLSession = { let c = URLSessionConfiguration.ephemeral; c.connectionProxyDictionary = [:]; c.timeoutIntervalForRequest = 300; c.timeoutIntervalForResource = 900; return URLSession(configuration: c) }()
    static func ask(_ system: String, _ prompt: String, _ model: String?) -> AsyncThrowingStream<Brain.Piece, Error> {
        AsyncThrowingStream { c in
            let t = Task { do {
                let all = try await models(); guard let m = model.flatMap({ all.contains($0) ? $0 : nil }) ?? all.first else { throw Brain.Trouble.empty }
                var r = URLRequest(url: home.appendingPathComponent("api/chat")); r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type")
                r.httpBody = try JSONSerialization.data(withJSONObject: ["model": m, "stream": true, "options": ["num_ctx": 16384], "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]]])
                let (bytes, _) = try await session.bytes(for: r); var got = false
                for try await l in bytes.lines { switch Brain.ollama.read(Data(l.utf8)) { case .fail(let s)?: throw Brain.trouble(s); case .end?: if !got { throw Brain.Trouble.other("") }; c.finish(); return; case let x?: got = true; c.yield(x); case nil: break } }
                c.finish(throwing: got ? nil : Brain.Trouble.other(""))
            } catch let e as Brain.Trouble { c.finish(throwing: e) } catch { c.finish(throwing: (error as? URLError)?.code == .timedOut ? Brain.Trouble.time : .other(error.localizedDescription)) } }
            c.onTermination = { _ in t.cancel() }
        }
    }
}
