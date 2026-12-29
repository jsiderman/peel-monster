import CoreGraphics

// Measure and outline the same visible pixels, ignoring faint PNG residue.
private let artworkAlphaThreshold: UInt8 = 4

private func alphaMask(_ image: CGImage, width: Int, height: Int, inset: Int = 0) -> CGContext {
    let mask = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                         bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                         bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)!
    mask.interpolationQuality = .high
    mask.draw(image, in: CGRect(x: inset, y: inset, width: width - 2 * inset, height: height - 2 * inset))
    return mask
}

func trimTransparentEdges(_ image: CGImage) -> CGImage? {
    let w = image.width, h = image.height
    let mask = alphaMask(image, width: w, height: h)
    return withExtendedLifetime(mask) {
        let alpha = mask.data!.assumingMemoryBound(to: UInt8.self)
        var left = w, top = h, right = -1, bottom = -1
        for y in 0..<h {
            for x in 0..<w where alpha[y * w + x] > artworkAlphaThreshold {
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = y
            }
        }
        guard right >= left else { return nil }
        return image.cropping(to: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1))
    }
}

let cutWidth = 3
let defaultBorder = 40
let borderRange = 0...80

// A transparent rim lets us trace even flat edges that touch the PNG bounds.
// Only visit transitions from the exterior, never holes within the design.
private func traceExterior(_ image: CGImage, width: Int, height: Int,
                           edit: (UnsafeMutablePointer<UInt8>, Int, Int, Int) -> Void) -> CGImage {
    let w = width + 2 * cutWidth, h = height + 2 * cutWidth
    let rect = CGRect(x: cutWidth, y: cutWidth, width: width, height: height)
    let output = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    output.interpolationQuality = .high
    output.draw(image, in: rect)
    let rgba = output.data!.assumingMemoryBound(to: UInt8.self)
    var seen = [Bool](repeating: false, count: w * h)
    var pending = [0]
    seen[0] = true
    while let i = pending.popLast() {
        func visit(_ j: Int) {
            if seen[j] { return }
            if rgba[j * 4 + 3] >= 128 {
                edit(rgba, w, i, j)
            } else {
                seen[j] = true
                pending.append(j)
            }
        }
        if i >= w { visit(i - w) }
        if i < w * (h - 1) { visit(i + w) }
        if i % w != 0 { visit(i - 1) }
        if i % w != w - 1 { visit(i + 1) }
    }
    return output.makeImage()!.cropping(to: rect)!
}

// Photoshop baked a gray/black stroke onto the outside of a solid white border.
// Follow that ink at source resolution, including the tips of narrow creases.
func withoutCutLine(_ image: CGImage) -> CGImage {
    traceExterior(image, width: image.width, height: image.height) { rgba, w, _, inside in
        var stack = [inside]
        while let i = stack.popLast() {
            let p = rgba + i * 4
            guard p[0] == p[1], p[1] == p[2], p[0] < p[3] else { continue }
            p[0] = p[3]
            p[1] = p[3]
            p[2] = p[3]
            for row in [i - w, i, i + w] {
                stack.append(row - 1)
                stack.append(row)
                stack.append(row + 1)
            }
        }
    }
}

// Older sheet exports have both strokes flattened over transparency. Once the
// outer ink is gone, peel only the white connected to the outside. The white
// inside a design (and off-white colors anywhere) belongs to the artwork.
func artworkInsideBorder(_ cleaned: CGImage) -> CGImage? {
    let w = cleaned.width, h = cleaned.height
    let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(cleaned, in: CGRect(x: 0, y: 0, width: w, height: h))
    let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
    var visited = [Bool](repeating: false, count: w * h)
    var stack = [Int]()
    var removedWhite = false
    func visit(_ i: Int) {
        guard !visited[i] else { return }
        visited[i] = true
        let p = pixels + i * 4
        guard p[0] == p[1], p[1] == p[2] else { return }
        if p[3] == 255 {
            guard p[0] == 255 else { return }
            removedWhite = true
        }
        p[0] = 0; p[1] = 0; p[2] = 0; p[3] = 0
        stack.append(i)
    }
    for x in 0..<w { visit(x); visit((h - 1) * w + x) }
    for y in 0..<h { visit(y * w); visit(y * w + w - 1) }
    while let i = stack.popLast() {
        if i >= w { visit(i - w) }
        if i < w * (h - 1) { visit(i + w) }
        if i % w != 0 { visit(i - 1) }
        if i % w != w - 1 { visit(i + 1) }
    }
    // Fall back to the original silhouette for all-white or unbordered exports.
    guard removedWhite, let art = trimTransparentEdges(context.makeImage()!),
          art.width < w - 2 * cutWidth, art.height < h - 2 * cutWidth else { return nil }
    return art
}

