import AppKit
import UniformTypeIdentifiers

// Store the layout in Photoshop's original 300 ppi document coordinates.
let sheet = CGRect(x: 0, y: 0, width: 2550, height: 3300)
let pixelsPerInch = sheet.width / (printArea.width / 72)
// Leave room for overhanging layers, but bound bitmap sizes and pixel coordinates.
private let placementLimit = 2 * sheet.height

struct Placement: Codable, Equatable, Identifiable {
    var id = UUID()
    var file: String
    var x, y, width, height: CGFloat
    var angle: CGFloat = 0
    var addOutline = false
    // Sheets saved before adjustable borders omit this value.
    var borderOverride: Int?
    var borderPixels: Int {
        guard let borderOverride, borderRange.contains(borderOverride) else { return defaultBorder }
        return borderOverride
    }
    var outlineSpan: CGFloat { addOutline ? CGFloat(2 * (cutWidth + borderPixels)) : 0 }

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
    var artworkWidth: CGFloat { width - outlineSpan }
    var artworkHeight: CGFloat { height - outlineSpan }

    fileprivate var hasValidGeometry: Bool {
        min(artworkWidth, artworkHeight) > 0 && max(artworkWidth, artworkHeight) >= 1 &&
            max(width, height) <= placementLimit &&
            max(abs(x), abs(y)) <= placementLimit && (angle * .pi).isFinite
    }

    // Only scale the art. New cut lines must remain three pixels wide.
    var outlineProjection: CGFloat {
        outlineSpan * (abs(transform.a) + abs(transform.b))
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

    mutating func setBorder(_ pixels: Int) throws {
        guard addOutline else { throw SheetError("This sticker’s border is part of the original artwork.") }
        guard borderRange.contains(pixels) else { throw SheetError("Choose a border from 0 to ¼ inch.") }
        guard pixels != borderPixels else { return }
        var next = self
        next.borderOverride = pixels == defaultBorder ? nil : pixels
        // Keep the finished long side exact and fit the artwork proportionally inside.
        let length = max(width, height) - next.outlineSpan
        let short = length * (min(artworkWidth, artworkHeight) / max(artworkWidth, artworkHeight))
        guard short >= 2 else { throw SheetError("Choose a narrower border or a larger sticker.") }
        if width >= height { next.height = short + next.outlineSpan }
        else { next.width = short + next.outlineSpan }
        guard next.bounds.width <= sheet.width + 0.001, next.bounds.height <= sheet.height + 0.001 else {
            throw SheetError("That border won’t fit on the sheet at this angle.")
        }
        next.center = center
        next.keepInside()
        self = next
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

// Keep the root distinct from a real folder named “Unfiled” in a Finder library.
let libraryRoot = "."

func categoryTitle(_ name: String) -> String {
    if name == libraryRoot { return "Unfiled" }
    return name == "Unfiled" ? "Unfiled (folder)" : name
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
    var category: String { file.contains("/") ? String(file.prefix { $0 != "/" }) : libraryRoot }

    func centered(border: Int = defaultBorder) -> Placement {
        var item = Placement(file: file, x: 0, y: 0, width: width, height: height,
                             angle: angle, addOutline: addOutline,
                             borderOverride: addOutline && border != defaultBorder ? border : nil)
        item.width += item.outlineSpan
        item.height += item.outlineSpan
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
        item.addOutline = true
        let outlineSpan = item.outlineSpan
        let length = max(saved.width, saved.height)
        let scale = max(2 / min(width, height), (length - outlineSpan) / max(width, height))
        item.width = width * scale + outlineSpan
        item.height = height * scale + outlineSpan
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
        let layers = try JSONDecoder().decode([ExportLayer].self, from: json)
        // Hidden layers also supply the starting size and rotation for new stickers.
        for layer in layers {
            guard min(layer.width, layer.height) >= 1, max(layer.width, layer.height) <= placementLimit,
                  ((layer.angle ?? 0) * .pi).isFinite else {
                throw SheetError("Invalid sticker size or rotation for \(layer.file) in Sheet.json.")
            }
        }
        return layers
    }

    init(folder: URL) throws {
        self.folder = folder
        func contents(_ url: URL) throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isSymbolicLinkKey, .isPackageKey],
                                                        options: .skipsHiddenFiles).filter {
                let properties = try $0.resourceValues(forKeys: [.isSymbolicLinkKey, .isPackageKey])
                return properties.isSymbolicLink != true && properties.isPackage != true
            }
        }
        func pngs(_ files: [URL]) -> [String] {
            files.filter { !$0.hasDirectoryPath && $0.pathExtension.lowercased() == "png" }.map(\.lastPathComponent)
        }
        let files = try contents(folder)
        var layers = [ExportLayer]()
        if let manifest = files.first(where: { $0.lastPathComponent == "Sheet.json" }) {
            layers = try Self.decodeLayers(Data(contentsOf: manifest))
        }
        // Layout-only PNGs keep the exact Photoshop pixels of saved copies out of the gallery.
        var paths = pngs(files)
        let groups = files.filter { $0.hasDirectoryPath && $0.lastPathComponent != "Working Sheet.stickers" }
            .map(\.lastPathComponent)
        for group in groups + [".Layouts"] {
            let subfolder = folder.appendingPathComponent(group)
            guard FileManager.default.fileExists(atPath: subfolder.path),
                  try subfolder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { continue }
            paths += pngs(try contents(subfolder)).map { group + "/" + $0 }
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
        categories = Set(groups + catalog.map(\.category)).sorted {
            categoryTitle($0).localizedStandardCompare(categoryTitle($1)) == .orderedAscending
        }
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

    // Only real, immediate subfolders are categories. Recheck before writes in
    // case a folder was replaced by a link while the library was open.
    func categoryFolder(_ name: String) throws -> URL {
        if name == libraryRoot { return folder }
        guard categories.contains(name) || name == "Imports" else { throw SheetError("Choose an existing category.") }
        let url = folder.appendingPathComponent(name)
        if name == "Imports", !FileManager.default.fileExists(atPath: url.path) { return url }
        let properties = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey])
        guard properties.isDirectory == true, properties.isSymbolicLink != true, properties.isPackage != true else {
            throw SheetError("This category is no longer a regular folder. Reopen the library.")
        }
        return url
    }

