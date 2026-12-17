import Foundation
import CoreGraphics

private struct CutRun {
    let left, right, owner: Int
}

func cutConflicts(_ items: [Placement], images: [String: CGImage], gap: Int) -> Set<UUID> {
    var rows = [[CutRun]](repeating: [], count: Int(sheet.height))
    var conflicts = [Bool](repeating: false, count: items.count)
    let boxes = items.map { $0.bounds.integral }
    // Match Library.render's pixel format. Alpha-only contexts round rotated edges differently.
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    // Runs span pixel edges [left, right). Adjacent rows touch, so their vertical gap is zero.
    let reach = (0...gap).map { offset in
        let dy = max(0, offset - 1)
        return Int(ceil(sqrt(Double(gap * gap - dy * dy))))
    }
    for (index, item) in items.enumerated() {
        let box = boxes[index]
        guard let image = images[item.id.uuidString] else { conflicts[index] = true; continue }
        let padded = box.insetBy(dx: -CGFloat(gap), dy: -CGFloat(gap))
        if sheet.contains(box) && !boxes.indices.contains(where: { $0 != index && padded.intersects(boxes[$0]) }) {
            continue
        }
        let w = Int(box.width), h = Int(box.height)
        guard let mask = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: w * 4, space: space,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            conflicts[index] = true
            continue
        }
        mask.translateBy(x: -box.minX, y: box.maxY)
        mask.scaleBy(x: 1, y: -1)
        mask.interpolationQuality = .high
        mask.setRenderingIntent(.relativeColorimetric)
        item.draw(image, in: mask)
        defer { withExtendedLifetime(mask) {} }
        let alpha = mask.data!.assumingMemoryBound(to: UInt8.self) + 3
        for row in 0..<h {
            let y = Int(box.minY) + row
            let line = alpha + row * w * 4
            var x = 0
            while x < w {
                while x < w && line[x * 4] == 0 { x += 1 }
                if x == w { break }
                let left = Int(box.minX) + x
                while x < w && line[x * 4] != 0 { x += 1 }
                let right = Int(box.minX) + x
                guard rows.indices.contains(y) else { conflicts[index] = true; continue }
                if left < 0 || right > Int(sheet.width) { conflicts[index] = true }
                for other in max(0, y - gap)...min(rows.count - 1, y + gap) {
                    let dx = reach[abs(other - y)]
                    for run in rows[other] where run.owner != index &&
                        left - dx < run.right && right + dx > run.left {
                        conflicts[index] = true
                        conflicts[run.owner] = true
                    }
                }
                rows[y].append(CutRun(left: left, right: right, owner: index))
            }
        }
    }
    return Set(items.indices.compactMap { conflicts[$0] ? items[$0].id : nil })
}