// The cut line runs inward from the existing silhouette, preserving its alpha.
func withCutLine(_ image: CGImage, width: Int, height: Int) -> CGImage {
    traceExterior(image, width: width, height: height) { rgba, w, outside, inside in
        // Enlarging a PNG spreads its edge across pixels. Sum the coverage of
        // two on each side to locate the edge relative to the first inside center.
        func alpha(_ i: Int) -> Float { Float(rgba[i * 4 + 3]) }
        let step = inside - outside
        let coverage = alpha(outside - step) + alpha(outside) + alpha(inside) + alpha(inside + step)
        let t = max(-0.5, min(1.5, coverage / 255 - 1.5))
        let dx = Float(outside % w - inside % w) * t
        let dy = Float(outside / w - inside / w) * t
        for y in -cutWidth...cutWidth {
            for x in -cutWidth...cutWidth {
                let u = Float(x) - dx, v = Float(y) - dy
                let distance = (u * u + v * v).squareRoot()
                let white = distance + 0.5 - Float(cutWidth)
                if white >= 1 { continue }
                let p = rgba + (inside + y * w + x) * 4
                let value = UInt8((max(0, white) * Float(p[3])).rounded())
                p[0] = min(p[0], value)
                p[1] = min(p[1], value)
                p[2] = min(p[2], value)
            }
        }
    }
}

// Squared Euclidean distances, capped just beyond the cut line.
private func distances(_ mask: CGContext, inset: Int) -> [Int16] {
    let w = mask.width, h = mask.height
    let alpha = mask.data!.assumingMemoryBound(to: UInt8.self)
    let far = Int16((inset + 1) * (inset + 1))
    var field = [Int16](repeating: far, count: w * h)
    for x in inset..<(w - inset) {
        var dy = inset + 1
        for i in stride(from: x, to: w * h, by: w) {
            dy = alpha[i] > artworkAlphaThreshold ? 0 : min(inset + 1, dy + 1)
            field[i] = Int16(dy * dy)
        }
        dy = inset + 1
        for i in stride(from: (h - 1) * w + x, through: x, by: -w) {
            dy = alpha[i] > artworkAlphaThreshold ? 0 : min(inset + 1, dy + 1)
            field[i] = min(field[i], Int16(dy * dy))
        }
    }
    // A closer neighbor already covers everything on its side of a column.
    for y in 0..<h {
        let start = y * w
        let row = Array(field[start..<(start + w)])
        for x in inset..<(w - inset) where row[x] < far {
            for side in [-1, 1] where row[x] < row[x + side] {
                for dx in 1...inset {
                    let i = start + x + side * dx
                    field[i] = min(field[i], row[x] + Int16(dx * dx))
                }
            }
        }
    }
    return field
}

func outlinedSticker(_ image: CGImage, width w: Int, height h: Int, border: Int) -> CGImage {
    let inset = border + cutWidth
    var field = distances(alphaMask(image, width: w, height: h, inset: inset), inset: inset)
    // Mark only the outside. Unreachable islands stay white, with no internal cuts.
    var outside = [Int]()
    func visit(_ i: Int) {
        if field[i] > border * border {
            field[i] = -field[i]
            outside.append(i)
        }
    }
    visit(0)
    while let i = outside.popLast() {
        if i >= w { visit(i - w) }
        if i < w * (h - 1) { visit(i + w) }
        if i % w != 0 { visit(i - 1) }
        if i % w != w - 1 { visit(i + 1) }
    }

    let output = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    output.setFillColor(gray: 1, alpha: 1)
    output.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let rgba = output.data!.assumingMemoryBound(to: UInt8.self)
    for i in field.indices where field[i] < 0 {
        let distance = Float(-field[i]).squareRoot()
        let white = UInt8(max(0, Float(border + 1) - distance) * 255)
        rgba[i * 4] = white
        rgba[i * 4 + 1] = white
        rgba[i * 4 + 2] = white
        rgba[i * 4 + 3] = UInt8(min(1, Float(inset + 1) - distance) * 255)
    }
    output.interpolationQuality = .high
    output.draw(image, in: CGRect(x: inset, y: inset, width: w - 2 * inset, height: h - 2 * inset))
    return output.makeImage()!
}