    private func categoryName(_ proposed: String, replacing old: String? = nil) throws -> String {
        let name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        let reserved = ["unfiled", "all categories", "favorites", "sheet.json", "working sheet.stickers"]
        let ext = (name as NSString).pathExtension.lowercased()
        let type = UTType(filenameExtension: ext, conformingTo: .directory)
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
              name.rangeOfCharacter(from: .controlCharacters) == nil, !reserved.contains(name.lowercased()),
              ext != "framework", type?.conforms(to: .package) != true else {
            throw SheetError("Choose a different folder name. Avoid reserved names, leading dots, slashes and colons.")
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        guard !files.contains(where: { $0 != old && $0.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw SheetError("That name is already in use in this library.")
        }
        return name
    }

    func createCategory(_ name: String) throws -> Library {
        let url = folder.appendingPathComponent(try categoryName(name))
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return try Library(folder: folder)
    }

    func renameCategory(_ category: String, to name: String, placements: [Placement]) throws
        -> (library: Library, placements: [Placement]) {
        guard category != libraryRoot, categories.contains(category) else { throw SheetError("Choose a category folder.") }
        _ = try categoryFolder(category)
        let next = try categoryName(name, replacing: category)
        guard category != next else { return (self, placements) }
        let result = try relocate(category, to: next, placements: placements)
        return (result.library, result.placements)
    }

    func move(_ art: Artwork, to category: String, placements: [Placement]) throws
        -> (library: Library, placements: [Placement], renamed: Artwork) {
        guard category == libraryRoot || categories.contains(category) else { throw SheetError("Choose a category folder.") }
        _ = try categoryFolder(category)
        let file = (category == libraryRoot ? "" : category + "/") + (art.file as NSString).lastPathComponent
        guard file != art.file else { return (self, placements, art) }
        guard !catalog.contains(where: { $0.file.caseInsensitiveCompare(file) == .orderedSame }) else {
            throw SheetError("That category already has a PNG with this filename. Rename the sticker first.")
        }
        return try relocate(art, to: file, placements: placements)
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
        guard !catalog.contains(where: {
            $0.file != art.file && ((restoring == nil && $0.name.caseInsensitiveCompare(name) == .orderedSame) ||
                                   $0.file.caseInsensitiveCompare(file) == .orderedSame)
        }) else { throw SheetError("A sticker with this name already exists. Choose another name.") }
        return try relocate(art, to: file, placements: placements, name: name)
    }

    private func relocate(_ art: Artwork, to file: String, placements: [Placement], name: String? = nil) throws
        -> (library: Library, placements: [Placement], renamed: Artwork) {
        guard catalog.contains(where: { $0.file == art.file }) else { throw SheetError("Choose a sticker in the library.") }
        _ = try categoryFolder(art.category)
        let result = try relocate(art.file, to: file, placements: placements, sticker: art, name: name)
        return (result.library, result.placements, result.renamed!)
    }

    // Keep the PNGs, original layout and every working copy in sync for both
    // individual files and entire folders. Only an explicit rename changes labels.
    private func relocate(_ old: String, to new: String, placements: [Placement], sticker: Artwork? = nil, name: String? = nil)
        throws -> (library: Library, placements: [Placement], renamed: Artwork?) {
        func remap(_ path: String) -> String {
            if sticker != nil { return path == old ? new : path }
            return path.hasPrefix(old + "/") ? new + path.dropFirst(old.count) : path
        }
        let source = folder.appendingPathComponent(old)
        let destination = folder.appendingPathComponent(new)
        var updated = placements
        for i in updated.indices { updated[i].file = remap(updated[i].file) }
        let manifest = folder.appendingPathComponent("Sheet.json")
        let manager = FileManager.default
        let inManifest = sticker?.inManifest ?? catalog.contains { $0.category == old && $0.inManifest }
        let original = inManifest ? try Data(contentsOf: manifest) : nil
        if old != new { try manager.moveItem(at: source, to: destination) }
        var wroteManifest = false
        do {
            if let original {
                var layers = try Self.decodeLayers(original)
                for i in layers.indices {
                    let path = layers[i].file
                    layers[i].file = remap(path)
                    if let name, path == old || (path.hasPrefix(".Layouts/") && layers[i].name == sticker?.name) {
                        layers[i].name = name
                    }
                }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
                try encoder.encode(layers).write(to: manifest, options: .atomic)
                wroteManifest = true
            }
            let next = try Library(folder: folder)
            let renamed = next.catalog.first { $0.file == new }
            guard sticker != nil ? renamed?.addOutline == sticker?.addOutline : next.categories.contains(new) else {
                throw SheetError("Couldn’t reload the updated library.")
            }
            if updated != placements { try next.save(updated) }
            return (next, updated, renamed)
        } catch {
            // The working sheet is written atomically last. Roll back earlier changes on failure.
            if old != new { try manager.moveItem(at: destination, to: source) }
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
        let minimum = item.addOutline ? Int(item.outlineSpan) + 2 : 1
        let width = max(minimum, Int(item.width.rounded())), height = max(minimum, Int(item.height.rounded()))
        let key = "\(item.file)/\(width)x\(height)/\(item.outlineSpan)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let original = image(item.file) else { return nil }
        let image = item.addOutline ? outlinedSticker(original, width: width, height: height, border: item.borderPixels)
                                    : withCutLine(original, width: width, height: height)
        cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    func load() throws -> [Placement] {
        var placements = initial
        if FileManager.default.fileExists(atPath: layoutURL.path) {
            placements = try JSONDecoder().decode([Placement].self, from: Data(contentsOf: layoutURL))
        }
        return try validated(placements)
    }

    func loadOriginal() throws -> [Placement] {
        // A PNG may have been moved in Finder since the original layout was cached.
        cache.removeAllObjects()
        return try validated(initial)
    }

    private func validated(_ placements: [Placement]) throws -> [Placement] {
        var ids = Set<UUID>()
        return try placements.map { saved in
            let file = saved.file
            guard ids.insert(saved.id).inserted else { throw SheetError("Duplicate sticker ID for \(file).") }
            guard let art = artwork.first(where: { $0.file == file }), image(file) != nil else {
                throw SheetError("Missing \(file). Restore the PNG to this folder and reopen it.")
            }
            let item = art.restoring(saved)
            guard saved.hasValidGeometry, item.hasValidGeometry else {
                throw SheetError("Invalid sticker size, position or rotation for \(file).")
            }
            return item
        }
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
