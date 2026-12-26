import Accelerate
import AppKit
import CoreText
import Metal
import simd

/// Rasterises short texts into a shared texture (r = text, g = blurred shadow). Sizes snap to a few
/// steps, so zooming reuses pictures and only now and then draws a sharper one.
final class LabelAtlas {
    struct Entry { var uv: SIMD4<Float>; var size: SIMD2<Int>; var font: Float }
    let texture: MTLTexture
    private let N = 4096
    private var map: [Int: [Int: Entry]] = [:], x = 2, y = 2, row = 0, quota = 0
    init(device: MTLDevice) {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: N, height: N, mipmapped: false); d.usage = .shaderRead; d.storageMode = .shared
        texture = device.makeTexture(descriptor: d)!
    }
    func reset() { map.removeAll(); x = 2; y = 2; row = 0 }
    func beginFrame() { quota = 2 }

    /// `lines`: text, relative size, bold. `font` is the wanted pixel size of the first line.
    func get(_ key: Int, _ lines: @autoclosure () -> [(String, CGFloat, Bool)], _ font: Float) -> Entry? {
        let step = min(14, Int((log2(max(font, 4)) * 2).rounded(.up))), have = map[key]
        if let e = have?[step] { return e }
        if quota <= 0 { return have?.min { abs($0.key - step) < abs($1.key - step) }?.value }
        quota -= 1
        let fs = CGFloat(pow(2, Float(step) / 2)), p = NSMutableParagraphStyle(); p.alignment = .center
        let str = NSMutableAttributedString()
        for (i, l) in lines().enumerated() { str.append(NSAttributedString(string: (i > 0 ? "\n" : "") + l.0, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: fs * l.1, weight: l.2 ? .semibold : .medium), .foregroundColor: NSColor.white, .paragraphStyle: p])) }
        let b = str.boundingRect(with: NSSize(width: 3000, height: 800), options: [.usesLineFragmentOrigin]), pad = Int(3 + fs * 0.16), w = min(N - 8, Int(ceil(b.width)) + pad * 2), h = Int(ceil(b.height)) + pad * 2
        if x + w + 2 > N { x = 2; y += row + 2; row = 0 }
        if y + h + 2 > N { reset() }
        var px = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        str.draw(with: NSRect(x: CGFloat(pad), y: CGFloat(pad), width: ceil(b.width), height: b.height), options: [.usesLineFragmentOrigin]); NSGraphicsContext.restoreGraphicsState(); ctx.flush()
        // Two box blurs make the shadow
        var sh = px; let rad = UInt32(max(1, Int(fs * 0.07 + 1)) * 2 + 1)
        px.withUnsafeMutableBytes { a in sh.withUnsafeMutableBytes { b in
            var A = vImage_Buffer(data: a.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w), B = vImage_Buffer(data: b.baseAddress, height: A.height, width: A.width, rowBytes: w)
            vImageTentConvolve_Planar8(&A, &B, nil, 0, 0, rad * 2 + 1, rad * 2 + 1, 0, vImage_Flags(kvImageBackgroundColorFill))
        } }
        // With a clear pixel all around: what an earlier label left there would show as a hairline at the edge
        let W = w + 2; var rg = [UInt8](repeating: 0, count: W * (h + 2) * 2)
        rg.withUnsafeMutableBufferPointer { o in px.withUnsafeBufferPointer { p in sh.withUnsafeBufferPointer { q in
            for r in 0..<h { for c in 0..<w { let i = r * w + c, k = ((r + 1) * W + c + 1) * 2; o[k] = p[i]; o[k + 1] = UInt8(min(255, Int(q[i]) * 2)) } }
        } } }
        texture.replace(region: MTLRegionMake2D(x - 1, y - 1, W, h + 2), mipmapLevel: 0, withBytes: rg, bytesPerRow: W * 2)
        let f = 1 / Float(N), e = Entry(uv: [Float(x) * f, Float(y) * f, Float(x + w) * f, Float(y + h) * f], size: [w, h], font: Float(fs))
        map[key, default: [:]][step] = e; x += w + 2; row = max(row, h); return e
    }
}
