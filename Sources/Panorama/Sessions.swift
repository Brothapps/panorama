import Foundation

/// Claude Code keeps the temporary files of each session in /private/tmp/claude-<user>/s/<number>. The number says nothing,
/// but the session's own log notes it next to the folder it was working in, and that folder gives the project.
final class Sessions {
    private let home: String, fm = FileManager.default
    private lazy var folders = read()      // temporary folder → working folder
    init(home: String = NSHomeDirectory()) { self.home = home }

    /// The session folder a path is in, if any.
    static func folder(_ path: String) -> String? {
        let c = path.split(separator: "/").map(String.init), k = c.first == "private" ? 1 : 0
        guard c.count > k + 3, c[k] == "tmp", c[k + 1].hasPrefix("claude-"), c[k + 2] == "s", c[k + 3].allSatisfy(\.isNumber) else { return nil }
        return "/private/" + c[k...(k + 3)].joined(separator: "/")
    }
    func project(_ folder: String) -> String? {
        var w = folders[folder], turns = 0
        while let p = w, let f = Self.folder(p) { turns += 1; if f == folder || turns > 4 { return nil }; w = folders[f] }      // a session opened inside another's temporary files
        return w.flatMap(name)
    }

    // ── The logs ──
    private static let work = Data(#""workingDirectory":""#.utf8), temp = Data(#""scratchpadDirectory":""#.utf8), quote = Data(#"""#.utf8)
    private func read() -> [String: String] {
        let root = home + "/.claude/projects"
        let logs = ((try? fm.contentsOfDirectory(atPath: root)) ?? []).flatMap { d in ((try? fm.contentsOfDirectory(atPath: root + "/" + d)) ?? []).filter { $0.hasSuffix(".jsonl") }.map { root + "/" + d + "/" + $0 } }
        var o: [String: String] = [:]; let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: logs.count) { i in autoreleasepool { if let (t, w) = Self.note(logs[i]), let f = Self.folder(t) { lock.lock(); o[f] = w; lock.unlock() } } }
        return o
    }
    /// The note is near the start; logs can weigh gigabytes, so only their first 4 MB are read. Quoted copies of it have their quotes escaped and never match.
    private static func note(_ log: String) -> (String, String)? {
        guard let h = FileHandle(forReadingAtPath: log) else { return nil }; defer { try? h.close() }
        var b = Data()
        while b.count < 4 << 20, let more = try? h.read(upToCount: 256 << 10), !more.isEmpty {
            let from = max(0, b.count - 4096); b.append(more)
            guard let t = b.range(of: temp, in: from..<b.count), let e = b.range(of: quote, in: t.upperBound..<b.count) else { continue }
            guard let w = b.range(of: work, options: .backwards, in: max(0, t.lowerBound - (64 << 10))..<t.lowerBound), let x = b.range(of: quote, in: w.upperBound..<t.lowerBound) else { return nil }
            return (String(decoding: b[t.upperBound..<e.lowerBound], as: UTF8.self), String(decoding: b[w.upperBound..<x.lowerBound], as: UTF8.self))
        }
        return nil
    }

    // ── The name, read from the disk: the map may not include the home folder ──
    private func isProject(_ d: String) -> Bool { ((try? fm.contentsOfDirectory(atPath: d)) ?? []).contains(where: Projects.mark) }
    private func gathers(_ d: String) -> Bool { ((try? fm.contentsOfDirectory(atPath: d)) ?? []).lazy.filter { !$0.hasPrefix(".") && self.isProject(d + "/" + $0) }.prefix(3).count == 3 }
    private func name(_ path: String) -> String? {
        guard path.hasPrefix(home + "/") else { return nil }
        var d = home, group: String?, inGroup = false
        for c in path.dropFirst(home.count + 1).split(separator: "/").map(String.init) {
            d += "/" + c
            if isProject(d) { return Projects.repository(d + "/.git").map { ($0 as NSString).lastPathComponent } ?? (group.map { $0 + " › " + c } ?? c) }
            if inGroup, group == nil { group = c } else if group == nil { inGroup = gathers(d) }
        }
        return group ?? (inGroup ? nil : (path as NSString).lastPathComponent)      // the folder that gathers the projects is not one of them
    }
}
