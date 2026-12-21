import AppKit

// Store the layout in Photoshop's original 300 ppi document coordinates.
let sheet = CGRect(x: 0, y: 0, width: 2550, height: 3300)
let pixelsPerInch = sheet.width / (printArea.width / 72)

struct Placement: Codable, Equatable, Identifiable {
    var id = UUID()
    var file: String
    var x, y, width, height: CGFloat
    var angle: CGFloat = 0
    var addOutline = false

    var center: CGPoint {
        get { CGPoint(x: x + width / 2, y: y + height / 2) }
        set { x = newValue.x - width / 2; y = newValue.y - height / 2 }
    }

    var transform: CGAffineTransform {
        CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: angle * .pi / 180)
            .translatedBy(x: -width / 2, y: -height / 2)
    }

    var rect: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }
    var bounds: CGRect { rect.applying(transform) }
    var artworkWidth: CGFloat { width - (addOutline ? outlineSpan : 0) }
    var artworkHeight: CGFloat { height - (addOutline ? outlineSpan : 0) }

    // Only scale the art. New cut lines must remain three pixels wide.
    var outlineProjection: CGFloat {
        addOutline ? outlineSpan * (abs(transform.a) + abs(transform.b)) : 0
    }
    var maximumScale: CGFloat {
        let edge = outlineProjection
        return min((sheet.width - edge) / (bounds.width - edge),
                   (sheet.height - edge) / (bounds.height - edge))
    }

    mutating func resize(by factor: CGFloat) {
        let point = center
        width += artworkWidth * (factor - 1)
        height += artworkHeight * (factor - 1)
        center = point
    }

    mutating func setInches(_ inches: CGFloat, horizontal: Bool) {
        let current = horizontal ? bounds.width : bounds.height
        resize(by: (inches * pixelsPerInch - outlineProjection) / (current - outlineProjection))
    }

    mutating func keepInside() {
        let box = bounds
        x += max(-box.minX, min(0, sheet.maxX - box.maxX))
        y += max(-box.minY, min(0, sheet.maxY - box.maxY))
    }

    func draw(_ image: CGImage, in context: CGContext) {
        // A fractional origin or a second rescale can blur a three-pixel stroke.
        // Snap only the printed raster, never the user's inch measurements.
        var target = self
        var matrix = transform
        if angle.truncatingRemainder(dividingBy: 90) == 0 {
            target.width = width.rounded()
            target.height = height.rounded()
            target.center = center
            matrix = target.transform
            matrix.tx.round()
            matrix.ty.round()
        }
        context.saveGState()
        context.concatenate(matrix)
        context.translateBy(x: 0, y: target.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: target.rect)
        context.restoreGState()
    }

    func contains(_ point: CGPoint, in image: CGImage) -> Bool {
        let local = point.applying(transform.inverted())
        guard rect.contains(local) else { return false }
        // Transparent corners of a sticker can overlap a neighbor.
        let pixel = CGRect(x: floor(local.x * CGFloat(image.width) / width),
                           y: floor(local.y * CGFloat(image.height) / height), width: 1, height: 1)
        guard let sample = image.cropping(to: pixel),
              let alpha = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                    bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return true }
        alpha.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return alpha.data!.load(as: UInt8.self) > 4
    }
}

struct ExportLayer: Codable {
    var file, name: String
    let x, y, width, height: CGFloat
    let visible: Bool
    let angle: CGFloat?
    let addOutline: Bool?
}

enum LibrarySort: String, CaseIterable {
    case nameAscending = "Name (A–Z)"
    case nameDescending = "Name (Z–A)"
    case newest = "Newest first"
    case oldest = "Oldest first"
}

struct Artwork: Identifiable {
    var id: String { file }
    let file, name: String
    let width, height: CGFloat
    let addOutline: Bool
    var inManifest = false
    var bakedBorder = false
    var angle: CGFloat = 0
    var added: Date = .distantPast
    var category: String { file.contains("/") ? String(file.prefix { $0 != "/" }) : "Unfiled" }

    func centered() -> Placement {
        let edge = addOutline ? outlineSpan : 0
        var item = Placement(file: file, x: 0, y: 0, width: width + edge, height: height + edge,
                             angle: angle, addOutline: addOutline)
        if addOutline || file.contains("/") {
            item.setInches(3, horizontal: item.bounds.width >= item.bounds.height)
        }
        if item.maximumScale < 1 { item.resize(by: item.maximumScale) }
        item.center = CGPoint(x: sheet.midX, y: sheet.midY)
        return item
    }

    // A legacy sheet scaled the border with the image. Keep the ordered length,
    // rotation and center, and fit the original proportions between fixed strokes.
    func restoring(_ saved: Placement) -> Placement {
        guard addOutline, !saved.addOutline else { return saved }
        var item = saved
        let length = max(saved.width, saved.height)
        let scale = max(2 / min(width, height), (length - outlineSpan) / max(width, height))
        item.width = width * scale + outlineSpan
        item.height = height * scale + outlineSpan
        item.addOutline = true
        item.center = saved.center
        item.keepInside()
        return item
    }
}

