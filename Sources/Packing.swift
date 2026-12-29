import CoreGraphics
import Foundation

// About 0.64 mm at the actual print scale. Search a little wider than the final check.
let cutGap = 8
private let band = cutGap + 2

private struct Span {
    var left, right: Int
}

// A conservative horizontal envelope of the visible pixels in each ten-pixel strip.
// Transparent corners can interlock. Holes inside a sticker never count as free space.
private struct Shape {
    let angle: CGFloat
    let width, height: Int
    let spans: [Span]

    init?(_ original: Placement, _ image: CGImage, angle: CGFloat) {
        self.angle = angle
        var item = original
        item.angle = angle
        let w = Int(ceil(item.bounds.width - 0.000001))
        let h = Int(ceil(item.bounds.height - 0.000001))
        guard w <= Int(sheet.width), h <= Int(sheet.height),
              let mask = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
        item.center = CGPoint(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        mask.translateBy(x: 0, y: CGFloat(h))
        mask.scaleBy(x: 1, y: -1)
        mask.interpolationQuality = .high
        item.draw(image, in: mask)
        var profile = [Span](repeating: Span(left: w, right: 0), count: (h + band - 1) / band)
        withExtendedLifetime(mask) {
            let bytes = mask.data!.assumingMemoryBound(to: UInt8.self)
            for y in 0..<h {
                let row = bytes + y * w
                var l = 0, r = w
                while l < r && row[l] == 0 { l += 1 }
                while r > l && row[r - 1] == 0 { r -= 1 }
                guard l < r else { continue }
                let i = y / band
                profile[i].left = min(l, profile[i].left)
                profile[i].right = max(r, profile[i].right)
            }
        }
        guard profile.contains(where: { $0.left < $0.right }) else { return nil }
        width = w
        height = h
        spans = profile
    }
}

private struct Board {
    var rows = [[Span]](repeating: [], count: (Int(sheet.height) + band - 1) / band)
    var placed = [Placement]()
    var bottom = 0
    // For repeated copies, a blocked row stays blocked as the sheet fills.
    var startRow = [CGFloat: Int]()

    // At a collision, all the positions up to the far side of the obstacle are blocked.
    func firstFree(_ shape: Shape, row: Int) -> Int? {
        var x = 0
        search: while x + shape.width <= Int(sheet.width) {
            for (offset, span) in shape.spans.enumerated() where span.left < span.right {
                for other in rows[row + offset] {
                    if x + span.left < other.right && x + span.right > other.left {
                        x = other.right - span.left
                        continue search
                    }
                }
            }
            return x
        }
        return nil
    }

    mutating func add(_ original: Placement, options: [Shape], strategy: Int, repeating: Bool = false) -> Bool {
        var best: (shape: Shape, x: Int, row: Int)?
        var score = Int.max
        for shape in options {
            let start = repeating ? startRow[shape.angle, default: 0] : 0
            let end = (Int(sheet.height) - shape.height) / band
            guard start <= end else { continue }
            var found = false
            for row in start...end {
                let y = row * band
                let cost = strategy == 0 ? y + shape.height : y
                if cost * 4096 >= score { break }
                guard let x = firstFree(shape, row: row) else {
                    if repeating && !found { startRow[shape.angle] = row + 1 }
                    continue
                }
                found = true
                let value = strategy == 2 ? (x + y) * 4096 + y : cost * 4096 + x
                if value < score {
                    score = value
                    best = (shape, x, row)
                }
                if strategy != 2 || x == 0 { break }
            }
        }
        guard let (shape, x, row) = best else { return false }
        reserve(shape, x: x, y: row * band)
        var item = original
        item.angle = shape.angle
        item.center = CGPoint(x: CGFloat(x) + CGFloat(shape.width) / 2,
                              y: CGFloat(row * band) + CGFloat(shape.height) / 2)
        placed.append(item)
        bottom = max(bottom, row * band + shape.height)
        return true
    }

