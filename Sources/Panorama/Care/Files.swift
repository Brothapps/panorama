import AppKit
import CryptoKit
import Vision

/// The person's own files: big, forgotten, repeated and nearly the same.
enum Files {
    struct Item { let path: String, size: UInt64, alloc: UInt64, inode: UInt64, used: Date, made: Date }
    static let bundles: Set<String> = ["app", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "logicx", "band", "sparsebundle", "bundle", "framework", "xcodeproj", "xcworkspace", "rtfd", "pages", "key", "numbers", "vmwarevm", "pvm", "utm", "aplibrary", "lrdata", "lrlibrary"]
    static let marks = [".git", "package.json", "Package.swift", "Cargo.toml", "go.mod", "pyproject.toml", "pubspec.yaml", "build.gradle", "Podfile", "CMakeLists.txt", "pom.xml", "index.html", "AndroidManifest.xml", "composer.json", "Gemfile", "requirements.txt"]
    /// Walks the home folder without hidden folders, the Library, programming projects or packages. Files that are only in the cloud are left alone: reading them would download them.
    static func walk(_ root: String, min: UInt64, projects: Bool = false, skip: Set<String> = [], stop: () -> Bool = { false }, _ f: (Item) -> Void) {
        guard let c = strdup(root) else { return }; defer { free(c) }; var a: [UnsafeMutablePointer<CChar>?] = [c, nil]; guard let t = fts_open(&a, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else { return }; defer { fts_close(t) }
        while let e = fts_read(t) { if stop() { return }; let i = Int32(e.pointee.fts_info), top = e.pointee.fts_level == 0
            let n = withUnsafePointer(to: &e.pointee.fts_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.fts_namelen) + 1) { String(cString: $0) } }
            if i == FTS_D { if top { continue }; let p = String(cString: e.pointee.fts_path); if n.hasPrefix(".") || n == "node_modules" || (n == "Library" && e.pointee.fts_level == 1) || bundles.contains((n as NSString).pathExtension.lowercased()) || skip.contains(p) || (!projects && marks.contains { Look.exists(p + "/" + $0) }) { fts_set(t, e, FTS_SKIP) }; continue }
            guard i == FTS_F, let s = e.pointee.fts_statp?.pointee, UInt64(s.st_size) >= min, !n.hasPrefix("."), s.st_flags & 0x4000_0000 == 0, s.st_nlink == 1 else { continue }
            f(Item(path: String(cString: e.pointee.fts_path), size: UInt64(s.st_size), alloc: UInt64(s.st_blocks) * 512, inode: s.st_ino, used: Date(timeIntervalSince1970: Double(max(s.st_atimespec.tv_sec, s.st_mtimespec.tv_sec))), made: Date(timeIntervalSince1970: Double(s.st_birthtimespec.tv_sec)))) }
    }
    static func large(_ p: Place, min: UInt64 = 100_000_000) -> [Find] {
        var o: [Find] = []; walk(p.home, min: min, projects: true) { i in let old = i.used.timeIntervalSinceNow < -365 * 86_400, b = Look.own(i.path, i.alloc); if b == 0 { return }
            o.append(Find(path: i.path, group: old ? .old : .large, name: (i.path as NSString).lastPathComponent, note: old ? L("Sense obrir des del \(Junk.day(i.used))") : "", bytes: b, picked: false, how: .trash, date: i.used)) }
        return o.sorted { $0.bytes > $1.bytes }
    }
    private static func print(_ f: String, whole: Bool, _ size: UInt64) -> Data? {
        guard let h = FileHandle(forReadingAtPath: f) else { return nil }; defer { try? h.close() }; _ = fcntl(h.fileDescriptor, F_NOCACHE, 1); var s = SHA256()
        if !whole { guard let a = try? h.read(upToCount: 65_536) else { return nil }; s.update(data: a); if size > 131_072 { try? h.seek(toOffset: size - 65_536); if let b = try? h.read(upToCount: 65_536) { s.update(data: b) } }; return Data(s.finalize()) }
        while true { let more = autoreleasepool { () -> Bool? in do { guard let d = try h.read(upToCount: 4 << 20), !d.isEmpty else { return false }; s.update(data: d); return true } catch { return nil } }; if more == nil { return nil }; if more == false { break } }; return Data(s.finalize())
    }
    private static func split(_ g: [[Item]], whole: Bool) -> [[Item]] {
        var o: [[Item]] = []; let all = g.flatMap { $0 }, lock = NSLock(); var p = [Data?](repeating: nil, count: all.count); let turn = DispatchSemaphore(value: 4); DispatchQueue.concurrentPerform(iterations: all.count) { i in turn.wait(); let d = print(all[i].path, whole: whole, all[i].size); turn.signal(); lock.lock(); p[i] = d; lock.unlock() }
        var by: [String: [Item]] = [:]; for (i, x) in all.enumerated() { if let d = p[i] { by["\(x.size)" + d.base64EncodedString(), default: []].append(x) } }; o = by.values.filter { $0.count > 1 }; return o
    }
    /// The one that stays: outside Downloads, not called "copy", then the oldest.
    private static func bad(_ i: Item) -> Int { let n = (i.path as NSString).lastPathComponent.lowercased(); return (i.path.contains("/Downloads/") ? 2 : 0) + (["copy", "còpia", "copia", "copie", "kopie", "コピー"].contains { n.contains($0) } || n.range(of: #"\(\d+\)|[ _-]\d\.[a-z0-9]+$"#, options: .regularExpression) != nil ? 1 : 0) }
    private static func best(_ g: [Item]) -> Item { return g.min { (bad($0), $0.made, $0.path) < (bad($1), $1.made, $1.path) }! }
    static func duplicates(_ p: Place, min: UInt64 = 500_000) -> [Find] {
        var by: [UInt64: [Item]] = [:]; walk(p.home, min: min) { by[$0.size, default: []].append($0) }; let g = split(split(by.values.filter { $0.count > 1 }, whole: false), whole: true)
        // Copies that already share their data on disk (APFS clones) would give nothing back
        return g.flatMap { s -> [Find] in let k = best(s); return s.filter { $0.path != k.path }.compactMap { i in let b = Look.own(i.path, i.alloc); return b < 100_000 ? nil : Find(path: i.path, group: .duplicates, name: (i.path as NSString).lastPathComponent, note: L("Es queda la de \(short(k.path, p))"), bytes: b, picked: bad(i) > 0, how: .trash, twin: k.path) } }.sorted { $0.bytes > $1.bytes }
    }
    static func short(_ f: String, _ p: Place) -> String { let d = (f as NSString).deletingLastPathComponent; return d.hasPrefix(p.home) ? "~" + d.dropFirst(p.home.count) : d }

    struct Photo { let i: Item, bits: UInt64, ratio: Double, pixels: Int; let image: CGImage }
    private static func photo(_ i: Item) -> Photo? { autoreleasepool {
        guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: i.path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), let q = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any], let w = q[kCGImagePropertyPixelWidth] as? Int, let h = q[kCGImagePropertyPixelHeight] as? Int, w >= 400, h >= 400, let t = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 300, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        var g = [UInt8](repeating: 0, count: 72); guard let c = CGContext(data: &g, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return nil }; c.interpolationQuality = .high; c.draw(t, in: CGRect(x: 0, y: 0, width: 9, height: 8)); var b: UInt64 = 0; for y in 0..<8 { for x in 0..<8 { b = b << 1 | (g[y * 9 + x] > g[y * 9 + x + 1] ? 1 : 0) } }
        return Photo(i: i, bits: b, ratio: Double(t.width) / Double(t.height), pixels: w * h, image: t) } }
    private static func feature(_ c: CGImage) -> VNFeaturePrintObservation? { autoreleasepool { let r = VNGenerateImageFeaturePrintRequest(); try? VNImageRequestHandler(cgImage: c).perform([r]); return r.results?.first as? VNFeaturePrintObservation } }
    /// First a quick fingerprint, then macOS's own image comparison confirms each pair.
    static func similar(_ p: Place, limit: Int = 6000) -> [Find] {
        var l: [Item] = []; walk(p.home, min: 60_000) { if l.count < limit, ["jpg", "jpeg", "heic", "png", "tif", "tiff", "webp", "dng", "cr2", "nef", "arw"].contains(($0.path as NSString).pathExtension.lowercased()) { l.append($0) } }
        let lock = NSLock(); var ph: [Photo] = []; DispatchQueue.concurrentPerform(iterations: l.count) { i in if let x = photo(l[i]) { lock.lock(); ph.append(x); lock.unlock() } }; ph.sort { ($0.pixels, $0.i.size, $1.i.path) > ($1.pixels, $1.i.size, $0.i.path) }
        var used = Set<Int>(), o: [Find] = [], seen: [Int: VNFeaturePrintObservation] = [:]; func eye(_ k: Int) -> VNFeaturePrintObservation? { if let x = seen[k] { return x }; let x = feature(ph[k].image); seen[k] = x; return x }
        for a in ph.indices where !used.contains(a) { for b in (a + 1)..<max(a + 1, ph.count) where !used.contains(b) && (ph[a].bits ^ ph[b].bits).nonzeroBitCount <= 10 && abs(ph[a].ratio - ph[b].ratio) < 0.03 {
            guard let x = eye(a), let y = eye(b) else { continue }; var d: Float = 9; try? x.computeDistance(&d, to: y); if d > 0.32 { continue }; used.insert(b); used.insert(a); let n = Look.own(ph[b].i.path, ph[b].i.alloc)
            if n > 0 { o.append(Find(path: ph[b].i.path, group: .similar, name: (ph[b].i.path as NSString).lastPathComponent, note: L("S'assembla a \((ph[a].i.path as NSString).lastPathComponent)"), bytes: n, picked: false, how: .trash, twin: ph[a].i.path)) } } }
        return o.sorted { $0.bytes > $1.bytes }
    }
    /// Files that are also in iCloud, Drive, Dropbox or OneDrive and take up room here.
    static func cloud(_ p: Place) -> [Find] {
        var o: [Find] = []; for r in [p.lib + "/Mobile Documents/com~apple~CloudDocs"] + Look.kids(p.lib + "/CloudStorage") { let n = r.contains("Mobile Documents") ? "iCloud Drive" : (r as NSString).lastPathComponent.split(separator: "-").first.map(String.init) ?? L("Núvol")
            walk(r, min: 5_000_000, projects: true) { i in if r.contains("Mobile Documents"), (try? URL(fileURLWithPath: i.path).resourceValues(forKeys: [.ubiquitousItemIsUploadedKey]))?.ubiquitousItemIsUploaded != true, !p.fake { return }; o.append(Find(path: i.path, group: .cloud, name: (i.path as NSString).lastPathComponent, note: n, bytes: i.alloc, picked: false, how: .evict, date: i.used)) } }
        return o.sorted { $0.bytes > $1.bytes }
    }
}
