import CScan
import Foundation

typealias NodeID = UInt32

/// Read-only view of a scanned file tree. Nodes are in DFS pre-order with siblings sorted by size.
final class FileTree {
    let raw: UnsafeMutablePointer<CTree>
    let count: Int
    let parent, sub, mtime: UnsafeMutablePointer<UInt32>
    let size: UnsafeMutablePointer<UInt64>
    let kind: UnsafeMutablePointer<UInt8>
    let date: Date
    private(set) lazy var projects = Projects(self)

    init(_ t: UnsafeMutablePointer<CTree>, date: Date = Date()) {
        raw = t; count = Int(t.pointee.count); self.date = date
        parent = t.pointee.parent; sub = t.pointee.sub; mtime = t.pointee.mtime
        size = t.pointee.size; kind = t.pointee.kind
    }
    deinit { ctree_free(raw); malloc_zone_pressure_relief(nil, 0) }      // hand the blocks back to the system at once

    static func load(_ url: URL) -> FileTree? {
        let d = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? Date()
        return ctree_load(url.path).map { FileTree($0, date: d) }
    }
    /// Written aside and then swapped in, so quitting halfway never leaves a broken map.
    func save(_ url: URL) -> Bool {
        let tmp = url.path + "." + UUID().uuidString + ".tmp"; guard ctree_save(raw, tmp), rename(tmp, url.path) == 0 else { unlink(tmp); return false }; return true
    }

    @inline(__always) func isDir(_ i: Int) -> Bool { kind[i] & 0x80 != 0 }
    @inline(__always) func category(_ i: Int) -> Int { Int(kind[i] & 0x1f) }
    @inline(__always) func end(_ i: Int) -> Int { i + Int(sub[i]) }
    func cname(_ i: Int) -> UnsafePointer<CChar> { UnsafePointer(raw.pointee.names + Int(raw.pointee.nameOff[i])) }
    func name(_ i: Int) -> String { String(cString: cname(i)) }
    var rootPath: String { name(0) }
    /// Short name for display (the root is stored as a full path).
    func title(_ i: Int) -> String {
        if i != 0 { return name(i) }
        return rootPath == "/" ? "Disc" : (rootPath as NSString).lastPathComponent
    }
    /// A name worth reading: machine-made ones (hashes, UUIDs) give way to the folders that explain them.
    func nick(_ i: Int) -> String {
        func machine(_ s: String) -> Bool { let c = s.prefix { $0 != "." }; let d = c.filter(\.isNumber).count; return c.count >= 16 && d * 6 >= c.count && !c.contains(" ") }
        let n = title(i); if !machine(n) || i == 0 { return n }
        var up: [String] = [], k = Int(parent[i]); while k != 0 && up.count < 2 { let t = title(k); if !machine(t) { up.append(t) }; k = Int(parent[k]) }
        return up.isEmpty ? n : up.reversed().joined(separator: " › ")
    }
    func path(_ i: Int) -> String {
        if i == 0 { return rootPath }
        var parts: [String] = []; var n = i
        while n != 0 { parts.append(name(n)); n = Int(parent[n]) }
        let r = rootPath
        return (r.hasSuffix("/") ? r : r + "/") + parts.reversed().joined(separator: "/")
    }
    func children(_ i: Int) -> [Int] {
        guard isDir(i) else { return [] }
        var out: [Int] = [], c = i + 1; let e = end(i)
        while c < e { out.append(c); c += Int(sub[c]) }
        return out
    }
    func ancestors(_ i: Int) -> [Int] { var o = [i], n = i; while n != 0 { n = Int(parent[n]); o.append(n) }; return o }
    func contains(_ a: Int, _ b: Int) -> Bool { b >= a && b < end(a) }

    /// The largest files anywhere inside a folder, biggest first.
    func biggest(_ n: Int, _ k: Int) -> [Int] {
        var h: [Int] = [], floor: UInt64 = 0
        for i in n..<end(n) where size[i] > floor && !isDir(i) {
            h.append(i); if h.count >= k * 8 { h.sort { size[$0] > size[$1] }; h.removeLast(h.count - k); floor = size[h[k - 1]] }
        }
        return Array(h.sorted { size[$0] > size[$1] }.prefix(k))
    }

    /// Case-insensitive substring search, biggest first.
    func search(_ q: String, limit: Int = 60) -> [Int] {
        guard !q.isEmpty else { return [] }
        let blocks = max(1, count / 200_000)
        var partial = [[Int]](repeating: [], count: blocks); let lock = NSLock()
        q.withCString { cq in
            DispatchQueue.concurrentPerform(iterations: blocks) { b in
                var r: [Int] = []
                for i in (count * b / blocks)..<(count * (b + 1) / blocks) where i != 0 {
                    if strcasestr(cname(i), cq) != nil {
                        r.append(i)
                        if r.count > 4000 { r.sort { size[$0] > size[$1] }; r.removeLast(r.count - limit) }
                    }
                }
                r.sort { size[$0] > size[$1] }; if r.count > limit { r.removeLast(r.count - limit) }
                lock.lock(); partial[b] = r; lock.unlock()
            }
        }
        return Array(partial.flatMap { $0 }.sorted { size[$0] > size[$1] }.prefix(limit))
    }

    /// Removes a node's weight after it has been moved to the Trash.
    func remove(_ i: Int) {
        let s = size[i]
        for a in ancestors(i).dropFirst() { size[a] -= min(s, size[a]) }
        for k in i..<end(i) { size[k] = 0 }
    }
}

enum Category: Int, CaseIterable {
    case other, image, video, audio, document, code, archive, app, data
    var label: String {
        ["Altres", "Imatges", "Vídeo", "Àudio", "Documents", "Codi", "Arxius i imatges de disc", "Apps i binaris", "Dades"][rawValue]
    }
}

func formatBytes(_ b: UInt64) -> String {
    let f = ByteCountFormatter(); f.countStyle = .file; f.allowsNonnumericFormatting = false
    return f.string(fromByteCount: Int64(clamping: b))
}
let groupedNumber: NumberFormatter = { let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Locale(identifier: "ca_ES"); return f }()
func formatCount(_ n: Int) -> String { groupedNumber.string(from: n as NSNumber) ?? "\(n)" }