    mutating func reserve(_ shape: Shape, x: Int, y: Int) {
        for (offset, span) in shape.spans.enumerated() where span.left < span.right {
            let top = y + offset * band
            let exclusion = Span(left: x + span.left - band, right: x + span.right + band)
            for j in max(top / band - 1, 0)...min((top + band - 1) / band + 1, rows.count - 1) {
                rows[j].append(exclusion)
            }
        }
    }
}

func packSheet(_ items: [Placement], images: [String: CGImage], fillWith: UUID? = nil) throws -> [Placement] {
    guard !items.isEmpty else { return [] }
    var options = [[Shape]]()
    for (i, item) in items.enumerated() {
        try Task.checkCancellation()
        if let same = items[..<i].firstIndex(where: {
            $0.file == item.file && $0.width == item.width && $0.height == item.height &&
            $0.angle == item.angle && $0.outlineSpan == item.outlineSpan
        }) {
            options.append(options[same])
            continue
        }
        guard let image = images[item.id.uuidString] else { throw SheetError("Could not read a sticker.") }
        var angles: [CGFloat] = [0, 90, 180, 270, 45, 135, 225, 315]
        if item.angle.truncatingRemainder(dividingBy: 45) == 0 {
            angles = angles.map { (item.angle + $0).truncatingRemainder(dividingBy: 360) }
        } else {
            angles.insert(item.angle, at: 0)
        }
        options.append(angles.compactMap { Shape(item, image, angle: $0) })
        if options[i].isEmpty { throw SheetError("No printable shape for \(item.file).") }
    }

    let area = items.map { $0.width * $0.height }
    let smallFirst = items.indices.sorted { area[$0] < area[$1] }
    let longFirst = items.indices.sorted { max(items[$0].width, items[$0].height) > max(items[$1].width, items[$1].height) }
    let fill = items.firstIndex { $0.id == fillWith }
    var best = Board()
    var seed: UInt64 = 347
    let sameDesign = items.allSatisfy { $0.file == items[0].file && $0.rect == items[0].rect && $0.outlineSpan == items[0].outlineSpan }
    let trials = items.count == 1 && fill == nil ? 1 : 24
    for trial in 0...trials {
        try Task.checkCancellation()
        var board = Board()
        var order = [smallFirst, Array(smallFirst.reversed()), longFirst, Array(items.indices)][trial % 4]
        if trial >= 12 {
            // Vary the order deterministically so repeated runs are reproducible.
            for i in order.indices.dropFirst().reversed() {
                seed = seed &* 6364136223846793005 &+ 1
                order.swapAt(i, Int((seed >> 32) % UInt64(i + 1)))
            }
        }
        let strategy = (trial / 4) % 3
        if trial == trials {
            // Also try filling the gaps in the user's current arrangement.
            guard fill != nil, cutConflicts(items, images: images, gap: cutGap).isEmpty else { break }
            for i in items.indices {
                let box = items[i].bounds
                board.reserve(options[i][0], x: Int(box.minX.rounded()), y: Int(box.minY.rounded()))
                board.bottom = max(board.bottom, Int(ceil(box.maxY)))
            }
            board.placed = items
        } else {
            for i in order {
                try Task.checkCancellation()
                var choices = options[i]
                if trial >= 12 || fill != nil {
                    let turn = (trial + i) % choices.count
                    choices = Array(choices[turn...] + choices[..<turn])
                }
                _ = board.add(items[i], options: choices, strategy: strategy, repeating: sameDesign)
            }
        }
        if let fill, board.placed.count == items.count {
            let shapes = options[fill]
            let turn = trial % shapes.count
            let choices = Array(shapes[turn...] + shapes[..<turn])
            while true {
                var copy = items[fill]
                copy.id = UUID()
                if !board.add(copy, options: choices, strategy: strategy, repeating: true) { break }
                try Task.checkCancellation()
            }
        }
        if board.placed.count > best.placed.count ||
            (board.placed.count == best.placed.count && board.bottom < best.bottom) {
            best = board
        }
    }

    // Retain a dense hand-arranged sheet (or prefix) when it beats the search.
    if best.placed.count < items.count {
        var low = best.placed.count, high = items.count
        while low < high {
            let n = (low + high + 1) / 2
            if cutConflicts(Array(items.prefix(n)), images: images, gap: cutGap).isEmpty {
                low = n
            } else { high = n - 1 }
        }
        if low > best.placed.count { return Array(items.prefix(low)) }
    }
    var finalImages = images
    if let fill {
        for item in best.placed where finalImages[item.id.uuidString] == nil {
            finalImages[item.id.uuidString] = images[items[fill].id.uuidString]
        }
    }
    guard cutConflicts(best.placed, images: finalImages, gap: cutGap).isEmpty else {
        throw SheetError("Couldn’t verify the gap between cut lines. The sheet hasn’t changed.")
    }
    return best.placed
}