@MainActor
final class Library {
    let folder: URL
    let artwork: [Artwork]
    let catalog: [Artwork]
    let categories: [String]
    let initial: [Placement]
    private let cache = NSCache<NSString, CGImage>()
    private var thumbnails = [String: NSImage]()
    private var layoutURL: URL { folder.appendingPathComponent("Working Sheet.stickers") }

    static func installStarter(from source: URL, at destination: URL) throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: destination.path) else { return }
        let parent = destination.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: staging) }
        try fm.copyItem(at: source, to: staging)
        try fm.moveItem(at: staging, to: destination)
    }

    private static func decodeLayers(_ data: Data) throws -> [ExportLayer] {
        let json = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        return try JSONDecoder().decode([ExportLayer].self, from: json)
    }

    init(folder: URL) throws {
        self.folder = folder
        let files = try FileManager.default.contentsOfDirectory(at: folder,
            includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        var layers = [ExportLayer]()
        if let manifest = files.first(where: { $0.lastPathComponent == "Sheet.json" }) {
            layers = try Self.decodeLayers(Data(contentsOf: manifest))
        }
        // Layout-only PNGs keep the exact Photoshop pixels of saved copies out of the gallery.
        var paths = files.filter { !$0.hasDirectoryPath && $0.pathExtension.lowercased() == "png" }.map(\.lastPathComponent)
        let groups = files.filter { $0.hasDirectoryPath && $0.pathExtension != "app" }.map(\.lastPathComponent)
        for group in groups + [".Layouts"] {
            let subfolder = folder.appendingPathComponent(group)
            guard FileManager.default.fileExists(atPath: subfolder.path) else { continue }
            let names = try FileManager.default.contentsOfDirectory(atPath: subfolder.path)
            paths += names.filter { !$0.hasPrefix(".") && $0.lowercased().hasSuffix(".png") }.map { group + "/" + $0 }
        }
        cache.totalCostLimit = 256 * 1024 * 1024
        var items = [Artwork]()
        for file in paths {
            let url = folder.appendingPathComponent(file)
            let dates = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
            let added = dates?.addedToDirectoryDate ?? dates?.creationDate ?? .distantPast
            let layer = layers.first(where: { $0.file == file })
            if let layer, layer.addOutline != true {
                let art = Self.readPNG(url).map(withoutCutLine).flatMap(artworkInsideBorder)
                items.append(Artwork(file: file, name: layer.name,
                                     width: art.map { CGFloat($0.width) } ?? layer.width,
                                     height: art.map { CGFloat($0.height) } ?? layer.height,
                                     addOutline: art != nil, inManifest: true, bakedBorder: true,
                                     angle: layer.angle ?? 0, added: added))
                if let art { cache.setObject(art, forKey: file as NSString, cost: art.bytesPerRow * art.height) }
            } else {
                guard let raw = Self.readPNG(url), let art = trimTransparentEdges(raw) else {
                    throw SheetError("No visible artwork in \(file).")
                }
                // Measure the original PNG independently of its size on the starter sheet.
                items.append(Artwork(file: file, name: layer?.name ?? url.deletingPathExtension().lastPathComponent,
                                     width: CGFloat(art.width), height: CGFloat(art.height), addOutline: true,
                                     inManifest: layer != nil, angle: layer?.angle ?? 0, added: added))
            }
        }
        artwork = items.sorted {
            let first = $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let second = $1.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return first.localizedStandardCompare(second) == .orderedAscending
        }
        catalog = artwork.filter { $0.category != ".Layouts" }
        categories = Set(catalog.map(\.category)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        initial = layers.filter(\.visible).map { layer in
            let saved = Placement(file: layer.file, x: layer.x, y: layer.y, width: layer.width, height: layer.height,
                                  angle: layer.angle ?? 0, addOutline: layer.addOutline ?? false)
            return items.first { $0.file == layer.file }?.restoring(saved) ?? saved
        }
    }

    func sortedCatalog(_ order: LibrarySort) -> [Artwork] {
        switch order {
        case .nameAscending: return catalog
        case .nameDescending: return catalog.reversed()
        case .newest: return catalog.sorted { $0.added > $1.added }
        case .oldest: return catalog.sorted { $0.added < $1.added }
        }
    }

    func catalogEntry(for art: Artwork) -> Artwork? {
        guard art.category == ".Layouts" else { return art }
        return catalog.first { $0.inManifest && $0.name == art.name }
    }

    func rename(_ art: Artwork, to proposed: String, placements: [Placement], restoring: Artwork? = nil)
        throws -> (library: Library, placements: [Placement], renamed: Artwork) {
        var name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(".png") {
            name = String(name.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let restoring { name = restoring.name }
        guard !name.isEmpty, !name.hasPrefix("."), name.rangeOfCharacter(from: .controlCharacters) == nil,
              !name.contains("/"), !name.contains(":") else {
            throw SheetError("Enter a name without a leading dot, slash or colon.")
        }
        guard art.name != name else { return (self, placements, art) }
        let source = folder.appendingPathComponent(art.file)
        let directory = (art.file as NSString).deletingLastPathComponent
        let file = restoring?.file ?? (directory.isEmpty ? "" : directory + "/") + name + "." + source.pathExtension
        let destination = folder.appendingPathComponent(file)
        guard !catalog.contains(where: {
            $0.file != art.file && ($0.name.caseInsensitiveCompare(name) == .orderedSame ||
                                   $0.file.caseInsensitiveCompare(file) == .orderedSame)
        }) else { throw SheetError("A sticker with this name already exists. Choose another name.") }

        var updated = placements
        for i in updated.indices where updated[i].file == art.file { updated[i].file = file }
        let manifest = folder.appendingPathComponent("Sheet.json")
        let original = art.inManifest ? try Data(contentsOf: manifest) : nil
        let manager = FileManager.default
        if file != art.file { try manager.moveItem(at: source, to: destination) }
        var wroteManifest = false
        do {
            if let original {
                var layers = try Self.decodeLayers(original)
                for i in layers.indices {
                    if layers[i].file == art.file {
                        layers[i].file = file
                        layers[i].name = name
                    } else if layers[i].file.hasPrefix(".Layouts/") && layers[i].name == art.name {
                        layers[i].name = name
                    }
                }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
                try encoder.encode(layers).write(to: manifest, options: .atomic)
                wroteManifest = true
            }
            let next = try Library(folder: folder)
            guard let renamed = next.catalog.first(where: { $0.file == file }),
                  renamed.addOutline == art.addOutline else { throw SheetError("Couldn’t reload the renamed sticker.") }
            if updated != placements { try next.save(updated) }
            return (next, updated, renamed)
        } catch {
            // The working sheet is written atomically last. Roll back earlier changes on failure.
            if file != art.file { try manager.moveItem(at: destination, to: source) }
            if wroteManifest { try original?.write(to: manifest, options: .atomic) }
            throw error
        }
    }

    static func readPNG(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    // Decode only the thumbnails visible in the scroll view.
    func thumbnail(_ art: Artwork) -> NSImage {
        if let cached = thumbnails[art.file] { return cached }
        let url = folder.appendingPathComponent(art.file)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 220
              ] as CFDictionary) else { return NSImage(named: NSImage.cautionName)! }
        let image = NSImage(cgImage: thumb, size: .zero)
        thumbnails[art.file] = image
        return image
    }

    func image(_ file: String) -> CGImage? {
        if let cached = cache.object(forKey: file as NSString) { return cached }
        guard let art = artwork.first(where: { $0.file == file }),
              let original = Self.readPNG(folder.appendingPathComponent(file)) else { return nil }
        let prepared: CGImage?
        if art.bakedBorder {
            let cleaned = withoutCutLine(original)
            prepared = art.addOutline ? artworkInsideBorder(cleaned) : cleaned
        } else {
            prepared = trimTransparentEdges(original)
        }
        guard let image = prepared else { return nil }
        cache.setObject(image, forKey: file as NSString, cost: image.bytesPerRow * image.height)
        return image
    }

    func sticker(_ item: Placement) -> CGImage? {
        let minimum = item.addOutline ? Int(outlineSpan) + 2 : 1
        let width = max(minimum, Int(item.width.rounded())), height = max(minimum, Int(item.height.rounded()))
        let key = "\(item.file)/\(width)x\(height)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let original = image(item.file) else { return nil }
        let image = item.addOutline ? outlinedSticker(original, width: width, height: height)
                                    : withCutLine(original, width: width, height: height)
        cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    func load() throws -> [Placement] {
        var placements = initial
        if FileManager.default.fileExists(atPath: layoutURL.path) {
            placements = try JSONDecoder().decode([Placement].self, from: Data(contentsOf: layoutURL))
        }
        for i in placements.indices {
            let file = placements[i].file
            guard let art = artwork.first(where: { $0.file == file }), image(file) != nil else {
                throw SheetError("Missing \(file). Restore the PNG to this folder and reopen it.")
            }
            placements[i] = art.restoring(placements[i])
        }
        return placements
    }

    func save(_ placements: [Placement]) throws {
        try JSONEncoder().encode(placements).write(to: layoutURL, options: .atomic)
    }

    func render(_ placements: [Placement]) throws -> CGImage {
        let context = CGContext(data: nil, width: Int(sheet.width), height: Int(sheet.height),
                                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(sheet)
        context.translateBy(x: 0, y: sheet.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.setRenderingIntent(.relativeColorimetric)
        for item in placements {
            guard let png = sticker(item) else { throw SheetError("Cannot read \(item.file).") }
            item.draw(png, in: context)
        }
        return context.makeImage()!
    }
}

struct SheetError: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}
